%% state_definition.m — 基于属性数学的配电网运行状态划分
%% ╔══════════════════════════════════════════════════════════╗
%% ║  核心原理（参考：黄建勇2019 中国电力 Vol.52 No.2）      ║
%% ║                                                         ║
%% ║  属性数学的核心思想：                                    ║
%% ║  传统的状态识别是"一刀切"——电压<0.95就是异常，           ║
%% ║  不管0.949和0.7有多大区别。属性数学用"属性测度区间"       ║
%% ║  来刻画"多大程度上属于某个等级"，更符合工程实际。         ║
%% ║                                                         ║
%% ║  算法流程（6步）：                                       ║
%% ║  ① 指标一致化 — 全部转为越大越好的极大型指标             ║
%% ║  ② 规格化处理 — 将指标映射到[0,1]相对隶属度              ║
%% ║  ③ 权重计算   — 层次分析法(AHP)确定各指标权重            ║
%% ║  ④ 属性测度   — 最大熵+广义加权距离                    ║
%% ║  ⑤ 综合属性测度— 均值化处理                             ║
%% ║  ⑥ 状态辨识   — 级别特征值法 + 置信度准则                ║
%% ╚══════════════════════════════════════════════════════════╝
%%
%% 输入: features — 30维特征结构体
%%       varargin — 'method': 'attribute'(属性数学) | 'threshold'(阈值法)
%% 输出: states   — 状态识别结果
%%   .state_id(1×4)        — [消纳, EV, 互动, 安全] 等级1~4
%%   .comprehensive_mu(4×4)— 每个维度的综合属性测度（C1~C4概率）
%%   .level_feature(1×4)   — 级别特征值

function states = state_definition(features, varargin)

p = inputParser;
addParameter(p, 'method', 'attribute');  % 默认用属性数学法
addParameter(p, 'gmm_boundaries', []);   % GMM校准边界（可选）
addParameter(p, 'weights', []);          % 可自定义权重
parse(p, varargin{:});
opt = p.Results;

%% ═══════════════ 1. 状态等级定义 ═══════════════
% 每一维4个有序等级，满足 C1 < C2 < C3 < C4
% "有序"意味着C1是最期望的状态，C4是最需要干预的状态
state_labels = {'C1', 'C2', 'C3', 'C4'};

state_dim_names = {
    '新能源消纳状态';   % 维度1
    'EV承载力状态';     % 维度2
    '供需互动状态';     % 维度3
    '安全防控状态';     % 维度4
};

% 每个状态维度各等级的中文描述
state_desc = {
    {'消纳充足',  '轻度受限',  '严重受限',  '倒送严重'};    % 消纳
    {'高承载力',  '中等承载力', '低承载力',  '过载风险'};    % EV
    {'互动活跃',  '部分互动',  '被动响应',  '无互动'};      % 互动
    {'安全运行',  '预警状态',  '紧急状态',  '恢复状态'};    % 安全
};

%% ═══════════════ 2. 各维度的特征—状态映射 ═══════════════
% 对每类状态，指定用哪些特征来评判（从30维特征向量中选取）
% 以及每个特征的权重（参考黄建勇2019的层次分析法）

% 新能源消纳状态：渗透率(16)最重要 + 净负荷率(17) + 弃光率(19) + DG消纳(13)
pv_feature_idx = [16, 17, 19, 13];
pv_feature_wt  = [0.30, 0.25, 0.25, 0.20];   % 权重和=1

% EV承载力状态：EV负荷(20) + 变压器负载率(21) + 余量(22) + 过载(3,4)
ev_feature_idx = [20, 21, 22, 3, 4];
ev_feature_wt  = [0.25, 0.25, 0.25, 0.15, 0.10];

% 供需互动状态：DR参与度(23) + 柔性负荷(24) + 储能(25) + 网损(11)
dr_feature_idx = [23, 24, 25, 11];
dr_feature_wt  = [0.30, 0.25, 0.25, 0.20];

% 安全防控状态：越限比(2) + 过载(3) + 反向(26) + 保护(28) + N1(5) + 合格率(6) + 偏差(8)
sf_feature_idx = [2, 3, 26, 28, 5, 6, 8];
sf_feature_wt  = [0.20, 0.15, 0.15, 0.15, 0.15, 0.10, 0.10];

% 聚合：4个维度的特征索引和权重
state_feature_groups   = {pv_feature_idx, ev_feature_idx, dr_feature_idx, sf_feature_idx};
state_feature_weights  = {pv_feature_wt, ev_feature_wt, dr_feature_wt, sf_feature_wt};

