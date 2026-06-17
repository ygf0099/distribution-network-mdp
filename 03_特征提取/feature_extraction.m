%% feature_extraction.m — 配电网运行状态特征指标提取（30维）
%% ╔══════════════════════════════════════════════════════════╗
%% ║  从潮流计算结果中提取30个特征指标                        ║
%% ║  覆盖9大类别，每类指标的选取依据对应文献：               ║
%% ║  · 安全性(5个) — 黄建勇2019 电压/过载/N-1              ║
%% ║  · 可靠性(2个) — 黄建勇2019 合格率/失负荷               ║
%% ║  · 优质性(3个) — 黄建勇2019 电压偏差/功率因数           ║
%% ║  · 经济性(2个) — 黄建勇2019 网损率                       ║
%% ║  · 适应性(3个) — 黄建勇2019 DG消纳/孤立供电             ║
%% ║  · 新能源消纳(4个) — 张谨立2026 光伏承载力               ║
%% ║  · EV承载力(3个) — 蔡新雷2023 马尔科夫链EV               ║
%% ║  · 供需互动(3个) — 祖国强2020 安全域                     ║
%% ║  · 安全防控(5个) — 肖峻2023 安全分析                     ║
%% ╚══════════════════════════════════════════════════════════╝
%%
%% 输入: mpc        — 算例数据（含配置信息）
%%       pf_results — 潮流计算结果
%% 输出: features   — 结构体，.vector为30维特征向量
%%                    .names为30个特征的中文名称
%%
%% 每个指标都被归一化到可比尺度，便于后续属性数学处理

function features = feature_extraction(mpc, pf_results)

n_bus = size(mpc.bus, 1);          % 节点数
n_branch = size(mpc.branch, 1);    % 支路数

%% ═══════════════ 1. 安全性指标（5个）═══════════════
%% 参考：黄建勇2019 公式(1)-(3), 表1
%% 安全性 = 电网在当前工况下不发生设备过载和电压越限的能力

% 1.1 最严重电压偏差
% 公式: V_dev_max = max(|V_i - 1.0|), i=1..n
% 物理意义：全网哪个节点的电压偏离额定值最远
V_pu = pf_results.Vm;
features.V_dev_max = max(abs(V_pu - 1.0));

% 1.2 电压越限节点比例
% 电压允许范围：[0.95, 1.05] p.u.（国标GB/T 12325）
V_upper = 1.05;  V_lower = 0.95;
features.V_upper_ratio = sum(V_pu > V_upper) / n_bus;         % 过电压比例
features.V_lower_ratio = sum(V_pu < V_lower) / n_bus;         % 低电压比例
features.V_violation_ratio = sum(V_pu < V_lower | V_pu > V_upper) / n_bus;

% 1.3 支路最大过载
% 公式: max( I_branch / I_rated ), 参考黄建勇公式(2)
% I_rated从case33_modified的branch_Irate字段获取（单位A）
if isfield(mpc, 'branch_Irate')
    I_load_ratio = pf_results.branch_I_A ./ mpc.branch_Irate;
    features.branch_overload_max = max(I_load_ratio);          % 最严重支路负载率
    features.branch_overload_ratio = sum(I_load_ratio > 1.0) / n_branch;
    features.branch_load_mean = mean(I_load_ratio);            % 平均负载率
else
    % 如果没有额定电流数据，填充NaN（后续处理时跳过）
    features.branch_overload_max = NaN;
    features.branch_overload_ratio = NaN;
    features.branch_load_mean = NaN;
end

% 1.4 N-1安全风险（简化校核）
% 模拟最严重单条支路退出后，其他支路的最大负载情况
% 简化假设：负荷转移使相邻支路负载增加20%
if isfield(mpc, 'branch_Irate') && n_branch >= 2
    max_load_after_N1 = zeros(min(n_branch, 33), 1);  % 只校核非联络开关支路
    for br = 1:min(n_branch, 33)
        other_loads = I_load_ratio;
        other_loads(br) = [];  % 移除当前支路
        max_load_after_N1(br) = max(other_loads) * 1.2;  % 20%增荷
    end
    features.N1_risk = max(max_load_after_N1);
else
    features.N1_risk = NaN;
end

%% ═══════════════ 2. 可靠性指标（2个）═══════════════
%% 参考：黄建勇2019 公式(3)-(4)

% 2.1 电压合格率 = 1 - 越限比例
features.V_qualified_ratio = 1 - features.V_violation_ratio;

% 2.2 负荷损失风险
% 电压越限节点所带负荷占总负荷的比例（估计潜在失负荷规模）
if features.V_lower_ratio > 0
    low_buses = V_pu < V_lower;
    features.load_loss_risk = sum(abs(mpc.bus(low_buses, 3))) / sum(abs(mpc.bus(:, 3)));
else
    features.load_loss_risk = 0;
end

%% ═══════════════ 3. 优质性指标（3个）═══════════════
%% 参考：黄建勇2019 公式(5)-(7)

