%% run_power_flow.m — 潮流计算模块（基于MATPOWER封装）
%% ╔══════════════════════════════════════════════════════════╗
%% ║  功能：对改造后的IEEE 33节点算例进行交直流潮流计算      ║
%% ║  1. 处理光伏注入（作为负的PQ负荷，削减节点净负荷）      ║
%% ║  2. 处理EV充电负荷（作为正的PQ负荷，增加节点净负荷）    ║
%% ║  3. 处理需求响应（按DR比例削减柔性负荷）                ║
%% ║  4. 调用MATPOWER的runpf进行潮流计算                     ║
%% ║  5. 从计算结果中提取电压、电流、功率等关键数据           ║
%% ╚══════════════════════════════════════════════════════════╝
%%
%% 输入: mpc — MATPOWER格式的算例结构体（由case33_modified生成）
%% 输出: results — 潮流计算结果结构体
%%   .success      — 是否收敛 (1/0)
%%   .Vm           — 各节点电压幅值 (p.u.)
%%   .Vm_kV        — 各节点电压幅值 (kV)
%%   .Va           — 各节点电压相角 (度)
%%   .branch_P     — 各支路有功功率 (MW)
%%   .branch_Q     — 各支路无功功率 (Mvar)
%%   .branch_I_A   — 各支路电流 (A)
%%   .P_loss_kW    — 总网损 (kW)
%%   .reverse_flow — 是否存在反向功率流
%%
%% 参考：黄建勇(2019)电压计算、张谨立(2026)光伏承载力评估
%%       蔡新雷(2023)EV充电负荷建模

function results = run_power_flow(mpc)

% —— 检查MATPOWER是否在路径中 ——
if exist('runpf', 'file') ~= 2
    error('MATPOWER未安装。请先安装MATPOWER: https://matpower.org/');
end

%% ──────────── 第1步：预处理（处理光伏/EV/储能注入）────────────
% MATPOWER中负荷以正的PQ（从电网吸收）表示
% 分布式电源（光伏）以负的PQ（向电网注入）表示
% 我们需要在潮流计算前，把这些注入折算到节点负荷中

mpc_pf = mpc;  % 创建副本，不修改原始算例
n_bus = size(mpc_pf.bus, 1);     % 节点总数(33)
n_branch = size(mpc_pf.branch, 1); % 支路总数(37+5联络开关)

%% 1.1 光伏注入处理
% 光伏作为负的有功负荷——将节点净负荷降低
% 简化处理：光伏按单位功率因数运行（只发有功，不发无功）
% 功率折算：kW → p.u. (除以 baseMVA × 1000)
if isfield(mpc_pf, 'pv_bus') && isfield(mpc_pf, 'pv_cap_kW')
    for i = 1:length(mpc_pf.pv_bus)
        bus_idx = mpc_pf.pv_bus(i);  % 光伏接入的节点编号
        pv_kW = mpc_pf.pv_cap_kW(i) * mpc_pf.pv_factor;  % 实际出力 = 容量×时序因子
        pv_pu = pv_kW / (mpc_pf.baseMVA * 1000);         % 转换为标幺值
        % 注意：bus(:,3)是有功负荷，减去pv_pu表示光伏注入抵消负荷
        mpc_pf.bus(bus_idx, 3) = mpc_pf.bus(bus_idx, 3) - pv_pu;
    end
end

%% 1.2 EV充电负荷处理
% EV充电是额外的负荷，叠加到对应节点
% 假设EV充电功率因数≈0.95（感性，需要消耗无功）
if isfield(mpc_pf, 'ev_bus') && isfield(mpc_pf, 'ev_total_kW')
    for i = 1:length(mpc_pf.ev_bus)
        bus_idx = mpc_pf.ev_bus(i);
        % 该节点的EV实际充电功率 = 桩数×桩功率×时序因子×同时率
        ev_kW = mpc_pf.ev_count(i) * mpc_pf.ev_pwr_kW(i) ...
                * mpc_pf.ev_factor * mpc_pf.ev_simult;
        ev_pu  = ev_kW / (mpc_pf.baseMVA * 1000);          % 有功
        ev_kvar = ev_kW * tan(acos(0.95));                  % 无功 = P×tan(arccos(0.95))
        ev_q_pu = ev_kvar / (mpc_pf.baseMVA * 1000);
        % 叠加到节点负荷
        mpc_pf.bus(bus_idx, 3) = mpc_pf.bus(bus_idx, 3) + ev_pu;
        mpc_pf.bus(bus_idx, 4) = mpc_pf.bus(bus_idx, 4) + ev_q_pu;
    end
