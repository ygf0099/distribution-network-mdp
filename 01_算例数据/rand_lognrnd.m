%% rand_lognrnd.m — 对数正态分布随机数（纯MATLAB，替代lognrnd）
function r = rand_lognrnd(mu, sigma, n)
    if nargin < 3, n = 1; end
    r = exp(mu + sigma * rand_normrnd(0, 1, n));
end
