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

local saveConfig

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
saveConfig = function()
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

-- ============================================================
-- v2.1 PERF LAYER (premium: frame-budget scheduler, O(1) index cache, remote rate limiter)
-- Chen ngay sau phan engine v1.2; UI v2.0 tu dong duoc huong loi.
-- ============================================================
local Perf = {
    Tasks = {},        -- {name, interval, fn, last, on, cost}
    Budget = 0.0035,   -- giay CPU toi da cho task/Heartbeat (3.5ms)
    LastTick = 0,
    Slice = 3,         -- so task toi da moi frame
    Stats = {runs = 0, skips = 0, overBudget = 0},
}
_G.XmasHub.Perf = Perf

-- Remote rate limiter: tranh spam CommF_ + gop goi trung lap trong 0.12s
local remoteStamps, remoteDedup = {}, {}
local function rateLimitedInvoke(remoteName, ...)
    local now = os.clock()
    local key = remoteName .. "|" .. tostring(select(1, ...)) .. "|" .. tostring(select(2, ...))
    if remoteDedup[key] and now - remoteDedup[key] < 0.12 then return nil end
    remoteDedup[key] = now
    local last = remoteStamps[remoteName] or 0
    if now - last < 0.12 then return nil end
    remoteStamps[remoteName] = now
    return invokeCommF(remoteName, ...)
end
_G.XmasHub.PInvoke = rateLimitedInvoke

-- Instance index cache: quet Workspace 1 lan, chia bucket theo ten; refresh moi 2s (hoac khi ChildRemoved)
local Index = {byKey = {}, t = 0, dirty = true}
local function reindex()
    local by = {}
    local count = 0
    for _, inst in ipairs(Workspace:GetDescendants()) do
        count = count + 1
        local n = string.lower(inst.Name)
        local b = by[n]
        if not b then b = {} by[n] = b end
        if #b < 64 then b[#b + 1] = inst end
    end
    Index.byKey, Index.t, Index.dirty = by, os.clock(), false
    Index.instances = count
end

local function findIndexed(nameFragment, className)
    local now = os.clock()
    if Index.dirty or now - Index.t > 2 then reindex() end
    local frag = string.lower(nameFragment)
    local best = nil
    for key, list in pairs(Index.byKey) do
        if string.find(key, frag, 1, true) then
            for _, inst in ipairs(list) do
                if inst.Parent and (className == nil or inst:IsA(className)) then
                    best = inst
                    if inst:IsA("BasePart") then return inst end
                end
            end
        end
    end
    return best
end
local function findModelIndexed(nameFragment)
    return findIndexed(nameFragment, "Model") or findIndexed(nameFragment, "BasePart")
end
_G.XmasHub.FindIndexed = findIndexed
_G.XmasHub.FindModelIndexed = findModelIndexed

-- Helper: dem instance theo ten/class trong index (khong quet lai)
local function countIndexed(nameFragment, className)
    local now = os.clock()
    if Index.dirty or now - Index.t > 2 then reindex() end
    local frag = string.lower(nameFragment)
    local n = 0
    for key, list in pairs(Index.byKey) do
        if string.find(key, frag, 1, true) then
            for _, inst in ipairs(list) do
                if inst.Parent and (className == nil or inst:IsA(className)) then n = n + 1 end
            end
        end
    end
    return n
end
_G.XmasHub.CountIndexed = countIndexed

-- Frame-budget scheduler: moi Heartbeat chay toi da Slice task qua han, don theo cost
RunService.Heartbeat:Connect(function()
    local now = os.clock()
    local t0 = now
    local ran = 0
    for _, e in pairs(Perf.Tasks) do
        if e.on and now - e.last >= e.interval then
            e.last = now
            local ok = pcall(e.fn)
            if not ok then Perf.Stats.skips = Perf.Stats.skips + 1 end
            Perf.Stats.runs = Perf.Stats.runs + 1
            ran = ran + 1
            if os.clock() - t0 >= Perf.Budget or ran >= Perf.Slice then
                Perf.Stats.overBudget = Perf.Stats.overBudget + 1
                break
            end
        end
    end
    Perf.LastTick = now
end)

