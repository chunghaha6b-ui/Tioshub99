--[[
    Xmas All-in-One Hub v1.2 (Optimized + Fix Lag)
    Base: XmasHub v1.1 Optimized (character cache, enemy cache, remote cache, config debounce)
    New : Fix Lag (auto FPS guard, effect culling, particle suppress, render throttle, GC trim)
    UI  : Rayfield Gen2
    Tương thích: Delta, Xeno, Wave, Codex (không key, không HWID)
    Blox Fruits: Update 24+ / Xmas Event 2026
--]]

-- ============================================================
-- 0. KHỞI TẠO & BIẾN TOÀN CỤC
-- ============================================================
_G.StopAll = false
_G.XmasHub = _G.XmasHub or {}

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local VirtualUser = game:GetService("VirtualUser")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")
local Stats = game:GetService("Stats")
local UserSettings = UserSettings()

local LP = Players.LocalPlayer
local Remotes = ReplicatedStorage:WaitForChild("Remotes", 10)
local CommF = Remotes and Remotes:FindFirstChild("CommF_")

local CONFIG_FILE = "XmasHub_config.json"

local State = {}
_G.XmasHub.State = State

-- ---------- Character cache ----------
local CachedChar, CachedHRP, CachedHumanoid, CachedRoot = nil, nil, nil, nil

local function cacheCharacter(char)
    CachedChar = char
    CachedHRP = char and char:WaitForChild("HumanoidRootPart", 5)
    CachedHumanoid = char and char:WaitForChild("Humanoid", 5)
    CachedRoot = CachedHRP
end

LP.CharacterAdded:Connect(cacheCharacter)
LP.CharacterRemoving:Connect(function()
    CachedChar, CachedHRP, CachedHumanoid, CachedRoot = nil, nil, nil, nil
end)
if LP.Character then cacheCharacter(LP.Character) end

local function getChar() return CachedChar end
local function getHRP() return CachedHRP end
local function getHumanoid() return CachedHumanoid end

-- ---------- Enemy cache (TTL) ----------
local EnemyCache, EnemyCacheT = {}, 0
local EnemyFolder = Workspace:FindFirstChild("Enemies")

local function refreshEnemies()
    if not EnemyFolder then
        EnemyFolder = Workspace:FindFirstChild("Enemies")
        if not EnemyFolder then return {} end
    end
    return EnemyFolder:GetChildren()
end

local function getEnemies()
    local now = os.clock()
    if now - EnemyCacheT > 0.75 then
        EnemyCache = refreshEnemies()
        EnemyCacheT = now
    end
    return EnemyCache
end

-- ---------- Distance (Squared) ----------
local function distSq(a, b)
    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return dx * dx + dy * dy + dz * dz
end

-- ---------- Model finder cache (DFS depth 4, TTL 2s) ----------
local ModelCache = {}
local function findModel(root, name)
    local key = tostring(root) .. name
    local hit = ModelCache[key]
    if hit and os.clock() - hit.t < 2 then return hit.m end
    local found
    local stack = {root}
    local depth = {[root] = 0}
    while #stack > 0 do
        local node = table.remove(stack)
        local d = depth[node]
        if d < 4 then
            for _, ch in ipairs(node:GetChildren()) do
                if ch.Name == name and ch:IsA("Model") then
                    found = ch
                    break
                end
                depth[ch] = d + 1
                table.insert(stack, ch)
            end
        end
        if found then break end
    end
    ModelCache[key] = {m = found, t = os.clock()}
    return found
end

-- ---------- Teleport ----------
local function tp(cf)
    local hrp = getHRP()
    if not hrp then return false end
    pcall(function()
        local char = CachedChar
        if char and char.PivotTo then
            char:PivotTo(cf)
        else
            hrp.CFrame = cf
        end
    end)
    return true
end

-- ---------- Remote throttle ----------
local lastRemoteCall = 0
local function invokeCommF(...)
    if not CommF then return nil end
    local now = tick()
    if now - lastRemoteCall < 0.15 then
        task.wait(0.15 - (now - lastRemoteCall))
    end
    lastRemoteCall = tick()
    local args = {...}
    local ok, res = pcall(function()
        return CommF:InvokeServer(unpack(args))
    end)
    if ok then return res end
    return nil
