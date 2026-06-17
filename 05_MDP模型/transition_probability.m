%% transition_probability.m — 马尔科夫链状态转移概率矩阵估计
%% ╔══════════════════════════════════════════════════════════╗
%% ║  功能：从观测到的状态序列中统计转移频次，              ║
%% ║        用最大似然估计(MLE)得到转移概率矩阵              ║
%% ║                                                         ║
%% ║  核心公式：                                            ║
%% ║    P(i→j) = count(i→j) / Σ_k count(i→k)                ║
%% ║    即：从状态i转移到状态j的次数 ÷ 从状态i出发的总次数   ║
%% ║                                                         ║
%% ║  马尔科夫性假设（一阶）：                               ║
%% ║    下一时刻的状态只取决于当前时刻的状态，               ║
%% ║    与更早的历史无关。                                   ║
%% ║    P(s_{t+1} | s_t, s_{t-1}, ..., s_0) = P(s_{t+1} | s_t)║
%% ║                                                         ║
%% ║  参考：蔡新雷(2023) 马尔科夫链EV状态转移公式(8)        ║
%% ║        张美霞(2022) 多维状态空间MCMC                   ║
%% ╚══════════════════════════════════════════════════════════╝
%%
%% 输入: state_sequences — N×4矩阵，每行=[消纳, EV, 互动, 安全]
%%       varargin — 'n_levels': 状态等级数(默认4)
%% 输出: P — 转移概率矩阵（cell数组，每个cell为4×4矩阵）

function P = transition_probability(state_sequences, varargin)

p = inputParser;
addParameter(p, 'dimension', 0);    % 0=全部4维, 1~4=指定维度
addParameter(p, 'n_levels', 4);     % 状态等级数
parse(p, varargin{:});
opt = p.Results;

n_samples = size(state_sequences, 1);  % 序列长度
n_dims    = size(state_sequences, 2);  % 维度数(=4)
n_levels  = opt.n_levels;

%% ═══════════════ 统计转移频次 ═══════════════

if opt.dimension == 0
    % —— 计算全部4个维度的转移矩阵 ——
    P = cell(n_dims, 1);  % 4个cell，每个存一个4×4矩阵

    for dim = 1:n_dims
        count = zeros(n_levels, n_levels);  % 频次矩阵

        % 遍历状态序列，统计从i→j的转移次数
        for t = 1:(n_samples - 1)
            i = state_sequences(t, dim);        % 时刻t的状态
            j = state_sequences(t + 1, dim);    % 时刻t+1的状态
            if i >= 1 && i <= n_levels && j >= 1 && j <= n_levels
                count(i, j) = count(i, j) + 1;
            end
        end

        % 最大似然估计：P = 频次 / 行和
        P_dim = zeros(n_levels, n_levels);
        for i = 1:n_levels
            row_sum = sum(count(i, :));         % 从状态i出发的总次数
            if row_sum > 0
                P_dim(i, :) = count(i, :) / row_sum;  % 归一化
            else
                % 如果从未到达过该状态，假设均匀分布
                P_dim(i, :) = ones(1, n_levels) / n_levels;
            end
        end
        P{dim} = P_dim;
    end
else
    % —— 只计算指定维度 ——
    dim = opt.dimension;
    count = zeros(n_levels, n_levels);
    for t = 1:(n_samples - 1)
        i = state_sequences(t, dim);
        j = state_sequences(t + 1, dim);
        if i >= 1 && i <= n_levels && j >= 1 && j <= n_levels
            count(i, j) = count(i, j) + 1;
        end
    end
    P_mat = zeros(n_levels, n_levels);
    for i = 1:n_levels
        row_sum = sum(count(i, :));
        if row_sum > 0
            P_mat(i, :) = count(i, :) / row_sum;
        else
            P_mat(i, :) = ones(1, n_levels) / n_levels;
        end
    end
    P = P_mat;
end

%% ═══════════════ 显示转移矩阵 ═══════════════
fprintf('========================================\n');
fprintf('  状态转移概率矩阵估计结果\n');
fprintf('========================================\n');

dim_names = {'新能源消纳', 'EV承载力', '供需互动', '安全防控'};

if opt.dimension == 0
    for dim = 1:n_dims
        fprintf('\n--- %s 状态转移概率矩阵 ---\n', dim_names{dim});
        fprintf('        C1(t+1)  C2(t+1)  C3(t+1)  C4(t+1)\n');
        for i = 1:n_levels
            fprintf('C%d(t):  ', i);
            fprintf('%.3f    ', P{dim}(i, :));
            fprintf('\n');
        end
    end
else
    fprintf('\n--- %s 状态转移概率矩阵 ---\n', dim_names{opt.dimension});
    for i = 1:n_levels
        fprintf('C%d(t):  ', i);
        fprintf('%.3f    ', P(i, :));
        fprintf('\n');
    end
end
fprintf('========================================\n');

end