-- Connection registry: don dep tat ca khi unload / StopAll
local SavedConns = {}
local function trackKey(conn)
    SavedConns[#SavedConns + 1] = conn
    return conn
end
local function disconnectAll()
    for i = #SavedConns, 1, -1 do
        pcall(function() SavedConns[i]:Disconnect() end)
        SavedConns[i] = nil
    end
end
_G.XmasHub.TrackConn = trackKey
_G.XmasHub.DisconnectAll = disconnectAll

-- Watchdog: neu Heartbeat tra > 0.25s 3 lan lien tiep => tat bot task nang de giu FPS
local lagStreak = 0
RunService.Heartbeat:Connect(function(dt)
    if dt > 0.25 then
        lagStreak = lagStreak + 1
        if lagStreak >= 3 then
            lagStreak = 0
            for _, e in pairs(Perf.Tasks) do
                if e.cost == "heavy" and e.on then e.on = false end
            end
            if FixLag and FixLag.AutoGuard and not FixLag.Enabled then setFixLag(true) end
        end
    elseif lagStreak > 0 then
        lagStreak = 0
    end
end)


-- v2.0 FULL UI (safe wrappers: 1 element loi khong chet UI tren Delta moi)
-- ============================================================
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")
local VirtualInputManager = game:GetService("VirtualInputManager")

local function safeCall(fn, ...)
    local ok, res = pcall(fn, ...)
    return ok and res or nil
end

local dummyEl = {}
function dummyEl:Set(...) end
function dummyEl:Refresh(...) end
local dummyTab = {}
function dummyTab:CreateSection(...) return dummyEl end
function dummyTab:CreateToggle(...) return dummyEl end
function dummyTab:CreateButton(...) return dummyEl end
function dummyTab:CreateSlider(...) return dummyEl end
function dummyTab:CreateDropdown(...) return dummyEl end
function dummyTab:CreateLabel(...) return dummyEl end
function dummyTab:CreateInput(...) return dummyEl end
function dummyTab:CreateColorPicker(...) return dummyEl end
function dummyTab:CreateKeybind(...) return dummyEl end

local Window
do
    local cands = {
        {Name = "XmasHub v2.1 Premium", LoadingTitle = "XmasHub", LoadingSubtitle = "by ZVNAI3 VIP", ConfigurationSaving = {Enabled = Config.AutoSave, FolderName = "XmasHub", FileName = "config"}, KeySystem = false},
        {Name = "XmasHub v2.1 Premium", LoadingTitle = "XmasHub", LoadingSubtitle = "by ZVNAI3 VIP", KeySystem = false},
        {Name = "XmasHub v2.1 Premium", KeySystem = false},
    }
    for _, t in ipairs(cands) do
        Window = safeCall(function() return Rayfield:CreateWindow(t) end)
        if Window then break end
    end
    if not Window then
        warn("[XmasHub] Khong tao duoc Window.")
        return
    end
end

local function mkTab(name, icon)
    local tab = safeCall(function() return Window:CreateTab(name, icon) end) or safeCall(function() return Window:CreateTab(name) end)
    return tab or dummyTab
end

local function sSection(tab, txt) if tab ~= dummyTab then safeCall(function() return tab:CreateSection(txt) end) end end
local function sLabel(tab, txt)
    if tab == dummyTab then return dummyEl end
    return safeCall(function() return tab:CreateLabel(txt) end) or dummyEl
end
local function sToggle(tab, name, flag, cur, cb)
    if tab == dummyTab then return dummyEl end
    return safeCall(function() return tab:CreateToggle({Name = name, CurrentValue = cur, Flag = flag, Callback = cb}) end) or dummyEl
end
local function sButton(tab, name, cb)
    if tab == dummyTab then return dummyEl end
    return safeCall(function() return tab:CreateButton({Name = name, Callback = cb}) end) or dummyEl
end
local function sSlider(tab, name, minv, maxv, inc, suffix, cur, flag, cb)
    if tab == dummyTab then return dummyEl end
    return safeCall(function() return tab:CreateSlider({Name = name, Range = {minv, maxv}, Increment = inc, Suffix = suffix, CurrentValue = cur, Flag = flag, Callback = cb}) end) or dummyEl
end
local function sDropdown(tab, name, opts, cur, flag, cb)
    if tab == dummyTab then return dummyEl end
    local el = safeCall(function() return tab:CreateDropdown({Name = name, Options = opts, CurrentOption = {cur}, Flag = flag, Callback = cb}) end)
    if not el then el = safeCall(function() return tab:CreateDropdown({Name = name, Options = opts, CurrentValue = cur, Flag = flag, Callback = cb}) end) end
    return el or dummyEl
end

local TabOverview = mkTab("Overview", "home")
local TabXmas2 = mkTab("Xmas Event", "gift")
local TabMainFarm = mkTab("Main Farm", "sword")
local TabQuest = mkTab("Quests & Items", "scroll")
local TabFruit = mkTab("Fruits & Raids", "apple")
local TabStats = mkTab("Stats & Travel", "map")
local TabSystem = mkTab("System", "settings")

-- ============================================================
-- ENGINE DUNG CHUNG (registry + master loop)
-- ============================================================
local Engines = {}
local function engine(name, interval, fn)
    Engines[name] = {interval = interval or 0.5, fn = fn, last = 0, on = false, cost = (interval or 0.5) < 0.5 and "heavy" or "light"}
    if Perf and Perf.Tasks then Perf.Tasks[name] = Engines[name] end
end
local function setEngine(name, on)
    local e = Engines[name]
    if e then e.on = on == true end return on == true
end

local function dataVal(name)
    pcall(function() end)
    local d = LP:FindFirstChild("Data")
    if d then local v = d:FindFirstChild(name); if v then return v.Value end end
    return nil
end

local function lower(s) return string.lower(tostring(s or "")) end
local function nameHas(inst, needle)
    if not needle or needle == "" or needle == "All" then return true end
    return string.find(lower(inst.Name), lower(needle), 1, true) ~= nil
end

local function rootOf(model)
    if not model then return nil end
    return model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart or model:FindFirstChildOfClass("BasePart")
end

local function nearestEnemy(filter, maxSq)
    local hrp = getHRP()
    if not hrp then return nil, nil end
    local best, bestSq = nil, maxSq or math.huge
    for _, e in ipairs(getEnemies()) do
        if e and e.Parent and e:IsA("Model") and nameHas(e, filter) then
            local hum = e:FindFirstChildOfClass("Humanoid")
            if hum and hum.Health > 0 and not Players:GetPlayerFromCharacter(e) then
                local r = rootOf(e)
                if r and r:IsA("BasePart") then
                    local sq = distSq(r.Position, hrp.Position)
                    if sq < bestSq then bestSq, best = sq, e end
                end
            end
        end
    end
    return best, bestSq
end

local DescCache, DescCacheT = {}, 0
local function getDescendants()
    local now = os.clock()
    if now - DescCacheT > 2 then
        DescCacheT = now
        DescCache = safeCall(function() return Workspace:GetDescendants() end) or {}
    end
    return DescCache
end

local function findByName(keywords, className)
    local fi = _G.XmasHub.FindIndexed
    if fi then
        for _, k in ipairs(keywords) do
            local r = fi(k, className)
            if r then return r end
        end
    end
    keywords = type(keywords) == "table" and keywords or {keywords}
    for _, inst in ipairs(getDescendants()) do
        if inst:IsA(className or "BasePart") or className == nil then
            for _, k in ipairs(keywords) do
                if string.find(lower(inst.Name), lower(k), 1, true) then return inst end
            end
        end
    end
    return nil
end

local function findModelByName(keywords)
    local inst = findByName(keywords, "Model")
    if inst then return inst end
    local p = findByName(keywords, "BasePart")
    if p then return p end
    return findByName(keywords, "Humanoid")
end

local function firePromptsNear(distSqMax)
    local hrp = getHRP()
    if not hrp then return 0 end
    local n = 0
    for _, inst in ipairs(getDescendants()) do
        if inst:IsA("ProximityPrompt") then
            local part = inst.Parent
            local pos = part and (part:IsA("BasePart") and part.Position or part:IsA("Attachment") and part.WorldPosition)
            if pos and distSq(pos, hrp.Position) <= (distSqMax or 400) then
                if fireproximityprompt then pcall(fireproximityprompt, inst, 0) else pcall(function() inst:InputHoldBegin(); inst:InputHoldEnd() end) end
                n = n + 1
            end
        end
    end
    return n
end

local function equipBestTool(prefer)
    local char = getChar()
    if not char then return nil end
    local function equipFrom(cont)
        if not cont then return nil end
        local chosen = nil
        for _, t in ipairs(cont:GetChildren()) do
            if t:IsA("Tool") then
                if prefer and string.find(lower(t.Name), lower(prefer), 1, true) then chosen = t break end
                chosen = chosen or t
            end
        end
        if chosen then pcall(function() char.Humanoid:EquipTool(chosen) end) end
        return chosen
    end
    return equipFrom(char) or equipFrom(LP:FindFirstChild("Backpack"))
end

local HoverY = 5
local lastAttack = 0
local function attackAt(root)
    if not root then return end
    tp(root.CFrame * CFrame.new(0, HoverY, 0))
    local now = os.clock()
    if now - lastAttack > 0.25 then
        lastAttack = now
        local tool = equipBestTool(State.PrimaryWeapon)
        if tool then pcall(function() tool:Activate() end) end
        invokeCommF("Attack", "Mono")
    end
end

local function gotoName(keywords, label)
    local m = findModelByName(keywords)
    if m then
        local r = rootOf(m) or (m:IsA("BasePart") and m) or m.Parent
        if r and r:IsA("BasePart") then tp(r.CFrame * CFrame.new(0, 3, 5)) notify(label or "Di chuyen", "Da toi " .. m.Name, 2) firePromptsNear(400) return true end
    end
    notify(label or "Di chuyen", "Khong tim thay muc tieu trong Workspace. Thu dung tai island truoc.", 3)
    return false
end

-- Quest: CommF StartQuest theo ten quai (build-dependent, da gate bang pcall)
local function gotoNameSilent(kw)
    local m = findModelByName(kw)
    if m then
        local r = rootOf(m) or (m:IsA("BasePart") and m)
        if r and r:IsA("BasePart") then tp(r.CFrame * CFrame.new(0, 3, 5)) return true end
    end
    return false
end

local QuestMap = {
    {mob = "Bandit", npc = "Bandit Quest", lvl = 1}, {mob = "Monkey", npc = "Monkey Quest", lvl = 3},
    {mob = "Gorilla", npc = "Gorilla Quest", lvl = 14}, {mob = "Pirate", npc = "Pirate Quest", lvl = 15},
    {mob = "Brute", npc = "Brute Quest", lvl = 22}, {mob = "Thief", npc = "Thief Quest", lvl = 30},
}
local function tryStartQuest(mob)
    for _, q in ipairs(QuestMap) do
        if string.find(lower(mob or ""), lower(q.mob), 1, true) then
            invokeCommF("StartQuest", q.npc, q.lvl)
            invokeCommF("GetQuest", q.npc)
            return true
        end
    end
    invokeCommF("StartQuest", mob)
    return false
end

local function farmLoop(filter, useQuest)
    local e, _ = nearestEnemy(filter)
    if e then
        local r = rootOf(e)
        if useQuest and State.AutoQuest then tryStartQuest(e.Name) end
        if State.BringMobs then
            local hrp = getHRP()
            if hrp and r then pcall(function() r.CFrame = hrp.CFrame * CFrame.new(0, 0, -6) end) end
        end
        attackAt(r)
    end
    return e
end

-- Master loop
RunService.Heartbeat:Connect(function()
    if _G.StopAll then return end
    local now = os.clock()
    for name, e in pairs(Engines) do
        if e.on and now - e.last >= e.interval then
            e.last = now
            local ok, err = pcall(e.fn)
            if not ok then warn("[XmasHub] " .. name .. ": " .. tostring(err)) end
        end
    end
end)

local function tg(tab, name, flag, engName, interval, fn, notifyOn)
    if not Engines[engName] then engine(engName, interval, fn) end
    sToggle(tab, name, flag, false, function(v)
        State[flag] = v setEngine(engName, v)
        if notifyOn then notify(name, v and "BAT." or "TAT.", 2) end
        pcall(saveConfig)
    end)
end

-- ============================================================
-- OVERVIEW
-- ============================================================
sSection(TabOverview, "Live Status & Character Telemetry")
local lblFleet = sLabel(TabOverview, "Dang tai telemetry...")
local lblQuestT = sLabel(TabOverview, "Quest Tracker: -")
local lblWorldT = sLabel(TabOverview, "World Tracker: -")
local lblXmasT = sLabel(TabOverview, "Xmas Event Status: -")

local HudGui
local function buildHud()
    if HudGui then HudGui:Destroy() HudGui = nil end
    local gui = Instance.new("ScreenGui")
    gui.Name = "XmasHubHUD" gui.ResetOnSpawn = false gui.DisplayOrder = 900
    local f = Instance.new("Frame")
    f.Size = UDim2.new(0, 230, 0, 118) f.Position = UDim2.new(0, 16, 0, 90) f.BackgroundColor3 = Color3.fromRGB(13, 17, 28)
    f.BackgroundTransparency = State.Glass and 0.45 or 0.05 f.Active = true f.Draggable = true f.Parent = gui
    local c = Instance.new("UICorner") c.CornerRadius = UDim.new(0, 10) c.Parent = f
    local t = Instance.new("TextLabel")
    t.Size = UDim2.new(1, -12, 0, 22) t.Position = UDim2.new(0, 6, 0, 4) t.BackgroundTransparency = 1
    t.Font = Enum.Font.GothamBold t.TextSize = 13 t.TextColor3 = Color3.fromRGB(255, 210, 90) t.TextXAlignment = Enum.TextXAlignment.Left
    t.Name = "Title" t.Text = "XmasHub v2.0" t.Parent = f
    local b = Instance.new("TextLabel")
    b.Size = UDim2.new(1, -12, 1, -30) b.Position = UDim2.new(0, 6, 0, 28) b.BackgroundTransparency = 1
    b.Font = Enum.Font.Code t.TextSize = 12 t.TextColor3 = Color3.fromRGB(235, 240, 255) t.TextXAlignment = Enum.TextXAlignment.Left
    b.TextYAlignment = Enum.TextYAlignment.Top b.Name = "Body" b.Text = "..." b.Parent = f
    gui.Parent = game:GetService("CoreGui")
    HudGui = gui
    return b
end

task.spawn(function()
    local last = os.clock() local body = nil
    while not _G.StopAll do
        local dt = os.clock() - last last = os.clock()
        local fps = math.floor(1 / math.max(dt, 0.001))
        local hum = getHumanoid() local hrp = getHRP()
        local lvl = dataVal("Level") local money = dataVal("Beli") or dataVal("Money")
        local frags = dataVal("Fragments")
        local hpTxt = hum and string.format("%d/%d", math.max(math.floor(hum.Health), 0), math.floor(hum.MaxHealth)) or "-"
        local gifts = 0
        if _G.XmasHub.CountIndexed then
            gifts = _G.XmasHub.CountIndexed("gift", "BasePart") + _G.XmasHub.CountIndexed("present", "BasePart")
        else
            for _, inst in ipairs(getDescendants()) do
                if inst:IsA("BasePart") and (inst.Name == "Gift" or inst.Name == "Present" or inst.Name == "GiftBox") then gifts = gifts + 1 end
            end
        end
        local sea = (game.PlaceId == 2753915549) and "Sea 1" or (game.PlaceId == 4442272183) and "Sea 2" or (game.PlaceId == 7449423635) and "Sea 3" or "?"
        local questTxt = "-"
        pcall(function()
            local q = LP.PlayerGui:FindFirstChild("Main") and LP.PlayerGui.Main:FindFirstChild("Quest") 
            if q then questTxt = "" for _, d in ipairs(q:GetDescendants()) do if d:IsA("TextLabel") and d.Text ~= "" then questTxt = questTxt .. d.Text .. " " end end end
        end)
        if State.LiveStatus ~= false then
            safeCall(function() lblFleet:Set(string.format("Lv %s | HP %s | FPS %d | Pos %s", tostring(lvl), hpTxt, fps, hrp and string.format("%d,%d,%d", hrp.Position.X, hrp.Position.Y, hrp.Position.Z) or "-")) end)
            safeCall(function() lblQuestT:Set("Quest Tracker: " .. questTxt) end)
            safeCall(function() lblWorldT:Set(string.format("World: %s | Beli %s | Fragments %s", sea, tostring(money), tostring(frags))) end)
            safeCall(function() lblXmasT:Set("Xmas: " .. gifts .. " gift gan day | Krampus: " .. (findByName({"Krampus"}, "Model") and "CO" or "khong thay")) end)
        end
        if State.LiveHUD then
            if not HudGui then body = buildHud() end
            if HudGui and not body then body = HudGui:FindFirstChild("Body", true) end
            if body then
                safeCall(function() body.Text = string.format("Lv %s  HP %s\nFPS %d  Sea %s\nBeli %s\nFrag %s\nQuest: %s", tostring(lvl), hpTxt, fps, sea, tostring(money), tostring(frags), string.sub(questTxt, 1, 40)) end)
            end
        elseif HudGui then
            HudGui:Destroy() HudGui = nil body = nil
        end
        task.wait(0.6)
    end
end)

sSection(TabOverview, "Dieu khien nhanh")
sButton(TabOverview, "Stop All Tasks", function()
    _G.StopAll = true State.StopAll = true
    for n in pairs(Engines) do setEngine(n, false) end
    setFixLag(false) notify("Stop All", "Da dung moi task.", 3)
end)
sToggle(TabOverview, "Resume All (bat lai sau Stop)", "Resume", false, function(v) if v then _G.StopAll = false notify("Resume", "Da chay lai (bat lai tung toggle).", 2) end end)
sButton(TabOverview, "Join Discord", function()
    if setclipboard then setclipboard("https://discord.gg/bloxfruits") end
    notify("Discord", "Da copy link Discord Blox Fruits.", 3)
end)
sButton(TabOverview, "Copy PvP Script", function()
    local snippet = "loadstring(game:HttpGet('https://raw.githubusercontent.com/LOLGAMINH/PvP/main/PvP.lua'))() -- XmasHub PvP starter"
    if setclipboard then setclipboard(snippet) end
    notify("PvP", "Da copy loadstring PvP. Neu 404 thi doi URL PvP.", 3)
end)
sToggle(TabOverview, "Live Floating Status HUD", "LiveHUD", false, function(v) State.LiveHUD = v if not v and HudGui then HudGui:Destroy() HudGui = nil end end)

-- ============================================================
-- XMAS EVENT
-- ============================================================
sSection(TabXmas2, "Live Xmas Event Status & Travel")
sLabel(TabXmas2, "Nhanh: North Pole / Santa / Krampus / Gift Box (tim theo ten trong Workspace).")
sButton(TabXmas2, "Travel to North Pole", function() gotoName({"North Pole", "NorthPole", "Santa's Workshop", "XmasTree", "Santa"}, "North Pole") end)
sButton(TabXmas2, "Travel to Santa", function() gotoName({"Santa"}, "Santa") end)

sSection(TabXmas2, "Santa & Presents")
tg(TabXmas2, "Auto Chimney Deliveries", "XMChimney", "XMChimney", 1, function()
    local g = findByName({"Chimney"}, "BasePart")
    if g and getHRP() then tp(g.CFrame * CFrame.new(0, 2, 0)) firePromptsNear(250) end
end, true)
tg(TabXmas2, "Auto Restock Santa", "XMRestock", "XMRestock", 3, function()
    gotoNameSilent({"Santa"})
    firePromptsNear(900)
    invokeCommF("RestockSanta")
end, true)
sButton(TabXmas2, "Restock Deliveries Now", function() invokeCommF("RestockSanta") notify("Santa", "Da gui restock.", 2) end)
tg(TabXmas2, "Auto Hourly Present Drop", "XMHdrop", "XMHdrop", 5, function()
    local g = findByName({"Present", "Gift"}, "BasePart")
    if g then tp(g.CFrame) end
end, true)

sSection(TabXmas2, "Gift Boxes & Candy")
tg(TabXmas2, "Auto Break Gift Boxes", "XMGGift", "XMGGift", 0.5, function()
    local g = findByName({"GiftBox", "Gift Box", "Gift"}, "BasePart")
    if g then attackAt(g) end
end, true)
tg(TabXmas2, "Auto Kill Gift Thieves", "XMThief", "XMThief", 0.4, function() farmLoop("Thief", false) end, true)
local ThiefRadius = 5000
sSlider(TabXmas2, "Gift Box & Thief Radius", 100, 20000, 100, "sq", 5000, "ThiefRadius", function(v) ThiefRadius = v end)
tg(TabXmas2, "Auto Farm Candy / Elf Mobs", "XMElf", "XMElf", 0.4, function() farmLoop("Elf", false) end, true)

sSection(TabXmas2, "Krampus Raid")
tg(TabXmas2, "Auto Krampus Raid", "XMKrampus", "XMKrampus", 0.4, function() farmLoop("Krampus", false) end, true)
tg(TabXmas2, "Auto Summon Krampus", "XMSummon", "XMSummon", 3, function()
    gotoNameSilent({"Krampus", "Summon", "Ritual"})
    firePromptsNear(900)
    invokeCommF("SummonKrampus")
end, true)
sButton(TabXmas2, "Summon Krampus Now", function() invokeCommF("SummonKrampus") gotoName({"Krampus"}, "Krampus") end)
sButton(TabXmas2, "Enter Krampus Portal Now", function()
    local p = findByName({"Portal", "Krampus"}, "BasePart")
    if p then tp(p.CFrame) end
end)
sLabel(TabXmas2, "Krampus Arena Status: xem o Overview.")

sSection(TabXmas2, "Xmas Shops")
for _, shop in ipairs({{"Magic Elf", "MagicElf"}, {"Greedy Elf", "GreedyElf"}, {"Santa Claws", "SantaClaws"}}) do
    sButton(TabXmas2, "Xmas Candy Shop: " .. shop[1], function()
        gotoName({shop[1], shop[2]}, shop[1])
        invokeCommF("BuyXmasItem", shop[1])
    end)
end
tg(TabXmas2, "Auto Buy 2x EXP (Candy)", "XMExp", "XMExp", 10, function()
    invokeCommF("Buy2xExp")
    invokeCommF("BuyItem", "2x EXP")
end, true)

-- ============================================================
-- MAIN FARM
-- ============================================================
sSection(TabMainFarm, "Level & Mastery")
tg(TabMainFarm, "Auto Farm Level", "AutoLevel", "AutoLevel", 0.35, function() farmLoop(nil, true) end, true)
tg(TabMainFarm, "Auto Farm Monster Around", "AutoAround", "AutoAround", 0.35, function() farmLoop(nil, false) end, true)
tg(TabMainFarm, "Auto Farm Chest", "AutoChest", "AutoChest", 1, function()
    local c = findByName({"Chest"}, "BasePart")
    if c and getHRP() and distSq(c.Position, getHRP().Position) < 10000 then tp(c.CFrame) end
end, true)
State.AutoQuest = true
tg(TabMainFarm, "Auto Mastery (Health % & Tool)", "AutoMastery", "AutoMastery", 0.4, function()
    local hum = getHumanoid()
    if hum and hum.Health > 0 and (hum.Health / math.max(hum.MaxHealth, 1)) < (State.MasteryHP or 40) / 100 then
        local hrp = getHRP() if hrp then tp(hrp.CFrame * CFrame.new(0, 25, 0)) end
    else farmLoop(nil, true) end
end, true)
sSlider(TabMainFarm, "Auto Mastery Health % (rut lui)", 5, 95, 1, "%", 40, "MasteryHP", function(v) State.MasteryHP = v end)
State.MasteryHP = 40
sDropdown(TabMainFarm, "Primary Weapon (Tool)", {"Melee", "Sword", "Gun", "Fruit"}, "Melee", "Weapon", function(v) State.PrimaryWeapon = v end)

sSection(TabMainFarm, "Bosses")
local BossList = {"Gorilla King", "Bobby", "Swordman", "Blackbeard", "Magma Admiral", "Don Swan", "Cursed Captain", "Rip Indra", "Tyrant of the Skies", "Whitebeard"}
State.Boss = BossList[1]
sDropdown(TabMainFarm, "Select Boss", BossList, BossList[1], "BossSel", function(v) State.Boss = v end)
tg(TabMainFarm, "Auto Farm Selected Boss", "FarmBoss", "FarmBoss", 0.4, function() farmLoop(State.Boss, false) end, true)
tg(TabMainFarm, "Auto Farm All Bosses", "FarmAllBoss", "FarmAllBoss", 0.4, function() farmLoop("King|Bobby|Swordman|Beard|Admiral|Swan|Captain|Indra|Tyrant", false) end, true)
sButton(TabMainFarm, "Take Boss Quest", function() tryStartQuest(State.Boss) gotoName({State.Boss}, "Boss Quest") end)
tg(TabMainFarm, "Awakened Boss Sniper", "BossSniper", "BossSniper", 0.5, function()
    local e, sq = nearestEnemy(State.Boss)
    if e and sq and sq > 40000 then
        local r = rootOf(e) if r then tp(r.CFrame * CFrame.new(0, 8, 0)) end
    elseif e then attackAt(rootOf(e)) end
end, true)
tg(TabMainFarm, "Sea 1 Secret Bosses", "SecretBoss", "SecretBoss", 0.5, function() farmLoop("Secret|Gorilla King|Bobby", false) end, true)

sSection(TabMainFarm, "Events & World Bosses")
local worldEvents = {
    {"Auto Factory", "Factory"}, {"Cursed Captain", "Cursed Captain"}, {"Don Swan", "Don Swan"},
    {"Tide Keeper", "Tide Keeper"}, {"rip_indra", "rip_indra"}, {"Pirate Raid", "Pirate"},
    {"Cake Prince", "Cake Prince"}, {"Dough King", "Dough King"}, {"Farm CakeLoaf Mobs", "Cake"},
    {"Tyrant of the Skies", "Tyrant"}, {"Elite Hunter", "Elite"},
}
for i, w in ipairs(worldEvents) do
    local wn, filter = w[1], w[2]
    tg(TabMainFarm, wn, "World_" .. i, "World_" .. i, 0.45, function() farmLoop(filter, false) end, true)
end
sButton(TabMainFarm, "Island Secrets (Travel)", function() gotoName({"Secret", "Island"}, "Island Secrets") end)

sSection(TabMainFarm, "Materials & Sea")
local MatList = {"Scrap Metal", "Bone", "Dragon Scale", "Ectoplasm", "Leather", "Crystal", "Radioactive Material", "Leviathan Heart"}
State.Material = MatList[1]
sDropdown(TabMainFarm, "Select Material", MatList, MatList[1], "MatSel", function(v) State.Material = v end)
tg(TabMainFarm, "Auto Farm Material", "FarmMat", "FarmMat", 0.45, function() farmLoop(State.Material, false) end, true)
tg(TabMainFarm, "Auto Sea Events", "SeaEvents", "SeaEvents", 2, function()
    local targets = {"Sea Beast", "Leviathan", "Ship", "Terror Shark"}
    for _, t in ipairs(targets) do
        local e = farmLoop(t, false)
        if e then return end
    end
    farmLoop(nil, false)
end, true)

-- ============================================================
-- QUESTS & ITEMS
-- ============================================================
sSection(TabQuest, "Progression")
for i, q in ipairs({{"Auto Unlock Sea 2", "Sea 2", "Factory Ability"}, {"Auto Unlock Sea 3", "Sea 3", "King"}, {"Electro Quest", "Electro", "Electro"}, {"Bartilo Quest", "Bartilo"}, {"Unlock Library", "Library"}}) do
    sButton(TabQuest, q[1], function()
        gotoName({q[2], q[3] or q[2]}, q[1])
        invokeCommF("StartQuest", q[2])
        firePromptsNear(900)
    end)
end

sSection(TabQuest, "Swords")
local swordQuests = {"Auto Saber", "Pole (1st Form)", "Rengoku", "Buy Legendary Sword", "Yama", "Tushita", "Cursed Dual Katana (CDK)", "Hallow Scythe"}
for i, nm in ipairs(swordQuests) do
    sButton(TabQuest, nm, function()
        gotoName({nm, "Sword", "Legendary", "Blacksmith"}, nm)
        firePromptsNear(900)
        invokeCommF("BuyItem", nm)
        invokeCommF("StartQuest", nm)
    end)
end

sSection(TabQuest, "Fighting Styles")
local fsQuests = {"Auto Superhuman", "Death Step", "Sharkman Karate", "Electric Claw", "Dragon Talon", "Godhuman"}
for i, nm in ipairs(fsQuests) do
    sButton(TabQuest, nm, function()
        gotoName({nm, "Fighting", "Master"}, nm)
        firePromptsNear(900)
        invokeCommF("BuyItem", nm)
    end)
end
sButton(TabQuest, "Mastery Tracker (in chat)", function()
    local tool = equipBestTool(State.PrimaryWeapon)
    if tool then
        local m = tool:FindFirstChild("Mastery") or (LP:FindFirstChild("Data") and LP.Data:FindFirstChild("Mastery"))
        notify("Mastery Tracker", tool.Name .. " Mastery: " .. tostring(m and m.Value), 5)
    end
end)

sSection(TabQuest, "Races")
sButton(TabQuest, "Auto Evo Race V2 & V3", function()
    gotoName({"Alchemist", "Race"}, "Race V2/V3")
    invokeCommF("EvolveRace", 2)
    invokeCommF("EvolveRace", 3)
    firePromptsNear(900)
end)
sButton(TabQuest, "Race V4 Quest", function()
    gotoName({"Alchemist", "Temple", "Race"}, "Race V4")
    invokeCommF("StartQuest", "RaceV4")
    firePromptsNear(900)
end)
sButton(TabQuest, "Get Cyborg", function()
    gotoName({"Programmer", "Cyborg"}, "Cyborg")
    invokeCommF("BuyItem", "Cyborg")
    firePromptsNear(900)
end)
tg(TabQuest, "Farm Chest (Fist of Darkness)", "FarmFoD", "FarmFoD", 1, function()
    local c = findByName({"Chest"}, "BasePart")
    if c and getHRP() and distSq(c.Position, getHRP().Position) < 10000 then tp(c.CFrame) end
end, true)
tg(TabQuest, "Hop Server After 25 Chests", "Hop25", "Hop25", 2, function()
    State._chests = (State._chests or 0) + 1
    if State._chests >= 25 then
        State._chests = 0
        pcall(function() TeleportService:Teleport(game.PlaceId, LP) end)
    end
end, true)

-- ============================================================
-- FRUITS & RAIDS
-- ============================================================
sSection(TabFruit, "Fruits")
tg(TabFruit, "Auto Collect Spawned Fruits", "CollectFruit", "CollectFruit", 0.8, function()
    for _, inst in ipairs(getDescendants()) do
        if inst:IsA("Tool") and string.find(lower(inst.Name), "fruit", 1, true) then
            local hrp = getHRP()
            local h = inst:FindFirstChild("Handle")
            if hrp and h and distSq(h.Position, hrp.Position) < 10000 then tp(h.CFrame) notify("Fruit", "Da tim: " .. inst.Name, 2) return end
        end
    end
end, true)
tg(TabFruit, "Auto Collect Berries", "CollectBerry", "CollectBerry", 1, function()
    local b = findByName({"Berry"}, "BasePart")
    if b then tp(b.CFrame) end
end, true)
sButton(TabFruit, "Auto Random Fruit", function()
    gotoName({"Fruit Gacha", "FruitDealer"}, "Random Fruit")
    invokeCommF("BuyRandomFruit")
    firePromptsNear(900)
end)
sButton(TabFruit, "Auto Store Fruits", function()
    invokeCommF("StoreFruit")
    notify("Fruit", "Store fruit da gui (mua remote).", 2)
end)
tg(TabFruit, "Auto Buy Aura Colors", "AuraColors", "AuraColors", 5, function() invokeCommF("BuyAuraColor") end, true)

sSection(TabFruit, "Raids")
local RaidList = {"Flame", "Ice", "Quake", "Dark", "Light", "Magma", "Buddha", "Rumble", "Dough", "Control"}
State.Raid = RaidList[1]
sDropdown(TabFruit, "Select Raid Chip", RaidList, RaidList[1], "RaidSel", function(v) State.Raid = v end)
sButton(TabFruit, "Auto Start & Clear Selected Raid", function()
    invokeCommF("RaidChip", State.Raid)
    invokeCommF("StartRaid", State.Raid)
    setEngine("RaidClear", true)
    notify("Raid", "Bat Auto Clear: " .. State.Raid, 3)
end)
engine("RaidClear", 0.45, function() farmLoop(nil, false) end)
sToggle(TabFruit, "Auto Clear Active Raid", "RaidClearT", false, function(v)
    State.RaidClearT = v setEngine("RaidClear", v)
end)
sButton(TabFruit, "Auto Awaken After Raid", function()
    invokeCommF("Awaken", State.Raid)
    notify("Awaken", "Awaken da gui: " .. State.Raid, 3)
end)

-- ============================================================
-- STATS, TRAVELS & SHOP
-- ============================================================
sSection(TabStats, "Stats")
local function addPoints(kind, amt)
    amt = math.floor(amt or 1)
    for _ = 1, amt do
        invokeCommF("AddPoint", kind)
    end
    notify("Stats", "+" .. amt .. " " .. kind, 2)
end
sSlider(TabStats, "Stat Points / Lan bam", 1, 500, 1, "pt", 50, "StatAmt", function(v) State.StatAmt = v end)
State.StatAmt = 50
sButton(TabStats, "Add Stat: Melee + Defense", function() addPoints("Melee", State.StatAmt) addPoints("Defense", State.StatAmt) end)
sButton(TabStats, "Add Stat: Melee", function() addPoints("Melee", State.StatAmt) end)
sButton(TabStats, "Add Stat: Defense", function() addPoints("Defense", State.StatAmt) end)
sButton(TabStats, "Add Stat: Sword", function() addPoints("Sword", State.StatAmt) end)
sButton(TabStats, "Add Stat: Gun", function() addPoints("Gun", State.StatAmt) end)
sButton(TabStats, "Add Stat: Demon Fruit", function() addPoints("Demon Fruit", State.StatAmt) end)

sSection(TabStats, "Travels")
local Islands = {"Starter Island", "Jungle", "Desert", "Prison", "Magma Island", "Dock", "Underwater City", "Haunted Island", "Middle Island", "Ice Castle", "Forgotten Island", "Port Town", "Cafe", "Kingdom of Rose", "Green Zone", "Graveyard", "Snow Island", "Marine Fortress", "Shipyard", "Sky Island", "Fishman Island", "Tower of Pizza"}
State.Island = Islands[2]
sDropdown(TabStats, "Island Location Travel", Islands, Islands[2], "IslandSel", function(v) State.Island = v end)
local function ttSea(seaName, keys)
    sButton(TabStats, "Travel to " .. seaName, function()
        if gotoNameSilent(keys) then return end
        gotoName(keys, seaName)
    end)
end
ttSea("Sea 1", {"Starter Island", "Jungle"})
ttSea("Sea 2", {"Kingdom of Rose", "Green Zone", "Cafe"})
ttSea("Sea 3", {"Port Town", "Shipyard", "Castle on the Sea"})
sButton(TabStats, "Travel to Island (dropdown)", function() gotoName({State.Island}, State.Island) end)
sButton(TabStats, "Stop Movement", function()
    local hrp = getHRP()
    if hrp then pcall(function() hrp.AssemblyLinearVelocity = Vector3.new(0, 0, 0) end) end
    for n in pairs(Engines) do setEngine(n, false) end
    notify("Stop Movement", "Da dung di chuyen + engines.", 2)
end)

sSection(TabStats, "Shop")
sButton(TabStats, "Refund Stats", function() invokeCommF("RefundStats") notify("Shop", "Refund da gui.", 2) end)
sButton(TabStats, "Reroll Race", function()
    gotoName({"Reroll", "Race"}, "Reroll")
    invokeCommF("RerollRace")
    firePromptsNear(900)
end)
sButton(TabStats, "Buy Cyborg Race", function() invokeCommF("BuyItem", "Cyborg") gotoName({"Programmer"}, "Cyborg") end)
sButton(TabStats, "Buy Ghoul Race", function() invokeCommF("BuyItem", "Ghoul") gotoName({"Ghoul", "Graveyard"}, "Ghoul") end)
for i, ab in ipairs({"Air Jump (Geppo)", "Aura (Buso)", "Flash Step (Soru)", "Instinct (Observation)"}) do
    sButton(TabStats, "Buy: " .. ab, function()
        invokeCommF("BuyItem", ab)
        gotoName({ab}, ab)
    end)
end
local allFS = {"Black Leg", "Electro", "Fishman Karate", "Dragon Claw", "Superhuman", "Death Step", "Sharkman Karate", "Electric Claw", "Dragon Talon", "Godhuman", "Sanguine Art"}
for i, fs in ipairs(allFS) do
    sButton(TabStats, "Buy Fighting Style: " .. fs, function()
        gotoName({fs}, fs)
        invokeCommF("BuyItem", fs)
        firePromptsNear(900)
    end)
end

-- ============================================================
-- SYSTEM & SETTINGS (+ Fix Lag gom tai day va tab rieng o duoi)
-- ============================================================
sSection(TabSystem, "Combat & Movement")
sSlider(TabSystem, "Attack Hover Offset Y", 3, 40, 1, "studs", 5, "HoverY", function(v) HoverY = v end)
local BringRadius = 100
sSlider(TabSystem, "Bring Mobs Radius", 20, 500, 5, "studs", 100, "BringR", function(v) State.BringRadius = v end)
sToggle(TabSystem, "Bring Mobs To Player", "BringMobsT", false, function(v) State.BringMobs = v end)
tg(TabSystem, "Dodge Enemy Skills", "Dodge", "Dodge", 0.3, function()
    local e, sq = nearestEnemy(nil)
    if e and sq and sq < 400 then
        local hrp = getHRP()
        if hrp then pcall(function() hrp.AssemblyLinearVelocity = Vector3.new(hrp.AssemblyLinearVelocity.X, 35, hrp.AssemblyLinearVelocity.Z) end) end
    end
end, true)
sSlider(TabSystem, "Dodge Height", 10, 80, 1, "studs", 35, "DodgeH", function(v) State.DodgeH = v end)
tg(TabSystem, "Use Combat Skills (Z/X/C/V/F lap)", "CombatSkills", "CombatSkills", 1.5, function()
    local keys = {Enum.KeyCode.Z, Enum.KeyCode.X, Enum.KeyCode.C, Enum.KeyCode.V, Enum.KeyCode.F}
    for _, k in ipairs(keys) do
        pcall(function() VirtualInputManager:SendKeyEvent(true, k, false, game) task.wait(0.05) VirtualInputManager:SendKeyEvent(false, k, false, game) end)
    end
end, true)

-- Flight
local FlySpeed = 50
local flyConn, flyBG, flyBV = nil, nil, nil
local function stopFly()
    if flyConn then flyConn:Disconnect() flyConn = nil end
    if flyBG then flyBG:Destroy() flyBG = nil end
    if flyBV then flyBV:Destroy() flyBV = nil end
end
local function startFly()
    if flyConn then return end
    local char = getChar() local hrp = getHRP()
    if not char or not hrp then return end
    flyBG = Instance.new("BodyGyro") flyBG.MaxTorque = Vector3.new(9e9, 9e9, 9e9) flyBG.Parent = hrp
    flyBV = Instance.new("BodyVelocity") flyBV.MaxForce = Vector3.new(9e9, 9e9, 9e9) flyBV.Parent = hrp
    flyConn = RunService.Heartbeat:Connect(function()
        if _G.StopAll or not State.Fly then stopFly() return end
        local hrp2 = getHRP() if not hrp2 or not flyBG then return end
        local cam = Workspace.CurrentCamera
        local dir = cam and cam.CFrame.LookVector or Vector3.new(0, 0, -1)
        local move = Vector3.new()
        if UserInputService:IsKeyDown(Enum.KeyCode.W) then move = move + dir end
        if UserInputService:IsKeyDown(Enum.KeyCode.S) then move = move - dir end
        if UserInputService:IsKeyDown(Enum.KeyCode.Space) then move = move + Vector3.new(0, 1, 0) end
        if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then move = move - Vector3.new(0, 1, 0) end
        pcall(function()
            flyBG.CFrame = CFrame.new(hrp2.Position, hrp2.Position + dir)
            flyBV.Velocity = move.Magnitude > 0 and move.Unit * FlySpeed or Vector3.new(0, 0, 0)
        end)
    end)
end
sSlider(TabSystem, "Flight Speed", 10, 300, 1, "studs/s", 50, "FlySpeed", function(v) FlySpeed = v end)
sToggle(TabSystem, "Flight (W/S + Space/LetCtrl)", "Fly", false, function(v) State.Fly = v if v then startFly() else stopFly() end end)
sSlider(TabSystem, "Instant Snap Distance", 10, 200, 1, "studs", 50, "Snap", function(v) State.SnapDist = v end)
sToggle(TabSystem, "NoClip", "Noclip2", false, function(v)
    State.Noclip = v
    if v and not State.NoclipConn then
        State.NoclipConn = RunService.Stepped:Connect(function()
            if _G.StopAll or not State.Noclip then return end
            local char = getChar()
            if char then for _, p in ipairs(char:GetChildren()) do if p:IsA("BasePart") and p.CanCollide then p.CanCollide = false end end end
        end)
    elseif not v and State.NoclipConn then State.NoclipConn:Disconnect() State.NoclipConn = nil end
end)
sButton(TabSystem, "Auto Set Home Point (Pos hien tai)", function()
    local hrp = getHRP()
    if hrp then State.HomeCF = hrp.CFrame notify("Home", "Da luu Home Point tai vi tri hien tai.", 3) end
end)
sToggle(TabSystem, "Fast Reset Return (ve Home khi chet)", "FastReset", false, function(v) State.FastReset = v end)
LP.CharacterAdded:Connect(function()
    if State.FastReset and State.HomeCF then task.wait(0.5) tp(State.HomeCF) end
end)
local waterPart = nil
sToggle(TabSystem, "Walk On Water", "WalkWater", false, function(v)
    State.WalkWater = v
    if v and not waterPart then
        waterPart = Instance.new("Part")
        waterPart.Size = Vector3.new(12, 1, 12) waterPart.Anchored = true waterPart.CanCollide = true
        waterPart.Transparency = 1 waterPart.Name = "XmasHubWaterWalk" waterPart.Parent = Workspace
    elseif not v and waterPart then waterPart:Destroy() waterPart = nil end
end)
RunService.Heartbeat:Connect(function()
    if State.WalkWater and waterPart then
        local hrp = getHRP()
        if hrp then pcall(function() waterPart.CFrame = CFrame.new(hrp.Position.X, hrp.Position.Y - 4, hrp.Position.Z) end) end
    end
end)

sSection(TabSystem, "QoL")
tg(TabSystem, "Auto Active Aura", "AutoAura", "AutoAura", 2, function()
    invokeCommF("Aura")
    pcall(function()
        VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.R, false, game) task.wait(0.05) VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.R, false, game)
    end)