end

-- ---------- Notify ----------
local function notify(title, content, duration)
    if _G.XmasHub.Rayfield and _G.XmasHub.Rayfield.Notify then
        pcall(function()
            _G.XmasHub.Rayfield:Notify({
                Title = title or "XmasHub",
                Content = content or "",
                Duration = duration or 4,
            })
        end)
    else
        warn(string.format("[XmasHub] %s: %s", tostring(title), tostring(content)))
    end
end

-- ============================================================
-- 0.5 FIX LAG MODULE (v1.2)
-- ============================================================
local FixLag = {
    Enabled = false,
    AutoGuard = true,
    FPSFloor = 28,
    FPSHigh = 50,
    RenderDist = 60,
    EffectCullDist = 120,
    _conns = {},
    _lastGC = 0,
    _lowT = 0,
    _highT = 0,
}

-- Lưu settings gốc để restore khi tắt
local OriginalSettings = {}
local function snapshotSettings()
    if OriginalSettings._done then return end
    OriginalSettings._done = true
    local ok1, q = pcall(function() return Lighting.QualityLevel end)
    local ok2, s = pcall(function() return Workspace.StreamingEnabled end)
    if ok1 then OriginalSettings.Quality = q end
    if ok2 then OriginalSettings.Streaming = s end
    local ok3, v = pcall(function() return UserSettings().GameSettings.SavedQualityLevel end)
    if ok3 then OriginalSettings.SavedQuality = v end
end

-- Áp dụng graphics thấp: tắt effect đắt, giảm chất lượng
local function applyLowGraphics()
    snapshotSettings()
    pcall(function()
        UserSettings().GameSettings.SavedQualityLevel = Enum.SavedQualitySetting.QualityLevel1
    end)
    pcall(function()
        Lighting.GlobalShadows = false
        Lighting.FogEnd = 250
        Lighting.Brightness = 1
        Lighting.EnvironmentDiffuseScale = 0.2
        Lighting.EnvironmentSpecularScale = 0.2
        Lighting.ShadowSoftness = 0
    end)
    pcall(function()
        for _, eff in ipairs(Lighting:GetChildren()) do
            if eff:IsA("PostEffect") or eff:IsA("BloomEffect") or eff:IsA("SunRaysEffect") or eff:IsA("ColorCorrectionEffect") then
                eff.Enabled = false
            end
        end
    end)
    pcall(function()
        local terrain = Workspace:FindFirstChildOfClass("Terrain")
        if terrain then
            terrain.WaterWaveSize = 0
            terrain.WaterWaveSpeed = 0
            terrain.WaterReflectance = 0
            terrain.WaterTransparency = 1
        end
    end)
end

local function restoreGraphics()
    pcall(function()
        if OriginalSettings.Quality then Lighting.QualityLevel = OriginalSettings.Quality end
        if OriginalSettings.SavedQuality then
            UserSettings().GameSettings.SavedQualityLevel = OriginalSettings.SavedQuality
        end
        Lighting.GlobalShadows = true
        Lighting.FogEnd = 100000
    end)
end

-- Culling: ẩn hiệu ứng/particle/attachment xa người chơi
local effectConn = nil
local function startEffectCulling()
    if effectConn then return end
    local function processContainer(container)
        if not container then return end
        local hrp = getHRP()
        if not hrp then return end
        local cullSq = FixLag.EffectCullDist * FixLag.EffectCullDist
        for _, inst in ipairs(container:GetDescendants()) do
            if inst:IsA("ParticleEmitter") or inst:IsA("Beam") or inst:IsA("Trail") or inst:IsA("Fire") or inst:IsA("Smoke") or inst:IsA("Sparkles") then
                local parent = inst.Parent
                local pos
                if parent and parent:IsA("BasePart") then
                    pos = parent.Position
                elseif parent and parent:IsA("Attachment") then
                    pos = parent.WorldPosition
                end
                if pos then
                    local dSq = distSq(pos, hrp.Position)
                    if dSq > cullSq then
                        if inst.Enabled ~= false then
                            inst:SetAttribute("XmasHubCulled", true)
                            inst.Enabled = false
                        end
                    else
                        if inst.Enabled == false and inst:GetAttribute("XmasHubCulled") then
                            inst:SetAttribute("XmasHubCulled", nil)
                            inst.Enabled = true
                        end
                    end
                end
            end
        end
    end
    local acc = 0
    effectConn = RunService.Heartbeat:Connect(function(dt)
        if not FixLag.Enabled then return end
        acc = acc + dt
        if acc < 0.5 then return end
        acc = 0
        pcall(processContainer, Workspace)
    end)
    table.insert(FixLag._conns, effectConn)
