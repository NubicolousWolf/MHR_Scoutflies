-- Rise Scoutflies 1.0 | Sunbreak Steam 16.0.2.0 | REFramework 1.5.9.1
local file = "rise_scoutflies_config.json"
local defaults = {
    enabled=true, auto_target_when_unlocked=true, hide_near=true, hide_in_combat=true,
    hide_near_dist=18, combat_hide_dist=45, show_ribbon=true, show_flies=true,
    show_hud=true, theme=1, trail_length=35, fly_count=36, fly_speed=11.0,
    height_offset=1.1, hud_x=20, hud_y=20, min_cooldown=1.0,
    goal_requery_dist=15, off_path_dist=14, requery_interval=3.5, stale_grace_sec=6.0
}
local themes = {"MHW Green","Elder Cyan","Golden Amber"}
-- Low 24 bits are BBGGRR.
local palette = {
    {0x50FF94,0xBBFFDF}, {0xFFE845,0xFFFBC0}, {0x30B9FF,0xB6EEFF}
}
local min,max,sqrt,floor = math.min,math.max,math.sqrt,math.floor
local function clamp(v,a,b) return min(b,max(a,v)) end
local sliders = {
    {"trail_length","Trail length (m)",5,100,true},
    {"fly_count","Fly count",1,120,true},
    {"fly_speed","Fly speed (m/s)",1,30},
    {"height_offset","Height offset (m)",0,4},
    {"hide_near_dist","Hide near dist (m)",0,100,true},
    {"combat_hide_dist","Combat hide dist (m)",0,150,true},
    {"requery_interval","Requery interval (s)",1,30},
    {"hud_x","HUD X (px)",0,7680,true},
    {"hud_y","HUD Y (px)",0,4320,true}
}
local function config(data)
    local c = {}
    for k,v in pairs(defaults) do
        local x
        if type(data)=="table" then x=data[k] end
        c[k]=v
        if type(x)==type(v) and x==x then c[k]=x end
    end
    for _,s in ipairs(sliders) do
        local v=clamp(c[s[1]],s[3],s[4])
        c[s[1]]=s[5] and floor(v) or v
    end
    c.theme=floor(clamp(c.theme,1,3))
    c.min_cooldown=clamp(c.min_cooldown,0.25,30)
    c.goal_requery_dist=clamp(c.goal_requery_dist,1,200)
    c.off_path_dist=clamp(c.off_path_dist,1,200)
    c.stale_grace_sec=clamp(c.stale_grace_sec,0,60)
    return c
end
local loaded,data=pcall(json.load_file,file)
local cfg=config(loaded and data)
local saveError
local function save()
    local ok,result=pcall(json.dump_file,file,cfg)
    saveError=nil
    if not ok or result==false then saveError="Config save failed: "..tostring(result) end
end

local function point(v) return {x=v.x,y=v.y,z=v.z} end
local function vector(p) return Vector3f.new(p.x,p.y,p.z) end
local function lerp(a,b,t)
    return {x=a.x+(b.x-a.x)*t,y=a.y+(b.y-a.y)*t,z=a.z+(b.z-a.z)*t}
end
local function distance(a,b)
    local x,y,z=a.x-b.x,a.y-b.y,a.z-b.z
    return sqrt(x*x+y*y+z*z)
end
local function polyline()
    return {cumS={},totalLen=0}
end
local function append(line,p,threshold)
    local i=#line+1
    if i>1 then
        local d=distance(line[i-1],p)
        if d<=threshold then return end
        line.totalLen=line.totalLen+d
    end
    line[i],line.cumS[i]=p,line.totalLen
end
local function sample(line,s)
    local lo,hi=1,#line
    while hi-lo>1 do
        local mid=(lo+hi)//2
        if line.cumS[mid]<=s then lo=mid else hi=mid end
    end
    local len=line.cumS[hi]-line.cumS[lo]
    return lerp(line[lo],line[hi],clamp((s-line.cumS[lo])/len,0,1)),lo
end
local function project(line,p)
    local best,s=math.huge,0
    for i=1,#line-1 do
        local a,b=line[i],line[i+1]
        local x,y,z=b.x-a.x,b.y-a.y,b.z-a.z
        local u,v,w=p.x-a.x,p.y-a.y,p.z-a.z
        local t=clamp((u*x+v*y+w*z)/(x*x+y*y+z*z),0,1)
        u,v,w=u-t*x,v-t*y,w-t*z
        local d=u*u+v*v+w*w
        if d<best then
            best,s=d,line.cumS[i]+t*(line.cumS[i+1]-line.cumS[i])
        end
    end
    return s,sqrt(best)
