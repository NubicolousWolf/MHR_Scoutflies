-- Scoutflies Probe v2 / REFramework 1.5.9.1 / Lua 5.4.
local AI, SECTION = "via.navigation.AIMap", "via.navigation.AIMapSection"
local SURFACE, TRIAL = "via.navigation.NavigationSurface", "snow.TrialNaviSignToTargetMonster"
local PLAYER, ENEMY = "snow.player.PlayerManager", "snow.enemy.EnemyManager"
local maps, surfaces, marks, samples, path = {}, {}, {}, {}, {}
local mi, si, bi, slot, limit, bosses = 1, 1, 1, 1, 500, 0
local graph, start, goal, sceneKey
local otMap, otSurface, pathSource, pathDist
local history, lastOk, note = {}, true, ""
local overlay, status = false, "Scan inventory in a stable solo quest."
local function save(name, value)
    local file = "scoutflies_probe/" .. name .. ".json"
    assert(json.dump_file(file, value) ~= false, "Cannot write " .. file)
end
local function button(label, fn)
    if imgui.button(label) then
        note = ""
        local ok, msg, success = pcall(fn)
        lastOk = ok and success ~= false
        status = note .. (ok and (msg or "Done") or ("Error: " .. tostring(msg)))
        history[#history+1] = {time=os.date("%H:%M:%S"),label=label,ok=lastOk,msg=status}
        if #history > 30 then table.remove(history,1) end
        local logged, err = pcall(save,"last_log",history)
        if not logged then
            lastOk = false
            status = status .. " | Log error: " .. tostring(err)
        end
    end
end
local function slider(label, value, max)
    local _, v = imgui.slider_int(label, value, 1, math.max(1, max))
    return v
end
local function singleton(name)
    return assert(sdk.get_managed_singleton(name), "Unavailable: " .. name)
end
local function xyz(v)
    return {x=v.x, y=v.y, z=v.z}
end
local function vector(p)
    return Vector3f.new(p.x, p.y, p.z)
end
local function position(obj)
    local go = assert(obj, "Actor unavailable"):call("get_GameObject")
    return xyz(go:call("get_Transform"):call("get_Position"))
end
local function player()
    return position(singleton(PLAYER):call("findMasterPlayer"))
end
local function boss(i)
    local em = singleton(ENEMY)
    assert(i <= em:call("getBossEnemyCount"), "Refresh boss inventory")
    return position(em:call("getBossEnemy(System.Int32)", i-1))
end
local function scene()
    local sm = sdk.get_native_singleton("via.SceneManager")
    local s = assert(sdk.call_native_func(sm, sdk.find_type_definition("via.SceneManager"), "get_CurrentScene"), "No scene")
    local id = singleton("snow.QuestMapManager"):call("get_CurrentMapNo")
    return s, tostring(s:get_address()) .. "/" .. tostring(id), id
end
local function current()
    local s, key = scene()
    assert(key == sceneKey, "Scene changed or missing inventory. Scan again.")
    return s
end
local function components(s, kind)
    local a = s:call("findComponents(System.Type)", assert(sdk.typeof(kind)))
    return a and a:get_elements() or {}
end
local function mapKey(h)
    return tostring(h:get_address()) .. "/" .. tostring(h:call("get_MapName"))
        .. "/" .. tostring(h:call("get_SectionID"))
end
local function inventory()
    graph, start, goal, sceneKey, overlay = nil, nil, nil, nil, false
    maps, surfaces, marks, samples, path = {}, {}, {}, {}, {}
    mi, si, bi, bosses = 1, 1, 1, 0
    otMap, otSurface = nil, nil
    local trialAddresses = {}
    local r = {maps=maps, surfaces=surfaces, bosses={}, errors={}, components={}}
    local function read(k, fn)
        local ok, v = pcall(fn)
        if ok then r[k] = v else r.errors[k] = tostring(v) end
    end
    read("player", player)
    read("area", function() return singleton(PLAYER):call("getMasterPlayerAreaNo") end)
    read("otomo", function() return singleton("snow.otomo.OtomoManager"):call("getOtomoNum(System.Boolean)", false) end)
    read("stage", function()
        local st = singleton("snow.stage.StageManager")
        local info = {timeSituation=st:call("get_CurrentTimeSituation"), online=st:call("get_IsQuestOnline"),
                      directNavigationFields=0}
        for _, k in ipairs({"_RefMapBaseFolder","_RefMapAddressFolderList","_RefMapSystemInfo"}) do
            info[k] = st:get_field(k) ~= nil
        end
        return info
    end)
    read("bossCount", function()
        bosses = singleton(ENEMY):call("getBossEnemyCount")
        for i=1,bosses do
            local ok, p = pcall(boss, i)
            r.bosses[i] = ok and p or {error=tostring(p)}
        end
        return bosses
    end)
    local ok, s, key, id = pcall(scene)
    if ok then
        sceneKey, r.mapNo = key, id
        for _, kind in ipairs({AI,SECTION,SURFACE,TRIAL}) do
            read(kind, function()
                local list = components(s, kind)
                r.components[kind] = #list
                for i, c in ipairs(list) do
                    local good, err = pcall(function()
                        if kind == SURFACE then
                            surfaces[#surfaces+1] = {address=tostring(c:get_address()),
                                name=tostring(c:call("get_MapName")), valid=c:call("hasValidMap")}
                        elseif kind == TRIAL then
                            local surface = c:get_field("_NaviSurface")
                            if surface then trialAddresses[tostring(surface:get_address())] = true end
                        else
                            for j=0,c:call("getMapsCount")-1 do
                                local h = c:call("getMaps(System.UInt32)", j)
                                if h then
                                    maps[#maps+1] = {kind=kind, owner=tostring(c:get_address()), index=j,
                                        key=mapKey(h), name=tostring(h:call("get_MapName")), section=h:call("get_SectionID")}
                                end
                            end
                        end
                    end)
                    if not good then r.errors[kind .. i] = tostring(err) end
                end
                return #list
            end)
        end
    else r.errors.scene = tostring(s) end
    for i,m in ipairs(maps) do
        if m.name == "ot_navimesh" then otMap=i break end
    end
    for i,v in ipairs(surfaces) do
        v.isTrial = trialAddresses[v.address] == true
        if v.name == "ot_navimesh" and (not otSurface or v.isTrial) then otSurface=i end
    end
    mi, si = otMap or 1, otSurface or 1
    save("inventory", r)
    return ("Map %s | handles %d | surfaces %d | Trial %d | bosses %d | otomo %s"):format(
        tostring(id), #maps, #surfaces, r.components[TRIAL] or 0, bosses, tostring(r.otomo))
        .. (next(r.errors) and " | Partial scan, see inventory.json" or "")
end
local function resolve(kind, address)
    for _, c in ipairs(components(current(), kind)) do
        if tostring(c:get_address()) == address then return c end
    end
    error("Component expired. Scan again.")
end
local function handle()
    local m = assert(maps[mi], "Select a scanned map")
    local c = resolve(m.kind, m.owner)
    assert(m.index < c:call("getMapsCount"), "Map removed")
    local h = c:call("getMaps(System.UInt32)", m.index)
    assert(h and mapKey(h) == m.key, "Map changed. Scan again.")
    return h
end
local function closest(h, p)
    return assert(h:call("queryClosestNode(via.vec3)", vector(p)), "No closest node")
end
local function project(label, p)
    local n = closest(handle(), p)
    local q, vertices = xyz(n:call("get_Pos")), {}
    local count = n:call("getGlobalVertexCount")
    for i=0,math.min(count,256)-1 do
        vertices[i+1] = xyz(n:call("getGlobalVertex(System.UInt32)", i))
    end
    local links = n:call("queryLinks")
    local row = {source=label, map=maps[mi].key, raw=p, node=q, id=n:call("get_ID"),
        attribute=tostring(n:call("get_Attribute")), enabled=n:call("get_Enabled"), wall=n:call("get_Wall"),
        vertexCount=count, globalVertices=vertices, linkCount=links and links:call("getLinkCount") or 0,
        horizontal=math.sqrt((p.x-q.x)^2+(p.z-q.z)^2), vertical=q.y-p.y}
    samples[#samples+1] = row
    save("projection", {samples=samples, waypoints=marks})
    return ("%s -> node %s | XZ %.2f | dY %+.2f | links %d"):format(label,row.id,row.horizontal,row.vertical,row.linkCount)
end

local function distance(g,a,b)
    local x,y,z = g.nodeX[a]-g.nodeX[b], g.nodeY[a]-g.nodeY[b], g.nodeZ[a]-g.nodeZ[b]
    return math.sqrt(x*x+y*y+z*z)
end
local function extract(full, fallback)
    local h, refs = handle(), {}
    local g = {nodeX={},nodeY={},nodeZ={},edgeBegin={},edgeTarget={},edgeCost={},visitedGen={},
        index={},ids={},gen=0,cost={},parent={},closed={},heap={},priority={},
        stats={map=maps[mi].key,mode=full and "queryNode" or "BFS",limit=limit,
               truncated=false,ignored=0,extraEdges=0}}
    local stats = g.stats
    local function intern(n, allow)
        if not n or not n:call("get_Enabled") then return end
        local id = n:call("get_ID")
        local k = g.index[id]
        if k then
            assert(refs[k]:call("isSame", n), "Node ID collision across sections")
            return k
        end
        if not allow or #refs >= limit then stats.truncated=true return end
        k = #refs+1
        refs[k], g.index[id], g.ids[k] = n,k,id
        local p = n:call("get_Pos")
        g.nodeX[k],g.nodeY[k],g.nodeZ[k] = p.x,p.y,p.z
        return k
    end
    local list
    if full then
        list = assert(h:call("queryNode()"), "No node list")
        stats.available = list:call("getNodeCount")
        stats.truncated = stats.available > limit
        for i=0,math.min(stats.available,limit)-1 do
            intern(list:call("getNode(System.Int32)", i), true)
        end
    else
        local ok, seed = pcall(closest,h,player())
        if ok and intern(seed,true) then
            stats.seed = "player"
        elseif fallback then
            note = note .. "Player node missing/disabled; BFS seeded at boss. "
            stats.seed = "boss"
            assert(intern(closest(h,fallback),true), "Disabled boss seed")
        else
            error(ok and "Disabled BFS seed" or tostring(seed))
        end
    end
    assert(#refs > 0, "No enabled nodes")
    local i = 1
    while i <= #refs do
        g.edgeBegin[i] = #g.edgeTarget+1
        local links = refs[i]:call("queryLinks")
        local count = links and links:call("getLinkCount") or 0
        assert(count <= 4096, "Link count safety limit")
        for j=0,count-1 do
            local link = links:call("getLink(System.UInt32)", j)
            local target
            if link and link:call("get_Enabled") then
                local from = link:call("queryFromNode")
                if from and refs[i]:call("isSame",from) then
                    target = intern(link:call("queryToNode"), not full)
                end
            end
            if target and target ~= i then
                local e = #g.edgeTarget+1
                assert(e <= 250000, "Edge safety limit")
                g.edgeTarget[e],g.edgeCost[e] = target,distance(g,i,target)
                if link:call("get_Extra") then stats.extraEdges=stats.extraEdges+1 end
            else stats.ignored=stats.ignored+1 end
        end
        i = i+1
    end
    g.edgeBegin[i] = #g.edgeTarget+1
    stats.nodes, stats.edges = #refs,#g.edgeTarget
    graph, path = g, {}
    save("a2_report", {graph=stats,nodeID=g.ids,nodeX=g.nodeX,nodeY=g.nodeY,nodeZ=g.nodeZ,
        edgeBegin=g.edgeBegin,edgeTarget=g.edgeTarget,edgeCost=g.edgeCost})
    return ("%d nodes / %d edges%s"):format(stats.nodes,stats.edges,stats.truncated and " (partial)" or "")
end

-- Duplicate heap entries are discarded on close. Euclidean edge weights give a consistent heuristic.
local function search(g, src, dst)
    local seen, closed, cost, parent = g.visitedGen,g.closed,g.cost,g.parent
    local heap, pr, size, expanded = g.heap,g.priority,0,0
    local gen = g.gen+1
    g.gen = gen
    local function push(v,f)
        size = size+1
        local i = size
        while i>1 do
            local p = i//2
            if pr[p] <= f then break end
            heap[i],pr[i] = heap[p],pr[p]
            i = p
        end
        heap[i],pr[i] = v,f
    end
    seen[src],cost[src],parent[src] = gen,0,0
    push(src,0)
    while size>0 do
        local u,last,f = heap[1],heap[size],pr[size]
        size = size-1
        local i = 1
        while 2*i <= size do
            local j = 2*i
            if j<size and pr[j+1]<pr[j] then j=j+1 end
            if pr[j]>=f then break end
            heap[i],pr[i] = heap[j],pr[j]
            i=j
        end
        heap[i],pr[i] = last,f
        if closed[u] ~= gen then
            closed[u],expanded = gen,expanded+1
            if u==dst then return true,expanded end
            for e=g.edgeBegin[u],g.edgeBegin[u+1]-1 do
                local v = g.edgeTarget[e]
                local d = cost[u]+g.edgeCost[e]
                if closed[v]~=gen and (seen[v]~=gen or d<cost[v]) then
                    seen[v],cost[v],parent[v] = gen,d,u
                    push(v,d+distance(g,v,dst))
                end
            end
        end
    end
    return false,expanded
end
local function endpoints()
    assert(start and goal, "Set Start and Goal in panel 3")
end
local function run(times)
    endpoints()
    local g = assert(graph, "Extract graph first")
    local h = handle()
    local function match(p)
        local n = closest(h,p)
        local i = assert(g.index[n:call("get_ID")], "Endpoint outside cache. Increase limit or change map.")
        local q = n:call("get_Pos")
        assert(math.abs(q.x-g.nodeX[i])+math.abs(q.y-g.nodeY[i])+math.abs(q.z-g.nodeZ[i]) < 0.01,
               "Node moved. Rebuild cache.")
        return i
    end
    local a,b = match(start),match(goal)
    local ms,found,expanded = {}
    for i=1,times do
        local t = os.clock()
        found,expanded = search(g,a,b)
        ms[i] = (os.clock()-t)*1000
    end
    table.sort(ms)
    path = {}
    if found then
        local u = b
        while u~=0 do
            path[#path+1] = {x=g.nodeX[u],y=g.nodeY[u],z=g.nodeZ[u]}
            u = g.parent[u]
        end
        for i=1,#path//2 do
            local j = #path+1-i
            path[i],path[j] = path[j],path[i]
        end
    end
    local r = {graph=g.stats,start=start,goal=goal,startID=g.ids[a],goalID=g.ids[b],found=found,
        runs=times,expanded=expanded,NativeNavigationCallsPerSearch=0,path=path,
        cost=found and g.cost[b] or nil,P50_ms=ms[math.ceil(times*.5)],P95_ms=ms[math.ceil(times*.95)],Max_ms=ms[times],
        nodeID=g.ids,nodeX=g.nodeX,nodeY=g.nodeY,nodeZ=g.nodeZ,
        edgeBegin=g.edgeBegin,edgeTarget=g.edgeTarget,edgeCost=g.edgeCost}
    save("a2_report",r)
    pathSource, pathDist = "A2", r.cost
    return ("%s | expanded %d | P50/P95/Max %.4f/%.4f/%.4f ms"):format(
        found and "Found" or "Unreachable in cache",expanded,r.P50_ms,r.P95_ms,r.Max_ms), found
end

local function sync()
    endpoints()
    local desc = assert(surfaces[si], "No scanned surface")
    local s = resolve(SURFACE,desc.address)
    assert(s:call("hasValidMap") and tostring(s:call("get_MapName"))==desc.name, "Invalid or changed surface")
    local report = assert(sdk.create_instance("via.navigation.PathQueryReport"), "Cannot allocate report")
    report:add_ref()
    path = {}
    local r = {surface=desc,start=start,goal=goal,points={},nodes={},failedAttrs={}}
    local t = os.clock()
    r.success = s:call("queryPathSync(via.vec3, via.vec3, via.navigation.PathQueryReport)",
                       vector(start),vector(goal),report)
    r.elapsed_ms = (os.clock()-t)*1000
    r.exists = report:call("get_Exist")
    r.changedMap = report:call("get_ChangedMap")
    if r.success and r.exists then
        local info = assert(report:call("get_PathInfo"), "Missing PathInfo")
        r.distance = info:call("calcDistance()")
        r.nodeCount = info:call("getNodeCount")
        assert(r.nodeCount<=10000, "Path node safety limit")
        for i=0,r.nodeCount-1 do
            local n = info:call("getNode(System.Int32)",i)
            r.nodes[i+1] = xyz(n:call("get_Pos"))
        end
        r.count = info:call("get_PathPointCount")
        assert(r.count<=10000, "Path point safety limit")
        for i=0,r.count-1 do
            local pt = info:call("getPathPointInfo(System.UInt32)", i)
            local p = xyz(pt:get_field("PortalPos"))
            local skip = pt:get_field("IsSkiped")
            r.points[i+1] = {pos=p,skipped=skip}
            if not skip then path[#path+1]=p end
        end
    else
        local fail = report:call("get_FailReport")
        r.hasFailure = fail ~= nil
        if fail then
            r.failLevel = fail:call("getFailLevel")
            r.failLevelName = ({[0]="Upper",[1]="Lower"})[r.failLevel]
            local attrs = {"DestPosNotSpecified","StartNodeNotFound","DestNodeNotFound",
                           "PathNotFound","PathfindInterrupt"}
            for i,name in ipairs(attrs) do
                if fail:call("isFailed(via.navigation.FailReport.FailAttribute)",i-1) then
                    r.failedAttrs[#r.failedAttrs+1] = name
                end
            end
            r.startNodeID = fail:call("get_StartNodeID")
            r.startPos = xyz(fail:call("get_StartPos"))
        end
    end
    pathSource, pathDist = "A1", r.distance
    save("a1_report",r)
    return ("Sync %s | exists %s | %d pts | %.3f ms %s %s"):format(tostring(r.success),
        tostring(r.exists),#path,r.elapsed_ms,r.failLevelName or "",table.concat(r.failedAttrs,", ")),
        r.success and r.exists
end
local function inspect()
    local rows = {}
    for i,c in ipairs(components(current(),TRIAL)) do
        local data = c:get_field("_NaviSignData")
        local s = c:get_field("_NaviSurface")
        local config
        if s then
            config = {address=tostring(s:get_address()),mapName=s:call("get_MapName"),
                valid=s:call("hasValidMap"),agentRad=s:call("get_AgentRad"),
                agentHeight=s:call("get_AgentHeight"),underSearchLength=s:call("get_UnderSearchLength"),
                startNodeSearchRange=s:call("get_StartNodeSearchRange"),
                endNodeSearchRange=s:call("get_EndNodeSearchRange")}
        end
        rows[i] = {surface=c:get_field("_NaviSurface")~=nil,effect=c:get_field("_NaviSignEffect")~=nil,
            target=c:get_field("_TargetEmBase")~=nil,saved=c:get_field("_SaveNaviPathCount"),
            localTarget=xyz(c:get_field("_LocalTargetPos")),data=data~=nil,
            surfaceConfig=config,capacity=data and data:get_field("NumOfSaveNaviPath")}
    end
    save("trial",{instances=rows})
    return "Live Trial instances: " .. #rows
end
local function setPoint(first, p)
    current()
    if first then start=p else goal=p end
    path = {}
    return ("%s (%.2f, %.2f, %.2f)"):format(first and "Start" or "Goal",p.x,p.y,p.z)
end

local function quickSetup()
    overlay, path = false, {}
    local _, key = scene()
    if not sceneKey or key ~= sceneKey then inventory() end
    assert(sceneKey == key, "Inventory unavailable")
    assert(bosses > 0, "No bosses. Rescan after spawn.")
end
local function quickA1()
    quickSetup()
    si = assert(otSurface,"No ot_navimesh surface")
    if not surfaces[si].isTrial then note = "Non-Trial ot_navimesh fallback. " end
    start,goal = player(),boss(bi)
    local msg,ok = sync()
    overlay = #path > 0
    return msg,ok
end
local function quickA2()
    quickSetup()
    mi = assert(otMap,"No ot_navimesh handle")
    graph,limit = nil,math.max(limit,2000)
    start,goal = player(),boss(bi)
    local ok,err = pcall(project,"Player",start)
    if not ok then
        note = "Player projection: " .. tostring(err) .. " | "
        samples[#samples+1] = {source="Player",map=maps[mi].key,raw=start,error=tostring(err)}
    end
    project("Boss "..bi,goal)
    extract(false,goal)
    local msg,found = run(1)
    overlay = found
    return msg,found
end

re.on_draw_ui(function()
    if not imgui.tree_node("Scoutflies Probe") then return end
    imgui.text_colored(status, lastOk and 0xFF80FF60 or 0xFF6080FF)
    imgui.text("A1 may affect live AI. Use solo only.")
    button("Quick Test A1 (Trial ot_navimesh -> Boss)",quickA1)
    button("Quick Test A2 (ot_navimesh Proj + BFS + A* -> Boss)",quickA2)
    local _, checked = imgui.checkbox("Draw cached path (turn off before travel)",overlay)
    overlay = checked
    if imgui.tree_node("1  Phase 0A-2 Passive Inventory") then
        button("Scan and reset cache / waypoints",inventory)
        imgui.tree_pop()
    end
    local nextMap = slider("Map handle",mi,#maps)
    if nextMap ~= mi then mi,graph,path = nextMap,nil,{} end
    local m = maps[mi]
    if m then imgui.text(m.kind .. " | " .. m.name .. " | section " .. m.section .. " | slot " .. m.index) end
    bi = slider("Boss (1-based)",bi,bosses)
    if imgui.tree_node("2  Phase 0B Node & Projection Test") then
        slot = slider("Waypoint",slot,10)
        local k = "P" .. slot
        button("Save player as " .. k,function()
            current()
            marks[k] = player()
            save("projection",{samples=samples,waypoints=marks})
            return k .. " saved"
        end)
        button("Project player",function() return project("Player",player()) end)
        button("Project boss",function() return project("Boss "..bi,boss(bi)) end)
        button("Project "..k,function() return project(k,assert(marks[k],"Save waypoint first")) end)
        imgui.tree_pop()
    end
    if imgui.tree_node("3  Phase 0B A2 Topology & CSR A*") then
        limit = slider("Node cap",limit,10000)
        button("BFS from player",function() return extract(false) end)
        imgui.text("Full query may stall. Cap limits copying only.")
        button("Full queryNode (capped copy)",function() return extract(true) end)
        if graph then imgui.text(("Cache %d nodes / %d edges"):format(graph.stats.nodes,graph.stats.edges)) end
        button("Start = player",function() return setPoint(true,player()) end)
        button("Goal = selected boss",function() return setPoint(false,boss(bi)) end)
        button("Goal = current player",function() return setPoint(false,player()) end)
        button("Run A*",function() return run(1) end)
        button("Benchmark 1000x (may stall)",function() return run(1000) end)
        imgui.tree_pop()
    end
    if imgui.tree_node("4  Optional A1 Sync Query / Trial") then
        imgui.text("WARNING: Using a live AI surface may affect AI. Use solo only.")
        imgui.text("Uses Start and Goal from panel 3.")
        si = slider("Surface",si,#surfaces)
        local s = surfaces[si]
        if s then imgui.text(s.name .. (s.isTrial and " [Trial]" or "") .. " | " .. s.address .. " | valid " .. tostring(s.valid)) end
        button("ONE queryPathSync",sync)
        button("Inspect Trial (read only)",inspect)
        imgui.tree_pop()
    end
    imgui.tree_pop()
end)

re.on_frame(function()
    if not overlay then return end
    local label = #path > 0 and ("Scoutflies Probe: %s | %d pts | %.1fm"):format(
        pathSource or "?",#path,pathDist or 0) or "Scoutflies Probe: No path points"
    draw.text(label, 20, 20, 0xFF80FF60)
    local prev
    for _,p in ipairs(path) do
        local q = draw.world_to_screen(vector(p))
        if q then
            if prev then draw.line(prev.x,prev.y,q.x,q.y,0xFF80FF60) end
            draw.filled_rect(q.x - 3, q.y - 3, 6, 6, 0xFF00FFFF)
        end
        prev = q
    end
end)

