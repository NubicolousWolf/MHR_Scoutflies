# Sunbreak Steam 16.0.2.0 导航探针

依据同目录 nav_via_types.json 与 nav_snow_refs.json。下文 N = via.navigation，M = via.navigation.map，整型等基础类型省略 System.。TDB 能确认签名，不能证明实例存在、坐标系、线程安全或通行语义。

## 游戏侧

- snow.TrialNaviSignToTargetMonster 继承 via.Behavior。持有 _NaviSurface、_NaviSignEffect、_NaviSignData、_OtomoDog、_TargetEmBase、_SaveNaviPath（List<via.vec3>）、_SaveNaviPathCount、_LocalTargetPos。有 setupNavigation() → Void、findTargetMonster() → snow.enemy.EnemyCharacterBase、onNaviUpdate(N.NavigationInfo) → Void、calcLocalTargetPosFromSavePath() → via.vec3。仅观察存活实例，不触发生命周期或特效。
- snow.TrialNaviSignData 继承 via.UserData。NumOfSaveNaviPath 为 Int32，UsedPortalRange 为 via.RangeI，WaitSecAtNaviCalc、UpdateSecLocalPosAfterNaviCalc、DeactivateDistance 为 Single，另有 HideMaps、Offset、LocalOffset、远近颜色与发光强度。
- snow.player.PlayerAIControlNavi 提供 navigationSetup(snow.player.PlayerAIControlNavi.NavigationMapType) → Void、setGotoPosition(via.vec3) → Void、navigationStart() → Void、navigationStop() → Void、get_NaviNextNode() → via.vec3、get_NaviDistance() → Single 和攀墙状态。涉及角色控制，探针不调用。
- snow.stage.StageManager 只有 getNaviMap(System.Int32 mapIndex) → N.MapHandle 直接返回导航图。未见导航类型字段。记录 _RefMapBaseFolder、_RefMapAddressFolderList、_RefMapSystemInfo 是否存在及 get_CurrentTimeSituation() → snow.stage.StageDef.StageTimeSituationType。索引范围未知，不试探。地图号来自 snow.QuestMapManager.get_CurrentMapNo() → snow.QuestMapManager.MapNoType。
- snow.otomo.OtomoBase 与 snow.enemy.EnemyCharacterBase 都有 get_RefNaviSurface() → N.NavigationSurface、onNaviUpdate(N.NavigationInfo) → Void。前者有 onNaviFailed(N.FailReport) → Void，后者有 getNaviTargetPos() → via.vec3，导航目标不能代替怪物当前位置。

## 0A-2 与 0B 调用链

1. via.SceneManager.get_CurrentScene() → via.Scene 为静态方法。findComponents(System.Type) → via.Component[]。N.AIMap 和 N.AIMapSection 均有 getMapsCount() → UInt32、getMaps(System.UInt32) → N.MapHandle。前者另有 findMapHandle(System.String) → N.MapHandle。N.NavigationSurface 继承 N.Navigation 的 get_MapName() → String、hasValidMap() → Boolean，未见直接取句柄的方法。按名称人工比对，注意同名分区。
2. N.MapHandle 继承 N.MapHandleBase。用 get_MapName() → String、get_SectionID() → UInt32 区分。queryClosestNode(via.vec3) → M.NodeInfo，queryNode() → M.NodeInfoList，均另有追加 N.NodeQueryInfo 的重载。列表用 getNodeCount() → UInt32、getNode(System.Int32) → M.NodeInfo。
3. M.NodeInfo 的 get_ID() → UInt32、get_Pos() → via.vec3、get_Attribute() → UInt64、get_Enabled() → Boolean、get_Wall() → Boolean、getGlobalVertexCount() → UInt32、getGlobalVertex(System.UInt32) → via.vec3 可用于比较楼层。get_Pos 与原点的偏差不等于点到多边形最短距离。
4. queryLinks() → M.LinkInfoList，getLinkCount() → UInt32、getLink(System.UInt32) → M.LinkInfo。链接有 get_Enabled() → Boolean、get_Extra() → Boolean、get_Attribute() → UInt64、queryFromNode() / queryToNode() → M.NodeInfo。用 isSame(M.NodeInfo) → Boolean 核对同 ID 节点。N.DrawNavMeshHandle 提供 getPolygonsCount() → UInt32、getPolygons(System.UInt32) → M.ManagedIndexedPolygon，未见从普通句柄直接取得该对象的依据。
5. A1 只调用 N.NavigationSurface.queryPathSync(via.vec3, via.vec3, via.navigation.PathQueryReport) → System.Boolean。N.PathQueryReport 有 .ctor() → Void、get_Exist() / get_ChangedMap() → Boolean、get_FailReport() → N.FailReport、get_PathInfo() → M.PathInfo。后者继承 M.NodeInfoList，有 calcDistance() → Single、get_PathPointCount() → UInt32、getPathPointInfo(System.UInt32) → M.PathInfo.PathPointInfo、getPortalPos(System.UInt32) → via.vec3。点字段为 PortalPos、PortalNode、IsSkiped（原拼写）。

## 路线与判据

优先 A2-Cached。稳定的单人任务中盘点，选图，在上下层和坡道保存 P1–P10，比对原坐标、节点、全局顶点和高差。先从玩家做 500 节点 BFS，再扩大到 2000 / 10000。全图按钮只限制 Lua 复制量，queryNode() 本身仍可能同步构建全表。切图后重新盘点。

缓存启用节点和有向启用边，以节点位置间三维距离为权重和启发值。起终点先原生投影，再按 ID 和位置匹配缓存，计时只含 Lua 搜索。记录截断、不可达、展开数与 1000 次耗时分位。核对跨区 ID、墙面、特殊边和动态禁行，中心线仅供走测。若拓扑不完整或路径偏差大，再用 A1 单次对照，已有 AI 的状态可能受影响。Trial 仅供参考。pcall 无法拦截原生崩溃，避免加载、转场或联机时试验。

## 废神社实测与 v2 复测

用户在废神社主营地（mapNo 1、area 0、离线、随从 0）实测无崩溃，盘点 errors 为 null。1 个 AIMap、0 个 AIMapSection，槽位 0–3 依次为 em_navimesh、em_navimesh_zako、ot_navimesh、m01_ec_waypoint。唯一 Trial 实例持有 surface 和 data，无 effect 和 target。另观察到 1 个有效的 ot_navimesh 表面，v2 用地址确认是否属于 Trial。

旧版默认选中怪物图，A1 返回 success=false、exists=false、hasFailure=true，无法据此判定营地是否可通行。v2 优先选 ot_navimesh，在营地和营地外分别运行两项快速测试，对照 a1_report.json 的 failedAttrs、projection.json 和 last_log.json。若玩家节点缺失或禁用，从怪物开始 BFS 仍可采集拓扑，但 A* 仍需有效的玩家起点。