end

local sceneKey,trialSurface,report,targetID,path,lastGoal,staleSince
local lastQuery,lastQueryMs,nextScan,retryAt=-math.huge,0,0,0
local switched,force=false,false
local state,mode,remaining,elevation="Waiting","-",nil,nil
local function forgetTarget()
    targetID,path,lastGoal,staleSince=nil,nil,nil,nil
    mode,remaining,elevation="-",nil,nil
    switched,force,retryAt=false,false,0
end
local function reset(reason)
    if sceneKey or targetID then forgetTarget() end
    sceneKey,trialSurface,nextScan=nil,nil,0
    state=reason
end
local function position(actor)
    local go=actor:call("get_GameObject")
    if not go then return end
    local tr=go:call("get_Transform")
    if tr then return point(tr:call("get_Position")) end
end
local function resolveTarget(quest,p)
    local camera=sdk.get_managed_singleton("snow.CameraManager")
    local tc=camera and camera:get_field("_RefTargetCameraManager")
    local locked=tc and tc:call("GetTargetEnemy")
    if locked and not locked:call("checkDie") then
        local q=position(locked)
        if q then return locked,q,"Lock" end
    end
    if not cfg.auto_target_when_unlocked then return end
    local manager=sdk.get_managed_singleton("snow.enemy.EnemyManager")
    if not manager then return end
    local best,goal,preferred,nearest=nil,nil,false,math.huge
    for i=0,manager:call("getBossEnemyCount")-1 do
        local em=manager:call("getBossEnemy(System.Int32)",i)
        if em and not em:call("checkDie") then
            local q=position(em)
            if q then
                local wanted=quest:call("isQuestTargetEnemy(snow.enemy.EnemyDef.EmTypes, System.Boolean)",
                                        em:call("get_EnemyType"),false)
                local d=distance(p,q)
                if (wanted and not preferred) or (wanted==preferred and d<nearest) then
                    best,goal,preferred,nearest=em,q,wanted,d
                end
            end
        end
    end
    if best then return best,goal,preferred and "Quest" or "Nearest" end
end

-- Only this query path touches navigation components. Keep one report for the script lifetime.
local function query(scene,p,q,now)
    if not trialSurface then
        nextScan=now+2
        local arr=scene:call("findComponents(System.Type)",sdk.typeof("snow.TrialNaviSignToTargetMonster"))
        local trial=arr and arr:get_elements()[1]
        trialSurface=trial and trial:get_field("_NaviSurface")
    end
    if not trialSurface or not trialSurface:call("hasValidMap")
       or tostring(trialSurface:call("get_MapName"))~="ot_navimesh" then
        trialSurface=nil
        return nil,"Waiting for Trial ot_navimesh"
    end
    if not report then
        local obj=assert(sdk.create_instance("via.navigation.PathQueryReport"),"Report unavailable")
        obj:add_ref()
        report=obj
    end
    local t=os.clock()
    local success=trialSurface:call("queryPathSync(via.vec3, via.vec3, via.navigation.PathQueryReport)",
                                    vector(p),vector(q),report)
    lastQueryMs=(os.clock()-t)*1000
    if not success or not report:call("get_Exist") then return nil,"No route" end
    local info=assert(report:call("get_PathInfo"),"Missing PathInfo")
    local line=polyline()
    line.distance=info:call("calcDistance()")
    local count=info:call("get_PathPointCount")
    assert(count<=10000,"Unexpected point count")
    for i=0,count-1 do
        local pt=info:call("getPathPointInfo(System.UInt32)",i)
        if not pt:get_field("IsSkiped") then append(line,point(pt:get_field("PortalPos")),0.15) end
    end
    if #line<2 then return nil,"No usable portals" end
    return line
