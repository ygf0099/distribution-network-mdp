%% simulation_main.m — 配电网运行状态识别 主仿真流程
%% ╔══════════════════════════════════════════════════════════╗
%% ║  串联全部6个阶段，是main.m调用的核心函数                 ║
%% ║  阶段1: 场景生成 + 潮流计算                             ║
%% ║  阶段2: 状态分布统计                                   ║
%% ║  阶段3: MDP建模与求解（转移概率+值迭代+博弈协同）        ║
%% ║  阶段4: 验证与分析                                     ║
%% ║  阶段5: 极端场景压力测试                               ║
%% ║  阶段6: 与简单阈值法的基准对比                          ║
%% ╚══════════════════════════════════════════════════════════╝
%%
%% 输入参数：
%%   'mode'        - 'train':仅训练 | 'test':仅测试 | 'full':完整
%%   'n_scenarios' - 场景数量（默认500）
%%   'n_test'      - 测试场景数（默认100）
%%   'gamma'       - MDP折扣因子（默认0.95）
%%   'state_weights'- 四维状态权重 [w1 w2 w3 w4]
%%
%% 输出：
%%   sim_results   - 结构体，包含全部仿真结果
%%
%% 参考文献：
%%   黄建勇(2019) 属性数学配电网状态评估
%%   蔡新雷(2023) 马尔科夫链EV充电负荷建模
%%   祖国强(2020) 智能配电系统安全域
%%   徐新宇 MDP强化学习储能调度

function sim_results = simulation_main(varargin)

%% ──────────── 解析输入参数 ────────────
p = inputParser;
addParameter(p, 'mode', 'full');          % 运行模式
addParameter(p, 'n_scenarios', 500);      % 场景数
addParameter(p, 'n_test', 100);           % 测试场景数
addParameter(p, 'gamma', 0.95);           % 折扣因子
addParameter(p, 'state_weights', [0.25, 0.25, 0.25, 0.25]);  % 四维权重
parse(p, varargin{:});
opt = p.Results;

fprintf('\n');
fprintf('╔══════════════════════════════════════════╗\n');
fprintf('║  基于MDP的配电网运行状态识别仿真系统    ║\n');
fprintf('║  Markov Decision Process for            ║\n');
fprintf('║  Distribution Network State Recognition ║\n');
fprintf('╚══════════════════════════════════════════╝\n');

%% ╔══════════════════════════════════════════════════════════╗
%% ║  阶段1: 场景生成与潮流计算                               ║
%% ║  对每个场景：构造算例 → 潮流计算 → 特征提取 → 状态划分    ║
%% ╚══════════════════════════════════════════════════════════╝
fprintf('\n========== 阶段1: 场景生成与潮流计算 ==========\n');

% —— 根据运行模式生成场景 ——
switch opt.mode
    case 'train'
        n_total = opt.n_scenarios;
        scenarios = scenario_generator(n_total, 'mode', 'train');
        % 训练模式：蒙特卡洛随机采样，覆盖参数空间
    case 'test'
        n_total = opt.n_test;
        scenarios = scenario_generator(n_total, 'mode', 'train');
    case 'full'
        n_train = opt.n_scenarios;
        n_test  = opt.n_test;
        n_total = n_train + n_test;
        % 训练集和测试集分别生成（保证测试集独立）
        scenarios_train = scenario_generator(n_train, 'mode', 'train');
        scenarios_test  = scenario_generator(n_test, 'mode', 'train');
end

% 合并所有场景参数
if strcmp(opt.mode, 'full')
    all_params = [scenarios_train.params, scenarios_test.params];
    n_total = n_train + n_test;
else
    all_params = scenarios.params;
end

% —— 预分配存储空间 ——
all_features = cell(n_total, 1);      % 每个场景的30维特征
all_states   = zeros(n_total, 4);     % 每个场景的四维状态 [消纳, EV, 互动, 安全]
all_pf_success = zeros(n_total, 1);   % 潮流是否收敛的标记

fprintf('  正在仿真 %d 个场景...\n', n_total);

% —— 主循环：逐个场景仿真 ——
progress_step = max(1, floor(n_total / 20));  % 每5%显示一次进度