% 3.1 电压平均偏差
features.V_dev_mean = mean(abs(V_pu - 1.0));

% 3.2 电压越上限严重度
features.V_upper_severity = max(0, max(V_pu) - V_upper);

% 3.3 平均功率因数
% 从总有功和总无功推算
P_total = abs(sum(pf_results.branch_P_kW));
Q_total = abs(sum(pf_results.branch_Q_kvar));
features.pf_avg = cos(atan2(Q_total, max(P_total, eps)));

%% ═══════════════ 4. 经济性指标（2个）═══════════════
%% 参考：黄建勇2019 公式(8)

% 4.1 网损率 = 网损 / (负荷 + 网损) × 100%
features.loss_rate = pf_results.P_loss_kW / ...
    max(1, pf_results.P_loss_kW + pf_results.total_load_kW) * 100;

% 4.2 单位负荷网损 = 每kW负荷产生的损耗
features.loss_per_load = pf_results.P_loss_kW / max(1, pf_results.total_load_kW);

%% ═══════════════ 5. 适应性指标（3个）═══════════════
%% 参考：黄建勇2019 公式(9)-(12)

% 5.1 DG消纳比例
% DG实际消纳量/总DG出力，反映电网对新能源的适应能力
if isfield(mpc, 'pv_total_kW') && mpc.pv_total_kW > 0
    % 有反向潮流 → 说明消纳不足
    pv_curtailed = max(0, pf_results.reverse_flow) * pf_results.P_loss_kW * 1000;
    features.dg_accommodation = 1 - min(1, pv_curtailed / max(1, mpc.pv_total_kW));
else
    features.dg_accommodation = 1.0;
end

% 5.2 基本负荷孤立供电能力
% (DG+储能) / 基本负荷，衡量孤岛运行潜力
if isfield(mpc, 'ess_P_kW') && isfield(mpc, 'pv_total_kW')
    dg_ess_total = sum(mpc.ess_P_kW) + (mpc.pv_total_kW * 0.3);  % 光伏按30%保证出力
    essential_load = sum(mpc.bus(mpc.load_residential, 3)) * mpc.baseMVA * 1000 * 0.3;
    features.island_capability = min(1, dg_ess_total / max(1, essential_load));
else
    features.island_capability = NaN;
end

% 5.3 多电源供电占比（简化处理）
features.multi_source_ratio = 0.5;

%% ═══════════════ 6. 新能源消纳专属指标（4个）═══════════════
%% 参考：张谨立(2026)低压配电网分布式光伏承载力评估

% 6.1 光伏渗透率（瞬时）
features.pv_penetration = mpc.pv_total_kW / max(1, pf_results.total_load_kW);

% 6.2 净负荷率 = (负荷 - 光伏出力) / 负荷
% 越低 → 光伏覆盖越多 → 消纳压力越小
features.net_load_ratio = max(0, pf_results.total_load_kW - mpc.pv_total_kW) ...
                          / max(1, pf_results.total_load_kW);

% 6.3 DG出力波动率
% 单时刻无法计算，填0；时序分析时才有意义
features.dg_volatility = 0;

% 6.4 弃风弃光率
% 反向潮流比重大 → 说明DG出力无法就地消纳，存在弃电
if mpc.pv_total_kW > 0
    if pf_results.n_reverse_branches / n_branch > 0.1
        features.curtailment_rate = min(0.3, pf_results.n_reverse_branches / n_branch);
    else
        features.curtailment_rate = 0;
    end
else
    features.curtailment_rate = 0;
end

%% ═══════════════ 7. EV承载力专属指标（3个）═══════════════
%% 参考：蔡新雷(2023)马尔科夫链EV充电负荷建模
%%       张美霞(2022)多维状态空间MCMC

% 7.1 EV充电负荷占比
features.ev_load_ratio = mpc.ev_total_kW / max(1, pf_results.total_load_kW);

% 7.2 变压器负载率（馈线首端）
% 支路1的负载率代表主变负载情况
if isfield(mpc, 'branch_Irate')
    features.transformer_load_ratio = I_load_ratio(1);
else
    features.transformer_load_ratio = NaN;
end

% 7.3 承载力余量 = 1 - 变压器负载率
% 正值表示还有余量，负值表示已过载
features.capacity_margin = 1 - max(0, features.transformer_load_ratio);

%% ═══════════════ 8. 供需互动专属指标（3个）═══════════════
%% 参考：祖国强(2020)计及DG+DR的智能配电系统安全域

% 8.1 DR参与度
features.dr_participation = mpc.dr_ratio;

% 8.2 柔性负荷可调容量占比
if isfield(mpc, 'dr_ratio')
    dr_buses = union(mpc.load_commercial, mpc.load_residential);
    total_flexible = sum(abs(mpc.bus(dr_buses, 3))) * mpc.baseMVA * 1000;
    features.flexible_load_ratio = total_flexible / max(1, pf_results.total_load_kW) * mpc.dr_ratio;