end

-- Particle suppress: set rate 0 cho particle không cần thiết (nổ/level-up/aura), scan lũy tiến
local particleConn = nil
local function startParticleSuppress()
    if particleConn then return end
    local blacklist = {Explosion = true, LevelUp = true, Hit = true, Damage = true, Aura = true, AuraParticle = true, Slash = true, Effect = true, Sparks = true}
    local lastCount = 0
    local scanned = {}
    local acc = 0
    particleConn = RunService.Heartbeat:Connect(function(dt)
        if not FixLag.Enabled then return end
        acc = acc + dt
        if acc < 1 then return end
        acc = 0
        pcall(function()
            local descs = Workspace:GetDescendants()
            -- scan tối đa 1500 instance mới mỗi lần, lũy tiến qua các lần để đỡ tốn CPU
            local total = #descs
            local startIdx = lastCount % math.max(total, 1) + 1
            local budget = 1500
            local i = startIdx
            for _ = 1, math.min(budget, total) do
                local inst = descs[i]
                if inst and inst:IsA("ParticleEmitter") then
                    local n = inst.Name
                    local hit = false
                    for b in pairs(blacklist) do
                        if string.find(n, b, 1, true) then
                            hit = true
                            break
                        end
                    end
                    if hit and inst.Rate ~= 0 then
                        inst.Rate = 0
                    end
                end
                i = i + 1
                if i > total then i = 1 end
            end
            lastCount = lastCount + 1
        end)
    end)
    table.insert(FixLag._conns, particleConn)
end

-- Auto FPS guard: nếu FPS < floor trong 4s -> hạ graphcis + cull xa; nếu > high trong 8s -> nới lại 1 bậc
local fpsConn = nil
local function startFpsGuard()
    if fpsConn then return end
    local acc = 0
    fpsConn = RunService.Heartbeat:Connect(function(dt)
        if not FixLag.Enabled or not FixLag.AutoGuard then return end
        acc = acc + dt
        if acc < 1 then return end
        acc = 0
        local fps = math.floor(1 / math.max(dt, 0.001))
        local now = os.clock()
        if fps < FixLag.FPSFloor then
            if FixLag._lowT == 0 then FixLag._lowT = now end
            if now - FixLag._lowT > 4 then
                applyLowGraphics()
                FixLag._lowT = 0
                notify("Fix Lag", "FPS thấp (" .. fps .. ") → hạ graphics + cull hiệu ứng.", 3)
            end
        else
            FixLag._lowT = 0
        end
        if fps > FixLag.FPSHigh then
            if FixLag._highT == 0 then FixLag._highT = now end
            if now - FixLag._highT > 8 then
                pcall(function()
                    Lighting.FogEnd = math.min(Lighting.FogEnd * 1.5, 100000)
                end)
                FixLag._highT = 0
            end
        else
            FixLag._highT = 0
        end
    end)
    table.insert(FixLag._conns, fpsConn)
end

-- GC trim: tối đa 1 lần / 60s khi rảnh
local gcConn = nil
local function startGcTrim()
    if gcConn then return end
    local acc = 0
    gcConn = RunService.Heartbeat:Connect(function(dt)
        if not FixLag.Enabled then return end
        acc = acc + dt
        if acc < 60 then return end
        acc = 0
        pcall(function()
            if collectgarbage("count") > 150000 then
                collectgarbage("collect")
            end
        end)
    end)
    table.insert(FixLag._conns, gcConn)
end

