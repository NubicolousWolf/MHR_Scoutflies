-- Rise Scoutflies 1.2 | Sunbreak Steam 16.0.2.0 | REFramework 1.5.9.1
local file = "rise_scoutflies_config.json"
local defaults = {
    cfg_version=3, density_preset=2, dynamic_length=true, stardust_count=140, show_pollen=true,
    show_streaks=true, combat_scatter=true, corner_vanguard=true,
    enabled=true, auto_target_when_unlocked=true, hide_near=false, hide_in_combat=true,
    hide_near_dist=8, combat_hide_dist=45, show_ribbon=false, show_flies=true,
    show_hud=false, theme=1, trail_length=40, fly_count=40, fly_speed=11.0,
    height_offset=1.1, hud_x=20, hud_y=20, min_cooldown=1.0,
    goal_requery_dist=15, off_path_dist=14, requery_interval=3.5, stale_grace_sec=6.0
}
local themes = {"MHW Green","Elder Cyan","Golden Amber"}
-- Low 24 bits are BBGGRR.
local palette = {
    {0x20F080,0x40FFD4,0x75FFDC,0xEEFFFF},
    {0xFFCE49,0xFFEE94,0xFFFBA5,0xFFFCE4},
    {0x26A2FF,0x70DFFF,0x87EDFF,0xCEFAFF}
}
local presets={"Light (28+80)","Standard (40+140)","High (48+200)"}
local counts={{28,80},{40,140},{48,200}}
local min,max,sqrt,floor = math.min,math.max,math.sqrt,math.floor
local function clamp(v,a,b) return min(b,max(a,v)) end
local sliders = {
    {"trail_length","Max trail length (m)",10,40,true},
    {"fly_count","Fly count",6,64,true},
    {"stardust_count","Stardust count",0,220,true},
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
    c.density_preset=floor(clamp(c.density_preset,1,3))
    c.theme=floor(clamp(c.theme,1,3))
    c.min_cooldown=clamp(c.min_cooldown,0.25,30)
    c.goal_requery_dist=clamp(c.goal_requery_dist,1,200)
    c.off_path_dist=clamp(c.off_path_dist,1,200)
    c.stale_grace_sec=clamp(c.stale_grace_sec,0,60)
    return c
end
local loaded,data=pcall(json.load_file,file)
local migrate=loaded and type(data)=="table" and data.cfg_version~=3
if migrate then
    data={enabled=data.enabled,theme=data.theme,auto_target_when_unlocked=data.auto_target_when_unlocked,
          hide_in_combat=data.hide_in_combat,show_ribbon=data.show_ribbon,show_hud=data.show_hud,
          show_streaks=data.show_streaks,combat_scatter=data.combat_scatter,
          corner_vanguard=data.corner_vanguard,dynamic_length=data.dynamic_length}
end
local cfg=config(loaded and data)
local saveError
local function save()
    local ok,result=pcall(json.dump_file,file,cfg)
    saveError=nil
    if not ok or result==false then saveError="Config save failed: "..tostring(result) end
end

if migrate then save() end

local function point(v) return {x=v.x,y=v.y,z=v.z} end
local function vector(p) return Vector3f.new(p.x,p.y,p.z) end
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
local function sample(line,s,out)
    local lo,hi=1,#line
    while hi-lo>1 do
        local mid=(lo+hi)//2
        if line.cumS[mid]<=s then lo=mid else hi=mid end
    end
    local len=line.cumS[hi]-line.cumS[lo]
    local t=clamp((s-line.cumS[lo])/len,0,1)
    local a,b=line[lo],line[hi]
    out.x,out.y,out.z=a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t,a.z+(b.z-a.z)*t
    return (b.x-a.x)/len,(b.z-a.z)/len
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

local sin,cos,exp=math.sin,math.cos,math.exp
local function smooth(x)
    x=clamp(x,0,1)
    return x*x*(3-2*x)
end
local flies,pollen={},{}
local flyScreen,dustScreen={},{}
for i=1,64 do
    flyScreen[i]={}
    local h={}
    for j=1,6 do h[j]={time=-math.huge} end
    flies[i]={history=h,phase=i*2.399963,frequency=3.4+1.6*sin(i*7),visibility=1}
end
for i=1,220 do
    pollen[i]={alive=false,visibility=1}
    dustScreen[i]={}
end
local arrival,leadDist,activeFlies,activeDust=false,0,0,0
local focus,body,burstOrigin={},{},{}
local focusReady=false
local expression,since="DORMANT",0
local speed,span,tracked=0,13,false
local previousPlayer,camera,playerPos,bossPos,goalPos={},{},{},{},{}
local anchor,heldAt,combatSince,inCombat=nil,0,nil,false
local sideX,sideZ=0,0
local function clearSwarm()
    expression,anchor,sideX,sideZ="DORMANT",nil,0,0
    focusReady,leadDist,activeFlies,activeDust=false,0,0,0
    for _,f in ipairs(flies) do f.active,f.progress=false,nil end
    for _,v in ipairs(pollen) do v.alive=false end
end
local function copy(dst,src)
    dst.x,dst.y,dst.z=src.x,src.y,src.z
    return dst
end
local function track(p,dt)
    local step=tracked and distance(p,previousPlayer) or 0
    copy(previousPlayer,p)
    tracked=true
    if step>25 then speed,span=0,13 return true end
    if dt>0 then speed=speed+(min(40,step/dt)-speed)*(1-exp(-5*dt)) end
    local desired=cfg.dynamic_length and clamp(13+speed*1.6,10,40) or cfg.trail_length
    span=min(cfg.trail_length,span+(desired-span)*(1-exp(-4*dt)))
end

-- Cache curvature once per successful query, independent of portal density.
local left,center,right={},{},{}
local function corners(line)
    local list={}
    line.corners=list
    for s=3,line.totalLen-3,1 do
        sample(line,s-3,left)
        sample(line,s,center)
        sample(line,s+3,right)
        local ax,az=center.x-left.x,center.z-left.z
        local bx,bz=right.x-center.x,right.z-center.z
        local a,b=sqrt(ax*ax+az*az),sqrt(bx*bx+bz*bz)
        local yaw=0
        if a*b>0.001 then yaw=math.acos(clamp((ax*bx+az*bz)/(a*b),-1,1)) end
        local pitch=math.abs(math.atan(right.y-center.y,b)-math.atan(center.y-left.y,a))
        local score=max(math.deg(yaw)/35,math.deg(pitch)/20)
        if score>=1 then
            local prev=list[#list]
            local merge=prev and s-prev.s<=6
            if not merge or score>prev.score then
                local c=copy({s=s,score=score,dx=bx/max(b,0.001),dz=bz/max(b,0.001)},center)
                list[merge and #list or #list+1]=c
            end
        end
    end
end
local function chooseCorner(line,s,now)
    if not cfg.corner_vanguard then anchor=nil return end
    local first,match,best=nil,nil,4
    for _,c in ipairs(line.corners) do
        if c.s>s+span+3 then break end
        if c.s>s+2.5 then
            if c.s<=s+span then first=first or c end
            if anchor and c.dx*anchor.dx+c.dz*anchor.dz>0.45 then
                local d=distance(c,anchor)
                if d<best then best,match=d,c end
            end
        end
    end
    if match and (now-heldAt<0.6 or not first or first.s>=match.s-3) then
        anchor=match
    elseif anchor and now-heldAt<0.6 and anchor.s>s+2.5 and anchor.s<=s+span+3 then
        return
    else
        anchor,heldAt=first,now
    end
end

local sceneKey,trialSurface,report,targetID,path,lastGoal,staleSince
local lastQuery,lastQueryMs,nextScan,retryAt=-math.huge,0,0,0
local switched,force=false,false
local state,mode,remaining,elevation="Waiting","-",nil,nil
local function forgetTarget()
    clearSwarm()
    arrival=false
    combatSince,inCombat=nil,false
    targetID,path,lastGoal,staleSince=nil,nil,nil,nil
    mode,remaining,elevation="-",nil,nil
    switched,force,retryAt=false,false,0
end
local function reset(reason)
    if sceneKey or targetID then forgetTarget() end
    tracked,speed,span=false,0,13
    sceneKey,trialSurface,nextScan=nil,nil,0
    state=reason
end
local function position(actor,out)
    local go=actor:call("get_GameObject")
    if not go then return end
    local tr=go:call("get_Transform")
    if tr then return copy(out,tr:call("get_Position")) end
end
local function resolveTarget(quest,p)
    local camera=sdk.get_managed_singleton("snow.CameraManager")
    local tc=camera and camera:get_field("_RefTargetCameraManager")
    local locked=tc and tc:call("GetTargetEnemy")
    if locked and not locked:call("checkDie") then
        local q=position(locked,goalPos)
        if q then return locked,q,"Lock" end
    end
    if not cfg.auto_target_when_unlocked then return end
    local manager=sdk.get_managed_singleton("snow.enemy.EnemyManager")
    if not manager then return end
    local best,goal,preferred,nearest=nil,nil,false,math.huge
    for i=0,manager:call("getBossEnemyCount")-1 do
        local em=manager:call("getBossEnemy(System.Int32)",i)
        if em and not em:call("checkDie") then
            local q=position(em,bossPos)
            if q then
                local wanted=quest:call("isQuestTargetEnemy(snow.enemy.EnemyDef.EmTypes, System.Boolean)",
                                        em:call("get_EnemyType"),false)
                local d=distance(p,q)
                if (wanted and not preferred) or (wanted==preferred and d<nearest) then
                    best,goal,preferred,nearest=em,copy(goalPos,q),wanted,d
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
    corners(line)
    return line
end
local failure
local function update(frameDt)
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
    local p=actor and position(actor,playerPos)
    if not p then forgetTarget() state="Waiting for player" return end
    if track(p,frameDt) then forgetTarget() end
    local em,q,source=resolveTarget(quest,p)
    if not em then forgetTarget() state="No living target" return end
    local id=tostring(em:get_address())
    if id~=targetID then
        forgetTarget()
        targetID,switched=id,true
    end
    mode,elevation,remaining=source,q.y-p.y,nil
    local d=distance(p,q)
    local now=os.clock()
    arrival=false
    local fighting=em:call("get_IsCombatMode")
    if cfg.hide_in_combat and fighting then
        combatSince=combatSince or now
        if d>cfg.combat_hide_dist+8 then inCombat=false
        elseif d<=cfg.combat_hide_dist and now-combatSince>=0.2 then inCombat=true end
    else
        combatSince,inCombat=nil,false
    end
    if inCombat then state="Combat" return p,nil,"combat" end
    if cfg.hide_near and d<=cfg.hide_near_dist then state="Near target" return p,nil,"near" end
    -- Only a previously reached route on this floor can survive a short-range query failure.
    local close=not cfg.hide_near and not fighting and d<=10 and math.abs(q.y-p.y)<=4.5
    local keepClose=close and path and path.closeRoute and distance(path[#path],q)<=10
    if staleSince and not keepClose and now-staleSince>=cfg.stale_grace_sec then path=nil end
    local s,dev=0,0
    if path then s,dev=project(path,p) end
    local dt=now-lastQuery
    local cooldown=switched and 0.25 or max(cfg.min_cooldown,lastQueryMs*0.025)
    local due=force or switched or not path or staleSince or dev>cfg.off_path_dist
              or distance(lastGoal,q)>cfg.goal_requery_dist or dt>=cfg.requery_interval
    if due and dt>=cooldown and now>=retryAt and (trialSurface or now>=nextScan) then
        lastQuery,lastGoal,switched,force=now,point(q),false,false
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
            if not keepClose and os.clock()-staleSince>=cfg.stale_grace_sec then path=nil end
        end
    end
    if not path then state=staleSince and failure or "Waiting for route" return p,nil,"expired" end
    remaining=max(0,path.totalLen-s)
    if not staleSince then
        path.closeRoute=remaining<=15 and distance(path[#path],q)<=10 and distance(p,q)<=15
    end
    arrival=close and path.closeRoute and (not staleSince or keepClose)
    if arrival then copy(body,q) body.y=body.y+1.3 end
    state=staleSince and ("Stale: "..failure) or "Guiding"
    return p,s
end

local function cameraPosition()
    local cam=sdk.get_primary_camera()
    return cam and position(cam,camera)
end
local function tint(rgb,a)
    return rgb | (floor(clamp(a,0,255)) << 24)
end
local function mix(a,b,t)
    if t<=0 then return a end
    if t>=1 then return b end
    local col=0
    for shift=0,16,8 do
        col=col | (floor(((a>>shift)&255)*(1-t)+((b>>shift)&255)*t)<<shift)
    end
    return col
end
local function attenuation(d)
    return smooth((d-0.35)/1.25)*(1-smooth((d-40)/18))
end
local function history(f,now)
    if now-f.stamp<0.025 then return end
    f.head=f.head%6+1
    f.stamp=now
    copy(f.history[f.head],f).time=now
end
local function spring(x,v,goal,k,dt,e)
    local delta=x-goal
    local b=v+k*delta
    return goal+(delta+b*dt)*e,(v-k*b*dt)*e
end
local function spawn(f,x,y,z,delay,now)
    f.active,f.born,f.fade=true,now+delay,0
    f.x,f.y,f.z=x,y,z
    f.vx,f.vy,f.vz=0,0,0
    f.head,f.stamp=0,-math.huge
    for j=1,6 do f.history[j].time=-math.huge end
end
local aim,waist={},{}
local function prepare(p,s,dt,now)
    chooseCorner(path,s,now)
    leadDist=min(span,remaining,clamp(12+speed*0.75,12,24))
    if anchor and anchor.s-s>2.5 and anchor.s-s<leadDist then
        leadDist=anchor.s-s-1.5
    else anchor=nil end
    sample(path,s+leadDist,aim)
    aim.y=aim.y+cfg.height_offset
    if arrival then copy(aim,body) end
    local blend=focusReady and 1-exp(-12*dt) or 1
    if not focusReady then copy(focus,aim) focusReady=true end
    focus.x=focus.x+(aim.x-focus.x)*blend
    focus.y=focus.y+(aim.y-focus.y)*blend
    focus.z=focus.z+(aim.z-focus.z)*blend
    local dx,dz=sample(path,s,aim)
    local len=sqrt(dx*dx+dz*dz)
    if len>0.001 then
        local x,z=dz/len,-dx/len
        if sideX==0 and sideZ==0 then sideX,sideZ=x,z end
        local k=1-exp(-6*dt)
        sideX,sideZ=sideX+(x-sideX)*k,sideZ+(z-sideZ)*k
    end
    waist.x,waist.y,waist.z=p.x+sideX*0.34,p.y+0.95,p.z+sideZ*0.34
end
local function steer(f,i,s,dt,now,near,guides)
    local a=f.phase
    local angle=now*(1.5+0.35*sin(a))+a
    local x,y,z,delay,k
    local reach=leadDist
    if i<=near then
        x=waist.x+0.36*cos(angle)+sideX*0.12
        y=waist.y+0.24*sin(angle*1.4)
        z=waist.z+0.36*sin(angle)
        delay,k=0.12*i/near,16
    else
        local offset,width
        if i<=near+guides then
            -- Four loose packets. Slow down near the front, then fade before recycling.
            local j=i-near-1
            if f.progress==nil then f.progress=((j%4)+0.23+0.17*sin(a*3))/4 end
            local surge=max(0,sin(now*1.9+j%4))^4
            local rate=cfg.fly_speed*(arrival and 0.3 or 1)*(0.36+0.12*sin(a)+0.52*surge)
            f.progress=f.progress+dt*rate/max(6,reach)*(0.4+0.6*clamp(speed/7,0,1))
            if f.progress>=1 then
                f.progress=f.progress%1
                f.active=false
            end
            offset=reach*(0.06+0.92*f.progress)
            width=0.42+0.19*cos(a*5)
            delay,k=0.09+0.36*f.progress,11+3*sin(a)
            local dx,dz=sample(path,s+offset,aim)
            if arrival then
                local t=f.progress
                aim.x=waist.x+(focus.x-waist.x)*t
                aim.y=waist.y+(focus.y-waist.y)*t-cfg.height_offset
                aim.z=waist.z+(focus.z-waist.z)*t
            end
            x=aim.x+width*(dz*cos(angle)+0.4*sin(angle))
            y=aim.y+cfg.height_offset+0.37*sin(angle*1.3)
            z=aim.z+width*(-dx*cos(angle)+0.4*cos(angle))
        else
            local r=arrival and 1.7+0.5*sin(a) or 0.5+0.15*sin(a)
            x=focus.x+r*cos(angle)
            y=focus.y+r*0.61*sin(angle*1.3)
            z=focus.z+r*sin(angle)
            delay,k=0.36+0.09*cos(a),13
        end
    end
    if not f.active then
        if i<=near then spawn(f,waist.x,waist.y,waist.z,delay,now)
        else spawn(f,x,y,z,expression=="EMERGING" and delay or 0,now) end
    end
    f.fade=smooth((now-f.born)/0.28)
    if i>near and i<=near+guides then
        f.fade=f.fade*smooth((1-f.progress)*9)
        if distance(f,waist)<1.2 then k=k+8 end
    end
    local e=exp(-k*dt)
    f.x,f.vx=spring(f.x,f.vx,x,k,dt,e)
    f.y,f.vy=spring(f.y,f.vy,y,k,dt,e)
    f.z,f.vz=spring(f.z,f.vz,z,k,dt,e)
end

local function transition(reason,now)
    if expression=="SCATTERING" then
        if now-since<0.65 then return end
        clearSwarm()
    elseif expression=="FADING" and now-since>=0.56 then
        clearSwarm()
    end
    if reason then
        anchor=nil
        if expression=="GUIDING" or expression=="EMERGING" then
            local scatter=reason=="combat" and cfg.combat_scatter
            expression,since=scatter and "SCATTERING" or "FADING",now
            if scatter then
                copy(burstOrigin,playerPos)
                burstOrigin.y=burstOrigin.y+1.15
                for i=1,48 do pollen[i].burst=false end
            end
            for _,f in ipairs(flies) do
                f.burst=false
                f.vx,f.vy,f.vz=0,0,0
            end
        end
    elseif expression=="DORMANT" then
        expression,since="EMERGING",now
    elseif expression=="FADING" then
        expression,since="GUIDING",now
    elseif expression=="EMERGING" and now-since>=0.85 then
        expression,since="GUIDING",now
    end
end
local function scatter(f,age,dt)
    if age<0.08 then return end
    if not f.burst then
        f.burst=true
        local a=f.phase
        local impulse=4+2*sin(7*a)
        f.vx,f.vy,f.vz=impulse*cos(a),2.6+1.6*sin(3*a),impulse*sin(a)
    end
    local e=exp(-6*dt)
    local step=(1-e)/6
    f.x,f.y,f.z=f.x+f.vx*step,f.y+f.vy*step,f.z+f.vz*step
    f.vx,f.vy,f.vz=f.vx*e,f.vy*e,f.vz*e
end
local function ribbon(s,color)
    local prev
    local length=min(span,path.totalLen-s)
    for offset=1.4,length,1.5 do
        sample(path,s+offset,aim)
        aim.y=aim.y+cfg.height_offset
        local q=draw.world_to_screen(vector(aim))
        if prev and q then
            local dx,dy=q.x-prev.x,q.y-prev.y
            if dx*dx+dy*dy<=360000 then
                draw.line(prev.x,prev.y,q.x,q.y,tint(color,105*smooth((length-offset)/5)))
            end
        end
        prev=q
    end
end
-- Stratify births by arc length. Only the head sparks move with the focus.
local function birth(v,i,river,head,s,now,first)
    local rand=math.random
    v.alive,v.phase,v.freq=true,rand()*6.283,5+rand()*6
    v.life=0.6+rand()*0.9
    v.born=now-(first and rand()*v.life or 0)
    v.size=rand()
    v.vx,v.vy,v.vz=rand()*0.22-0.11,rand()*0.15,rand()*0.22-0.11
    if i<=river then
        local u=(i-1+rand())/river
        local reach=min(remaining,span)
        local offset
        if u<0.82 and not arrival then offset=leadDist*u/0.82
        elseif reach>leadDist+1 and not arrival then offset=leadDist+(reach-leadDist)*(u-0.82)/0.18
        else offset=leadDist*u end
        local dx,dz=sample(path,s+offset,v)
        v.y=v.y+cfg.height_offset
        if arrival then
            v.x=waist.x+(focus.x-waist.x)*u
            v.y=waist.y+(focus.y-waist.y)*u
            v.z=waist.z+(focus.z-waist.z)*u
        end
        local cross=rand()+rand()-1
        v.x,v.z=v.x+dz*cross,v.z-dx*cross
        v.y=v.y+0.55*(rand()+rand()-1)
        v.arc=s+offset
        v.vx,v.vz=v.vx+dx*0.52,v.vz+dz*0.52
    elseif i<=river+head then
        v.radius=rand()
        v.pitch=rand()*1.4-0.7
    else
        local f=flies[rand(cfg.fly_count)]
        copy(v,f.active and f or waist)
        v.vy=0.14+rand()*0.23
        v.life=v.life*(1-0.44*clamp(speed/16,0,1))
    end
end
local function drift(v,i,river,head,s,now,dt)
    local behind=i<=river and v.alive and (v.arc<s-0.65 or v.arc>s+span+3)
    if not v.alive or behind or now-v.born>=v.life then
        birth(v,i,river,head,s,now,not v.alive)
    end
    local u=(now-v.born)/v.life
    if i>river and i<=river+head then
        local a=v.phase+u*1.35
        local radius=arrival and 1.2+v.radius or 0.35+0.4*v.radius
        v.x=focus.x+radius*cos(a)
        v.y=focus.y+radius*(v.pitch+0.13*sin(2*a))
        v.z=focus.z+radius*sin(a)
    else
        v.x,v.y,v.z=v.x+v.vx*dt,v.y+v.vy*dt,v.z+v.vz*dt
    end
    v.blink=0.5+0.5*sin(now*v.freq+v.phase)
    v.fade=smooth(u*15)*smooth((1-u)*10)
end

-- The combat pulse reuses 48 dust slots. Analytic drag makes its range frame-rate independent.
local function burstStar(v,i,age,p)
    local t=age-0.05-0.13*((i*17)%48)/47
    if t<0 then return false end
    if not v.burst then
        local angle=i*2.399963
        local radius=0.85+0.35*sin(i*7)
        local dy=0.48*sin(i*11)
        v.burst=true
        v.ox,v.oy,v.oz=radius*cos(angle),radius*dy,radius*sin(angle)
        local velocity=5*(1.9+0.85*cos(i*3))
        v.vx,v.vy,v.vz=velocity*cos(angle),velocity*dy,velocity*sin(angle)
    end
    local k=(1-exp(-5*t))/5
    v.x=burstOrigin.x+v.ox+v.vx*k
    v.y=max(p.y+0.35,burstOrigin.y+v.oy+v.vy*k)
    v.z=burstOrigin.z+v.oz+v.vz*k
    v.fade=smooth(t/0.03)*(1-smooth((age-0.42)/0.23))
    return true
end

local function cache(out,v,opacity)
    out.alpha=0
    local d=distance(camera,v)
    local alpha=opacity*v.fade*v.visibility*attenuation(d)
    if alpha<0.01 then return end
    local q=draw.world_to_screen(vector(v))
    if not q then return end
    out.x,out.y,out.d,out.alpha=q.x,q.y,d,alpha
end
local function streak(f,q,now,color,budget)
    if q.d>=22 or f.vx*f.vx+f.vy*f.vy+f.vz*f.vz<=42.25 then return budget end
    local x,y,prev,world,pixels=q.x,q.y,f,0.9,36
    local used=0
    for j=0,5 do
        local h=f.history[(f.head-j-1)%6+1]
        local age=now-h.time
        if age>0.08 then break end
        if age>=0.04 then
            local endpoint=draw.world_to_screen(vector(h))
            if not endpoint then break end
            local dx,dy=endpoint.x-x,endpoint.y-y
            local len,px=distance(prev,h),sqrt(dx*dx+dy*dy)
            local k=min(1,world/max(0.001,len),pixels/max(0.001,px))
            draw.line(x,y,x+dx*k,y+dy*k,tint(color,q.alpha*(used==0 and 60 or 25)))
            used,budget=used+1,budget-1
            if used>=2 or budget==0 or k<1 then break end
            prev,x,y,world,pixels=h,endpoint.x,endpoint.y,world-len,pixels-px
        end
    end
    return budget
end
local function layers(now,n,near,guides,count,outer,mid,dust,core,bursting)
    -- Ambient glows and tails first. No additional projection for lead glows.
    local budget,glows=16,0
    for i=near+1,n do
        local q=flyScreen[i]
        if q.alpha>0 then
            if i>near+guides and glows<6 then
                draw.filled_circle(q.x,q.y,clamp(q.r*6,8,18),tint(outer,q.alpha*(12+10*q.light)),10)
                glows=glows+1
            end
            if cfg.show_streaks and budget>0 and not bursting then
                budget=streak(flies[i],q,now,mid,budget)
            end
        end
    end
    -- All translucent halos precede the luminous points.
    for i=1,n do
        local q=flyScreen[i]
        if q.alpha>0 then
            draw.filled_circle(q.x,q.y,q.r*1.9,tint(mid,q.alpha*(95+50*q.light)),8)
        end
    end
    for i=1,count do
        local q=dustScreen[i]
        if q.alpha>0 then
            if bursting then
                draw.filled_circle(q.x,q.y,q.r*2.1,tint(0x4466FF,170*q.alpha),8)
            else
                draw.filled_rect(q.x-q.r/2,q.y-q.r/2,q.r,q.r,tint(dust,q.alpha*(145+90*q.light)))
            end
        end
    end
    -- Cores last, so ordinary alpha blending cannot wash out their highlights.
    if bursting then
        for i=1,count do
            local q=dustScreen[i]
            if q.alpha>0 then draw.filled_circle(q.x,q.y,q.r,tint(0xCCD8FF,255*q.alpha),6) end
        end
    end
    for i=1,n do
        local q=flyScreen[i]
        if q.alpha>0 then
            draw.filled_circle(q.x,q.y,q.r*0.78,tint(core,q.alpha*(235+20*q.light)),6)
        end
    end
end
local function render(p,s,reason,dt,now)
    transition(reason,now)
    if expression=="DORMANT" then return end
    local age=now-since
    local bursting=expression=="SCATTERING"
    local guiding=expression=="GUIDING" or expression=="EMERGING"
    local alert=bursting and smooth(age/0.08) or 0
    local opacity=1
    if bursting then opacity=1-smooth((age-0.18)/0.24)
    elseif not guiding then opacity=1-smooth(age/0.56) end
    local colors=palette[cfg.theme]
    local outer=mix(colors[1],0x4466FF,alert)
    local mid=mix(colors[2],0x4466FF,alert)
    local core=mix(colors[4],0xCCD8FF,alert)
    if guiding then
        prepare(p,s,dt,now)
        if cfg.show_hud then
            local text=("Scoutflies: %.0fm (%+.0fm)%s"):format(remaining,elevation,staleSince and " (stale)" or "")
            draw.text(text,cfg.hud_x+1,cfg.hud_y+1,0xCC101010)
            draw.text(text,cfg.hud_x,cfg.hud_y,tint(core,255))
        end
        if cfg.show_ribbon then ribbon(s,outer) end
    end
    local ok,cam=pcall(cameraPosition)
    if not ok or not cam then camera.x,camera.y,camera.z=p.x,p.y+1.6,p.z end
    local n=cfg.fly_count
    local near,guides=floor(n*0.15+0.5),floor(n*0.55+0.5)
    activeFlies,activeDust=0,0
    for i=1,n do
        local f,q=flies[i],flyScreen[i]
        q.alpha=0
        if guiding then steer(f,i,s,dt,now,near,guides)
        elseif bursting and f.active then scatter(f,age,dt) end
        if f.active and cfg.show_flies then
            f.blink=0.89+0.11*sin(now*f.frequency+f.phase)
            history(f,now)
            cache(q,f,opacity)
            if q.alpha>0 then
                q.light=(f.blink-0.78)/0.22
                q.r=clamp(29/(q.d+2),1.85,4.6)*(0.84+0.16*f.blink)
                activeFlies=activeFlies+1
            end
        end
    end
    local count=cfg.show_pollen and cfg.stardust_count or 0
    if bursting then count=(cfg.show_flies or cfg.show_pollen) and 48 or 0 end
    local head=floor(count*0.23+0.5)
    local river=count-head-floor(count*0.083+0.5)
    local dustOpacity=expression=="EMERGING" and smooth(age/0.48) or opacity
    for i=1,count do
        local v,q=pollen[i],dustScreen[i]
        q.alpha=0
        if bursting then
            if burstStar(v,i,age,p) then
                cache(q,v,1)
                if q.alpha>0 then q.r=clamp(15/(q.d+1),1.5,3.3) end
            end
        else
            if guiding then drift(v,i,river,head,s,now,dt) end
            if v.alive then
                cache(q,v,dustOpacity)
                if q.alpha>0 then
                    q.light=v.blink
                    q.r=1+v.size+(1-smooth((q.d-8)/16))
                end
            end
        end
        if q.alpha>0 then activeDust=activeDust+1 end
    end
    layers(now,n,near,guides,count,outer,mid,colors[3],core,bursting)
end

local previous=os.clock()
re.on_frame(function()
    local now=os.clock()
    local dt=max(0,now-previous)
    previous=now
    local ok,p,s,reason=pcall(update,dt)
    if not ok then
        reset("Update error: "..tostring(p))
    elseif p then
        local drawn,err=pcall(render,p,s,reason,min(dt,0.1),now)
        if not drawn then state="Draw error: "..tostring(err) end
    end
end)

local switches={
    {"enabled","Enabled"},
    {"auto_target_when_unlocked","Auto target when unlocked"},
    {"hide_near","Hide near target"},
    {"hide_in_combat","Hide in combat"},
    {"dynamic_length","Dynamic trail length"},
    {"corner_vanguard","Gather at corners"},
    {"combat_scatter","Combat alert scatter"},
    {"show_pollen","Show stardust and pollen"},
    {"show_streaks","Show micro-streaks"},
    {"show_ribbon","Show ribbon"},
    {"show_flies","Show scoutflies"},
    {"show_hud","Show distance HUD"}
}
re.on_draw_ui(function()
    if not imgui.tree_node("Rise Scoutflies") then return end
    local left=remaining and ("%.0fm"):format(remaining) or "--"
    local height=elevation and ("%+.0fm"):format(elevation) or "--"
    imgui.text(("v1.2 | %s%s | %s | %s (%s)"):format(expression,arrival and expression=="GUIDING" and " / ARRIVAL" or "",mode,left,height))
    imgui.text(("%.1f m/s | %.1fm trail | Corner %s | %.2f ms"):format(
        speed,span,anchor and "active" or "--",lastQueryMs))
    imgui.text(("Visible %d flies + %d stars | Lead %.1fm"):format(activeFlies,activeDust,leadDist))
    imgui.text(state)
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
    local selected,preset=imgui.combo("Density preset",cfg.density_preset,presets)
    if selected then
        preset=clamp(preset,1,3)
        cfg.density_preset=preset
        cfg.fly_count,cfg.stardust_count=counts[preset][1],counts[preset][2]
        clearSwarm()
        dirty=true
    end
    for _,item in ipairs(sliders) do
        local slider=item[5] and imgui.slider_int or imgui.slider_float
        local edit,value=slider(item[2],cfg[item[1]],item[3],item[4])
        if edit then
            if (item[1]=="fly_count" or item[1]=="stardust_count") and cfg[item[1]]~=value then clearSwarm() end
            cfg[item[1]]=value
            dirty=true
        end
    end
    if imgui.button("Force Refresh") then force=true end
    imgui.same_line()
    if imgui.button("Reset Defaults") then
        clearSwarm()
        cfg=config()
        dirty,force=true,true
    end
    if dirty then
        if not cfg.enabled then reset("Disabled") end
        save()
    end
    imgui.tree_pop()
end)