end

%% 1.3 需求响应处理（柔性负荷削减）
% DR参与负荷按dr_ratio比例削减
if isfield(mpc_pf, 'dr_ratio') && mpc_pf.dr_ratio > 0
    % 可调负荷主要分布在商业和居民节点
    dr_nodes = union(mpc_pf.load_commercial, mpc_pf.load_residential);
    for i = 1:length(dr_nodes)
        bus_idx = dr_nodes(i);
        % 按DR比例削减该节点负荷
        mpc_pf.bus(bus_idx, 3) = mpc_pf.bus(bus_idx, 3) * (1 - mpc_pf.dr_ratio);
        mpc_pf.bus(bus_idx, 4) = mpc_pf.bus(bus_idx, 4) * (1 - mpc_pf.dr_ratio);
    end
end

%% ──────────── 第2步：执行潮流计算 ────────────
% mpoption: 设置MATPOWER选项
%   'verbose',0  不打印详细输出
%   'out.all',0  不生成输出文件
mpopt = mpoption('verbose', 0, 'out.all', 0);
results_pf = runpf(mpc_pf, mpopt);  % 调用MATPOWER核心函数

%% ──────────── 第3步：提取计算结果 ────────────
if results_pf.success == 0
    % 潮流发散：返回空值，后续模块会跳过这个场景
    warning('潮流计算不收敛！');
    results.success = false;
    results.Vm = zeros(n_bus, 1);
    results.Va = zeros(n_bus, 1);
    results.branch_P = zeros(n_branch, 1);
    results.branch_Q = zeros(n_branch, 1);
    results.branch_I = zeros(n_branch, 1);
    results.P_loss = NaN;
    results.Q_loss = NaN;
    return;
end

% —— 电压数据 ——
results.success = true;
results.Vm = results_pf.bus(:, 8);        % 电压幅值 (p.u.) — bus矩阵第8列
results.Va = results_pf.bus(:, 9);        % 电压相角 (度) — bus矩阵第9列

% 有名值换算：V_kV = V_pu × 基准电压
% 基准电压从bus矩阵第10列读取（所有节点相同，取第一行）
V_base_kV = mpc.bus(1, 10);
results.Vm_kV = results.Vm * V_base_kV;

% —— 支路功率 ——
% branch矩阵第14列=首端有功(MW)，第15列=首端无功(Mvar)，第16列=电流(p.u.)
results.branch_P = results_pf.branch(:, 14);
results.branch_Q = results_pf.branch(:, 15);
results.branch_I = results_pf.branch(:, 16);

% 转换为有名值(kW/kvar)
results.branch_P_kW = results.branch_P * mpc.baseMVA * 1000;
results.branch_Q_kvar = results.branch_Q * mpc.baseMVA * 1000;

% 电流有名值: I_base = S_base / (√3 × V_base)
% 例如 10MVA / (√3 × 12.66kV) ≈ 456A
I_base = mpc.baseMVA * 1000 / (sqrt(3) * V_base_kV);
results.branch_I_A = results.branch_I * I_base;

% —— 网损 ——
% 总有功损耗 = 所有支路首端有功之和（输入端-输出端=损耗）
results.P_loss = sum(results.branch_P);
results.Q_loss = sum(results.branch_Q);
results.P_loss_kW = results.P_loss * 1000;   % 转换为kW
results.Q_loss_kvar = results.Q_loss * 1000;

% —— 反向功率流检测 ——
% 任何支路有功功率为负 = 有反向潮流（DG倒送至上游）
results.reverse_flow = any(results.branch_P < 0);
results.n_reverse_branches = sum(results.branch_P < 0);  % 反向支路数

% —— 总负荷和总发电统计 ——
% 正的bus(:,3) = 负荷，负的bus(:,3) = 发电（DG注入大于负荷）
results.total_load_kW = sum(max(0, mpc_pf.bus(:, 3))) * mpc.baseMVA * 1000;
results.total_gen_kW  = sum(max(0, -mpc_pf.bus(:, 3))) * mpc.baseMVA * 1000;

end
