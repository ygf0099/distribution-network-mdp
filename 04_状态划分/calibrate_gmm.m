%% calibrate_gmm.m — 用GMM校准分类阈值（替代人工经验设定）
%% 原理：对30个特征各跑GMM=4个高斯分量 → 相邻高斯交叉点=等级边界
%% 输出：边界文件 gmm_boundaries.mat，供 state_definition.m 读取

function boundaries = calibrate_gmm(n_scenarios)
    if nargin < 1, n_scenarios = 500; end

    %% 步骤1：生成训练数据
    fprintf('生成 %d 个仿真场景...\n', n_scenarios);
    sim = simulation_main('n_scenarios', n_scenarios);

    %% 步骤2：收集所有特征
    n_valid = sim.valid_count;
    n_feat = 30;
    X = zeros(n_valid, n_feat);

    for i = 1:n_valid
        X(i, :) = sim.features{i}.vector;
    end

    %% 步骤3：对每个特征跑GMM，找边界
    boundaries = zeros(n_feat, 3);  % 30个特征 × 3个边界（分成4级）

    for f = 1:n_feat
        data = X(:, f);
        data = data(~isnan(data));  % 去掉NaN
        if length(data) < 20, continue; end

        try
            % GMM拟合4个高斯分量
            gm = fitgmdist(data, 4, 'RegularizationValue', 0.01, ...
                           'Replicates', 3);

            % 按均值排序（从小到大=C1到C4）
            [mu_sorted, sort_idx] = sort(gm.mu);

            % 相邻高斯分量交叉点 = 分类边界
            % 解方程: p(Ck)×pdf(x;μk,σk) = p(Ck+1)×pdf(x;μk+1,σk+1)
            for k = 1:3
                mu1 = gm.mu(sort_idx(k));
                mu2 = gm.mu(sort_idx(k+1));
                sigma1 = sqrt(gm.Sigma(:,:,sort_idx(k)));
                sigma2 = sqrt(gm.Sigma(:,:,sort_idx(k+1)));
                p1 = gm.ComponentProportion(sort_idx(k));
                p2 = gm.ComponentProportion(sort_idx(k+1));

                % 在两均值之间搜索交叉点
                x_range = linspace(mu1, mu2, 200);
                diff_min = inf;
                best_x = (mu1 + mu2) / 2;
                for x = x_range
                    v1 = p1 * normpdf(x, mu1, sigma1);
                    v2 = p2 * normpdf(x, mu2, sigma2);
                    if abs(v1 - v2) < diff_min
                        diff_min = abs(v1 - v2);
                        best_x = x;
                    end
                end
                boundaries(f, k) = best_x;
            end

            fprintf('  特征%2d: μ=[%.3f,%.3f,%.3f,%.3f] 边界=[%.3f,%.3f,%.3f]\n', ...
                f, mu_sorted, boundaries(f,1), boundaries(f,2), boundaries(f,3));

        catch
            % GMM失败时用分位数兜底
            boundaries(f, :) = quantile(data, [0.25, 0.50, 0.75]);
            fprintf('  特征%2d: GMM失败，用分位数兜底\n', f);
        end
    end

    %% 步骤4：保存边界
    save('gmm_boundaries.mat', 'boundaries');
    fprintf('\n边界已保存至 gmm_boundaries.mat\n');
    fprintf('请将 state_definition.m 的阈值替换为这些值\n');
end
