%% mdp_main.m — 配电网运行状态MDP主求解器（分层架构）
%% ╔══════════════════════════════════════════════════════════╗
%% ║  三层架构的综合调度：                                   ║
%% ║                                                         ║
%% ║  上层 → 态势感知（由state_definition完成）              ║
%% ║         30维特征 → 4维状态等级                          ║
%% ║                                                         ║
%% ║  中层 → 4个独立子MDP（本文件核心）                      ║
%% ║         每个子MDP负责一个状态维度：                     ║
%% ║         · 子MDP1: 新能源消纳状态                        ║
%% ║         · 子MDP2: EV承载力状态                          ║
%% ║         · 子MDP3: 供需互动状态                          ║
%% ║         · 子MDP4: 安全防控状态                          ║
%% ║         每个子MDP: 4状态(C1~C4) × 4动作(A1~A4)          ║
%% ║                                                         ║
%% ║  下层 → 合作博弈协同                                   ║
%% ║         R_total = Σ w_i × V_i - λ × 调控成本            ║
%% ║         解决多个子MDP动作冲突问题                       ║
%% ╚══════════════════════════════════════════════════════════╝
%%
%% 输入: state_sequences — N×4 状态序列矩阵
%% 输出: mdp_result — 结构体，含策略、值函数、转移矩阵
%%
%% 参考：徐新宇 MDP+RL储能调度 + 蔡新雷2023 马尔科夫链
%%       吴振升 合作博弈 + 黄建勇2019 属性数学

function mdp_result = mdp_main(state_sequences, varargin)

p = inputParser;
addParameter(p, 'gamma', 0.95);       % 折扣因子
addParameter(p, 'weights', [0.25, 0.25, 0.25, 0.25]);  % 四维权重
addParameter(p, 'n_levels', 4);       % 每维状态等级数
parse(p, varargin{:});
opt = p.Results;

n_levels = opt.n_levels;
n_dims = 4;
gamma = opt.gamma;
weights = opt.weights;

dim_names = {'新能源消纳状态', 'EV承载力状态', '供需互动状态', '安全防控状态'};

%% ═══════════════ 阶段1: 转移概率估计 ═══════════════
fprintf('\n========== 阶段1: 转移概率估计 ==========\n');

% 从状态序列数据统计频次 → 归一化为概率 → 输出4个4×4转移矩阵
P_cell = transition_probability(state_sequences, 'n_levels', n_levels);

%% ═══════════════ 阶段2: 动作空间和奖励函数定义 ═══════════════
% —— 动作空间 ——
% 每个子MDP有4个离散动作（对应4种调控强度）
% A1: 不调控  — 什么都不做
% A2: 轻度调控 — 小幅调整（如微调DG出力、调整电价信号）
% A3: 中度调控 — 中等调整（如启动储能、削减部分柔性负荷）
% A4: 强力调控 — 大幅调整（如切负荷、紧急重构、DG限功率）
n_actions = 4;

% —— 调控效果系数 ——
% 动作a对转移概率的影响：施加控制后，
% 新的转移矩阵 = (1-αa) × 自然转移 + αa × 理想转移
% α越大，调控越有效，能把系统推向更好的状态
alpha = [0, 0.15, 0.30, 0.50];
% A1(不调控)=0: 系统按自然规律演进
% A2(轻度)=0.15: 轻微改善
% A3(中度)=0.30: 明显改善
% A4(强力)=0.50: 大幅改善（但成本也最高）

P_controlled = cell(n_dims, 1);

for dim = 1:n_dims
    P_natural = P_cell{dim};  % 自然转移矩阵 (4×4)

    % 构造"理想"转移矩阵：假设完美调控下系统倾向于向上迁移
    % 即 C4→C3, C3→C2, C2→C1
    P_improved = eye(n_levels);
    for i = 1:n_levels
        if i > 1
            P_improved(i, i-1) = 0.5;  % 50%概率上升一个等级
            P_improved(i, i)   = 0.5;  % 50%保持
        end
    end

    % 每个动作对应不同的控制强度
    P_dim = zeros(n_levels, n_levels, n_actions);
    for a = 1:n_actions
        P_dim(:, :, a) = (1 - alpha(a)) * P_natural + alpha(a) * P_improved;
        % 确保每行仍然是有效的概率分布（和为1）
        P_dim(:, :, a) = P_dim(:, :, a) ./ sum(P_dim(:, :, a), 2);
    end
    P_controlled{dim} = P_dim;
