游戏版本：v16.0.2.0
前置：REFramework
安装方式：1.单独下载rise_scoutflies.lua，放到<MonsterHunterRise游戏根目录>\reframework\autorun\。没有此目录的话手动新建即可。
或者2.单独下载RiseScoutflies-v1.2.zip，解压到游戏根目录。
以下内容是Gemini Neon写的。

---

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

## v1.2 功能特性（对照《世界》实机的星河密度与视觉重构）

- **自动联动目标**：优先跟随右上角锁定怪物（`TargetCameraManager.GetTargetEnemy`）；未锁定时自动指向最近的任务目标怪（探索模式指最近大型怪）。
- **零卡顿自适应重算**：路径缓存为纯 Lua 折线，每帧只做纯 Lua 投影推进；仅在目标大幅移动、偏离路线（翔虫抄近路/飞营地）、切目标或周期到期时重算。
- **180 粒暖黄绿繁星光河（固定对象池，支持三档密度切换）**：
  - 菜单提供 **轻量（28+80）/ 标准（40+140，默认）/ 高密度（48+200）** 一键切换；
  - **40 只主虫**（6 近身 + 22 引导 + 12 领头，独立弹簧阻尼）+ **140 粒星尘/花粉**（96 路径星尘 + 32 领头星尘 + 12 脱落花粉，稳定在场循环，高速骑乘不断流）；
  - 横截面 `1.2–1.6 m` 宽 × `0.7–1.1 m` 厚近似高斯分布，**75%+ 粒子集中在猎人与领头光核之间**；领头距离动态落在 `12–24 m`（遇更近显著拐角优先锚在拐角）。
- **《世界》同款暖黄绿配色 + 三遍分层绘制**：
  - 暖白黄炽芯 `#FFFFEE` + 柠檬黄绿中晕 `#D4FF40` + 荧光星尘 `#DCFF75` + 极淡外晕 `#80F020`，白昼沙地与树荫下均清晰可见；
  - 严格按 **外晕/微丝 → 中晕/星尘 → 炽亮白黄芯** 三遍绘制，避免普通 Alpha 混合把核心压暗。
- **近目标盘旋（`ARRIVAL`）与猎人中心红星惊散**：
  - 默认关闭 `hide_near`：靠近未进战怪物（`≤ 10 m`）时导虫持续流到怪物身周盘旋（带高度差保护防跨层误吸）；
  - 进战瞬间复用 48 个星尘槽位在**猎人腰胸周围 `0.5–1.2 m` 起爆、广角飞散至 `1.5–4 m`**（暖红橙 `#FF6644` + 白粉芯 `#FFD8CC`），`0.65 s` 内熄灭。
- **配置平滑升级**：自动迁移至 `cfg_version = 3`；默认关闭硬实线和左上角文字 HUD，菜单仍保留全部开关。

## 使用说明

已部署至：`F:\steam\steamapps\common\MonsterHunterRise\reframework\autorun\rise_scoutflies.lua`

1. 无需重启游戏：按 **`Insert`** → **`ScriptRunner`** → **`Reset Scripts`**（或下次重启游戏自动加载）。
2. 进入任意狩猎或探索任务即可看到暖黄绿星河与前方领头光核；按 **`Insert`** → **`Script Generated UI`** → **`Rise Scoutflies`** 可切换密度档位（`Light / Standard / High`）、配色主题（`MHW Green` / `Elder Cyan` / `Golden Amber`）、或调整各项开关与参数，配置自动保存至 `reframework/data/rise_scoutflies_config.json`。
3. 卸载方法：删除 `reframework/autorun/rise_scoutflies.lua`（及可选 `reframework/data/rise_scoutflies_config.json`）。