for i = 1:n_total
    param = all_params(i);

    % 步骤1.1: 构造改造后的IEEE 33节点算例
    % case33_modified根据场景参数自动调整：
    %   · 光伏出力 = 装机容量 × 渗透率 × 时序因子 × 季节因子
    %   · EV充电负荷 = 充电桩功率 × 同时率 × 时序因子
    %   · 柔性负荷按DR比例削减
    mpc = case33_modified(...
        'season', param.season, ...
        'hour', param.hour, ...
        'pv_penetration', param.pv_penetration, ...
        'ev_simultaneity', param.ev_simultaneity, ...
        'dr_ratio', param.dr_ratio, ...
        'load_multiplier', param.load_multiplier);

    % 步骤1.2: 潮流计算（调用MATPOWER的runpf）
    pf_results = run_power_flow(mpc);
    all_pf_success(i) = pf_results.success;

    % 如果潮流不收敛（极端参数组合可能导致），跳过后续步骤
    if ~pf_results.success
        warning('场景 %d 潮流不收敛，跳过特征提取', i);
        continue;
    end

    % 步骤1.3: 从潮流结果提取30维特征
    % 输出包含：安全性5个 + 可靠性2个 + 优质性3个 + 经济性2个
    %           + 适应性3个 + 新能源消纳4个 + EV承载力3个
    %           + 供需互动3个 + 安全防控5个
    features = feature_extraction(mpc, pf_results);
    all_features{i} = features;

    % 步骤1.4: 基于属性数学的状态划分
    states = state_definition(features, 'method', 'attribute');
    all_states(i, :) = states.state_id;

    % 保存第一个场景的节点级分析结果（供后续画图）
    if i == 1
        first_mpc = mpc; first_pf = pf_results; first_feat = features;
    end

    % 进度显示
    if mod(i, progress_step) == 0
        fprintf('  进度: %d/%d (%.0f%%)\n', i, n_total, 100*i/n_total);
    end
end

fprintf('  场景仿真完成！潮流收敛率: %.1f%%\n', 100*mean(all_pf_success));

% —— 过滤不收敛场景，只保留有效数据 ——
valid_idx = (all_pf_success == 1);
states_valid = all_states(valid_idx, :);
n_valid = sum(valid_idx);
fprintf('  有效场景数: %d/%d\n', n_valid, n_total);

%% ╔══════════════════════════════════════════════════════════╗
%% ║  阶段2: 状态分布统计                                    ║
%% ║  统计四类状态在C1~C4各等级的分布，了解数据的整体特征      ║
%% ╚══════════════════════════════════════════════════════════╝
fprintf('\n========== 阶段2: 状态分布统计 ==========\n');

dim_names = {'新能源消纳', 'EV承载力', '供需互动', '安全防控'};
state_labels = {'C1(优)', 'C2(良)', 'C3(预警)', 'C4(紧急)'};

for dim = 1:4
    fprintf('\n--- %s ---\n', dim_names{dim});
    for k = 1:4
        count = sum(states_valid(:, dim) == k);  % 该等级的场景数
        pct = 100 * count / n_valid;              % 百分比
        fprintf('  %s: %d (%.1f%%)\n', state_labels{k}, count, pct);
    end
end

%% ╔══════════════════════════════════════════════════════════╗
%% ║  阶段3: MDP建模与求解                                   ║
%% ║  步骤3.1: 从状态序列估计转移概率矩阵（每个维度4×4）       ║
%% ║  步骤3.2: 定义动作空间和奖励函数                         ║
%% ║  步骤3.3: 值迭代求解最优策略                             ║
%% ║  步骤3.4: 合作博弈协同                                   ║
%% ╚══════════════════════════════════════════════════════════╝
fprintf('\n========== 阶段3: MDP建模与求解 ==========\n');

% mdp_main内部完成了：
%   1. 调用transition_probability统计状态转移频次 → 归一化为概率
%   2. 为每个子MDP构造4个离散动作(A1~A4)的带控制转移矩阵
%   3. 设计奖励函数：R(s,a) = 基准奖励(s) - 动作成本(a)
%   4. 对4个子MDP分别运行值迭代算法
%   5. 加权求和得到全局值函数
mdp_result = mdp_main(states_valid, ...
    'gamma', opt.gamma, ...
    'weights', opt.state_weights, ...
    'n_levels', 4);