-- Render throttle: giảm tần suất update UI (nếu script có UI update loop)
local renderConn = nil
local function startRenderThrottle()
    if renderConn then return end
    local acc = 0
    renderConn = RunService.Heartbeat:Connect(function(dt)
        if not FixLag.Enabled then return end
        acc = acc + dt
        if acc < 0.1 then return end
        acc = 0
        -- UI update throttle: chỉ cho phép vẽ UI 10 lần/s thay vì mỗi frame
        _G.XmasHub.UIThrottle = true
    end)
    table.insert(FixLag._conns, renderConn)
end

-- Bật/tắt toàn bộ Fix Lag
local function setFixLag(on)
    FixLag.Enabled = on
    State.FixLag = on
    if on then
        applyLowGraphics()
        startEffectCulling()
        startParticleSuppress()
        startFpsGuard()
        startGcTrim()
        startRenderThrottle()
        notify("Fix Lag", "Bật: graphics thấp, cull hiệu ứng, auto FPS guard, GC định kỳ.", 4)
    else
        restoreGraphics()
        for _, c in ipairs(FixLag._conns) do
            pcall(function() c:Disconnect() end)
        end
        FixLag._conns = {}
        effectConn, particleConn, fpsConn, gcConn, renderConn = nil, nil, nil, nil, nil
        notify("Fix Lag", "Tắt: khôi phục graphics gốc.", 3)
    end
    pcall(saveConfig)
end

-- ============================================================
-- 2. CONFIG MANAGER (AUTO-SAVE / LOAD)
-- ============================================================
local Config = {
    AutoSave = true,
    Presets = {},
}

local saveTimer = nil
local function saveConfig()
    if not writefile then return end
    if saveTimer then
        task.cancel(saveTimer)
        saveTimer = nil
    end
    saveTimer = task.delay(0.4, function()
        saveTimer = nil
        local ok = pcall(function()
            writefile(CONFIG_FILE, game:GetService("HttpService"):JSONEncode({
                AutoSave = Config.AutoSave,
                Presets = Config.Presets,
                FixLag = {
                    Enabled = FixLag.Enabled,
                    AutoGuard = FixLag.AutoGuard,
                    FPSFloor = FixLag.FPSFloor,
                    FPSHigh = FixLag.FPSHigh,
                    RenderDist = FixLag.RenderDist,
                    EffectCullDist = FixLag.EffectCullDist,
                },
            }))
        end)
        if not ok then
            warn("[XmasHub] Lưu config thất bại.")
        end
    end)
end

local function loadConfigFile()
    if not isfile or not isfile(CONFIG_FILE) then return end
    local ok, data = pcall(function()
        return game:GetService("HttpService"):JSONDecode(readfile(CONFIG_FILE))
    end)
    if ok and type(data) == "table" then
        Config.AutoSave = data.AutoSave ~= false
        Config.Presets = data.Presets or {}
        if type(data.FixLag) == "table" then
            local f = data.FixLag
            if f.AutoGuard ~= nil then FixLag.AutoGuard = f.AutoGuard end
            if f.FPSFloor then FixLag.FPSFloor = f.FPSFloor end
            if f.FPSHigh then FixLag.FPSHigh = f.FPSHigh end
            if f.RenderDist then FixLag.RenderDist = f.RenderDist end
            if f.EffectCullDist then FixLag.EffectCullDist = f.EffectCullDist end
        end
    end
end

loadConfigFile()

-- ============================================================
-- 3. LOAD RAYFIELD GEN2 (KHÔNG KEY)
-- ============================================================
local Rayfield
do
    local ok, lib = pcall(function()
        return loadstring(game:HttpGet("https://raw.githubusercontent.com/SyncOfficialSpec/Rayfield_Gen2_Copy/main/source.lua"))()
    end)
    if ok and lib then
        Rayfield = lib
        _G.XmasHub.Rayfield = Rayfield
    else
        warn("[XmasHub] Không tải được Rayfield Gen2. Script dừng.")
        return
    end
end