end
local failure
local function update()
    if not cfg.enabled then return reset("Disabled") end
    local quest=sdk.get_managed_singleton("snow.QuestManager")
    if not quest or not quest:call("isActiveQuest") or quest:call("getStatus")~=2 then
        return reset("Waiting for quest play")
    end
    local map=sdk.get_managed_singleton("snow.QuestMapManager")
    if not map or map:call("get_IsMapSwitching") then return reset("Map switching") end
    local event=sdk.get_managed_singleton("snow.eventcut.EventManager")
    if not event or event:call("get_Playing") then return reset("Waiting for gameplay") end
    local sm=sdk.get_native_singleton("via.SceneManager")
    local scene=sm and sdk.call_native_func(sm,sdk.find_type_definition("via.SceneManager"),"get_CurrentScene")
    if not scene then return reset("Waiting for scene") end
    local key=tostring(scene:get_address()).."/"..tostring(map:call("get_CurrentMapNo"))
    if key~=sceneKey then
        reset("New scene")
        sceneKey=key
    end
    local pm=sdk.get_managed_singleton("snow.player.PlayerManager")
    local actor=pm and pm:call("findMasterPlayer")
    local p=actor and position(actor)
    if not p then forgetTarget() state="Waiting for player" return end
    local em,q,source=resolveTarget(quest,p)
    if not em then forgetTarget() state="No living target" return end
    local id=tostring(em:get_address())
    if id~=targetID then
        forgetTarget()
        targetID,switched=id,true
    end
    mode,elevation,remaining=source,q.y-p.y,nil
    local d=distance(p,q)
    if cfg.hide_near and d<=cfg.hide_near_dist then state="Near target" return end
    if cfg.hide_in_combat and d<=cfg.combat_hide_dist and em:call("get_IsCombatMode") then
        state="Combat" return
    end
    local now=os.clock()
    if staleSince and now-staleSince>=cfg.stale_grace_sec then path=nil end
    local s,dev=0,0
    if path then s,dev=project(path,p) end
    local dt=now-lastQuery
    local cooldown=switched and 0.25 or max(cfg.min_cooldown,lastQueryMs*0.025)
    local due=force or switched or not path or staleSince or dev>cfg.off_path_dist
              or distance(lastGoal,q)>cfg.goal_requery_dist or dt>=cfg.requery_interval
    if due and dt>=cooldown and now>=retryAt and (trialSurface or now>=nextScan) then
        lastQuery,lastGoal,switched,force=now,q,false,false
        local ok,line,reason=pcall(query,scene,p,q,now)
        if not ok then
            reason,line,trialSurface=tostring(line),nil,nil
        end
        if line then
            path,staleSince,retryAt=line,nil,0
            s=project(path,p)
        else
            failure=reason
            retryAt=os.clock()+1.5
            staleSince=staleSince or now
            if os.clock()-staleSince>=cfg.stale_grace_sec then path=nil end
        end
    end
    if not path then state=staleSince and failure or "Waiting for route" return end
    remaining=max(0,path.totalLen-s)
    state=staleSince and ("Stale: "..failure) or "Guiding"
    return p,s
end

-- Resample only the visible stretch, then cut corners once while retaining both ends.
local function slice(s)
    local first,last=s+1.4,min(path.totalLen,s+cfg.trail_length)
    if last-first<0.15 then return end
    local n=math.ceil((last-first)/1.5)
    local curve=polyline()
    local a=sample(path,first)
    a.y=a.y+cfg.height_offset
    append(curve,a,0)
    for i=1,n do
        local b=sample(path,first+(last-first)*i/n)
        b.y=b.y+cfg.height_offset
        append(curve,lerp(a,b,0.25),0.001)
        append(curve,lerp(a,b,0.75),0.001)
        a=b
    end
    append(curve,a,0.001)
    if curve.totalLen>0.1 then return curve end
end
local function tint(rgb,alpha)
    return rgb | (floor(clamp(alpha,0,255)) << 24)
end
local function fade(u)
    local a=min(1,u*9,(1-u)*5)
    return a*a*(3-2*a)
end
local function ribbon(line,color)
    local prev
    for i,p in ipairs(line) do
        local q=draw.world_to_screen(vector(p))
        if prev and q then
            local dx,dy=q.x-prev.x,q.y-prev.y
            if dx*dx+dy*dy<=360000 then
                local u=(line.cumS[i-1]+line.cumS[i])/(2*line.totalLen)
                draw.line(prev.x,prev.y,q.x,q.y,tint(color,130*fade(u)))
            end
        end
        prev=q
    end
end

