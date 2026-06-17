%% build_gmm_class.m — 从GMM边界构建属性数学分类标准矩阵
%% 输入: B(30×3) GMM边界, feat_idx 该维度的特征索引, n_feat 特征数
%% 输出: class_data(n_feat×4×2) 分类标准矩阵

function class_data = build_gmm_class(B, feat_idx, n_feat)
    class_data = zeros(n_feat, 4, 2);
    for f = 1:n_feat
        fid = feat_idx(f);  % 该特征在30维中的编号
        b = B(fid, :);      % 该特征的3个边界 [C1/C2, C2/C3, C3/C4]

        % 边界 → 分类区间
        % C1: [特征最小值,　边界1]
        % C2: [边界1,　边界2]
        % C3: [边界2,　边界3]
        % C4: [边界3,　特征最大值]
        class_data(f, 1, :) = [b(1)*0.5,  b(1)];            % C1
        class_data(f, 2, :) = [b(1),      b(2)];            % C2
        class_data(f, 3, :) = [b(2),      b(3)];            % C3
        class_data(f, 4, :) = [b(3),      b(3)*1.5];        % C4
    end
end