%% ═══════════════ 3. 分类标准矩阵 — 有序分割类 ═══════════════
% 参考黄建勇2019 公式(13)：将连续特征值划分到4个有序区间

% 优先使用GMM校准边界，否则用经验默认值
if ~isempty(opt.gmm_boundaries)
    B = opt.gmm_boundaries;  % 30×3矩阵，每行=[C1/C2边界, C2/C3, C3/C4]
    fprintf('  使用GMM校准边界\n');
else
    % 可以尝试加载已保存的边界文件
    if exist('gmm_boundaries.mat', 'file')
        load('gmm_boundaries.mat', 'boundaries');
        B = boundaries;
        fprintf('  加载GMM校准边界文件\n');
    else
        B = [];  % 用下面的默认值
        fprintf('  使用经验默认边界（建议运行calibrate_gmm校准）\n');
    end
end

% --- 四维分类标准矩阵 ---
% 如果有GMM边界 → 自动构建; 否则用经验默认值
if ~isempty(B)
    % GMM数据驱动版本
    pv_class = build_gmm_class(B, pv_feature_idx, 4);
    ev_class = build_gmm_class(B, ev_feature_idx, 5);
    dr_class = build_gmm_class(B, dr_feature_idx, 4);
    sf_class = build_gmm_class(B, sf_feature_idx, 7);
else
    % 经验默认版本（仅当GMM边界不可用时作为兜底）
    pv_class = zeros(4, 4, 2);
    pv_class(1,:,:) = [0.0 0.4; 0.3 0.7; 0.6 1.0; 0.9 2.0];
    pv_class(2,:,:) = [0.7 1.0; 0.4 0.8; 0.2 0.5; 0.0 0.3];
    pv_class(3,:,:) = [0.0 0.02; 0.01 0.10; 0.05 0.20; 0.15 0.50];
    pv_class(4,:,:) = [0.98 1.00; 0.90 0.99; 0.75 0.92; 0.50 0.80];

    ev_class = zeros(5, 4, 2);
    ev_class(1,:,:) = [0.00 0.15; 0.10 0.30; 0.25 0.50; 0.45 1.00];
    ev_class(2,:,:) = [0.00 0.50; 0.40 0.75; 0.65 0.90; 0.85 1.50];
    ev_class(3,:,:) = [0.50 1.00; 0.25 0.60; 0.10 0.35; 0.00 0.15];
    ev_class(4,:,:) = [0.00 0.60; 0.50 0.85; 0.75 1.00; 0.95 2.00];
    ev_class(5,:,:) = [0.00 0.05; 0.02 0.15; 0.10 0.30; 0.25 1.00];

    dr_class = zeros(4, 4, 2);
    dr_class(1,:,:) = [0.20 0.30; 0.10 0.25; 0.03 0.15; 0.00 0.05];
    dr_class(2,:,:) = [0.15 0.30; 0.08 0.18; 0.02 0.10; 0.00 0.03];
    dr_class(3,:,:) = [0.08 0.20; 0.04 0.12; 0.01 0.06; 0.00 0.02];
    dr_class(4,:,:) = [0.00 0.03; 0.02 0.06; 0.05 0.10; 0.08 0.20];

    sf_class = zeros(7, 4, 2);
    sf_class(1,:,:) = [0.00 0.02; 0.01 0.10; 0.05 0.25; 0.20 1.00];
    sf_class(2,:,:) = [0.00 0.60; 0.50 0.85; 0.75 1.00; 0.95 2.00];
    sf_class(3,:,:) = [0.00 0.10; 0.05 0.30; 0.20 0.50; 0.40 1.00];
    sf_class(4,:,:) = [0.00 0.10; 0.05 0.30; 0.20 0.60; 0.50 1.00];
    sf_class(5,:,:) = [0.00 0.70; 0.60 0.90; 0.80 1.10; 1.00 2.00];
    sf_class(6,:,:) = [0.98 1.00; 0.90 0.99; 0.75 0.92; 0.50 0.80];
    sf_class(7,:,:) = [0.00 0.02; 0.01 0.04; 0.03 0.07; 0.06 0.20];
end

state_classifications = {pv_class, ev_class, dr_class, sf_class};

%% ═══════════════ 4. 属性测度计算（核心算法）═══════════════
% 参考：黄建勇2019 公式(13)-(18)
% 对每个维度，计算该维度特征值属于C1~C4各等级的程度

n_states = 4;    % 4类状态维度
n_levels = 4;    % 每类4个等级
feat_vec = features.vector;  % 30维特征向量

attr_measures = cell(n_states, 1);              % 属性测度区间
comprehensive_mu = zeros(n_states, n_levels);    % 综合属性测度