else
    features.flexible_load_ratio = 0;
end

% 8.3 储能功率占比
features.ess_power_ratio = sum(mpc.ess_P_kW) / max(1, pf_results.total_load_kW);

%% ═══════════════ 9. 安全防控专属指标（5个）═══════════════
%% 参考：肖峻(2023)面向实时安全分析的智能配电系统元件建模

% 9.1 反向功率流比例
features.reverse_flow_ratio = pf_results.n_reverse_branches / n_branch;

% 9.2 短路容量裕度（简化：用承载力余量近似）
features.sc_margin = features.capacity_margin;

% 9.3 保护动作风险
% 过载越严重 → 保护越可能动作
% 当负载率>80%时风险开始上升
features.protection_risk = max(0, features.branch_overload_max - 0.8) / 0.2;

% 9.4 EV同时率
features.ev_simultaneity = mpc.ev_simult;

% 9.5 峰谷负荷比（单时刻为1，时序分析时计算）
features.peak_valley_ratio = 1.0;

%% ═══════════════ 汇总：30维特征向量 ═══════════════
features.vector = [
    % 安全性(5)
    features.V_dev_max;              ... %  1  全网最严重电压偏差(p.u.)
    features.V_violation_ratio;      ... %  2  电压越限节点比例
    features.branch_overload_max;    ... %  3  支路最严重过载率
    features.branch_overload_ratio;  ... %  4  过载支路比例
    features.N1_risk;                ... %  5  N-1校核风险
    % 可靠性(2)
    features.V_qualified_ratio;      ... %  6  电压合格率
    features.load_loss_risk;         ... %  7  失负荷风险比例
    % 优质性(3)
    features.V_dev_mean;             ... %  8  电压平均偏差
    features.V_upper_severity;       ... %  9  越上限严重度
    features.pf_avg;                 ... % 10  平均功率因数
    % 经济性(2)
    features.loss_rate;              ... % 11  网损率(%)
    features.loss_per_load;          ... % 12  单位负荷网损
    % 适应性(3)
    features.dg_accommodation;       ... % 13  DG消纳比例
    features.island_capability;      ... % 14  孤岛供电能力
    features.multi_source_ratio;     ... % 15  多电源占比
    % 新能源消纳(4)
    features.pv_penetration;         ... % 16  光伏渗透率
    features.net_load_ratio;         ... % 17  净负荷率
    features.dg_volatility;          ... % 18  DG波动率
    features.curtailment_rate;       ... % 19  弃光率
    % EV承载力(3)
    features.ev_load_ratio;          ... % 20  EV负荷占比
    features.transformer_load_ratio; ... % 21  变压器负载率
    features.capacity_margin;        ... % 22  承载力余量
    % 供需互动(3)
    features.dr_participation;       ... % 23  DR参与度
    features.flexible_load_ratio;    ... % 24  柔性负荷占比
    features.ess_power_ratio;        ... % 25  储能占比
    % 安全防控(5)
    pf_results.n_reverse_branches / n_branch;     ... % 26  反向潮流比例
    features.sc_margin;              ... % 27  短路裕度
    features.protection_risk;        ... % 28  保护动作风险
    features.ev_simultaneity;        ... % 29  EV同时率
    features.peak_valley_ratio;      ... % 30  峰谷比
];

%% ──────────── 特征名称（供报告和调试使用）────────────
features.names = {
    '1-电压最大偏差'; '2-电压越限节点比'; '3-支路最大过载'; ...
    '4-过载支路比例'; '5-N1风险';
    '6-电压合格率'; '7-负荷损失风险';
    '8-电压平均偏差'; '9-电压越上限严重度'; '10-平均功率因数';
    '11-网损率'; '12-单位负荷网损';
    '13-DG消纳比例'; '14-孤立供电能力'; '15-多电源供电占比';
    '16-光伏渗透率'; '17-净负荷率'; '18-DG波动率'; '19-弃光率';
    '20-EV负荷占比'; '21-变压器负载率'; '22-承载力余量';
    '23-DR参与度'; '24-柔性负荷占比'; '25-储能功率占比';
    '26-反向潮流比例'; '27-短路容量裕度'; ...
    '28-保护动作风险'; '29-EV同时率'; '30-峰谷比';
};

fprintf('特征提取完成，共 %d 维特征\n', length(features.vector));
fprintf('  安全性: %.3f  可靠性: %.3f  优质性: %.3f\n', ...
    mean(features.vector(1:5)), mean(features.vector(6:7)), mean(features.vector(8:10)));
fprintf('  经济性: %.3f  适应性: %.3f\n', ...
    mean(features.vector(11:12)), mean(features.vector(13:15)));
fprintf('  新能源消纳: %.3f  EV承载力: %.3f\n', ...
    mean(features.vector(16:19)), mean(features.vector(20:22)));
fprintf('  供需互动: %.3f  安全防控: %.3f\n', ...
    mean(features.vector(23:25)), mean(features.vector(26:30)));
end
