

if not game:IsLoaded() then game.Loaded:Wait() end

-- ─── EXECUTOR COMPAT ─────────────────────────────────────
local _fcap =
    (type(setfpscap) == "function" and setfpscap) or
    (type(syn)    == "table" and type(syn.set_fps_cap)    == "function" and syn.set_fps_cap) or
    (type(fluxus) == "table" and type(fluxus.set_fps_cap) == "function" and fluxus.set_fps_cap) or nil
local _sethz =
    (type(sethz)         == "function" and sethz) or
    (type(setphysicsfps) == "function" and setphysicsfps) or nil
local function FCAP(n) if _fcap  then pcall(_fcap,  n) end end
local function SHZ(n)  if _sethz then pcall(_sethz, n) end end

-- ─── CONFIG  (all features OFF on load) ─────────────────
local CFG = {
    TB_Enabled  = false, TB_FastClick = false, TB_RapidFire = false,
    TB_Delay    = 0.15,  TB_WallCheck = false, TB_KOCheck   = false,
    TB_Dead     = false, TB_FF        = false, TB_Knife     = false,
    AB_Enabled  = false, AB_Locking   = false,
    AB_Wall     = false, AB_Smoothing = 0.02,  AB_FOV       = 200,
    AB_Key      = Enum.KeyCode.E,
    FPSBoost    = false,
    UnlimJump   = false,
    NoBulletDly = false,
    ToggleKey   = Enum.KeyCode.RightShift,
}

-- ─── SERVICES ────────────────────────────────────────────
local RS      = game:GetService("RunService")
local Players = game:GetService("Players")
local UIS     = game:GetService("UserInputService")
local VIM     = game:GetService("VirtualInputManager")
local Lighting= game:GetService("Lighting")
local Client  = Players.LocalPlayer
local Mouse   = Client:GetMouse()
local Cam     = workspace.CurrentCamera

