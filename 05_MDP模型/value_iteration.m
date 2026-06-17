%% value_iteration.m — 马尔科夫决策过程(MDP)值迭代求解器
%% ╔══════════════════════════════════════════════════════════╗
%% ║  核心原理：Bellman最优方程 — 值迭代算法                ║
%% ║                                                         ║
%% ║  值迭代是求解MDP的经典动态规划算法（Sutton & Barto）    ║
%% ║  核心公式：V(s) = max_a [ R(s,a) + γ·Σ P(s'|s,a)·V(s') ]║
%% ║                                                         ║
%% ║  解释：状态s的最优价值 =                               ║
%% ║    选择一个动作a，使得：                                ║
%% ║      立即奖励 R(s,a)                                    ║
%% ║    + 所有可能下一状态的折扣价值 γ·ΣP·V(s')              ║
%% ║    之和最大化                                           ║
%% ║                                                         ║
%% ║  算法流程：                                            ║
%% ║  ① 初始化V(s)=0                                        ║
%% ║  ② 对每个状态s：                                       ║
%% ║     对每个动作a：计算Q(s,a) = R + γ·ΣP·V_old           ║
%% ║     V_new(s) = max_a Q(s,a)                            ║
%% ║  ③ 如果max|V_new - V_old| < ε，停止                    ║
%% ║  ④ 否则继续迭代                                       ║
%% ║  ⑤ 提取最优策略 π*(s) = argmax_a Q(s,a)                ║
%% ╚══════════════════════════════════════════════════════════╝
%%
%% 输入:
%%   P     — 状态转移概率矩阵 n×n×n_actions
%%   R     — 奖励矩阵 n×n_actions
%%   gamma — 折扣因子 (0~1)，越接近1越看重长期收益
%% 输出:
%%   policy — 最优策略 n×1 (每个状态应选的动作编号)
%%   V      — 最优值函数 n×1
%%   Q      — 最优动作值函数 n×n_actions
%%   history— 收敛历史（delta变化、迭代次数）
%%
%% 参考：徐新宇 MDP+RL储能调度、Sutton & Barto 强化学习导论 第4章

function [policy, V, Q, history] = value_iteration(P, R, gamma, varargin)

%% ──────────── 解析参数 ────────────
p = inputParser;
addParameter(p, 'epsilon', 1e-6);     % 收敛阈值：值函数变化小于此值就停止
addParameter(p, 'max_iter', 10000);   % 最大迭代次数（防止死循环）
addParameter(p, 'n_actions', 0);      % 动作数（如果P是3维则自动推断）
parse(p, varargin{:});
opt = p.Results;

n_states = size(P, 1);  % 状态数（本文=4）

% 确定动作数
if ndims(P) == 3
    n_actions = size(P, 3);           % 从P的第三维推断
elseif opt.n_actions > 0
    n_actions = opt.n_actions;        % 手动指定
else
    n_actions = 1;                    % 单动作=纯马尔科夫链评估
end

%% ──────────── 标准化输入格式 ────────────
% 把P统一为 n×n×n_actions 的三维矩阵
if ndims(P) < 3
    P_full = zeros(n_states, n_states, n_actions);
    for a = 1:n_actions
        P_full(:, :, a) = P;
    end
else
    P_full = P;
end

% 把R统一为 n×n_actions 的矩阵
if isvector(R)
    R_full = repmat(R(:), 1, n_actions);  % 扩展为矩阵
else
    R_full = R;
end

%% ═══════════════ 值迭代主循环 ═══════════════
% 初始化值函数为零
V = zeros(n_states, 1);
Q = zeros(n_states, n_actions);
history.delta = zeros(opt.max_iter, 1);
history.converged = false;

fprintf('========================================\n');
fprintf('  MDP 值迭代求解\n');
fprintf('  状态数: %d  动作数: %d  折扣因子: %.2f\n', n_states, n_actions, gamma);

for iter = 1:opt.max_iter
    delta = 0;      % 本轮V的最大变化量
    V_old = V;      % 保存上一轮的值函数

    % —— 对每个状态执行Bellman最优备份 ——
    for s = 1:n_states
        % 计算该状态下每个动作的Q值
        for a = 1:n_actions
            % Q(s,a) = R(s,a) + γ × E[V(s')|s,a]
            % 其中 E[V(s')|s,a] = Σ_{s'} P(s'|s,a) × V_old(s')
            expected_future = 0;
            for s_next = 1:n_states
                expected_future = expected_future ...
                    + P_full(s, s_next, a) * V_old(s_next);
            end
            Q(s, a) = R_full(s, a) + gamma * expected_future;
        end

        % V(s) = max_a Q(s,a) —— Bellman最优方程
        [V(s), ~] = max(Q(s, :));

        % 记录本轮最大的V变化
        delta = max(delta, abs(V(s) - V_old(s)));
    end

    history.delta(iter) = delta;

    % —— 收敛判断 ——
    if delta < opt.epsilon
        history.converged = true;
        history.n_iter = iter;
        fprintf('  收敛于迭代 %d, delta=%.2e\n', iter, delta);
        break;
    end

    % 每500轮报告一次进度
    if mod(iter, 500) == 0
        fprintf('  迭代 %d, delta=%.4e\n', iter, delta);
    end
end

if ~history.converged
    history.n_iter = opt.max_iter;
    fprintf('  达到最大迭代次数, delta=%.4e\n', delta);
end

%% ═══════════════ 提取最优策略 ═══════════════
% π*(s) = argmax_a Q(s,a)
policy = zeros(n_states, 1);
for s = 1:n_states
    [~, policy(s)] = max(Q(s, :));
end

% 截去未使用的delta记录
history.delta = history.delta(1:history.n_iter);

%% ═══════════════ 显示结果 ═══════════════
state_labels = {'C1(最优)', 'C2(良好)', 'C3(预警)', 'C4(紧急)'};
fprintf('\n--- 最优策略 ---\n');
fprintf('  状态        最优动作  状态值\n');
for s = 1:n_states
    fprintf('  %-10s  A%d       %.4f\n', state_labels{s}, policy(s), V(s));
end

fprintf('\n--- Q值矩阵 ---\n');
fprintf('  状态    ');
for a = 1:n_actions, fprintf('  A%d    ', a); end
fprintf('\n');
for s = 1:n_states
    fprintf('  %-8s', state_labels{s});
    for a = 1:n_actions
        fprintf('  %+.3f', Q(s, a));
    end
    fprintf('\n');
end

end  % value_iteration函数结束
