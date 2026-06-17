%% node_state_analysis.m — 节点级状态定位
%% 功能：将全局状态拆解到每个节点/支路，回答"哪些节点出了问题"
%%
%% 输入：mpc（算例）, pf（潮流结果）, features（特征）
%% 输出：node_states — 结构体，每个字段是一个33节点向量
%%
%% 输出字段说明（每个字段都是33×1向量，第i行=节点i的状态）：
%%   .V_status      1=正常 2=偏低 3=过低 4=偏高 5=倒送
%%   .overload      0=正常 1=过载（仅支路首端节点）
%%   .pv_accommodation 1=消纳充足 2=受限 3=严重受限 4=倒送
%%   .ev_pressure   0=无EV 1=EV低负荷 2=EV中负荷 3=EV高负荷
%%   .risk_score    综合风险评分 0~100（越高越危险）

function node_states = node_state_analysis(mpc, pf, features)
    n_bus = size(mpc.bus, 1);
    V_pu = pf.Vm;                     % 各节点电压(p.u.)
    V_lower = 0.95; V_upper = 1.05;   % 电压限值

    %% ═══════════════ 1. 节点电压状态 ═══════════════
    node_states.V_status = zeros(n_bus, 1);  % 1正常 2偏低 3过低 4偏高
    for i = 1:n_bus
        if V_pu(i) < 0.90
            node_states.V_status(i) = 3;      % 过低（<0.90）
        elseif V_pu(i) < 0.95
            node_states.V_status(i) = 2;      % 偏低（0.90~0.95）
        elseif V_pu(i) > 1.05
            node_states.V_status(i) = 4;      % 偏高（>1.05）
        else
            node_states.V_status(i) = 1;      % 正常
        end
    end

    %% ═══════════════ 2. 支路过载 → 映射到节点 ═══════════════
    node_states.overload = zeros(n_bus, 1);
    if isfield(mpc, 'branch_Irate')
        I_A = pf.branch_I_A;
        I_rate = mpc.branch_Irate;
        n_br = size(mpc.branch, 1);
        for br = 1:n_br
            if I_A(br) > I_rate(br)
                tbus = mpc.branch(br, 2);     % 支路末端节点
                node_states.overload(tbus) = 1;  % 标记过载
            end
        end
    end

    %% ═══════════════ 3. 光伏节点消纳状态 ═══════════════
    node_states.pv_accommodation = zeros(n_bus, 1);
    if isfield(mpc, 'pv_bus')
        for idx = 1:length(mpc.pv_bus)
            bus = mpc.pv_bus(idx);
            pv_kW = mpc.pv_cap_kW(idx) * mpc.pv_factor;
            load_kW = abs(mpc.bus(bus, 3)) * mpc.baseMVA * 1000;
            net = load_kW - pv_kW;             % 净负荷

            if net > 0
                node_states.pv_accommodation(bus) = 1;  % 就地消纳
            elseif net > -0.3 * pv_kW
                node_states.pv_accommodation(bus) = 2;  % 轻度倒送
            elseif net > -0.5 * pv_kW
                node_states.pv_accommodation(bus) = 3;  % 严重倒送
            else
                node_states.pv_accommodation(bus) = 4;  % 大量倒送
            end
        end
    end

    %% ═══════════════ 4. EV节点压力 ═══════════════
    node_states.ev_pressure = zeros(n_bus, 1);
    if isfield(mpc, 'ev_bus')
        for idx = 1:length(mpc.ev_bus)
            bus = mpc.ev_bus(idx);
            ev_kW = mpc.ev_count(idx) * mpc.ev_pwr_kW(idx) * mpc.ev_factor * mpc.ev_simult;
            load_kW = max(1, abs(mpc.bus(bus, 3)) * mpc.baseMVA * 1000);
            ev_ratio = ev_kW / load_kW;

            if ev_ratio < 0.15
                node_states.ev_pressure(bus) = 1;       % 低
            elseif ev_ratio < 0.35
                node_states.ev_pressure(bus) = 2;       % 中
            else
                node_states.ev_pressure(bus) = 3;       % 高
            end
        end
    end

    %% ═══════════════ 5. 综合风险评分（0~100）═══════════
    node_states.risk_score = zeros(n_bus, 1);
    for i = 1:n_bus
        score = 0;

        % 电压偏离贡献（0~40分）
        v_dev = abs(V_pu(i) - 1.0);
        score = score + min(40, v_dev * 200);    % 0.05→10分, 0.10→20分

        % 过载贡献（0~30分）
        if node_states.overload(i)
            score = score + 30;
        end

        % EV压力贡献（0~15分）
        if node_states.ev_pressure(i) >= 2
            score = score + 7;
        end
        if node_states.ev_pressure(i) >= 3
            score = score + 8;
        end

        % 光伏倒送贡献（0~15分）
        if node_states.pv_accommodation(i) >= 3
            score = score + 7;
        end
        if node_states.pv_accommodation(i) >= 4
            score = score + 8;
        end

        node_states.risk_score(i) = min(100, score);
    end

    %% ═══════════════ 6. 打印高风险节点 ═══════════════
    fprintf('\n========== 节点级状态分析 ==========\n');

    % 电压异常节点
    v_abnormal = find(node_states.V_status ~= 1);
    if ~isempty(v_abnormal)
        fprintf('\n电压异常节点(%d个):\n', length(v_abnormal));
        for i = 1:length(v_abnormal)
            bus = v_abnormal(i);
            labels = {'', '正常','偏低','过低','偏高'};
            fprintf('  节点%2d: %s (V=%.4f p.u. = %.2f kV)\n', ...
                bus, labels{node_states.V_status(bus)+1}, V_pu(bus), V_pu(bus)*mpc.bus(1,10));
        end
    else
        fprintf('\n电压: 全部正常 ✓\n');
    end

    % 过载支路
    overloaded = find(node_states.overload);
    if ~isempty(overloaded)
        fprintf('\n过载支路末端节点(%d个): ', length(overloaded));
        fprintf('%d ', overloaded);
        fprintf('\n');
    else
        fprintf('\n支路: 无过载 ✓\n');
    end

    % 光伏倒送节点
    pv_reverse = find(node_states.pv_accommodation >= 3);
    if ~isempty(pv_reverse)
        fprintf('\n光伏倒送节点(%d个):\n', length(pv_reverse));
        for i = 1:length(pv_reverse)
            bus = pv_reverse(i);
            labels_pv = {'','消纳','轻度倒送','严重倒送','大量倒送'};
            fprintf('  节点%2d: %s\n', bus, labels_pv{node_states.pv_accommodation(bus)+1});
        end
    end

    % EV高负荷节点
    ev_high = find(node_states.ev_pressure >= 2);
    if ~isempty(ev_high)
        fprintf('\nEV高压力节点(%d个):\n', length(ev_high));
        labels_ev = {'','低','中','高'};
        for i = 1:length(ev_high)
            bus = ev_high(i);
            fprintf('  节点%2d: %s压力\n', bus, labels_ev{node_states.ev_pressure(bus)+1});
        end
    end

    % 综合风险Top5
    [~, risk_order] = sort(node_states.risk_score, 'descend');
    fprintf('\n综合风险Top10节点:\n');
    fprintf('  排名  节点  风险分  电压状态  过载  EV压力  PV状态\n');
    for i = 1:min(10, n_bus)
        bus = risk_order(i);
        if node_states.risk_score(bus) > 0
            fprintf('  %2d     %2d    %3d      %d        %d      %d       %d\n', ...
                i, bus, node_states.risk_score(bus), ...
                node_states.V_status(bus), node_states.overload(bus), ...
                node_states.ev_pressure(bus), node_states.pv_accommodation(bus));
        end
    end
    fprintf('========================================\n');

end
