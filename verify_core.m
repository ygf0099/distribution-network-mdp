%% verify_core.m
%% 核心算法独立验证脚本（无需MATPOWER）
%% 逐模块测试：场景生成→特征提取→状态划分→MDP求解

clear; clc;
addpath(genpath('./'));

fprintf('╔══════════════════════════════════════════╗\n');
fprintf('║     核心算法验证（无需MATPOWER）         ║\n');
fprintf('╚══════════════════════════════════════════╝\n');

pass_count = 0;
fail_count = 0;
all_results = {};

%% ==================== 测试1: 场景生成器 ====================
fprintf('\n========== 测试1: 场景生成器 ==========\n');

try
    % 测试训练模式
    sc_train = scenario_generator(100, 'mode', 'train');
    assert(sc_train.count == 100, '训练场景数不正确');
    assert(isfield(sc_train.params(1), 'season'), '缺少season字段');
    assert(isfield(sc_train.params(1), 'hour'), '缺少hour字段');
    fprintf('  [PASS] 训练模式: 生成%d个场景\n', sc_train.count);

    % 测试典型日模式
    sc_typical = scenario_generator([], 'mode', 'typical');
    assert(sc_typical.count == 96, sprintf('典型日场景数应为96，实际%d', sc_typical.count));
    fprintf('  [PASS] 典型日模式: 生成%d个场景\n', sc_typical.count);

    % 测试极端场景模式
    sc_extreme = scenario_generator([], 'mode', 'extreme');
    assert(sc_extreme.count == 5, '极端场景数不正确');
    fprintf('  [PASS] 极端场景模式: 生成%d个场景\n', sc_extreme.count);

    pass_count = pass_count + 1;
catch ME
    fprintf('  [FAIL] 场景生成器: %s\n', ME.message);
    fail_count = fail_count + 1;
end

%% ==================== 测试2: 状态转移概率估计 ====================
fprintf('\n========== 测试2: 转移概率估计 ==========\n');

try
    % 生成模拟状态序列（1000个时刻, 4维状态）
    rng(42);
    n_seq = 1000;
    mock_states = zeros(n_seq, 4);

    % 模拟有自保持倾向的状态序列
    for dim = 1:4
        mock_states(1, dim) = randi(4);
        for t = 2:n_seq
            if rand() < 0.7  % 70%概率保持当前状态
                mock_states(t, dim) = mock_states(t-1, dim);
            else
                % 随机转移到相邻状态
                delta = 2*randi(2) - 3;  % -1 或 +1
                new_s = mock_states(t-1, dim) + delta;
                mock_states(t, dim) = max(1, min(4, new_s));
            end
        end
    end

    % 估计转移概率
    P = transition_probability(mock_states, 'n_levels', 4);

    % 验证
    for dim = 1:4
        % 每行和应为1
        assert(all(abs(sum(P{dim}, 2) - 1) < 1e-10), ...
            sprintf('维度%d转移概率行和不等于1', dim));
        % 对角元素应较大（自保持倾向）
        assert(mean(diag(P{dim})) > 0.5, ...
            sprintf('维度%d自保持概率过低: %.3f', dim, mean(diag(P{dim}))));
    end
    fprintf('  [PASS] 4个维度转移矩阵行和=1, 自保持概率>0.5\n');

    % 显示转移矩阵
    fprintf('  新能源消纳状态转移矩阵:\n');
    fprintf('          C1       C2       C3       C4\n');
    for i = 1:4
        fprintf('  C%d:  ', i);
        fprintf('%.4f  ', P{1}(i, :));
        fprintf('\n');
    end

    pass_count = pass_count + 1;
catch ME
    fprintf('  [FAIL] 转移概率估计: %s\n', ME.message);
    fail_count = fail_count + 1;
end

%% ==================== 测试3: 值迭代求解器 ====================
fprintf('\n========== 测试3: 值迭代求解器 ==========\n');