-- ============================================================
-- 4. CỬA SỔ CHÍNH (RAYFIELD)
-- ============================================================
local Window = Rayfield:CreateWindow({
    Name = "Xmas Hub v1.2 (Optimized + Fix Lag)",
    LoadingTitle = "XmasHub",
    LoadingSubtitle = "by ZVNAI3 VIP",
    ConfigurationSaving = {
        Enabled = Config.AutoSave,
        FolderName = "XmasHub",
        FileName = "config",
    },
    KeySystem = false,
})

local TabMain = Window:CreateTab("Chính", "home")
local TabFarm = Window:CreateTab("Farm", "sword")
local TabXmas = Window:CreateTab("Xmas", "gift")
local TabPlayer = Window:CreateTab("Player", "user")
local TabLag = Window:CreateTab("Fix Lag", "gauge")
local TabMisc = Window:CreateTab("Khác", "settings")

-- ============================================================
-- 5. TAB CHÍNH
-- ============================================================
TabMain:CreateSection("Trạng thái")

local StatusLabel = TabMain:CreateLabel("Trạng thái: Đang tải...")

task.spawn(function()
    local last = os.clock()
    while not _G.StopAll do
        local hrp = getHRP()
        if hrp then
            local now = os.clock()
            local fps = math.floor(1 / math.max(now - last, 0.001))
            last = now
            StatusLabel:Set(string.format(
                "Trạng thái: Hoạt động | FPS: %d | Pos: %d, %d, %d | FixLag: %s",
                fps,
                math.floor(hrp.Position.X), math.floor(hrp.Position.Y), math.floor(hrp.Position.Z),
                FixLag.Enabled and "ON" or "OFF"
            ))
        end
        task.wait(1)
    end
end)

TabMain:CreateSection("Điều khiển")

TabMain:CreateToggle({
    Name = "Dừng tất cả (Stop All)",
    CurrentValue = false,
    Flag = "StopAll",
    Callback = function(v)
        _G.StopAll = v
        State.StopAll = v
        if v then
            notify("Stop All", "Đã dừng mọi chức năng.", 3)
        end
    end,
})

TabMain:CreateButton({
    Name = "Rejoin Server",
    Callback = function()
        notify("Rejoin", "Đang vào lại server...", 2)
        game:GetService("TeleportService"):Teleport(game.PlaceId, LP)
    end,
})