end

%% ═══════════════ 阶段3: 奖励函数设计 ═══════════════
% R(s,a) = 基准奖励(s) - 动作成本(a)
%
% 基准奖励：状态越好奖励越高
%   C1(最优)=+10  → 最期望停留的状态
%   C2(良好)=+5   → 可接受
%   C3(预警)=-2   → 需要关注
%   C4(紧急)=-10  → 必须避免
%
% 动作成本：调控越强成本越高（人力/设备/经济代价）
%   A1(不调控)=0  → 零成本
%   A2(轻度)=1    → 小幅投入
%   A3(中度)=3    → 中等投入
%   A4(强力)=6    → 高成本（仅在紧急时值得）

base_reward = [10; 5; -2; -10];
action_cost = [0; 1; 3; 6];

R_cell = cell(n_dims, 1);
for dim = 1:n_dims
    R_dim = zeros(n_levels, n_actions);
    for s = 1:n_levels
        for a = 1:n_actions
            R_dim(s, a) = base_reward(s) - action_cost(a);
        end
    end
    R_cell{dim} = R_dim;
end

%% ═══════════════ 阶段4: 值迭代求解（4个子MDP）═══════════════
fprintf('\n========== 阶段2: 值迭代求解 ==========\n');

policy_cell = cell(n_dims, 1);  % 各维度的最优策略
V_cell = cell(n_dims, 1);      % 各维度的最优值函数
Q_cell = cell(n_dims, 1);      % 各维度的Q值

for dim = 1:n_dims
    fprintf('\n--- %s ---\n', dim_names{dim});
    [policy_cell{dim}, V_cell{dim}, Q_cell{dim}, ~] = ...
        value_iteration(P_controlled{dim}, R_cell{dim}, gamma, ...
                        'n_actions', n_actions);
end

%% ═══════════════ 阶段5: 合作博弈协同决策 ═══════════════
fprintf('\n========== 阶段3: 合作博弈协同 ==========\n');

% 当多个子MDP给出冲突的动作建议时（如一个要求增DG出力，另一个要求降EV充电），
% 用加权合作博弈来协调：
%   R_total = Σ w_i × V_i(s_i)  — 各维度值函数的加权和
%
% 当前简化实现：各维度独立决策，上层按权重综合评估

% 打包结果
mdp_result.P_natural    = P_cell;          % 自然转移矩阵
mdp_result.P_controlled = P_controlled;    % 控制转移矩阵
mdp_result.R            = R_cell;          % 奖励函数
mdp_result.policy       = policy_cell;     % 最优策略（4个cell）
mdp_result.V            = V_cell;          % 最优值函数
mdp_result.Q            = Q_cell;          % Q值
mdp_result.weights      = weights;         % 权重
mdp_result.gamma        = gamma;           % 折扣因子
mdp_result.n_states     = n_levels;        % 状态数
mdp_result.n_actions    = n_actions;       % 动作数
mdp_result.dim_names    = dim_names;       % 维度名称

% 全局值函数 = 四维值函数的加权平均
mdp_result.V_total = 0;
for dim = 1:n_dims
    mdp_result.V_total = mdp_result.V_total ...
        + weights(dim) * sum(V_cell{dim}) / n_levels;
end

%% ═══════════════ 阶段6: 结果展示 ═══════════════
fprintf('\n========== MDP求解结果汇总 ==========\n');
fprintf('  维度权重: 消纳=%.2f  EV=%.2f  互动=%.2f  安全=%.2f\n', weights);
fprintf('  全局值函数: %.4f\n', mdp_result.V_total);

% 各维度最优策略表
fprintf('\n  各维度最优策略:\n');
fprintf('  %-14s  C1      C2      C3      C4\n', '');
for dim = 1:n_dims
    fprintf('  %-14s', dim_names{dim});
    for s = 1:n_levels
        fprintf('A%d      ', policy_cell{dim}(s));
    end
    fprintf('\n');
end

% 各维度值函数表
fprintf('\n  各维度值函数:\n');
fprintf('  %-14s  C1      C2      C3      C4\n', '');
for dim = 1:n_dims
    fprintf('  %-14s', dim_names{dim});
    for s = 1:n_levels
        fprintf('%.3f   ', V_cell{dim}(s));
    end
    fprintf('\n');
end

fprintf('========================================\n');

end