for dim = 1:n_states
    % —— 提取该维度的特征值 ——
    feat_idx = state_feature_groups{dim};        % 哪些特征
    feat_wt  = state_feature_weights{dim};       % 各特征权重
    n_feat = length(feat_idx);
    class_data = state_classifications{dim};     % 该维度的分类标准
    x = feat_vec(feat_idx);                      % 实际特征值

    mu_lower = zeros(n_levels, 1);               % 下界属性测度

    for k = 1:n_levels  % 遍历C1~C4
        feat_mu_k = zeros(n_feat, 1);            % 该等级下各特征的隶属度

        for f = 1:n_feat
            a_low  = class_data(f, k, 1);        % 等级k的下界
            a_high = class_data(f, k, 2);        % 等级k的上界

            % —— 三角形隶属度函数 ——
            %     1 ┐    /\
            %       │   /  \
            %       │  /    \
            %     0 ┤─/──────\───→
            %       a_low  mid  a_high
            %
            if x(f) < a_low
                feat_mu_k(f) = 0;                % 完全不在区间内
            elseif x(f) > a_high
                % 超出上界，仍给一定的隶属度
                if k < n_levels
                    next_low = class_data(f, k+1, 1);
                    if x(f) >= next_low
                        feat_mu_k(f) = 1 - min(1, (x(f) - next_low)/(a_high - next_low + eps));
                    else
                        feat_mu_k(f) = 1;
                    end
                else
                    feat_mu_k(f) = 1;            % C4等级的特殊处理
                end
            else
                % 在区间内：用三角形隶属度
                mid = (a_low + a_high) / 2;      % 区间中点
                if x(f) <= mid
                    feat_mu_k(f) = (x(f) - a_low) / (mid - a_low + eps);
                else
                    feat_mu_k(f) = (a_high - x(f)) / (a_high - mid + eps);
                end
            end
            feat_mu_k(f) = max(0, min(1, feat_mu_k(f)));  % 钳制在[0,1]
        end

        % 加权求和 → 该等级的综合属性测度
        mu_lower(k) = sum(feat_wt(:) .* feat_mu_k);
    end

    % 归一化：使C1~C4的测度之和=1
    mu_lower = mu_lower / (sum(mu_lower) + eps);
    mu_upper = mu_lower;  % 简化：下界≈上界（可扩展为区间）

    attr_measures{dim} = [mu_lower, mu_upper];

    % 综合属性测度 = 均值化（参考黄建勇公式18）
    comprehensive_mu(dim, :) = 0.5 * mu_lower + 0.5 * mu_upper;
end

%% ═══════════════ 5. 状态辨识 ═══════════════

% 方法1：级别特征值法（参考黄建勇公式19）
% H = Σ k × μ_ik，取四舍五入
% 例如 μ=[0.5, 0.3, 0.1, 0.1] → H=1×0.5+2×0.3+3×0.1+4×0.1=1.8 → 等级2
for dim = 1:n_states
    k_vec = 1:n_levels;
    level_feature = sum(k_vec .* comprehensive_mu(dim, :));
    states.level_feature(dim) = level_feature;
    states.level_id(dim) = round(level_feature);       % 四舍五入
end

% 方法2：置信度准则（参考黄建勇公式20）
% 从C1累加测度，直到超过置信度λ=0.6
lambda = 0.6;
for dim = 1:n_states
    cumsum_mu = cumsum(comprehensive_mu(dim, :));
    k_conf = find(cumsum_mu >= lambda, 1);
    if isempty(k_conf), k_conf = n_levels; end
    states.confidence_id(dim) = k_conf;
end

states.state_id = states.level_id;  % 最终取级别特征值法的结果

%% ═══════════════ 6. 打包输出 ═══════════════
states.dim_names = state_dim_names;
states.state_desc = state_desc;
states.comprehensive_mu = comprehensive_mu;    % 4×4 属性测度矩阵
states.attr_measures = attr_measures;          % 测度区间
states.state_labels_full = state_labels;

%% 显示状态识别结果
fprintf('========================================\n');
fprintf('  配电网运行状态识别结果（属性数学法）\n');
fprintf('========================================\n');
for dim = 1:n_states
    sid = states.state_id(dim);
    fprintf('  %s: %s (等级%d, 级别特征值=%.2f)\n', ...
        state_dim_names{dim}, state_desc{dim}{sid}, sid, states.level_feature(dim));
    fprintf('    属性测度: C1=%.3f C2=%.3f C3=%.3f C4=%.3f\n', comprehensive_mu(dim, :));
end
fprintf('========================================\n');

end