%% ╔══════════════════════════════════════════════════════════╗
%% ║  阶段4: 验证与分析                                      ║
%% ║  · 状态转移平稳性分析（自保持概率）                      ║
%% ║  · 最优策略的预期收益分析                               ║
%% ╚══════════════════════════════════════════════════════════╝
fprintf('\n========== 阶段4: 验证与分析 ==========\n');

% —— 状态稳定性分析 ——
% 对角占优 = 系统倾向于保持当前状态（惯性）
% 如果自保持概率过低（<0.3），说明状态跳变频繁，可能分类阈值有问题
fprintf('\n--- 状态稳定性分析 ---\n');
for dim = 1:4
    P = mdp_result.P_natural{dim};          % 自然转移矩阵（无控制）
    diag_dominance = mean(diag(P));         % 对角线元素均值
    fprintf('  %s: 状态自保持概率均值=%.3f\n', dim_names{dim}, diag_dominance);
end

% —— 预期收益分析 ——
% V值越高 = 该状态下期望长期收益越高
% C1应该V最高，C4应该V最低（紧急状态惩罚大）
fprintf('\n--- 预期收益分析 ---\n');
for dim = 1:4
    V = mdp_result.V{dim};          % 最优值函数
    policy = mdp_result.policy{dim}; % 最优策略
    avg_value = mean(V);
    fprintf('  %s: 平均状态值=%.3f, 最优动作分布=[', dim_names{dim}, avg_value);
    for a = 1:4
        fprintf('A%d:%d ', a, sum(policy == a));
    end
    fprintf(']\n');
end

%% ╔══════════════════════════════════════════════════════════╗
%% ║  阶段5: 极端场景压力测试                                 ║
%% ║  用5种预定义的极端工况验证模型的合理性和鲁棒性            ║
%% ╚══════════════════════════════════════════════════════════╝
fprintf('\n========== 阶段5: 极端场景压力测试 ==========\n');

% 生成5个极端场景（scenario_generator的'extreme'模式）
%   场景1: 高温+低DG出力+EV晚高峰 — 安全风险最高
%   场景2: 高DG+低负荷 — 倒送/消纳困难
%   场景3: EV集中充电高峰 — 承载力极限
%   场景4: 高DG+高互动 — 理想运行状态
%   场景5: DG出力剧烈波动 — 不确定性工况
extreme_scenarios = scenario_generator(5, 'mode', 'extreme');
extreme_states = zeros(extreme_scenarios.count, 4);

extreme_desc = {
    '高温+低DG+EV高峰';
    '高DG+低负荷(倒送)';
    'EV集中充电高峰';
    '高DG+高互动(理想)';
    'DG剧烈波动';
};

% 对每个极端场景跑一遍全链路
for i = 1:extreme_scenarios.count
    param = extreme_scenarios.params(i);
    mpc = case33_modified(...
        'season', param.season, 'hour', param.hour, ...
        'pv_penetration', param.pv_penetration, ...
        'ev_simultaneity', param.ev_simultaneity, ...
        'dr_ratio', param.dr_ratio, ...
        'load_multiplier', param.load_multiplier);

    pf = run_power_flow(mpc);
    if pf.success
        feat = feature_extraction(mpc, pf);
        st = state_definition(feat);
        extreme_states(i, :) = st.state_id;
    end
end

% 输出极端场景的状态识别结果
fprintf('\n--- 极端场景状态识别结果 ---\n');
for i = 1:extreme_scenarios.count
    fprintf('  场景%d [%s]:\n', i, extreme_desc{i});
    for dim = 1:4
        sid = extreme_states(i, dim);
        % 查找该状态等级对应的中文描述
        desc_list = state_definition_return_desc();
        fprintf('    %s: %s\n', dim_names{dim}, desc_list{dim}{sid});
    end
end

%% ╔══════════════════════════════════════════════════════════╗
%% ║  阶段6: 与简单阈值法的基准对比                           ║
%% ║  用简单if-else规则作为对比基准，看属性数学的优势         ║
%% ╚══════════════════════════════════════════════════════════╝
fprintf('\n========== 阶段6: 与基准方法对比 ==========\n');

