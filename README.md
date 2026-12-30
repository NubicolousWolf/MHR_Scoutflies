# Rise Scoutflies（《怪物猎人：崛起 曙光》导虫寻路 Mod）

基于 Steam `v16.0.2.0` + REFramework `v1.5.9.1`（标准 Lua `5.4.3`）构建的 **3D 地形导虫引路 Mod**。

## 目录结构

```text
MHR_Scoutflies/
├── README.md                          # 本说明与使用手册
├── scripts/
│   ├── rise_scoutflies.lua            # 正式版 v1.0（已部署至游戏 autorun）
│   └── scoutflies_probe.lua           # Phase 0 探针存档（已从游戏 autorun 清理）
├── analysis/
│   ├── nav_via_types.json             # via.navigation.* 精简 TDB 定义
│   ├── nav_snow_refs.json             # snow.* 导航关联类型 TDB 定义
│   ├── runtime_api_refs.json          # 相机/锁定/任务/过场 TDB 定义
│   ├── nav_summary.md                 # 关键签名速查表
│   └── tdb_findings_and_plan.md       # 逆向发现与架构演进记录
└── tools/
    ├── extract_nav_tdb.py             # il2cpp_dump.json 流式提取脚本
    ├── verify_probe.py                # 探针核验脚本
    └── verify_mod.py                  # 正式版语法 / TDB / draw API / 生命周期核验脚本
```

## 已验证的核心原理

利用游戏内常驻且休眠的原型导虫组件 **`snow.TrialNaviSignToTargetMonster._NaviSurface`**（绑定人形/随从级 `ot_navimesh`）：
- **0 随从单人可用**，不干扰任何怪物或随从 AI；
- **废神社（`mapNo=1`）**：400 m 绕障路径，`1.0–7.0 ms`；
- **熔岩洞（`mapNo=5`）**：地下 `y=3.5` → 地表 `y=79.1`，946 m 跨层走洞口路径一次通过（最坏 `63 ms`，正常移动 `0 ms` 原生调用）。

## v1.0 功能特性

- **自动联动目标**：优先跟随右上角锁定怪物（`TargetCameraManager.GetTargetEnemy`）；未锁定时自动指向最近的任务目标怪（探索模式指最近大型怪）。
- **零卡顿自适应重算**：路径缓存为纯 Lua 折线，每帧只做纯 Lua 投影推进；仅在目标大幅移动、偏离路线（翔虫抄近路/飞营地）、切目标或周期到期时重算。
- **脱网与场景安全**：自动在村庄/切换地图/过场动画时停用并清理引用；翔虫腾空/大本营/怪物飞天潜地时优雅保持旧路径 `6s` 不报错不闪烁。
- **近战/进战自动隐藏**：靠近目标（默认 `18 m`）或进战且距目标 `≤ 45 m` 时自动隐藏。
- **导虫流光渲染**：前方 `35 m` Chaikin 平滑曲线导引带 + 36 只螺旋飞行带辉光与拖尾的萤火虫群，支持 3 套配色（经典绿 `MHW Green` / 古龙青 `Elder Cyan` / 琥珀金 `Golden Amber`）和紧凑距离高差 HUD。

## 使用说明

已部署至：`F:\steam\steamapps\common\MonsterHunterRise\reframework\autorun\rise_scoutflies.lua`

1. 无需重启游戏：按 **`Insert`** → **`ScriptRunner`** → **`Reset Scripts`**（或下次重启游戏自动加载）。
2. 进入任意狩猎或探索任务即可自动出现导虫（按 **`Insert`** → **`Script Generated UI`** → **`Rise Scoutflies`** 调整长度、数量、速度、配色、HUD 位置、进战隐藏距离等，配置自动保存至 `reframework/data/rise_scoutflies_config.json`）。
3. 卸载方法：删除 `reframework/autorun/rise_scoutflies.lua`（及可选 `reframework/data/rise_scoutflies_config.json`）。
