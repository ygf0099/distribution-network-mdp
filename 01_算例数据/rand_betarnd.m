%% rand_betarnd.m — Beta分布随机数（Gamma近似，替代betarnd）
function r = rand_betarnd(a, b, n)
    if nargin < 3, n = 1; end
    r = zeros(n, 1);
    for i = 1:n
        x = rand_gamma_impl(a);
        y = rand_gamma_impl(b);
        r(i) = x / (x + y + eps);
    end
end

%% Gamma分布 — Johnk's方法(a<1) + Marsaglia-Tsang方法(a>=1)
function x = rand_gamma_impl(a)
    if a < 1
        e = exp(1);
        while true
            u = rand(); v = rand();
            if u <= e / (a + e)
                x = v^(1/a);
                if rand() <= exp(-x), return; end
            else
                x = 1 - log(v);
                if rand() <= x^(a-1), return; end
            end
        end
    else
        d = a - 1/3; c = 1 / sqrt(9 * d);
        while true
            while true
                x_tmp = rand_normrnd(0, 1, 1);
                v = (1 + c * x_tmp)^3;
                if v > 0, break; end
            end
            u = rand();
            if u < 1 - 0.0331 * x_tmp^4, break; end
            if log(u) < 0.5 * x_tmp^2 + d * (1 - v + log(v)), break; end
        end
        x = d * v;
    end
end
