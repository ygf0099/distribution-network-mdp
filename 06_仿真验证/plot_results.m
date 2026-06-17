%% plot_results.m — 配电网状态识别结果可视化
%% 输入: sim_results（simulation_main的输出）
%% 生成6组图表，自动保存PNG到当前目录

function plot_results(sim_results)
    if nargin < 1
        % 尝试加载已保存的结果
        if exist('simulation_results.mat', 'file')
            load('simulation_results.mat', 'sim_results');
            fprintf('已加载 simulation_results.mat\n');
        else
            error('请先运行 simulation_main，或提供 sim_results 参数');
        end
    end

    close all;
    set(0, 'DefaultAxesFontSize', 10);
    set(0, 'DefaultTextFontSize', 11);

    %% ═══════════════ 图1: 四维状态分布（饼图）═══════════════
    figure('Name', '状态分布', 'Position', [100, 100, 900, 700]);
    dim_names = {'新能源消纳', 'EV承载力', '供需互动', '安全防控'};
    colors = [0.2 0.7 0.2; 0.3 0.6 1.0; 1.0 0.7 0.2; 1.0 0.2 0.2];
    labels = {'C1(优)', 'C2(良)', 'C3(预)', 'C4(急)'};

    for d = 1:4
        subplot(2, 2, d);
        counts = zeros(1, 4);
        for k = 1:4
            counts(k) = sum(sim_results.states(:, d) == k);
        end
        h = pie(counts);
        % 着色
        for k = 1:4
            if counts(k) > 0
                h(2*k-1).FaceColor = colors(k, :);
            end
        end
        title(sprintf('%s', dim_names{d}), 'FontSize', 13);
        if d == 4
            lgd = legend(labels, 'Location', 'eastoutside');
            lgd.FontSize = 9;
        end
    end
    sgtitle('配电网四维运行状态分布', 'FontSize', 15, 'FontWeight', 'bold');

    %% ═══════════════ 图2: 状态转移概率热力图 ════════════════
    figure('Name', '转移概率', 'Position', [150, 150, 900, 700]);
    for d = 1:4
        subplot(2, 2, d);
        P = sim_results.mdp.P_natural{d};
        imagesc(P);
        colormap(flipud(gray));
        caxis([0 max(P(:))]);
        colorbar;
        % 在格子里标数值
        for i = 1:4
            for j = 1:4
                text(j, i, sprintf('%.2f', P(i, j)), ...
                    'HorizontalAlignment', 'center', ...
                    'FontSize', 10, 'FontWeight', 'bold', ...
                    'Color', [1 0 0] * (P(i,j) > 0.5));
            end
        end
        set(gca, 'XTick', 1:4, 'XTickLabel', {'C1', 'C2', 'C3', 'C4'});
        set(gca, 'YTick', 1:4, 'YTickLabel', {'C1', 'C2', 'C3', 'C4'});
        xlabel('t+1时刻状态'); ylabel('t时刻状态');
        title(dim_names{d}, 'FontSize', 13);
    end
    sgtitle('状态转移概率矩阵（自然转移，无控制）', 'FontSize', 15, 'FontWeight', 'bold');

    %% ═══════════════ 图3: 值函数柱状图 ════════════════
    figure('Name', '值函数', 'Position', [200, 200, 900, 500]);
    V_all = zeros(4, 4);
    for d = 1:4
        V_all(:, d) = sim_results.mdp.V{d};
    end
    b = bar(V_all);
    for d = 1:4
        b(d).FaceColor = colors(d, :);
    end
    set(gca, 'XTickLabel', {'C1(优)', 'C2(良)', 'C3(预)', 'C4(急)'});
    ylabel('状态值 V(s)');
    title('四维状态最优值函数', 'FontSize', 14, 'FontWeight', 'bold');
    legend(dim_names, 'Location', 'best');
    grid on;

    %% ═══════════════ 图4: 最优策略对比 ════════════════
    figure('Name', '策略对比', 'Position', [250, 250, 800, 450]);
    policy_mat = zeros(4, 4);
    for d = 1:4
        policy_mat(:, d) = sim_results.mdp.policy{d};
    end
    imagesc(policy_mat);
    colormap([0.9 0.9 0.9; 0.6 0.8 1.0; 0.4 0.6 1.0; 1.0 0.5 0.5]);
    caxis([1 4]);
    for i = 1:4
        for j = 1:4
            text(j, i, sprintf('A%d', policy_mat(i, j)), ...
                'HorizontalAlignment', 'center', ...
                'FontSize', 14, 'FontWeight', 'bold');
        end
    end
    set(gca, 'XTick', 1:4, 'XTickLabel', dim_names);
    set(gca, 'YTick', 1:4, 'YTickLabel', {'C1(优)', 'C2(良)', 'C3(预)', 'C4(急)'});
    xlabel('状态维度'); ylabel('当前状态等级');
    title('最优策略：每个状态应执行的动作', 'FontSize', 14, 'FontWeight', 'bold');
    colorbar('Ticks', 1:4, 'TickLabels', {'A1不调控', 'A2轻度', 'A3中度', 'A4强力'});

    %% ═══════════════ 图5: 极端场景分析 ════════════════
    figure('Name', '极端场景', 'Position', [300, 300, 850, 500]);
    ext_names = {'高温+低DG\n+EV高峰', '高DG\n低负荷', 'EV集中\n充电', '高DG\n高互动', 'DG剧烈\n波动'};
    imagesc(sim_results.extreme_states);
    colormap(colors);
    caxis([1 4]);
    for i = 1:5
        for j = 1:4
            text(j, i, sprintf('C%d', sim_results.extreme_states(i, j)), ...
                'HorizontalAlignment', 'center', ...
                'FontSize', 11, 'FontWeight', 'bold', ...
                'Color', [1 1 1] * (sim_results.extreme_states(i, j) >= 3));
        end
    end
    set(gca, 'XTick', 1:4, 'XTickLabel', dim_names);
    set(gca, 'YTick', 1:5, 'YTickLabel', ext_names);
    title('极端场景状态识别结果', 'FontSize', 14, 'FontWeight', 'bold');

    %% ═══════════════ 图6: 全局指标仪表盘 ════════════════
    figure('Name', '仪表盘', 'Position', [350, 350, 700, 500]);

    % 6.1 收敛率
    subplot(2, 3, 1);
    conv_rate = sim_results.valid_count / sim_results.scenarios_count * 100;
    % 简单条形图
    bar([conv_rate, 100-conv_rate], 'stacked');
    colormap(gca, [0.2 0.7 0.2; 0.9 0.3 0.3]);
    set(gca, 'XTickLabel', {''});
    ylabel('%'); title(sprintf('潮流收敛率\n%.1f%%', conv_rate), 'FontSize', 12);
    ylim([0 105]);

    % 6.2 全局值函数
    subplot(2, 3, 2);
    bar(sim_results.mdp.V_total);
    set(gca, 'XTickLabel', {''});
    ylabel('V'); title(sprintf('全局值函数\n%.2f', sim_results.mdp.V_total), 'FontSize', 12);

    % 6.3 各维度平均V值
    subplot(2, 3, 3);
    V_avg = zeros(1, 4);
    for d = 1:4
        V_avg(d) = mean(sim_results.mdp.V{d});
    end
    bar(V_avg);
    set(gca, 'XTickLabel', {'消纳', 'EV', '互动', '安全'});
    ylabel('V'); title('各维度平均V值', 'FontSize', 12);
    grid on;

    % 6.4 状态稳定性
    subplot(2, 3, 4);
    stability = zeros(1, 4);
    for d = 1:4
        stability(d) = mean(diag(sim_results.mdp.P_natural{d}));
    end
    bar(stability);
    set(gca, 'XTickLabel', {'消纳', 'EV', '互动', '安全'});
    ylabel('概率'); title('状态自保持概率', 'FontSize', 12);
    ylim([0 1]); grid on;

    % 6.5 C4紧急状态策略分布
    subplot(2, 3, 5);
    c4_policy = zeros(1, 4);
    for d = 1:4
        c4_policy(d) = sim_results.mdp.policy{d}(4);
    end
    bar(c4_policy);
    set(gca, 'XTickLabel', {'消纳', 'EV', '互动', '安全'});
    ylabel('动作编号'); title('C4紧急状态策略', 'FontSize', 12);
    ylim([0 5]); grid on;

    % 6.6 场景数统计
    subplot(2, 3, 6);
    bar([sim_results.scenarios_count, sim_results.valid_count, ...
         sim_results.scenarios_count - sim_results.valid_count]);
    set(gca, 'XTickLabel', {'总场景', '有效', '不收敛'});
    ylabel('个'); title('场景统计', 'FontSize', 12);
    vals = [sim_results.scenarios_count, sim_results.valid_count, ...
            sim_results.scenarios_count - sim_results.valid_count];
    for i = 1:3, text(i, 0, num2str(vals(i)), ...
            'HorizontalAlignment', 'center', 'VerticalAlignment', 'bottom'); end

    sgtitle('配电网状态识别 — 仿真仪表盘', 'FontSize', 16, 'FontWeight', 'bold');

    %% ═══════════════ 保存图片 ═══════════════
    fprintf('正在保存图表...\n');
    %% ═══════════════ 图7: 节点风险地图 ═══════════════
    if isfield(sim_results, 'node_analysis')
        figure('Name', '节点风险', 'Position', [400, 400, 800, 550]);
        ns = sim_results.node_analysis;

        subplot(2, 2, 1);
        bar(ns.V_status); xlabel('节点'); ylabel('状态');
        title('电压状态 (1正常 2偏低 3过低 4偏高)'); ylim([0 5]); grid on;

        subplot(2, 2, 2);
        bar(ns.risk_score, 'FaceColor', [1 0.3 0.3]);
        xlabel('节点'); ylabel('风险分');
        title('综合风险评分 (0-100)'); ylim([0 100]); grid on;

        subplot(2, 2, 3);
        yyaxis left; bar(ns.ev_pressure, 'FaceColor', [0.3 0.6 1.0]);
        ylabel('EV压力'); ylim([0 4]);
        yyaxis right; bar(ns.pv_accommodation, 'FaceColor', [1.0 0.7 0.2]);
        ylabel('PV消纳状态'); ylim([0 5]);
        xlabel('节点'); title('EV压力 + PV消纳状态'); grid on;

        subplot(2, 2, 4);
        % 高亮风险Top5节点
        [~, order] = sort(ns.risk_score, 'descend');
        top5 = order(1:5);
        bar(ns.risk_score, 'FaceColor', [0.7 0.7 0.7]);
        hold on;
        bar(top5, ns.risk_score(top5), 'FaceColor', [1 0.2 0.2]);
        text(top5, ns.risk_score(top5) + 2, {'1st','2nd','3rd','4th','5th'});
        xlabel('节点'); ylabel('风险分');
        title('风险Top5节点(红色)'); ylim([0 max(ns.risk_score)+10]); grid on;

        sgtitle('节点级状态分析', 'FontSize', 15, 'FontWeight', 'bold');
        saveas(gcf, 'fig7_节点风险地图.png');
    end

    saveas(1, 'fig1_状态分布.png');
    saveas(2, 'fig2_转移概率热力图.png');
    saveas(3, 'fig3_值函数柱状图.png');
    saveas(4, 'fig4_最优策略.png');
    saveas(5, 'fig5_极端场景分析.png');
    saveas(6, 'fig6_仿真仪表盘.png');
    fprintf('7张图表已保存到当前目录\n');
    fprintf('\n═══════════════════════════════════\n');
    fprintf('  图1: 四维状态分布饼图\n');
    fprintf('  图2: 状态转移概率热力图\n');
    fprintf('  图3: 值函数柱状图\n');
    fprintf('  图4: 最优策略图\n');
    fprintf('  图5: 极端场景分析\n');
    fprintf('  图6: 仿真仪表盘(6合1)\n');
    fprintf('  图7: 节点风险地图(哪些节点有问题)\n');
    fprintf('═══════════════════════════════════\n');
end