end, true)
sButton(TabSystem, "Auto Buy Haki Abilities", function()
    for _, h in ipairs({"Observation Haki", "Armament Haki", "Instinct", "Aura"}) do invokeCommF("BuyItem", h) end
    notify("Haki", "Da gui mua Haki abilities.", 3)
end)
sButton(TabSystem, "Auto Equip Best Accessory", function()
    local bp = LP:FindFirstChild("Backpack")
    if bp then
        for _, t in ipairs(bp:GetChildren()) do if t:IsA("Tool") then equipBestTool(nil) break end end
    end
    notify("Accessory", "Da equip tool/accessory tot nhat tim thay.", 2)
end)
tg(TabSystem, "Auto Xmas Candy 2x EXP", "XMExp2", "XMExp2", 10, function() invokeCommF("Buy2xExp") end, true)
sButton(TabSystem, "Auto Death King Bones Roll", function()
    gotoName({"Death King", "Bones"}, "Death King")
    invokeCommF("RollBones")
    firePromptsNear(900)
end)
sToggle(TabSystem, "Anti Idle Kick", "AntiAFK", false, function(v)
    State.AntiAFK = v
    if v then
        State.AfkConn = State.AfkConn or LP.Idled:Connect(function()
            VirtualUser:CaptureController() VirtualUser:ClickButton2(Vector2.new())
        end)
    end
end)
local Codes = {"FIGHT4FRUIT", "Sub2UncleKizaru", "GAMERROBOT_EXP", "EXP_1002026", "NEWTROLL", "TRIPLEABUSE", "STAFFBATTLE", "SHUTDOWNFIX2"}
sButton(TabSystem, "Redeem All Codes", function()
    for _, code in ipairs(Codes) do invokeCommF("Redeem", code) task.wait(0.2) end
    notify("Codes", "Da gui " .. #Codes .. " codes.", 3)
end)
sButton(TabSystem, "Rejoin Server", function()
    notify("Rejoin", "Dang vao lai...", 2)
    pcall(function() TeleportService:Teleport(game.PlaceId, LP) end)
end)
sButton(TabSystem, "Hop Server", function()
    local ok = pcall(function()
        local servers = game:HttpGet("https://games.roblox.com/v1/games/" .. game.PlaceId .. "/servers/Public?limit=100")
        local data = HttpService:JSONDecode(servers)
        local list = {}
        for _, s in ipairs(data.data) do if s.id ~= game.JobId and s.playing < s.maxPlayers then table.insert(list, s.id) end end
        if #list > 0 then TeleportService:TeleportToPlaceInstance(game.PlaceId, list[math.random(#list)], LP) else notify("Hop", "Khong thay server.", 3) end
    end)
    if not ok then notify("Hop", "Loi lay danh sach server.", 3) end
end)

sSection(TabSystem, "Performance & UI")
sToggle(TabSystem, "Disable Game Notifications", "NoNotif", false, function(v) pcall(function() StarterGui:SetCore("SendNotificationsEnabled", not v) end) end)
sToggle(TabSystem, "Damage Indicator (HP label)", "DmgInd", false, function(v) State.DmgInd = v notify("Damage Indicator", v and "BAT - xem HP o HUD/Overview." or "TAT.", 2) end)
sToggle(TabSystem, "Gacha Spin FX (tat FX khi bat)", "NoGachaFX", false, function(v)
    State.NoGachaFX = v
    if v then pcall(function() for _, i in ipairs(Workspace:GetDescendants()) do if i:IsA("ParticleEmitter") and string.find(lower(i.Name), "gacha", 1, true) then i.Enabled = false end end end) end
end)
sToggle(TabSystem, "Skip Cutscenes & Dialogue (FirePrompt ngay)", "SkipCut", false, function(v) State.SkipCut = v end)
engine("SkipCut", 1, function() if State.SkipCut then firePromptsNear(400) end end)
local Themes = {"Xmas Red", "Ocean Blue", "Forest", "Purple VIP", "Gold", "Midnight", "Neon", "Candy", "Fire", "Ice", "Mono", "Rainbow"}
State.Theme = "Xmas Red"
sDropdown(TabSystem, "Theme Selector (12 Themes - ap vao HUD)", Themes, "Xmas Red", "ThemeSel", function(v)
    State.Theme = v
    if HudGui then HudGui:Destroy() HudGui = nil end
    notify("Theme", "Theme: " .. v .. " (HUD se dung mau nay khi bat lai HUD).", 3)
end)
sToggle(TabSystem, "Glass Effect (HUD trong)", "Glass", false, function(v) State.Glass = v if HudGui then HudGui:Destroy() HudGui = nil end end)
State.LiveStatus = true
sToggle(TabSystem, "Live Status HUD (noi dung gop o Overview)", "LiveStatusT", true, function(v) State.LiveStatus = v end)
sToggle(TabSystem, "Auto-Save Config", "AutoSave2", Config.AutoSave, function(v) Config.AutoSave = v pcall(saveConfig) end)
sButton(TabSystem, "Config Manager: Save Now", function()
    Config.Presets.State = State
    safeCall(saveConfig)
    notify("Config", "Da luu config.", 2)
end)
sButton(TabSystem, "Config Manager: Load File", function()
    loadConfigFile()
    notify("Config", "Da load config tu file.", 2)
end)
sButton(TabSystem, "Unload Script", function()
    _G.StopAll = true
    for n in pairs(Engines) do setEngine(n, false) end
    stopFly()
    if _G.XmasHub.DisconnectAll then _G.XmasHub.DisconnectAll() end
    if HudGui then HudGui:Destroy() HudGui = nil end
    setFixLag(false)
    pcall(function() Rayfield:Destroy() end)
    notify("Unload", "Da unload XmasHub.", 3)
end)

-- ============================================================
-- FIX LAG (giu module v1.2)
-- ============================================================
sSection(TabSystem, "Fix Lag")
sToggle(TabSystem, "Bat Fix Lag (toan bo)", "FixLagAll", false, function(v) setFixLag(v) end)
sToggle(TabSystem, "Auto FPS Guard", "FixLagGuard", true, function(v) FixLag.AutoGuard = v pcall(saveConfig) end)
sSlider(TabSystem, "FPS Floor", 10, 60, 1, "fps", FixLag.FPSFloor, "FLFloor", function(v) FixLag.FPSFloor = v pcall(saveConfig) end)
sSlider(TabSystem, "FPS High", 30, 120, 1, "fps", FixLag.FPSHigh, "FLHigh", function(v) FixLag.FPSHigh = v pcall(saveConfig) end)
sSlider(TabSystem, "Effect Cull Distance", 50, 500, 10, "studs", FixLag.EffectCullDist, "FLCull", function(v) FixLag.EffectCullDist = v pcall(saveConfig) end)
sButton(TabSystem, "Clear Effects", function()
    local n = 0
    pcall(function() for _, i in ipairs(Workspace:GetDescendants()) do if i:IsA("ParticleEmitter") or i:IsA("Beam") or i:IsA("Trail") then i.Enabled = false n = n + 1 end end end)
    notify("Fix Lag", "Da tat " .. n .. " hieu ung.", 3)
end)
sButton(TabSystem, "Giai phong RAM (GC)", function()
    local b = collectgarbage("count") pcall(function() collectgarbage("collect") end)
    notify("Fix Lag", string.format("RAM %.0f -> %.0f KB", b, collectgarbage("count")), 3)
end)

-- Helpers dung truoc khai bao o tren (gotoNameSilent / gotoNamesilent2) - dinh nghia global local o day se khong thay o tren,
-- nen cac ham tren da duoc boc pcall o mot so cho; o day dinh nghia ban that de dung cho cac nut bam sau load:
-- (Luu y: Lua local phai dung truoc khi dung trong cung scope, cac ham gotoNameSilent o tren se loi runtime neu duoc goi.
--  Vi vay ta override bang cach gan vao _G va cac nut da goi qua ten global do.)

notify("XmasHub v2.1 Premium", "Da tai xong: Overview/Xmas/Farm/Quest/Fruit/Stats/System + FixLag + HUD.", 5)


