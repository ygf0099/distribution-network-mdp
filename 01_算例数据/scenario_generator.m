%% scenario_generator.m — 配电网运行场景生成器
%% ╔══════════════════════════════════════════════════════════╗
%% ║  功能：生成多样化的配电网运行场景，覆盖参数空间        ║
%% ║                                                         ║
%% ║  三种模式：                                            ║
%% ║  ① train   — 蒙特卡洛随机采样，用于MDP训练             ║
%% ║             随机采样季节、时刻、渗透率、同时率等参数     ║
%% ║  ② typical — 典型日连续时序（4季×24h=96时刻）          ║
%% ║             用于验证模型在连续时序上的表现               ║
%% ║  ③ extreme — 5种极端工况，用于压力测试                 ║
%% ║             高温+低DG、高DG倒送、EV高峰等               ║
%% ╚══════════════════════════════════════════════════════════╝
%%
%% 输入: num_scenarios — 场景数量（'typical'和'extreme'模式忽略此参数）
%% 输出: scenarios — 结构体，.params为场景参数数组
%%
%% 参考：张美霞(2022)MCMC场景生成、蔡新雷(2023)EV出行链

function scenarios = scenario_generator(num_scenarios, varargin)

p = inputParser;
addParameter(p, 'mode', 'train');      % 生成模式
addParameter(p, 'time_steps', 24);     % 典型日的时序步长
parse(p, varargin{:});
opt = p.Results;

rng(42);  % 固定随机种子，确保每次运行结果一致（可复现）

scenarios = struct();
scenarios.mode = opt.mode;

switch opt.mode
    case 'train'
        %% ──── 蒙特卡洛训练场景 ────
        % 对每个参数独立随机采样，组合成多样化的运行场景
        % 覆盖负荷、光伏、EV、DR的全参数空间
        seasons = {'spring', 'summer', 'autumn', 'winter'};

        for i = 1:num_scenarios
            % 季节：加权随机采样（夏季和冬季极端工况稍多）
            s_weights = [0.22, 0.28, 0.25, 0.25];  % 春22% 夏28% 秋25% 冬25%
            s_cumsum = cumsum(s_weights) / sum(s_weights);
            s_idx = find(rand() <= s_cumsum, 1);
            season = seasons{s_idx};

            % 时刻：0~23均匀随机
            hour = randi([0, 23]);

            % 光伏渗透率：对数正态分布
            % 大多数场景渗透率在30~70%，少数极端场景极高或极低
            pv_pen = rand_lognrnd(log(0.5), 0.6);  % 中位数≈0.5
            pv_pen = max(0.02, min(1.2, pv_pen));   % 限制在合理范围

            % EV充电同时率：Beta分布（偏向低值，因为多数时间EV不全开）
            ev_sim = rand_betarnd(2, 5);            % 均值≈0.29
            ev_sim = max(0.05, min(0.95, ev_sim));

            % DR可调比例：均匀分布 [0, 0.3]
            dr_ratio = rand() * 0.3;

            % 负荷水平：正态分布，均值1.0（基准负荷）
            load_mult = rand_normrnd(1.0, 0.15);
            load_mult = max(0.5, min(1.5, load_mult));

            % 打包场景参数
            scenarios.params(i) = struct(...
                'season', season, ...
                'hour', hour, ...
                'pv_penetration', pv_pen, ...
                'ev_simultaneity', ev_sim, ...
                'dr_ratio', dr_ratio, ...
                'load_multiplier', load_mult);
        end
        scenarios.count = num_scenarios;

    case 'typical'
        %% ──── 典型日连续场景 ────
        % 4个季节 × 24小时 = 96个连续时序场景
        % 用于验证模型在一天内状态变化的合理性
        seasons = {'spring', 'summer', 'autumn', 'winter'};
        idx = 0;
        for s = 1:4
            for h = 0:23
                idx = idx + 1;
                scenarios.params(idx) = struct(...
                    'season', seasons{s}, ...
                    'hour', h, ...
                    'pv_penetration', 0.6, ...      % 基准渗透率
                    'ev_simultaneity', 0.3, ...     % 基准同时率
                    'dr_ratio', 0.1, ...            % 基准DR
                    'load_multiplier', 1.0);        % 基准负荷
            end
        end
        scenarios.count = idx;

    case 'extreme'
        %% ──── 极端场景预设 ────
        % 5种预定义极端工况，测试模型边界表现

        % 场景1: 夏季高温+光伏低出力(阴天)+EV晚高峰 → 安全风险
        scenarios.params(1) = struct(...
            'season', 'summer', 'hour', 19, ...
            'pv_penetration', 0.1, ...      % 光伏几乎不发电
            'ev_simultaneity', 0.9, ...     % EV几乎全开
            'dr_ratio', 0.05, ...           % 几乎无互动
            'load_multiplier', 1.3);        % 高负荷

        % 场景2: 春季中午+高光伏+低负荷 → 严重倒送/消纳困难
        scenarios.params(2) = struct(...
            'season', 'spring', 'hour', 12, ...
            'pv_penetration', 1.2, ...      % 超出100%渗透率
            'ev_simultaneity', 0.1, ...
            'dr_ratio', 0.05, ...
            'load_multiplier', 0.6);        % 低负荷

        % 场景3: 冬季晚高峰+EV集中充电 → EV承载力极限
        scenarios.params(3) = struct(...
            'season', 'winter', 'hour', 20, ...
            'pv_penetration', 0.2, ...
            'ev_simultaneity', 0.95, ...    % EV全开
            'dr_ratio', 0.05, ...
            'load_multiplier', 1.2);

        % 场景4: 春季中午+高光伏+高DR互动 → 理想工况
        scenarios.params(4) = struct(...
            'season', 'spring', 'hour', 12, ...
            'pv_penetration', 0.8, ...
            'ev_simultaneity', 0.2, ...
            'dr_ratio', 0.3, ...            % 高互动
            'load_multiplier', 0.9);

        % 场景5: 秋季+DG剧烈波动 → 不确定性工况
        scenarios.params(5) = struct(...
            'season', 'autumn', 'hour', 14, ...
            'pv_penetration', 0.3 + 0.7*rand(), ...  % 随机波动
            'ev_simultaneity', 0.5, ...
            'dr_ratio', 0.15, ...
            'load_multiplier', 1.0);

        scenarios.count = length(scenarios.params);

    otherwise
        error('未知模式: %s', opt.mode);
end

fprintf('========================================\n');
fprintf('  场景生成完成\n');
fprintf('  模式: %s  场景数: %d\n', opt.mode, scenarios.count);
fprintf('========================================\n');

end