% 抽样100个场景做对比（减少计算量）
n_compare = min(100, n_valid);
threshold_states = zeros(n_compare, 4);

for i = 1:n_compare
    feat = all_features{find(valid_idx, 1) + i - 1};
    if ~isempty(feat)
        % —— 简单阈值规则（仅用1个最核心的特征做判断） ——
        % 这种方法忽略特征间的相关性，也忽略了不确定性

        % 新能源消纳：只看光伏渗透率
        if feat.pv_penetration > 1.0
            threshold_states(i,1) = 4;              % 倒送
        elseif feat.pv_penetration > 0.7
            threshold_states(i,1) = 3;              % 严重受限
        elseif feat.pv_penetration > 0.3
            threshold_states(i,1) = 2;              % 轻度受限
        else
            threshold_states(i,1) = 1;              % 消纳充足
        end

        % EV承载力：只看变压器负载率
        if feat.transformer_load_ratio > 1.0
            threshold_states(i,2) = 4;              % 过载
        elseif feat.transformer_load_ratio > 0.85
            threshold_states(i,2) = 3;              % 低承载力
        elseif feat.transformer_load_ratio > 0.5
            threshold_states(i,2) = 2;              % 中等
        else
            threshold_states(i,2) = 1;              % 高承载力
        end

        % 供需互动：只看DR参与度
        if feat.dr_participation > 0.2
            threshold_states(i,3) = 1;              % 活跃
        elseif feat.dr_participation > 0.1
            threshold_states(i,3) = 2;              % 部分互动
        elseif feat.dr_participation > 0.03
            threshold_states(i,3) = 3;              % 被动
        else
            threshold_states(i,3) = 4;              % 无互动
        end

        % 安全防控：只看电压越限比
        if feat.V_violation_ratio > 0.2
            threshold_states(i,4) = 4;              % 紧急
        elseif feat.V_violation_ratio > 0.05
            threshold_states(i,4) = 3;              % 预警
        elseif feat.V_violation_ratio > 0.01
            threshold_states(i,4) = 2;              % 正常
        else
            threshold_states(i,4) = 1;              % 安全
        end
    end
end

% 计算两种方法的一致率
% 高度一致说明特征间相关性弱、阈值法就够用
% 差异大说明属性数学的多指标融合有价值
attr_states_compare = states_valid(1:n_compare, :);
for dim = 1:4
    agreement = mean(attr_states_compare(:, dim) == threshold_states(:, dim));
    fprintf('  %s: 属性数学与阈值法一致率=%.1f%%\n', dim_names{dim}, agreement*100);
end

%% ╔══════════════════════════════════════════════════════════╗
%% ║  汇总输出                                               ║
%% ╚══════════════════════════════════════════════════════════╝
fprintf('\n');
fprintf('╔══════════════════════════════════════════╗\n');
fprintf('║              仿真完成                    ║\n');
fprintf('╚══════════════════════════════════════════╝\n');

% 打包所有结果到一个结构体
sim_results = struct();
sim_results.scenarios_count = n_total;
sim_results.valid_count = n_valid;
sim_results.states = states_valid;
sim_results.features = all_features(valid_idx);
sim_results.mdp = mdp_result;
sim_results.extreme_states = extreme_states;

% 追加第一个场景的节点级分析
if exist('first_mpc', 'var')
    sim_results.node_analysis = node_state_analysis(first_mpc, first_pf, first_feat);
end

fprintf('\n仿真结果已保存至 sim_results 结构体\n');

end  % simulation_main函数结束

%% ──────────── 辅助函数：返回状态等级的中文描述 ────────────
function desc = state_definition_return_desc()
% 被阶段5调用，用于将数字等级翻译为中文
desc = {
    {'消纳充足', '轻度受限', '严重受限', '倒送严重'};    % 新能源消纳
    {'高承载力', '中等承载力', '低承载力', '过载风险'};   % EV承载力
    {'互动活跃', '部分互动', '被动响应', '无互动'};       % 供需互动
    {'安全运行', '预警状态', '紧急状态', '恢复状态'};     % 安全防控
};
end
