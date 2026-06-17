%% rand_normrnd.m — 正态分布随机数（Box-Muller，替代normrnd）
function r = rand_normrnd(mu, sigma, n)
    if nargin < 3, n = 1; end
    u1 = rand(ceil(n/2), 1);
    u2 = rand(ceil(n/2), 1);
    z1 = sqrt(-2 * log(max(u1, eps))) .* cos(2 * pi * u2);
    z2 = sqrt(-2 * log(max(u1, eps))) .* sin(2 * pi * u2);
    z = [z1; z2];
    z = z(1:n);
    r = mu + sigma * z;
end
