# 基于马尔科夫决策的配电网运行状态识别

> Distribution Network State Recognition Based on Markov Decision Process

[![MATLAB](https://img.shields.io/badge/MATLAB-R2025b-blue)](https://www.mathworks.com/)
[![License](https://img.shields.io/badge/License-MIT-green)](LICENSE)
[![MATPOWER](https://img.shields.io/badge/MATPOWER-8.0-orange)](https://matpower.org/)

---

## 项目概述

基于 **属性数学 + 分层马尔科夫决策过程(MDP) + 合作博弈协同**，对配电网四类运行状态进行识别与决策优化。

| 状态类型 | 等级划分 | 含义 |
|:--|:--|:--|
| 新能源消纳状态 | C1消纳充足 → C4倒送严重 | DG出力与负荷的匹配 |
| EV承载力状态 | C1高承载力 → C4过载风险 | 充电负荷接纳能力 |
| 供需互动状态 | C1活跃互动 → C4无互动 | 柔性负荷参与DR的程度 |
| 安全防控状态 | C1安全运行 → C4紧急状态 | 电压/电流是否越限 |

---

## 方法架构

```
上层（态势感知）：属性数学 → 30维特征 → C1~C4状态等级
    参考：黄建勇(2019) 中国电力
中层（分层MDP）：4个独立子MDP → 值迭代求解最优策略
    参考：蔡新雷(2023) 南方电网技术 / Sutton & Barto
下层（合作博弈）：加权协同消除动作冲突
    参考：吴振升(2025) 供用电
```

---

## 目录结构

```
配电网状态识别MDP/
├── main.m                          # 主入口，一键运行
├── verify_core.m                   # 核心算法验证（6项测试）
├── README.md                       # 本文件
│
├── 01_算例数据/
│   ├── case33_modified.m           # 改造IEEE 33节点（+5光伏+5EV+3储能）
│   ├── scenario_generator.m        # 场景生成器
│   ├── rand_lognrnd.m              # 对数正态分布随机数
│   ├── rand_normrnd.m              # 正态分布随机数
│   └── rand_betarnd.m              # Beta分布随机数
│
├── 02_潮流计算/
│   └── run_power_flow.m            # MATPOWER潮流计算封装
│
├── 03_特征提取/
│   ├── feature_extraction.m        # 30维特征提取
│   └── node_state_analysis.m       # 节点级状态定位
│
├── 04_状态划分/
│   ├── state_definition.m          # 属性数学状态划分（核心算法）
│   ├── build_gmm_class.m           # GMM边界→分类矩阵
│   └── calibrate_gmm.m            # GMM自动校准阈值
│
├── 05_MDP模型/
│   ├── transition_probability.m    # 转移概率矩阵估计
│   ├── value_iteration.m           # Bellman值迭代求解器
│   └── mdp_main.m                  # 分层MDP主求解器
│
└── 06_仿真验证/
    ├── simulation_main.m           # 6阶段全流程仿真
    └── plot_results.m             # 7张图可视化
```

---

## 环境依赖

- **MATLAB R2019b+**
- **MATPOWER 7.0+** ([下载](https://matpower.org/))
- 推荐工具箱：Statistics and Machine Learning Toolbox（非必须，已内置替代函数）

---

## 快速开始

```matlab
% 1. 打开MATLAB，进入项目目录
cd('C:\Users\杨富国\Documents\配电网状态识别MDP')

% 2. 配置MATPOWER路径
addpath(genpath('D:\MATLAB\toolbox\matpower8'))

% 3. 核心算法验证（30秒，无需MATPOWER）
verify_core

% 4. 单场景测试
mpc = case33_modified;
pf = run_power_flow(mpc);
feat = feature_extraction(mpc, pf);
st = state_definition(feat);

% 5. 批量仿真 + 画图
sim = simulation_main('n_scenarios', 100);
plot_results(sim);

% 6. 完整仿真（500场景 + 自动画图）
main
```

---

## 验证结果

| 测试项 | 结果 |
|:--|:--|
| 核心算法（6项） | ✅ 全部通过 |
| 单场景全链路 | ✅ 潮流收敛，30维特征，状态[3,3,3,3] |
| 20场景仿真 | ✅ 100%收敛 |
| 120场景仿真 | ✅ 100%收敛，5.5秒 |
| EV集中充电极端场景 | ✅ 正确识别为C4过载风险 |

---

## 算例配置

| 元件 | 数量 | 节点 |
|:--|:--|:--|
| IEEE 33 节点 | 33个 | — |
| 光伏站点 | 5个 共1700kW | 6,14,18,24,30 |
| EV充电站 | 5个 共68桩 | 8,13,21,25,32 |
| 储能/柔性负荷 | 3个 共450kW | 10,15,28 |
| 联络开关 | 5个（常开） | 8-21,9-15,12-22,18-33,25-29 |

---

## 核心文献

| 文献 | 出处 | 贡献 |
|:--|:--|:--|
| 黄建勇等 (2019) | 中国电力 Vol.52 | 属性数学状态评估框架 |
| 吴振升等 (2025) | 供用电 Vol.42 | 合作博弈赋权+6维体系 |
| 蔡新雷等 (2023) | 南方电网技术 Vol.17 | 马尔科夫链EV充电负荷建模 |
| 祖国强等 (2020) | 电力系统自动化 Vol.44 | DSSR安全域 |
| 肖峻等 (2023) | 电力系统自动化 Vol.47 | 安全服务能力(SSC) |
| 张谨立等 (2026) | 广东电力 Vol.39 | 光伏承载力评估 |
| 徐新宇等 (2025) | 电工技术 No.13 | MDP+RL储能调度 |
| Sutton & Barto | MIT Press | 强化学习导论 |

---

## 图表输出

| 图号 | 内容 |
|:--|:--|
| 图1 | 四维状态分布饼图 |
| 图2 | 状态转移概率热力图 |
| 图3 | 值函数柱状图 |
| 图4 | 最优策略图 |
| 图5 | 极端场景分析 |
| 图6 | 仿真仪表盘（6合1） |
| 图7 | 节点风险地图 |

---

## 许可证

MIT License

---

## Citation

```bibtex
@software{distribution_network_mdp,
  author = {杨富国},
  title  = {基于马尔科夫决策的配电网运行状态识别},
  year   = {2026},
  note   = {国家重点项目 — 智能配电网2030}
}
```
