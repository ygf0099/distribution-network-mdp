%% main.m — 基于马尔科夫决策的配电网运行状态识别 主入口程序
%% ╔══════════════════════════════════════════════════════════╗
%% ║  研究目标：对配电网四类运行状态进行识别与决策优化        ║
%% ║  · 新能源消纳状态   · EV承载力状态                      ║
%% ║  · 供需互动状态     · 配电网安全防控状态                ║
%% ╚══════════════════════════════════════════════════════════╝
%%
%% ==================== 方法体系（三层架构） ====================
%%
%%   上层：态势感知 — 属性数学（参考：黄建勇2019 中国电力）
%%         30维特征 → 有序分割类 → 属性测度区间 → C1~C4状态等级
%%
%%   中层：分层MDP — 4个独立子马尔科夫决策过程
%%         转移概率估计（参考：蔡新雷2023 南方电网技术）
%%         值迭代求解  （参考：徐新宇 MDP+RL储能调度）
%%
%%   下层：合作博弈协同（参考：吴振升 合作博弈+属性数学）
%%         R_total = Σ w_i·R_i - λ·调控成本
%%
%% ==================== 算例说明 ====================
%%   改造IEEE 33节点配电网：
%%   · 5个光伏站点（500+300+200+400+300 kW）
%%   · 5个EV充电站（68个充电桩，快充+慢充混合）
%%   · 3个储能/柔性负荷节点（300+100+150 kW）
%%   · 37条支路 + 5个联络开关
%%
%% ==================== 使用方法 ====================
%%   1. 确保MATPOWER已安装（https://matpower.org）
%%   2. MATLAB中运行本文件：main
%%
%%   作者：国家重点项目 — 智能配电网2030
%%   日期：2026-06

clear; clc; close all;

%% ──────────── 第0步：自动配置路径 — 无需手动干预 ────────────
% 获取main.m所在目录作为项目根目录
project_root = fileparts(mfilename('fullpath'));
cd(project_root);
addpath(genpath(project_root));  % 项目及子目录

% MATPOWER自动搜索
fprintf('配置MATPOWER路径...\n');
mp_dirs = {'D:\MATLAB\toolbox\matpower8', 'C:\matpower8', 'C:\matpower7'};
mp_found = false;
for i = 1:length(mp_dirs)
    if exist(fullfile(mp_dirs{i}, 'lib', 'runpf.m'), 'file')
        addpath(mp_dirs{i});
        addpath(fullfile(mp_dirs{i}, 'lib'));
        addpath(fullfile(mp_dirs{i}, 'data'));
        addpath(fullfile(mp_dirs{i}, 'mips', 'lib'));
        addpath(fullfile(mp_dirs{i}, 'most', 'lib'));
        addpath(fullfile(mp_dirs{i}, 'mptest', 'lib'));
        addpath(fullfile(mp_dirs{i}, 'mp-opt-model', 'lib'));
        mp_found = true;
        fprintf('  MATPOWER: %s ✓\n', mp_dirs{i});
        break;
    end
end
if ~mp_found
    if exist('runpf', 'file') == 2
        fprintf('  MATPOWER: 已在路径中 ✓\n');
    else
        error('MATPOWER未找到。请从 https://matpower.org 下载');
    end
end

%% ───────────────── 第2步：配置仿真参数 ─────────────────
config = struct();

% 仿真规模
config.train_scenarios = 500;     % 训练场景数（用于估计MDP转移概率）
config.test_scenarios  = 100;     % 测试场景数（用于验证策略效果）

% MDP参数
config.gamma = 0.95;              % 折扣因子：未来奖励的权重
                                  % γ=0.95表示未来5步内的奖励仍有0.95^5≈77%的权重
config.state_weights = [0.25, 0.25, 0.25, 0.25];
                                  % 四维状态等权重，可调：
                                  % [新能源消纳, EV承载力, 供需互动, 安全防控]
                                  % 如重视安全可改为 [0.2, 0.2, 0.2, 0.4]

% 运行模式
config.mode = 'full';             % 'train':仅训练 | 'test':仅测试 | 'full':完整流程

%% ───────────────── 第3步：运行主仿真 ─────────────────
fprintf('\n启动仿真...\n');
tic;  % 开始计时

% simulation_main 串联全部6个阶段：
%   阶段1: 场景生成 + 潮流计算
%   阶段2: 状态分布统计
%   阶段3: MDP建模与求解
%   阶段4: 验证与分析
%   阶段5: 极端场景压力测试
%   阶段6: 与基准方法对比
sim_results = simulation_main(...
    'mode', config.mode, ...
    'n_scenarios', config.train_scenarios, ...
    'n_test', config.test_scenarios, ...
    'gamma', config.gamma, ...
    'state_weights', config.state_weights);

elapsed = toc;  % 结束计时
fprintf('\n总耗时: %.1f 秒\n', elapsed);

%% ───────────────── 第4步：输出关键结果 ─────────────────
fprintf('\n');
fprintf('╔══════════════════════════════════════════╗\n');
fprintf('║           关键结果摘要                   ║\n');
fprintf('╚══════════════════════════════════════════╝\n');

% 4.1 四维状态在各等级(C1~C4)的分布百分比
fprintf('\n1. 状态分布（训练集）:\n');
dim_names = {'新能源消纳', 'EV承载力', '供需互动', '安全防控'};
for dim = 1:4
    fprintf('   %s: ', dim_names{dim});
    for k = 1:4
        pct = 100 * sum(sim_results.states(:, dim) == k) / sim_results.valid_count;
        fprintf('C%d=%.0f%%  ', k, pct);
    end
    fprintf('\n');
end

% 4.2 各维度最优策略表：每个状态下应该执行哪个动作
fprintf('\n2. 最优策略（每个状态应执行的动作）:\n');
fprintf('   状态        消纳  EV   互动  安全\n');
state_short = {'C1优', 'C2良', 'C3预', 'C4急'};
for s = 1:4
    fprintf('   %s:       ', state_short{s});
    for dim = 1:4
        fprintf('A%d    ', sim_results.mdp.policy{dim}(s));
    end
    fprintf('\n');
end

% 4.3 全局值函数：整个系统在当前策略下的长期期望回报
fprintf('\n3. 全局值函数: %.4f\n', sim_results.mdp.V_total);

% 4.4 极端场景的状态识别结果
fprintf('\n4. 极端场景识别结果:\n');
extreme_names = {'高温低DG+EV高峰', '高DG低负荷', 'EV集中充电', '高DG高互动', 'DG波动'};
for i = 1:min(5, size(sim_results.extreme_states, 1))
    fprintf('   [%s]: ', extreme_names{i});
    for dim = 1:4
        fprintf('%d ', sim_results.extreme_states(i, dim));
    end
    fprintf('\n');
end

%% ───────────────── 第5步：保存结果 ─────────────────
% 保存到.mat文件，方便后续分析和绘图
save('simulation_results.mat', 'sim_results', 'config');
fprintf('\n结果已保存至 simulation_results.mat\n');
fprintf('仿真完成！\n');

%% 自动画图
fprintf('\n正在生成图表...\n');
try
    plot_results(sim_results);
catch
    fprintf('图表生成跳过（可在MATLAB中手动运行: plot_results(sim_results)）\n');
end