try
    % 使用测试2的转移矩阵
    gamma = 0.95;
    n_states = 4;
    n_actions = 4;

    % 构建带动作的转移矩阵（简化：每个动作对应不同的改善程度）
    alpha = [0, 0.2, 0.4, 0.6];  % 调控强度
    P_ctrl = zeros(n_states, n_states, n_actions);

    P_natural = P{1};  % 以维度1的自然转移矩阵为基础
    P_improved = eye(n_states);
    for i = 1:n_states
        if i > 1
            P_improved(i, i-1) = 0.6;
            P_improved(i, i)   = 0.4;
        end
    end

    for a = 1:n_actions
        P_ctrl(:, :, a) = (1-alpha(a)) * P_natural + alpha(a) * P_improved;
        P_ctrl(:, :, a) = P_ctrl(:, :, a) ./ sum(P_ctrl(:, :, a), 2);
    end

    % 奖励函数: C1→+10, C2→+5, C3→-2, C4→-10, 动作成本[0,1,3,6]
    base_R = [10; 5; -2; -10];
    action_cost = [0, 1, 3, 6];
    R = zeros(n_states, n_actions);
    for s = 1:n_states
        for a = 1:n_actions
            R(s, a) = base_R(s) - action_cost(a);
        end
    end

    % 值迭代
    [policy, V, Q, history] = value_iteration(P_ctrl, R, gamma, ...
        'epsilon', 1e-6, 'max_iter', 5000, 'n_actions', n_actions);

    % 验证
    assert(history.converged, '值迭代未收敛');
    assert(history.n_iter < 5000, '值迭代达到最大迭代次数');
    assert(all(policy >= 1 & policy <= n_actions), '策略值超出范围');

    % C4(紧急状态)应该选择强力调控(A4)
    assert(policy(4) >= 3, sprintf('紧急状态应选强力调控，实际选A%d', policy(4)));

    fprintf('  [PASS] 收敛于%d次迭代, delta=%.2e\n', history.n_iter, history.delta(end));
    fprintf('  最优策略: C1→A%d, C2→A%d, C3→A%d, C4→A%d\n', ...
        policy(1), policy(2), policy(3), policy(4));
    fprintf('  最优值函数: V=[%.3f, %.3f, %.3f, %.3f]\n', V(1), V(2), V(3), V(4));

    pass_count = pass_count + 1;
catch ME
    fprintf('  [FAIL] 值迭代: %s\n', ME.message);
    fail_count = fail_count + 1;
end

%% ==================== 测试4: MDP主求解器 ====================
fprintf('\n========== 测试4: MDP主求解器 ==========\n');

try
    mdp_result = mdp_main(mock_states, 'gamma', 0.95, ...
        'weights', [0.30, 0.25, 0.25, 0.20]);

    % 验证输出结构
    assert(isfield(mdp_result, 'policy'), '缺少policy字段');
    assert(isfield(mdp_result, 'V'), '缺少V字段');
    assert(isfield(mdp_result, 'P_natural'), '缺少P_natural字段');
    assert(length(mdp_result.policy) == 4, '策略cell应有4个元素');

    % 验证每个维度的策略
    for dim = 1:4
        assert(all(mdp_result.policy{dim} >= 1 & mdp_result.policy{dim} <= 4), ...
            sprintf('维度%d策略值超出范围', dim));
    end

    fprintf('  [PASS] 4维MDP均求解成功\n');
    fprintf('  全局值函数: %.4f\n', mdp_result.V_total);

    pass_count = pass_count + 1;
catch ME
    fprintf('  [FAIL] MDP主求解: %s\n', ME.message);
    fail_count = fail_count + 1;
end

%% ==================== 测试5: 属性数学状态划分 ====================
fprintf('\n========== 测试5: 属性数学状态划分 ==========\n');