-- ─── PLAYER CACHE ────────────────────────────────────────
local enemies = {}
local function rebuildEnemies()
    table.clear(enemies)
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= Client then enemies[#enemies+1] = p end
    end
end
rebuildEnemies()

local wallBuf = {}
local wallRP  = RaycastParams.new()
wallRP.FilterType = Enum.RaycastFilterType.Exclude
local trigBuf = {}
local trigRP  = RaycastParams.new()
trigRP.FilterType = Enum.RaycastFilterType.Exclude

local selfHasMelee = false
local meleeNames = { "knife","sword","blade","katana","dagger","melee","bat","axe" }
local function checkIsMelee(tool)
    if not tool:IsA("Tool") then return false end
    local n = tool.Name:lower()
    for _, m in ipairs(meleeNames) do if n:find(m) then return true end end
    return false
end
local meleeConns = {}
local function setupToolCache(char)
    for _, c in ipairs(meleeConns) do pcall(function() c:Disconnect() end) end
    table.clear(meleeConns) selfHasMelee = false
    if not char then return end
    -- initial check
    for _, t in ipairs(char:GetChildren()) do if checkIsMelee(t) then selfHasMelee=true break end end
    meleeConns[1] = char.ChildAdded:Connect(function(c)
        if checkIsMelee(c) then selfHasMelee = true end end)
    meleeConns[2] = char.ChildRemoved:Connect(function(c)
        if checkIsMelee(c) then
            -- re-check in case another melee is equipped
            selfHasMelee = false
            for _, t in ipairs(char:GetChildren()) do if checkIsMelee(t) then selfHasMelee=true break end end
        end end)
end
setupToolCache(Client.Character)
Client.CharacterAdded:Connect(setupToolCache)

-- ─── HELPERS ─────────────────────────────────────────────
local function isDead(p)
    if not p.Character then return true end
    local h = p.Character:FindFirstChildOfClass("Humanoid") if not h then return true end
    local ok,v = pcall(function() return h.Health<=0 or h:GetState()==Enum.HumanoidStateType.Dead end)
    return ok and v or false
end
local function isKO(p)
    if not p.Character then return false end
    local be = p.Character:FindFirstChild("BodyEffects") if not be then return false end
    local ko = be:FindFirstChild("K.O") or be:FindFirstChild("KO")
    return ko and ko.Value or false
end
local function hasFF(p)
    return p.Character ~= nil and p.Character:FindFirstChildOfClass("ForceField") ~= nil
end

local function isVisible(p)
    local char = p.Character if not char then return false end
    local hrp  = char:FindFirstChild("HumanoidRootPart") if not hrp then return false end
    local myChar = Client.Character
    local ok, vis = pcall(function()
        wallBuf[1]=char wallBuf[2]=myChar
        wallRP.FilterDescendantsInstances = wallBuf
        local r = workspace:Raycast(Cam.CFrame.Position, hrp.Position-Cam.CFrame.Position, wallRP)
        return r==nil or r.Instance:IsDescendantOf(char)
    end)
    return ok and vis or true
end

-- mx,my = raw mouse screen coords (numbers, no Vector2 alloc until needed)
local function nearestEnemy(fov, wallCheck, mx, my)
    local best, bestD = nil, math.huge
    local mposX, mposY = mx, my
    for _, p in ipairs(enemies) do
        if not p.Character then continue end
        local hrp = p.Character:FindFirstChild("HumanoidRootPart") if not hrp then continue end
        if isDead(p) or hasFF(p) then continue end
        if wallCheck and not isVisible(p) then continue end
        local sp, vis = Cam:WorldToScreenPoint(hrp.Position)
        if vis then
            local dx, dy = sp.X-mposX, sp.Y-mposY
            local d = dx*dx + dy*dy   -- compare squared — avoids math.sqrt every iteration
            if d < fov*fov and d < bestD then bestD=d best=p end
        end
    end
    return best
end

-- ─── FPS SYSTEMS ─────────────────────────────────────────
local function unlockPhysics()
    pcall(function() settings().Physics.PhysicsEnvironmentalThrottle = Enum.EnviromentalPhysicsThrottle.Disabled end)
    pcall(function() workspace.PhysicsSteppingMethod = Enum.PhysicsSteppingMethod.Fixed end)
    pcall(function() workspace:SetPhysicsThrottleEnabled(false) end)
    pcall(function() settings().Physics.AllowSleep = false end)
    SHZ(999)
end

local particleConn = nil
local function killFX(v)
    if v:IsA("ParticleEmitter") or v:IsA("Smoke") or v:IsA("Fire")
    or v:IsA("Sparkles")        or v:IsA("PostEffect") then
        pcall(function() v.Enabled = false end)
    end
end
local function optimizeRendering()
    pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
    pcall(function() Lighting.GlobalShadows   = false end)
    pcall(function() Lighting.ShadowSoftness  = 0     end)
    pcall(function() Lighting.FogEnd          = 1e6   end)
    pcall(function() Lighting.FogStart        = 1e6   end)
    pcall(function() workspace.Terrain.Decoration = false end)
    pcall(function() workspace.StreamingMinRadius  = 32   end)
    for _, v in ipairs(workspace:GetDescendants()) do killFX(v) end
    for _, v in ipairs(Lighting:GetChildren())     do killFX(v) end
    if particleConn then pcall(function() particleConn:Disconnect() end) end
    particleConn = workspace.DescendantAdded:Connect(killFX)
end

local function noBulletDelay()
    if not CFG.NoBulletDly then return end
    pcall(function()
        local bh = game:GetService("ReplicatedStorage"):FindFirstChild("BulletHole")
        if not bh then return end
        local d = bh:FindFirstChild("Delay") if not d then return end
        if d:FindFirstChild("Position") then d:FindFirstChild("Position"):Destroy() end
        d.Position = 0
    end)
end

-- ─── MARK RED ────────────────────────────────────────────
local marked    = {}
local hls       = {}
local respConns = {}

local function setHL(p, on)
    local uid = p.UserId
    if hls[uid] then pcall(function() hls[uid]:Destroy() end) hls[uid]=nil end
    marked[uid] = on
    if on and p.Character then
        local hl = Instance.new("Highlight")
        hl.FillColor          = Color3.fromRGB(200,30,30)
        hl.OutlineColor       = Color3.fromRGB(255,80,80)
        hl.FillTransparency   = 0.45
        hl.OutlineTransparency= 0
        hl.Adornee = p.Character hl.Parent = p.Character
        hls[uid] = hl
    end
end
local function unmarkAll()
    for _, p in ipairs(enemies) do setHL(p, false) end
end
local function watchHL(p)
    local uid = p.UserId
    if respConns[uid] then pcall(function() respConns[uid]:Disconnect() end) end
    respConns[uid] = p.CharacterAdded:Connect(function()
        task.wait(0.3)
        if marked[uid] then pcall(function() setHL(p, true) end) end
    end)
end
for _, p in ipairs(enemies) do watchHL(p) end

-- ─── AIMBOT INPUT ────────────────────────────────────────
local abTarget  = nil
local abStatusCB= nil

UIS.InputBegan:Connect(function(inp, gp)
    if gp or not CFG.AB_Enabled then return end
    if inp.KeyCode ~= CFG.AB_Key then return end
    if CFG.AB_Locking then
        CFG.AB_Locking=false abTarget=nil
        if abStatusCB then abStatusCB("No lock") end
    else
        local t = nearestEnemy(CFG.AB_FOV, CFG.AB_Wall, Mouse.X, Mouse.Y)
        if t then
            abTarget=t CFG.AB_Locking=true
            if abStatusCB then abStatusCB("Locked: "..t.Name) end
        end
    end
end)

-- ─── TRIGGERBOT CLICK ────────────────────────────────────
local tbDB   = false
local tbHeld = false
local lastMT = nil
local lastTBP= nil

local function findEnemyFromPart(inst)
    if not inst then return nil end
    for _, p in ipairs(enemies) do
        if p.Character and inst:IsDescendantOf(p.Character) then return p end
    end
end

local function getTBTarget(mx, my)
    local mt = Mouse.Target
    local hp
    if mt == lastMT then hp = lastTBP
    else lastMT=mt lastTBP=findEnemyFromPart(mt) hp=lastTBP end
    if not hp then
        pcall(function()
            local mc = Client.Character
            trigBuf[1]=mc trigRP.FilterDescendantsInstances = mc and trigBuf or {}
            local ray = Cam:ScreenPointToRay(mx, my)
            local r   = workspace:Raycast(ray.Origin, ray.Direction*1500, trigRP)
            if r then hp=findEnemyFromPart(r.Instance) end
        end)
    end
    if not hp                               then return nil end
    if CFG.TB_Dead  and isDead(hp)          then return nil end
    if CFG.TB_KOCheck and isKO(hp)          then return nil end
    if CFG.TB_FF    and hasFF(hp)           then return nil end
    if CFG.TB_Knife and selfHasMelee        then return nil end
    if CFG.TB_WallCheck and not isVisible(hp) then return nil end
    return hp
end

local function doClick(mx, my)
    pcall(function() VIM:SendMouseButtonEvent(mx, my, 0, true,  game, 1) end)
    if CFG.TB_FastClick then
        task.defer(function()
            pcall(function() VIM:SendMouseButtonEvent(mx, my, 0, false, game, 1) end)
            tbDB = false
        end)
    else
        task.spawn(function()
            task.wait(CFG.TB_Delay)
            pcall(function() VIM:SendMouseButtonEvent(mx, my, 0, false, game, 1) end)
            tbDB = false
        end)
    end
end


local hbEMA   = 60    -- FPS exponential moving average
local hbT_fps = 0     -- timer: FPS cap enforce
local hbT_gc  = 0     -- timer: full GC collect
local hbT_st  = 0     -- timer: GUI stats update
local statGuiCB = nil

RS.Heartbeat:Connect(function(dt)
    -- EMA for smooth FPS reading
    hbEMA = hbEMA + ((1/math.max(dt, 0.001) - hbEMA) * 0.15)

    -- FPS unlock: enforce every 0.5s (not every frame — avoids micro-stutter)
    if CFG.FPSBoost then
        hbT_fps = hbT_fps + dt
        if hbT_fps >= 0.5 then hbT_fps = 0 FCAP(0) SHZ(9999) end
    end

    -- GC: light step every beat; full collect every 30s
    pcall(function() collectgarbage("step", 1) end)
    hbT_gc = hbT_gc + dt
    if hbT_gc >= 30 then hbT_gc = 0 pcall(function() collectgarbage("collect") end) end

    -- Stats label: update every 0.5s
    hbT_st = hbT_st + dt
    if hbT_st >= 0.5 then
        hbT_st = 0
        if statGuiCB then
            pcall(statGuiCB,
                math.floor(hbEMA + 0.5),
                math.floor(gcinfo()/1024*10 + 0.5) / 10,
                (function() local ok,v = pcall(function() return math.floor(workspace:GetRealPhysicsFPS()+0.5) end) return ok and v or 0 end)()
            )
        end
    end
end)



local rsEMA    = 60   -- FPS for GUI title display
local rsT_gui  = 0    -- throttle GUI FPS label (max 10 updates/sec)
local fpsLabelCB = nil

RS.RenderStepped:Connect(function(dt)
    local char = Client.Character  -- single call per frame
    local mx, my = Mouse.X, Mouse.Y

    -- GUI FPS label: throttle to max 10/s (every 0.1s)
    rsEMA = rsEMA + (((1/math.max(dt,0.0001)) - rsEMA) * 0.1)
    rsT_gui = rsT_gui + dt
    if rsT_gui >= 0.1 and fpsLabelCB then
        rsT_gui = 0
        fpsLabelCB(math.floor(rsEMA + 0.5))
    end

    -- Aimbot
    if CFG.AB_Enabled and CFG.AB_Locking and abTarget then
        if not abTarget.Parent or not abTarget.Character then
            CFG.AB_Locking=false abTarget=nil
            if abStatusCB then abStatusCB("No lock") end
        else
            local ap = abTarget.Character:FindFirstChild("Head")
                    or abTarget.Character:FindFirstChild("HumanoidRootPart")
            if ap then
                pcall(function()
                    local cur  = Cam.CFrame
                    local goal = CFrame.lookAt(cur.Position, ap.Position)
                    Cam.CFrame = cur:Lerp(goal, math.clamp(dt/math.max(CFG.AB_Smoothing,0.005), 0, 1))
                end)
            end
        end
    end

    -- TriggerBot
    if CFG.TB_Enabled and char then
        local hasTool = char:FindFirstChildWhichIsA("Tool")
        if hasTool and not (CFG.TB_Knife and selfHasMelee) then
            local tgt = getTBTarget(mx, my)
            if CFG.TB_RapidFire then
                if tgt then
                    if not tbHeld then
                        tbHeld = true
                        pcall(function() VIM:SendMouseButtonEvent(mx,my,0,true,game,1) end)
                    end
                else
                    if tbHeld then
                        tbHeld = false
                        pcall(function() VIM:SendMouseButtonEvent(mx,my,0,false,game,1) end)
                    end
                end
            else
                if tgt and not tbDB then tbDB=true doClick(mx,my)
                elseif not tgt then tbDB=false end
            end
        else
            tbDB = false
            if tbHeld then
                tbHeld = false
                pcall(function() VIM:SendMouseButtonEvent(mx,my,0,false,game,1) end)
            end
        end
    end

    -- Unlimited Jump
    if CFG.UnlimJump and char then
        local h = char:FindFirstChildOfClass("Humanoid")
        if h then pcall(function() h.UseJumpPower = false end) end
    end
end)

-- ─── PLAYER JOIN / LEAVE ─────────────────────────────────
Players.PlayerAdded:Connect(function(p)
    if p == Client then return end
    enemies[#enemies+1] = p
    watchHL(p)
end)
Players.PlayerRemoving:Connect(function(p)
    if p == Client then return end
    for i = #enemies, 1, -1 do
        if enemies[i] == p then table.remove(enemies, i) break end
    end
    local uid = p.UserId
    if respConns[uid] then pcall(function() respConns[uid]:Disconnect() end) respConns[uid]=nil end
    setHL(p, false)
end)

-- ─── APPLY ON LOAD ───────────────────────────────────────
pcall(function() settings().Network.IncomingReplicationLag = 0 end)
optimizeRendering()
unlockPhysics()


local C = {
    BG     = Color3.fromRGB( 8, 8, 8),
    PANEL  = Color3.fromRGB(14,14,14),
    ROW    = Color3.fromRGB(19,19,19),
    HOVER  = Color3.fromRGB(26,26,26),
    SEP    = Color3.fromRGB(28,28,28),
    ACCENT = Color3.fromRGB( 0,185,65),
    RED    = Color3.fromRGB(220,50,50),
    OFF    = Color3.fromRGB(50,50,50),
    TEXT   = Color3.fromRGB(225,225,225),
    DIM    = Color3.fromRGB(105,105,105),
    WHITE  = Color3.fromRGB(255,255,255),
}

local gui = Instance.new("ScreenGui")
gui.Name="xoadanGUI" gui.ResetOnSpawn=false
gui.IgnoreGuiInset=true gui.DisplayOrder=999
gui.ZIndexBehavior=Enum.ZIndexBehavior.Sibling
pcall(function() pcall(function() syn.protect_gui(gui) end) gui.Parent=game:GetService("CoreGui") end)
if not gui.Parent then pcall(function() gui.Parent=Client:FindFirstChildOfClass("PlayerGui") end) end

local W,H = 268,458
local win = Instance.new("Frame",gui)
win.Name="Win" win.Size=UDim2.new(0,W,0,H)
win.Position=UDim2.new(0.5,-W/2,0.5,-H/2)
win.BackgroundColor3=C.BG win.BorderSizePixel=0 win.ClipsDescendants=true
Instance.new("UICorner",win).CornerRadius=UDim.new(0,8)
local bdr=Instance.new("UIStroke",win) bdr.Color=Color3.fromRGB(32,32,32) bdr.Thickness=1

-- Title bar
local tb=Instance.new("Frame",win)
tb.Size=UDim2.new(1,0,0,36) tb.BackgroundColor3=Color3.fromRGB(5,5,5) tb.BorderSizePixel=0
local ttl=Instance.new("TextLabel",tb)
ttl.Size=UDim2.new(0,118,1,0) ttl.Position=UDim2.new(0,12,0,0)
ttl.BackgroundTransparency=1 ttl.Text="xoadan  v5"
ttl.TextColor3=C.TEXT ttl.Font=Enum.Font.GothamBold ttl.TextSize=13
ttl.TextXAlignment=Enum.TextXAlignment.Left
local fpsTL=Instance.new("TextLabel",tb)
fpsTL.Size=UDim2.new(0,66,1,0) fpsTL.Position=UDim2.new(0,120,0,0)
fpsTL.BackgroundTransparency=1 fpsTL.Text="-- FPS"
fpsTL.TextColor3=C.ACCENT fpsTL.Font=Enum.Font.GothamBold fpsTL.TextSize=12
fpsTL.TextXAlignment=Enum.TextXAlignment.Center
fpsLabelCB = function(fps)
    fpsTL.Text=fps.." FPS"
    fpsTL.TextColor3 = fps>=60 and C.ACCENT or C.RED
end
local hideBtn=Instance.new("TextButton",tb)
hideBtn.Size=UDim2.new(0,28,0,22) hideBtn.Position=UDim2.new(1,-34,0.5,-11)
hideBtn.BackgroundColor3=Color3.fromRGB(30,30,30) hideBtn.BorderSizePixel=0
hideBtn.Text="—" hideBtn.TextColor3=C.DIM hideBtn.Font=Enum.Font.GothamBold hideBtn.TextSize=12
Instance.new("UICorner",hideBtn).CornerRadius=UDim.new(0,5)

-- Drag
local dragging,dStart,wStart=false,nil,nil
tb.InputBegan:Connect(function(i)
    if i.UserInputType==Enum.UserInputType.MouseButton1 then dragging=true dStart=i.Position wStart=win.Position end end)
tb.InputEnded:Connect(function(i)
    if i.UserInputType==Enum.UserInputType.MouseButton1 then dragging=false end end)
UIS.InputChanged:Connect(function(i)
    if dragging and i.UserInputType==Enum.UserInputType.MouseMovement then
        local d=i.Position-dStart
        win.Position=UDim2.new(wStart.X.Scale,wStart.X.Offset+d.X,wStart.Y.Scale,wStart.Y.Offset+d.Y) end end)

-- Tab bar
local tabBar=Instance.new("Frame",win)
tabBar.Size=UDim2.new(1,0,0,28) tabBar.Position=UDim2.new(0,0,0,36)
tabBar.BackgroundColor3=Color3.fromRGB(10,10,10) tabBar.BorderSizePixel=0
local function mkTab(lbl,xf,act)
    local b=Instance.new("TextButton",tabBar)
    b.Size=UDim2.new(0.5,0,1,0) b.Position=UDim2.new(xf,0,0,0)
    b.BackgroundColor3=act and C.ROW or Color3.fromRGB(10,10,10)
    b.BorderSizePixel=0 b.Text=lbl
    b.TextColor3=act and C.TEXT or C.DIM b.Font=Enum.Font.GothamBold b.TextSize=12 return b
end
local t1=mkTab("  SETTINGS",0,true) local t2=mkTab("  MAIN",0.5,false)
local tLine=Instance.new("Frame",tabBar)
tLine.Size=UDim2.new(0.5,0,0,2) tLine.Position=UDim2.new(0,0,1,-2)
tLine.BackgroundColor3=C.ACCENT tLine.BorderSizePixel=0

-- Pages
local CY,CH=64,H-64
local function mkPage()
    local sf=Instance.new("ScrollingFrame",win)
    sf.Size=UDim2.new(1,0,0,CH) sf.Position=UDim2.new(0,0,0,CY)
    sf.BackgroundTransparency=1 sf.BorderSizePixel=0
    sf.ScrollBarThickness=3 sf.ScrollBarImageColor3=C.ACCENT
    sf.CanvasSize=UDim2.new(0,0,0,0) sf.AutomaticCanvasSize=Enum.AutomaticSize.Y
    Instance.new("UIListLayout",sf).SortOrder=Enum.SortOrder.LayoutOrder
    return sf
end
local p1=mkPage() p1.Visible=true
local p2=mkPage() p2.Visible=false
t1.MouseButton1Click:Connect(function()
    p1.Visible=true p2.Visible=false
    t1.TextColor3=C.TEXT t1.BackgroundColor3=C.ROW
    t2.TextColor3=C.DIM  t2.BackgroundColor3=Color3.fromRGB(10,10,10)
    tLine.Position=UDim2.new(0,0,1,-2)
end)
t2.MouseButton1Click:Connect(function()
    p1.Visible=false p2.Visible=true
    t2.TextColor3=C.TEXT t2.BackgroundColor3=C.ROW
    t1.TextColor3=C.DIM  t1.BackgroundColor3=Color3.fromRGB(10,10,10)
    tLine.Position=UDim2.new(0.5,0,1,-2)
end)

-- Toggle visibility
local guiOpen=true
local function setGUI(v) guiOpen=v win.Visible=v end
local function togGUI() setGUI(not guiOpen) end
hideBtn.MouseButton1Click:Connect(togGUI)
UIS.InputBegan:Connect(function(inp,_)
    if inp.KeyCode==CFG.ToggleKey then togGUI() end end)

-- Always-visible pill (re-open shortcut)
local pill=Instance.new("TextButton",gui)
pill.Size=UDim2.new(0,44,0,22) pill.Position=UDim2.new(1,-52,0,8)
pill.BackgroundColor3=Color3.fromRGB(14,14,14) pill.BorderSizePixel=0
pill.Text="xo" pill.TextColor3=C.ACCENT pill.Font=Enum.Font.GothamBold pill.TextSize=12
Instance.new("UICorner",pill).CornerRadius=UDim.new(0,11)
local ps=Instance.new("UIStroke",pill) ps.Color=C.ACCENT ps.Thickness=1
pill.MouseButton1Click:Connect(togGUI)
pill.MouseEnter:Connect(function() pill.BackgroundColor3=Color3.fromRGB(20,20,20) end)
pill.MouseLeave:Connect(function() pill.BackgroundColor3=Color3.fromRGB(14,14,14) end)

-- ─── GUI COMPONENT BUILDERS ──────────────────────────────
local lo=0
local function LO() lo=lo+1 return lo end

local function spacer(par,h)
    local f=Instance.new("Frame",par) f.Size=UDim2.new(1,0,0,h)
    f.BackgroundTransparency=1 f.LayoutOrder=LO() end

local function section(par,lbl)
    local f=Instance.new("Frame",par) f.Size=UDim2.new(1,0,0,26)
    f.BackgroundTransparency=1 f.LayoutOrder=LO()
    local l=Instance.new("TextLabel",f)
    l.Size=UDim2.new(1,-24,1,0) l.Position=UDim2.new(0,12,0,0)
    l.BackgroundTransparency=1 l.Text=lbl:upper()
    l.TextColor3=C.DIM l.Font=Enum.Font.GothamBold l.TextSize=10
    l.TextXAlignment=Enum.TextXAlignment.Left
    local sep=Instance.new("Frame",f) sep.Size=UDim2.new(1,-24,0,1)
    sep.Position=UDim2.new(0,12,1,-1) sep.BackgroundColor3=C.SEP sep.BorderSizePixel=0
end

local function toggle(par,lbl,default,cb)
    local row=Instance.new("Frame",par)
    row.Size=UDim2.new(1,0,0,38) row.BackgroundColor3=C.ROW
    row.BorderSizePixel=0 row.LayoutOrder=LO()
    local pad=Instance.new("UIPadding",row) pad.PaddingLeft=UDim.new(0,12) pad.PaddingRight=UDim.new(0,12)
    local lbel=Instance.new("TextLabel",row)
    lbel.Size=UDim2.new(1,-52,1,0) lbel.BackgroundTransparency=1
    lbel.Text=lbl lbel.TextColor3=C.TEXT lbel.Font=Enum.Font.GothamMedium
    lbel.TextSize=12 lbel.TextXAlignment=Enum.TextXAlignment.Left
    local pill2=Instance.new("Frame",row)
    pill2.Size=UDim2.new(0,38,0,20) pill2.Position=UDim2.new(1,-50,0.5,-10)
    pill2.BorderSizePixel=0 Instance.new("UICorner",pill2).CornerRadius=UDim.new(0,10)
    local knob=Instance.new("Frame",pill2)
    knob.Size=UDim2.new(0,16,0,16) knob.BorderSizePixel=0 knob.BackgroundColor3=C.WHITE
    Instance.new("UICorner",knob).CornerRadius=UDim.new(0,8)
    local state=default
    local function refresh()
        pill2.BackgroundColor3 = state and C.ACCENT or C.OFF
        knob.Position = state and UDim2.new(1,-18,0.5,-8) or UDim2.new(0,2,0.5,-8)
    end
    refresh()
    local btn=Instance.new("TextButton",row) btn.Size=UDim2.new(1,0,1,0)
    btn.BackgroundTransparency=1 btn.Text=""
    btn.MouseButton1Click:Connect(function() state=not state refresh() cb(state) end)
    btn.MouseEnter:Connect(function() row.BackgroundColor3=C.HOVER end)
    btn.MouseLeave:Connect(function() row.BackgroundColor3=C.ROW  end)
    local sep=Instance.new("Frame",row) sep.Size=UDim2.new(1,0,0,1)
    sep.Position=UDim2.new(0,0,1,-1) sep.BackgroundColor3=C.SEP sep.BorderSizePixel=0
    return function(v) state=v refresh() end
end

local function button(par,lbl,cb)
    local row=Instance.new("Frame",par)
    row.Size=UDim2.new(1,0,0,40) row.BackgroundTransparency=1 row.LayoutOrder=LO()
    local b=Instance.new("TextButton",row)
    b.Size=UDim2.new(1,-24,0,28) b.Position=UDim2.new(0,12,0.5,-14)
    b.BackgroundColor3=Color3.fromRGB(22,22,22) b.BorderSizePixel=0
    b.Text=lbl b.TextColor3=C.ACCENT b.Font=Enum.Font.GothamBold b.TextSize=12
    Instance.new("UICorner",b).CornerRadius=UDim.new(0,5)
    b.MouseButton1Click:Connect(function()
        b.TextColor3=C.WHITE cb() task.delay(0.15,function() b.TextColor3=C.ACCENT end) end)
    b.MouseEnter:Connect(function() b.BackgroundColor3=Color3.fromRGB(30,30,30) end)
    b.MouseLeave:Connect(function() b.BackgroundColor3=Color3.fromRGB(22,22,22) end)
end

local function infoLbl(par,txt)
    local row=Instance.new("Frame",par) row.Size=UDim2.new(1,0,0,26)
    row.BackgroundTransparency=1 row.LayoutOrder=LO()
    local l=Instance.new("TextLabel",row)
    l.Size=UDim2.new(1,-24,1,0) l.Position=UDim2.new(0,12,0,0)
    l.BackgroundTransparency=1 l.Text=txt l.TextColor3=C.DIM
    l.Font=Enum.Font.Gotham l.TextSize=11 l.TextXAlignment=Enum.TextXAlignment.Left
    return l
end

local function stepper(par,lbl,val,step,minV,maxV,fmt,cb)
    local row=Instance.new("Frame",par)
    row.Size=UDim2.new(1,0,0,38) row.BackgroundColor3=C.ROW
    row.BorderSizePixel=0 row.LayoutOrder=LO()
    local pad=Instance.new("UIPadding",row) pad.PaddingLeft=UDim.new(0,12) pad.PaddingRight=UDim.new(0,12)
    local lbel=Instance.new("TextLabel",row)
    lbel.Size=UDim2.new(0.62,0,1,0) lbel.BackgroundTransparency=1
    lbel.Text=lbl.." "..fmt(val) lbel.TextColor3=C.TEXT
    lbel.Font=Enum.Font.GothamMedium lbel.TextSize=12 lbel.TextXAlignment=Enum.TextXAlignment.Left
    local function mkBtn(char,xOff,clr)
        local b=Instance.new("TextButton",row)
        b.Size=UDim2.new(0,28,0,24) b.Position=UDim2.new(1,xOff,0.5,-12)
        b.BackgroundColor3=Color3.fromRGB(25,25,25) b.BorderSizePixel=0
        b.Text=char b.TextColor3=clr b.Font=Enum.Font.GothamBold b.TextSize=14
        Instance.new("UICorner",b).CornerRadius=UDim.new(0,4) return b
    end
    local bm=mkBtn("−",-70,C.TEXT) local bp=mkBtn("+",-36,C.ACCENT)
    bm.MouseButton1Click:Connect(function()
        val=math.max(minV,math.floor((val-step)*1000+0.5)/1000)
        lbel.Text=lbl.." "..fmt(val) cb(val) end)
    bp.MouseButton1Click:Connect(function()
        val=math.min(maxV,math.floor((val+step)*1000+0.5)/1000)
        lbel.Text=lbl.." "..fmt(val) cb(val) end)
    local sep=Instance.new("Frame",row) sep.Size=UDim2.new(1,0,0,1)
    sep.Position=UDim2.new(0,0,1,-1) sep.BackgroundColor3=C.SEP sep.BorderSizePixel=0
end

-- ═══════════════════════════════════════════════════════
--  PAGE 1 — MAIN
-- ═══════════════════════════════════════════════════════
spacer(p1,4)

section(p1,"FPS Boost")
toggle(p1,"FPS Boost  (unlimited)",CFG.FPSBoost,function(v)
    CFG.FPSBoost=v
    if v then hbT_fps=0.5 unlockPhysics() else FCAP(60) end
end)
button(p1,"Optimize Rendering Now",function() optimizeRendering() end)
button(p1,"Re-apply Physics Unlock",function() unlockPhysics() end)
local statsL=infoLbl(p1,"FPS --  •  Mem -- MB  •  Phys -- Hz")
statGuiCB = function(fps,mem,phys)
    statsL.Text = fps.." FPS  •  "..mem.." MB  •  "..phys.." Hz"
    statsL.TextColor3 = fps>=60 and C.ACCENT or C.RED
end

spacer(p1,4)
section(p1,"Movement")
toggle(p1,"No Jump Cooldown",CFG.UnlimJump,function(v) CFG.UnlimJump=v end)

spacer(p1,4)
section(p1,"Damage")
toggle(p1,"No Bullet Delay",CFG.NoBulletDly,function(v)
    CFG.NoBulletDly=v if v then noBulletDelay() end end)
button(p1,"Re-apply No Bullet Delay",function() noBulletDelay() end)

spacer(p1,4)
section(p1,"Mark Red")
local markBtnState = {}
button(p1,"Unmark All Players",function()
    unmarkAll()
    for _, fn in pairs(markBtnState) do pcall(fn, false) end
end)

local plFrame=Instance.new("Frame",p1)
plFrame.Size=UDim2.new(1,0,0,0) plFrame.AutomaticSize=Enum.AutomaticSize.Y
plFrame.BackgroundTransparency=1 plFrame.LayoutOrder=LO()
Instance.new("UIListLayout",plFrame).SortOrder=Enum.SortOrder.LayoutOrder

local plRows={}
local function addRow(p)
    local uid=p.UserId if plRows[uid] then return end
    local row=Instance.new("Frame",plFrame)
    row.Size=UDim2.new(1,0,0,36) row.BackgroundColor3=C.ROW row.BorderSizePixel=0
    local pad=Instance.new("UIPadding",row) pad.PaddingLeft=UDim.new(0,12) pad.PaddingRight=UDim.new(0,12)
    local dot=Instance.new("Frame",row)
    dot.Size=UDim2.new(0,8,0,8) dot.Position=UDim2.new(0,0,0.5,-4)
    dot.BackgroundColor3=C.OFF dot.BorderSizePixel=0
    Instance.new("UICorner",dot).CornerRadius=UDim.new(0,4)
    local nl=Instance.new("TextLabel",row)
    nl.Size=UDim2.new(1,-16,1,0) nl.Position=UDim2.new(0,16,0,0)
    nl.BackgroundTransparency=1 nl.Text=p.Name nl.TextColor3=C.TEXT
    nl.Font=Enum.Font.GothamMedium nl.TextSize=12 nl.TextXAlignment=Enum.TextXAlignment.Left
    local function setState(on)
        dot.BackgroundColor3=on and C.RED or C.OFF
        nl.TextColor3=on and C.RED or C.TEXT
    end
    markBtnState[uid]=setState
    local btn=Instance.new("TextButton",row) btn.Size=UDim2.new(1,0,1,0)
    btn.BackgroundTransparency=1 btn.Text=""
    btn.MouseButton1Click:Connect(function()
        local now = not (marked[uid]==true) setHL(p,now) setState(now) end)
    btn.MouseEnter:Connect(function() row.BackgroundColor3=C.HOVER end)
    btn.MouseLeave:Connect(function() row.BackgroundColor3=C.ROW  end)
    local sep=Instance.new("Frame",row) sep.Size=UDim2.new(1,0,0,1)
    sep.Position=UDim2.new(0,0,1,-1) sep.BackgroundColor3=C.SEP sep.BorderSizePixel=0
    plRows[uid]=row
end
local function removeRow(p)
    local uid=p.UserId
    markBtnState[uid]=nil
    if plRows[uid] then pcall(function() plRows[uid]:Destroy() end) plRows[uid]=nil end
end
for _, p in ipairs(enemies) do addRow(p) end
Players.PlayerAdded:Connect(function(p)
    if p==Client then return end task.defer(function() addRow(p) end) end)
Players.PlayerRemoving:Connect(function(p)
    if p==Client then return end task.defer(function() removeRow(p) end) end)

spacer(p1,8)

-- ═══════════════════════════════════════════════════════
--  PAGE 2 — COMBAT
-- ═══════════════════════════════════════════════════════
lo=0

spacer(p2,4)
section(p2,"Aimbot")
toggle(p2,"Enable Aimbot",CFG.AB_Enabled,function(v)
    CFG.AB_Enabled=v if not v then CFG.AB_Locking=false abTarget=nil end end)
toggle(p2,"Wall Check",CFG.AB_Wall,function(v) CFG.AB_Wall=v end)
stepper(p2,"FOV Radius",CFG.AB_FOV,25,50,600,function(v) return v.."px" end,function(v) CFG.AB_FOV=v end)
stepper(p2,"Smoothing",CFG.AB_Smoothing,0.005,0.005,0.2,function(v) return v.."s" end,function(v) CFG.AB_Smoothing=v end)

local abLbl=infoLbl(p2,"Status: No lock   |   E = lock / unlock")
abStatusCB=function(s)
    abLbl.Text="Status: "..s.."   |   E = lock / unlock"
    abLbl.TextColor3=s:find("Locked") and C.ACCENT or C.DIM
end

button(p2,"Toggle Lock  [E]",function()
    if not CFG.AB_Enabled then abLbl.Text="Enable Aimbot first" return end
    if CFG.AB_Locking then CFG.AB_Locking=false abTarget=nil abStatusCB("No lock")
    else
        local t=nearestEnemy(CFG.AB_FOV,CFG.AB_Wall,Mouse.X,Mouse.Y)
        if t then abTarget=t CFG.AB_Locking=true abStatusCB("Locked: "..t.Name)
        else abStatusCB("No target in FOV") end
    end
end)

spacer(p2,4)
section(p2,"TriggerBot")
toggle(p2,"Enable TriggerBot",CFG.TB_Enabled,  function(v) CFG.TB_Enabled=v end)
toggle(p2,"Fast Click",        CFG.TB_FastClick,function(v) CFG.TB_FastClick=v end)
toggle(p2,"Rapid Fire",        CFG.TB_RapidFire,function(v) CFG.TB_RapidFire=v end)
toggle(p2,"Wall Check",        CFG.TB_WallCheck,function(v) CFG.TB_WallCheck=v end)
toggle(p2,"KO Check",          CFG.TB_KOCheck,  function(v) CFG.TB_KOCheck=v end)
toggle(p2,"Dead Check",        CFG.TB_Dead,     function(v) CFG.TB_Dead=v end)
toggle(p2,"ForceField Check",  CFG.TB_FF,       function(v) CFG.TB_FF=v end)
toggle(p2,"Knife/Melee Check", CFG.TB_Knife,    function(v) CFG.TB_Knife=v end)
stepper(p2,"Click Delay",CFG.TB_Delay,0.01,0.05,0.5,function(v) return v.."s" end,function(v) CFG.TB_Delay=v end)

spacer(p2,8)

-- ─── RESPAWN HANDLER ─────────────────────────────────────
Client.CharacterAdded:Connect(function()
    task.wait(0.5)
    optimizeRendering()
    unlockPhysics()
    if CFG.FPSBoost   then hbT_fps=0.5 SHZ(9999) FCAP(0) end
    if CFG.NoBulletDly then noBulletDelay() end
    CFG.AB_Locking=false abTarget=nil tbDB=false tbHeld=false
    if abStatusCB then abStatusCB("No lock") end
end)