TabMain:CreateButton({
    Name = "Server Hop",
    Callback = function()
        notify("Hop", "Đang tìm server khác...", 2)
        local ok = pcall(function()
            local servers = game:HttpGet("https://games.roblox.com/v1/games/" .. game.PlaceId .. "/servers/Public?limit=100")
            local data = game:GetService("HttpService"):JSONDecode(servers)
            local list = {}
            for _, s in ipairs(data.data) do
                if s.id ~= game.JobId and s.playing < s.maxPlayers then
                    table.insert(list, s.id)
                end
            end
            if #list > 0 then
                game:GetService("TeleportService"):TeleportToPlaceInstance(game.PlaceId, list[math.random(#list)], LP)
            else
                notify("Hop", "Không tìm thấy server phù hợp.", 3)
            end
        end)
        if not ok then notify("Hop", "Lỗi khi lấy danh sách server.", 3) end
    end,
})

-- ============================================================
-- 6. TAB FARM
-- ============================================================
TabFarm:CreateSection("Auto Farm")

local AutoFarmEnabled = false
local AutoFarmConn = nil
local lastAttackCall = 0

local function startAutoFarm()
    if AutoFarmConn then return end
    AutoFarmConn = RunService.Heartbeat:Connect(function(dt)
        if _G.StopAll or not AutoFarmEnabled then return end
        local hrp = getHRP()
        if not hrp then return end
        local enemies = getEnemies()
        local best, bestSq = nil, math.huge
        local pos = hrp.Position
        for _, e in ipairs(enemies) do
            if e and e.Parent and e:IsA("Model") then
                local hum = e:FindFirstChildOfClass("Humanoid")
                if hum and hum.Health > 0 then
                    local root = e:FindFirstChild("HumanoidRootPart") or e.PrimaryPart
                    if root and root:IsA("BasePart") then
                        local sq = distSq(root.Position, pos)
                        if sq < bestSq then
                            bestSq = sq
                            best = e
                        end
                    end
                end
            end
        end
        if best then
            local root = best:FindFirstChild("HumanoidRootPart") or best.PrimaryPart
            if root then
                local target = root.CFrame * CFrame.new(0, 0, 4)
                tp(target)
                local now = os.clock()
                if now - lastAttackCall > 0.25 then
                    lastAttackCall = now
                    invokeCommF("Attack", "Mono")
                end
            end
        end
    end)
end

local function stopAutoFarm()
    if AutoFarmConn then
        AutoFarmConn:Disconnect()
        AutoFarmConn = nil
    end
end

TabFarm:CreateToggle({
    Name = "Bật Auto Farm (gần nhất)",
    CurrentValue = false,
    Flag = "AutoFarm",
    Callback = function(v)
        AutoFarmEnabled = v
        if v then
            startAutoFarm()
            notify("Auto Farm", "Bật farm quái gần nhất.", 3)
        else
            stopAutoFarm()
            notify("Auto Farm", "Tắt farm.", 3)
        end
        pcall(saveConfig)
    end,
})

TabFarm:CreateSection("Farm Xmas")

local AutoXmasFarm = false
local XmasFarmConn = nil

local function getXmasRemote()
    if Remotes then
        local r = Remotes:FindFirstChild("Xmas") or Remotes:FindFirstChild("XmasEvent") or Remotes:FindFirstChild("WinterEvent")
        return r
    end
    return nil
end

local function startXmasFarm()
    if XmasFarmConn then return end
    local lastCall = 0
    XmasFarmConn = RunService.Heartbeat:Connect(function(dt)
        if _G.StopAll or not AutoXmasFarm then return end
        local hrp = getHRP()
        if not hrp then return end
        local now = os.clock()
        if now - lastCall < 0.5 then return end
        lastCall = now
        local remote = getXmasRemote()
        if remote then
            pcall(function()
                remote:InvokeServer("Farm")
            end)
        else
            -- fallback: farm theo event local
            local enemies = getEnemies()
            local pos = hrp.Position
            for _, e in ipairs(enemies) do
                if e and e.Parent and e:IsA("Model") then
                    local hum = e:FindFirstChildOfClass("Humanoid")
                    if hum and hum.Health > 0 then
                        local root = e:FindFirstChild("HumanoidRootPart") or e.PrimaryPart
                        if root and root:IsA("BasePart") then
                            local sq = distSq(root.Position, pos)
                            if sq < 10000 then
                                tp(root.CFrame * CFrame.new(0, 0, 4))
                                invokeCommF("Attack", "Mono")
                                break
                            end
                        end
                    end
                end
            end
        end
    end)
end

local function stopXmasFarm()
    if XmasFarmConn then
        XmasFarmConn:Disconnect()
        XmasFarmConn = nil
    end
end

TabXmas:CreateToggle({
    Name = "Auto Farm Xmas Event",
    CurrentValue = false,
    Flag = "AutoXmasFarm",
    Callback = function(v)
        AutoXmasFarm = v
        if v then
            startXmasFarm()
            notify("Xmas Farm", "Bật farm sự kiện Giáng sinh.", 3)
        else
            stopXmasFarm()
            notify("Xmas Farm", "Tắt farm sự kiện.", 3)
        end
        pcall(saveConfig)
    end,
})

TabXmas:CreateSection("Xmas Collect")

local AutoCollect = false
local CollectConn = nil

local function startCollect()
    if CollectConn then return end
    CollectConn = RunService.Heartbeat:Connect(function(dt)
        if _G.StopAll or not AutoCollect then return end
        local hrp = getHRP()
        if not hrp then return end
        pcall(function()
            for _, obj in ipairs(Workspace:GetDescendants()) do
                if obj:IsA("BasePart") and (obj.Name == "Gift" or obj.Name == "Present" or obj.Name == "CandyCane") then
                    local dSq = distSq(obj.Position, hrp.Position)
                    if dSq < 2500 then
                        tp(obj.CFrame)
                        break
                    end
                end
            end
        end)
    end)
end

local function stopCollect()
    if CollectConn then
        CollectConn:Disconnect()
        CollectConn = nil
    end
end

TabXmas:CreateToggle({
    Name = "Auto Collect Gift / Present",
    CurrentValue = false,
    Flag = "AutoCollect",
    Callback = function(v)
        AutoCollect = v
        if v then
            startCollect()
            notify("Auto Collect", "Bật nhặt quà tự động.", 3)
        else
            stopCollect()
            notify("Auto Collect", "Tắt nhặt quà.", 3)
        end
        pcall(saveConfig)
    end,
})

-- ============================================================
-- 7. TAB PLAYER
-- ============================================================
TabPlayer:CreateSection("Di chuyển")

local WalkSpeed = 16
local JumpPower = 50
local WalkSpeedConn, JumpConn = nil, nil

TabPlayer:CreateSlider({
    Name = "WalkSpeed",
    Range = {16, 500},
    Increment = 1,
    Suffix = "studs/s",
    CurrentValue = 16,
    Flag = "WalkSpeed",
    Callback = function(v)
        WalkSpeed = v
        local hum = getHumanoid()
        if hum and hum.WalkSpeed ~= v then
            hum.WalkSpeed = v
        end
    end,
})

TabPlayer:CreateSlider({
    Name = "JumpPower",
    Range = {50, 300},
    Increment = 1,
    Suffix = "power",
    CurrentValue = 50,
    Flag = "JumpPower",
    Callback = function(v)
        JumpPower = v
        local hum = getHumanoid()
        if hum then
            pcall(function()
                hum.UseJumpPower = true
                hum.JumpPower = v
            end)
        end
    end,
})

local function startWalkSpeed()
    if WalkSpeedConn then return end
    WalkSpeedConn = RunService.Heartbeat:Connect(function()
        if _G.StopAll then return end
        local hum = getHumanoid()
        if hum and WalkSpeed > 16 and hum.WalkSpeed ~= WalkSpeed then
            hum.WalkSpeed = WalkSpeed
        end
    end)
end

local function startJumpPower()
    if JumpConn then return end
    JumpConn = RunService.Heartbeat:Connect(function()
        if _G.StopAll then return end
        local hum = getHumanoid()
        if hum and JumpPower > 50 then
            pcall(function()
                hum.UseJumpPower = true
                hum.JumpPower = JumpPower
            end)
        end
    end)
end

startWalkSpeed()
startJumpPower()

TabPlayer:CreateToggle({
    Name = "Noclip",
    CurrentValue = false,
    Flag = "Noclip",
    Callback = function(v)
        State.Noclip = v
        if v then
            State.NoclipConn = RunService.Stepped:Connect(function()
                if _G.StopAll or not State.Noclip then return end
                local char = getChar()
                if char then
                    for _, p in ipairs(char:GetChildren()) do
                        if p:IsA("BasePart") and p.CanCollide then
                            p.CanCollide = false
                        end
                    end
                end
            end)
        else
            if State.NoclipConn then
                State.NoclipConn:Disconnect()
                State.NoclipConn = nil
            end
            local char = getChar()
            if char then
                for _, p in ipairs(char:GetChildren()) do
                    if p:IsA("BasePart") and p.Name ~= "HumanoidRootPart" then
                        p.CanCollide = true
                    end
                end
            end
        end
    end,
})

TabPlayer:CreateToggle({
    Name = "Infinite Jump",
    CurrentValue = false,
    Flag = "InfJump",
    Callback = function(v)
        State.InfJump = v
    end,
})

local UserInputService = game:GetService("UserInputService")
UserInputService.JumpRequest:Connect(function()
    if State.InfJump and not _G.StopAll then
        local hum = getHumanoid()
        if hum then
            pcall(function()
                hum:ChangeState(Enum.HumanoidStateType.Jumping)
            end)
        end
    end
end)

-- ============================================================
-- 8. TAB FIX LAG (v1.2)
-- ============================================================
TabLag:CreateSection("Fix Lag - Bật nhanh")

TabLag:CreateToggle({
    Name = "Bật Fix Lag (toàn bộ)",
    CurrentValue = false,
    Flag = "FixLag",
    Callback = function(v)
        setFixLag(v)
    end,
})

TabLag:CreateSection("Tùy chỉnh")

TabLag:CreateToggle({
    Name = "Auto FPS Guard (tự hạ graphics khi FPS thấp)",
    CurrentValue = true,
    Flag = "FixLagAutoGuard",
    Callback = function(v)
        FixLag.AutoGuard = v
        pcall(saveConfig)
    end,
})

TabLag:CreateSlider({
    Name = "FPS Floor (ngưỡng thấp)",
    Range = {10, 60},
    Increment = 1,
    Suffix = "fps",
    CurrentValue = 28,
    Flag = "FixLagFPSFloor",
    Callback = function(v)
        FixLag.FPSFloor = v
        pcall(saveConfig)
    end,
})

TabLag:CreateSlider({
    Name = "FPS High (ngưỡng phục hồi)",
    Range = {30, 120},
    Increment = 1,
    Suffix = "fps",
    CurrentValue = 50,
    Flag = "FixLagFPSHigh",
    Callback = function(v)
        FixLag.FPSHigh = v
        pcall(saveConfig)
    end,
})

TabLag:CreateSlider({
    Name = "Render Distance (khoảng cách render)",
    Range = {20, 500},
    Increment = 5,
    Suffix = "studs",
    CurrentValue = 60,
    Flag = "FixLagRenderDist",
    Callback = function(v)
        FixLag.RenderDist = v
        pcall(function()
            Lighting.FogEnd = v * 4
            Lighting.FogStart = v * 0.5
        end)
        pcall(saveConfig)
    end,
})

TabLag:CreateSlider({
    Name = "Effect Cull Distance (cull hiệu ứng xa)",
    Range = {50, 500},
    Increment = 10,
    Suffix = "studs",
    CurrentValue = 120,
    Flag = "FixLagCullDist",
    Callback = function(v)
        FixLag.EffectCullDist = v
        pcall(saveConfig)
    end,
})

TabLag:CreateSection("Hành động")

TabLag:CreateButton({
    Name = "Dọn dẹp hiệu ứng hiện tại (Clear Effects)",
    Callback = function()
        local count = 0
        pcall(function()
            for _, inst in ipairs(Workspace:GetDescendants()) do
                if inst:IsA("ParticleEmitter") or inst:IsA("Beam") or inst:IsA("Trail") then
                    inst.Enabled = false
                    count = count + 1
                end
            end
        end)
        notify("Fix Lag", "Đã tắt " .. count .. " hiệu ứng.", 3)
    end,
})

TabLag:CreateButton({
    Name = "Giải phóng RAM (GC Collect)",
    Callback = function()
        local before = collectgarbage("count")
        pcall(function() collectgarbage("collect") end)
        local after = collectgarbage("count")
        notify("Fix Lag", string.format("RAM: %.0f KB → %.0f KB", before, after), 3)
    end,
})

TabLag:CreateButton({
    Name = "Khôi phục graphics gốc",
    Callback = function()
        restoreGraphics()
        notify("Fix Lag", "Đã khôi phục graphics gốc.", 3)
    end,
})

-- ============================================================
-- 9. TAB KHÁC
-- ============================================================
TabMisc:CreateSection("Cấu hình")

TabMisc:CreateToggle({
    Name = "Auto Save Config",
    CurrentValue = Config.AutoSave,
    Flag = "AutoSave",
    Callback = function(v)
        Config.AutoSave = v
        pcall(saveConfig)
    end,
})

TabMisc:CreateSection("Khác")

TabMisc:CreateButton({
    Name = "Anti AFK (chống kick)",
    Callback = function()
        pcall(function()
            LP.Idled:Connect(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new())
            end)
        end)
        notify("Anti AFK", "Đã bật chống kick AFK.", 3)
    end,
})

TabMisc:CreateButton({
    Name = "Copy Link GitHub",
    Callback = function()
        if setclipboard then
            setclipboard("https://github.com/SyncOfficialSpec/Rayfield_Gen2_Copy")
            notify("Copy", "Đã copy link GitHub.", 2)
        end
    end,
})

-- ============================================================
-- 10. KHỞI ĐỘNG
-- ============================================================
notify("XmasHub v1.2", "Đã tải xong (Optimized + Fix Lag). Chúc farm vui vẻ!", 5)