try
    % 直接构造features结构体（与feature_extraction输出格式一致）
    % 场景A: 正常场景（光伏适中、EV低负荷、DR活跃、电压正常）
    f1 = struct();
    f1.vector = [0.02, 0.0, 0.4, 0.0, 0.5, 0.99, 0.0, 0.01, 0.0, 0.95, ...
                 2.0, 0.02, 0.98, 0.8, 0.5, 0.3, 0.7, 0.0, 0.01, 0.05, ...
                 0.4, 0.5, 0.2, 0.1, 0.08, 0.05, 0.8, 0.0, 0.1, 1.0];
    f1.V_dev_max = 0.02; f1.pv_penetration = 0.3; f1.dr_participation = 0.2;

    s1 = state_definition(f1, 'method', 'attribute');
    assert(all(s1.state_id >= 1 & s1.state_id <= 4), '状态等级应1-4');
    fprintf('  [PASS] 正常场景: 状态=[%d %d %d %d]\n', s1.state_id);

    % 场景B: 紧急场景（高光伏渗透、EV高峰、DR缺失、电压越限）
    f2 = struct();
    f2.vector = [0.12, 0.3, 1.1, 0.4, 1.2, 0.75, 0.2, 0.06, 0.08, 0.82, ...
                 8.0, 0.1, 0.7, 0.3, 0.3, 1.1, 0.2, 0.0, 0.3, 0.4, ...
                 0.9, 0.1, 0.02, 0.02, 0.01, 0.5, 0.3, 0.6, 0.8, 2.0];
    f2.V_dev_max = 0.12; f2.pv_penetration = 1.1; f2.dr_participation = 0.02;

    s2 = state_definition(f2, 'method', 'attribute');
    assert(all(s2.state_id >= 1 & s2.state_id <= 4), '状态等级应1-4');
    fprintf('  [PASS] 紧急场景: 状态=[%d %d %d %d]\n', s2.state_id);

    % 场景C: 理想场景（低渗透、低EV、高DR互动、电压完美）
    f3 = struct();
    f3.vector = [0.005, 0.0, 0.2, 0.0, 0.3, 1.0, 0.0, 0.005, 0.0, 0.98, ...
                 1.0, 0.01, 1.0, 0.9, 0.7, 0.1, 0.9, 0.0, 0.0, 0.02, ...
                 0.2, 0.8, 0.3, 0.25, 0.15, 0.01, 0.9, 0.0, 0.0, 1.0];
    f3.V_dev_max = 0.005; f3.pv_penetration = 0.1; f3.dr_participation = 0.3;

    s3 = state_definition(f3, 'method', 'attribute');
    assert(all(s3.state_id >= 1 & s3.state_id <= 4), '状态等级应1-4');
    fprintf('  [PASS] 理想场景: 状态=[%d %d %d %d]\n', s3.state_id);

    % 验证：紧急场景的安全状态应比正常场景差
    assert(s2.state_id(4) >= s1.state_id(4), '紧急场景安全状态应该更差');
    fprintf('  [PASS] 状态排序逻辑正确\n');

    pass_count = pass_count + 1;
catch ME
    fprintf('  [FAIL] 状态划分: %s\n', ME.message);
    fprintf('  %s\n', ME.getReport('basic'));
    fail_count = fail_count + 1;
end

%% ==================== 测试6: 数值稳定性 ====================
fprintf('\n========== 测试6: 数值稳定性 ==========\n');

try
    % 测试100次随机输入，确保不会crash
    rng(123);
    for trial = 1:100
        % 随机状态序列
        rand_states = randi(4, 200, 4);

        % 快速测试转移概率（不打印输出）
        P_test = transition_probability(rand_states, 'n_levels', 4);
        for dim = 1:4
            if any(isnan(P_test{dim}(:))) || any(isinf(P_test{dim}(:)))
                error('维度%d转移矩阵包含NaN或Inf', dim);
            end
        end

        % 快速测试值迭代
        P_test3 = zeros(4,4,4);
        for a = 1:4
            P_test3(:,:,a) = (1-0.2*a)*P_test{1} + 0.2*a*eye(4)/4;
            P_test3(:,:,a) = P_test3(:,:,a) ./ sum(P_test3(:,:,a), 2);
        end
        R_test = repmat([10;5;-2;-10], 1, 4) - repmat([0,1,3,6], 4, 1);
        [~, V_test] = value_iteration(P_test3, R_test, 0.95, 'n_actions', 4);

        if any(isnan(V_test)) || any(isinf(V_test))
            error('值函数包含NaN或Inf，trial=%d', trial);
        end
    end
    fprintf('  [PASS] 100次随机测试无异常\n');

    pass_count = pass_count + 1;
catch ME
    fprintf('  [FAIL] 数值稳定性: %s\n', ME.message);
    fail_count = fail_count + 1;
end

%% ==================== 总结 ====================
fprintf('\n');
fprintf('╔══════════════════════════════════════════╗\n');
fprintf('║              验证结果汇总                ║\n');
fprintf('╠══════════════════════════════════════════╣\n');
fprintf('║  通过: %d   失败: %d                      ║\n', pass_count, fail_count);
if fail_count == 0
    fprintf('║  ✅ 所有核心算法验证通过！               ║\n');
else
    fprintf('║  ⚠️  有 %d 项测试失败，请检查           ║\n', fail_count);
end
fprintf('╚══════════════════════════════════════════╝\n');

fprintf('\n下一步：安装MATPOWER后运行 main.m 进行全流程仿真\n');
fprintf('  1. 下载MATPOWER: https://matpower.org/\n');
fprintf('  2. 解压后加入路径: addpath(''C:\\matpower8'')\n');
fprintf('  3. 运行: main\n');