local flow,clock=0,0
local function swarm(line,player,colors)
    local length=line.totalLen
    for i=1,cfg.fly_count do
        local phase=i*2.39996323
        local s=(flow+length*(i+0.29*math.sin(phase))/cfg.fly_count)%length
        local alpha=fade(s/length)*(0.86+0.14*math.sin(clock*5+phase))
        if alpha>0.015 then
            local p,j=sample(line,s)
            local a,b=line[j],line[j+1]
            local dx,dy,dz=b.x-a.x,b.y-a.y,b.z-a.z
            local len=line.cumS[j+1]-line.cumS[j]
            dx,dy,dz=dx/len,dy/len,dz/len
            -- Horizontal normal and tangent cross normal form a local swirl plane.
            local h=sqrt(dx*dx+dz*dz)
            local nx,nz=1,0
            if h>0.001 then nx,nz=dz/h,-dx/h end
            local angle=phase+clock*2.8+s*0.42
            local r=0.22+0.05*math.sin(phase*3)
            local u,v=r*math.cos(angle),r*math.sin(angle)
            p.x=p.x+nx*u+dy*nz*v
            p.y=p.y+h*v+0.085*math.sin(clock*3.4+phase)
            p.z=p.z+nz*u-dy*nx*v
            local q=draw.world_to_screen(vector(p))
            if q then
                local radius=clamp(22/(distance(player,p)+1),2,6)
                draw.filled_circle(q.x,q.y,radius*1.95,tint(colors[1],55*alpha),10)
                draw.filled_circle(q.x,q.y,radius*0.76,tint(colors[2],255*alpha),8)
                for k=1,2 do
                    local back=k*0.14
                    local spark=draw.world_to_screen(Vector3f.new(p.x-dx*back,p.y-dy*back,p.z-dz*back))
                    if spark then
                        draw.filled_circle(spark.x,spark.y,radius*(0.56-0.13*k),
                                           tint(colors[1],(230-65*k)*alpha),8)
                    end
                end
            end
        end
    end
end
local function render(p,s,dt)
    local colors=palette[cfg.theme]
    clock=clock+dt
    flow=flow+dt*cfg.fly_speed
    if cfg.show_hud then
        local text=("Scoutflies: %.0fm (%+.0fm)%s"):format(remaining,elevation,staleSince and " (stale)" or "")
        draw.text(text,cfg.hud_x+1,cfg.hud_y+1,0xCC101010)
        draw.text(text,cfg.hud_x,cfg.hud_y,tint(colors[2],255))
    end
    if not (cfg.show_ribbon or cfg.show_flies) then return end
    local line=slice(s)
    if not line then return end
    if cfg.show_ribbon then ribbon(line,colors[1]) end
    if cfg.show_flies then swarm(line,p,colors) end
end

local previous=os.clock()
re.on_frame(function()
    local now=os.clock()
    local dt=clamp(now-previous,0,0.1)
    previous=now
    local ok,p,s=pcall(update)
    if not ok then
        reset("Update error: "..tostring(p))
    elseif p then
        local drawn,err=pcall(render,p,s,dt)
        if not drawn then state="Draw error: "..tostring(err) end
    end
end)

local switches={
    {"enabled","Enabled"},
    {"auto_target_when_unlocked","Auto target when unlocked"},
    {"hide_near","Hide near target"},
    {"hide_in_combat","Hide in combat"},
    {"show_ribbon","Show ribbon"},
    {"show_flies","Show scoutflies"},
    {"show_hud","Show distance HUD"}
}
re.on_draw_ui(function()
    if not imgui.tree_node("Rise Scoutflies") then return end
    local left=remaining and ("%.0fm"):format(remaining) or "--"
    local height=elevation and ("%+.0fm"):format(elevation) or "--"
    imgui.text(("v1.0 | %s | %s (%s) | %.2f ms | %s"):format(mode,left,height,lastQueryMs,state))
    if saveError then imgui.text_colored(saveError,0xFF6080FF) end
    local dirty=false
    for _,item in ipairs(switches) do
        local changed,value=imgui.checkbox(item[2],cfg[item[1]])
        if changed then
            cfg[item[1]]=value
            dirty=true
        end
    end
    local changed,theme=imgui.combo("Color theme",cfg.theme,themes)
    if changed then cfg.theme=clamp(theme,1,3) dirty=true end
    for _,item in ipairs(sliders) do
        local slider=item[5] and imgui.slider_int or imgui.slider_float
        local edit,value=slider(item[2],cfg[item[1]],item[3],item[4])
        if edit then cfg[item[1]]=value dirty=true end
    end
    if imgui.button("Force Refresh") then force=true end
    imgui.same_line()
    if imgui.button("Reset Defaults") then
        cfg=config()
        dirty,force=true,true
    end
    if dirty then
        if not cfg.enabled then reset("Disabled") end
        save()
    end
    imgui.tree_pop()
end)
