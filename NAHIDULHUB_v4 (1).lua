--[[
    NAHIDULHUB v3  (no key system, no external UI library)
    - Sidebar GUI with collapsible groups + draggable logo button that opens/closes it
    - Themes (NH Red default + switcher)
    - Auto-save / auto-load config (writefile/readfile)
    - Auto Farm Level, Auto Chest, Auto Kill Player, Sea Events
      (Terrorshark / Leviathan / Sailboat), Aim Lock, ESP, Teleport

    Written for Blox Fruits-style games. Game-specific names/remotes are
    marked with "TODO / VERIFY" - they change between game updates.
]]

--====================================================================--
-- 0. RE-EXECUTE GUARD (unloads any older copy first)
--====================================================================--
if getgenv().NH_Unload then pcall(getgenv().NH_Unload) end

--====================================================================--
-- 1. SERVICES
--====================================================================--
local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local TweenService      = game:GetService("TweenService")
local HttpService       = game:GetService("HttpService")
local UserInputService  = game:GetService("UserInputService")
local VirtualUser       = game:GetService("VirtualUser")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace         = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer
local Camera      = Workspace.CurrentCamera

--====================================================================--
-- 2. GLOBAL STATE + CONFIG (AUTO SAVE)
--====================================================================--
local FOLDER = "NAHIDULHUB"
local FILE   = FOLDER .. "/config.json"

local Defaults = {
    -- Farm
    AutoFarmLevel = false, AutoQuest = true, FastAttack = true,
    AutoChest = false, AutoHaki = false,
    Weapon = "Melee", FarmOffset = 8,
    -- PvP
    AutoKillPlayer = false, KillRange = 500,
    AimLock = false, AimFOV = 250, AimSmooth = 25,
    SafeRetreat = false, RetreatHealthPct = 30,
    -- Sea events
    AutoBuyBoat = false, BoatName = "Beast Hunter",
    AutoSail = false, AutoTerrorshark = false, AutoLeviathan = false,
    SeaOffset = 35,
    -- Visuals
    PlayerESP = false, FruitChestESP = false,
    -- Teleport
    SelectedLocation = "", TweenSpeed = 150,
    -- Misc / Settings
    AntiAFK = true, AutoSave = true, Theme = "NH Red",
}

getgenv().HubSettings = {}
local HubSettings = getgenv().HubSettings
for k, v in pairs(Defaults) do HubSettings[k] = v end
HubSettings._Retreating = false
HubSettings._Unloaded   = false

local function SaveConfig()
    if not writefile then return false end
    local ok = pcall(function()
        if makefolder and isfolder and not isfolder(FOLDER) then makefolder(FOLDER) end
        local out = {}
        for k in pairs(Defaults) do out[k] = HubSettings[k] end
        writefile(FILE, HttpService:JSONEncode(out))
    end)
    return ok
end

local function LoadConfig()
    if not (isfile and readfile and isfile(FILE)) then return false end
    local ok, data = pcall(function() return HttpService:JSONDecode(readfile(FILE)) end)
    if not ok or type(data) ~= "table" then return false end
    for k, v in pairs(data) do
        if Defaults[k] ~= nil and type(v) == type(Defaults[k]) then
            HubSettings[k] = v
        end
    end
    return true
end

local savePending = false
local function MarkDirty() -- debounced auto-save
    if not HubSettings.AutoSave or savePending then return end
    savePending = true
    task.delay(1, function()
        savePending = false
        SaveConfig()
    end)
end

LoadConfig()

--====================================================================--
-- 3. EDITABLE DATA
--====================================================================--
-- Teleport spots. TODO: replace with real coordinates for your game.
local Locations = {
    ["Spawn"]    = Vector3.new(0, 10, 0),
    ["Island 1"] = Vector3.new(500, 10, 0),
    ["Island 2"] = Vector3.new(-500, 10, 300),
}
local SAFE_ZONE_POSITION = Vector3.new(0, 500, 0) -- TODO: safe place to flee to

-- Level -> quest table (Sea 1 starter examples, VERIFY names for your game
-- version and extend for Sea 2 / Sea 3).
-- { min level, max level, quest name, quest number, mob name }
local QuestTable = {
    {   1,   9, "BanditQuest1", 1, "Bandit" },
    {  10,  14, "JungleQuest",  1, "Monkey" },
    {  15,  29, "JungleQuest",  2, "Gorilla" },
    {  30,  39, "BuggyQuest1",  1, "Pirate" },
    {  40,  59, "BuggyQuest1",  2, "Brute" },
    {  60,  74, "DesertQuest",  1, "Desert Bandit" },
    {  75,  89, "DesertQuest",  2, "Desert Officer" },
    {  90,  99, "SnowQuest",    1, "Snow Bandit" },
    { 100, 119, "SnowQuest",    2, "Snowman" },
}

local WeaponTips = { Melee = "Melee", Sword = "Sword", Fruit = "Blox Fruit", Gun = "Gun" }

--====================================================================--
-- 4. UTILITIES
--====================================================================--
local Utils = {}
local ActiveTween = nil
local Connections = {}

function Utils.Char()  return LocalPlayer.Character end
function Utils.Root()  local c = Utils.Char(); return c and c:FindFirstChild("HumanoidRootPart") end
function Utils.Hum()   local c = Utils.Char(); return c and c:FindFirstChildOfClass("Humanoid") end

function Utils.HealthPct()
    local h = Utils.Hum()
    if h and h.MaxHealth > 0 then return h.Health / h.MaxHealth * 100 end
    return 100
end

function Utils.ModelRoot(m)
    if not m then return nil end
    if m:IsA("BasePart") then return m end
    return m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart or m:FindFirstChildWhichIsA("BasePart", true)
end

function Utils.TweenTo(pos, speed)
    local root = Utils.Root()
    if not root then return nil end
    if ActiveTween then ActiveTween:Cancel() end
    local dist = (root.Position - pos).Magnitude
    local dur = math.max(dist / (speed or HubSettings.TweenSpeed), 0.05)
    ActiveTween = TweenService:Create(root, TweenInfo.new(dur, Enum.EasingStyle.Linear), { CFrame = CFrame.new(pos) })
    ActiveTween:Play()
    return ActiveTween
end

function Utils.CancelTween()
    if ActiveTween then ActiveTween:Cancel(); ActiveTween = nil end
end

-- Tween and wait until done (or cancelled)
function Utils.TweenWait(pos, speed)
    local t = Utils.TweenTo(pos, speed)
    if t then t.Completed:Wait() end
end

-- Hover above a target. Long distance = tween, short distance = direct set.
function Utils.Hover(targetRoot, offset)
    local root = Utils.Root()
    if not (root and targetRoot) then return end
    local goal = targetRoot.Position + Vector3.new(0, offset, 0)
    if (root.Position - goal).Magnitude > 60 then
        Utils.TweenWait(goal)
    else
        root.CFrame = CFrame.lookAt(goal, targetRoot.Position)
        root.AssemblyLinearVelocity = Vector3.zero
    end
end

function Utils.LocationNames()
    local n = {}
    for name in pairs(Locations) do n[#n + 1] = name end
    table.sort(n)
    return n
end

-- Generic loop runner: one loop per key, stops when the flag turns off.
local running = {}
local Starters = {}
local function RunLoop(key, interval, fn)
    if running[key] then return end
    running[key] = true
    task.spawn(function()
        while HubSettings[key] and not HubSettings._Unloaded do
            local ok, err = pcall(fn)
            if not ok then warn("[NAHIDULHUB] " .. key .. " error: " .. tostring(err)) end
            task.wait(type(interval) == "function" and interval() or interval)
        end
        running[key] = false
    end)
end

--====================================================================--
-- 5. FEATURES
--====================================================================--
-- Remote used by the game for most actions. VERIFY path in your game.
local function GetCommF()
    local remotes = ReplicatedStorage:FindFirstChild("Remotes")
    return remotes and remotes:FindFirstChild("CommF_")
end

----------------------------------------------------------------------
-- 5A. COMBAT HELPERS
----------------------------------------------------------------------
local Combat = {}

function Combat.Equip()
    local char, hum = Utils.Char(), Utils.Hum()
    if not (char and hum) then return end
    local want = WeaponTips[HubSettings.Weapon] or HubSettings.Weapon
    for _, t in ipairs(char:GetChildren()) do
        if t:IsA("Tool") and t.ToolTip == want then return end -- already equipped
    end
    for _, t in ipairs(LocalPlayer.Backpack:GetChildren()) do
        if t:IsA("Tool") and t.ToolTip == want then hum:EquipTool(t); return end
    end
end

function Combat.Attack()
    -- Generic click. TODO (optional): replace/add the game's attack
    -- RemoteEvent here for faster hits.
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton1(Vector2.new(851, 158))
    end)
    local char = Utils.Char()
    local tool = char and char:FindFirstChildOfClass("Tool")
    if tool then pcall(function() tool:Activate() end) end
end

function Combat.AttackInterval()
    return HubSettings.FastAttack and 0.05 or 0.2
end

function Combat.FindEnemy(nameFilter)
    local root = Utils.Root()
    local folder = Workspace:FindFirstChild("Enemies") -- VERIFY enemy folder
    if not (root and folder) then return nil end
    local best, bestDist = nil, math.huge
    for _, e in ipairs(folder:GetChildren()) do
        local hum, eRoot = e:FindFirstChildOfClass("Humanoid"), e:FindFirstChild("HumanoidRootPart")
        if hum and eRoot and hum.Health > 0 and (not nameFilter or e.Name:find(nameFilter, 1, true)) then
            local d = (root.Position - eRoot.Position).Magnitude
            if d < bestDist then best, bestDist = e, d end
        end
    end
    return best
end

-- Noclip + anti-fall while any farm feature is active
local FARM_KEYS = { "AutoFarmLevel", "AutoKillPlayer", "AutoTerrorshark", "AutoLeviathan", "AutoChest" }
local function AnyFarmOn()
    for _, k in ipairs(FARM_KEYS) do if HubSettings[k] then return true end end
    return false
end
table.insert(Connections, RunService.Stepped:Connect(function()
    if HubSettings._Unloaded or not AnyFarmOn() then return end
    local char = Utils.Char()
    if not char then return end
    for _, p in ipairs(char:GetDescendants()) do
        if p:IsA("BasePart") then p.CanCollide = false end
    end
end))

----------------------------------------------------------------------
-- 5B. AUTO FARM LEVEL
----------------------------------------------------------------------
local function GetQuest(level)
    for _, q in ipairs(QuestTable) do
        if level >= q[1] and level <= q[2] then return q end
    end
    return QuestTable[#QuestTable]
end

local function PlayerLevel()
    local data = LocalPlayer:FindFirstChild("Data")
    local lv = data and data:FindFirstChild("Level")
    return lv and lv.Value or 1
end

Starters.AutoFarmLevel = function()
    RunLoop("AutoFarmLevel", Combat.AttackInterval, function()
        if HubSettings._Retreating then return end
        local q = GetQuest(PlayerLevel())

        -- Accept quest if none is active (VERIFY GUI path + remote args)
        if HubSettings.AutoQuest then
            local pg = LocalPlayer:FindFirstChild("PlayerGui")
            local main = pg and pg:FindFirstChild("Main")
            local questGui = main and main:FindFirstChild("Quest")
            local commF = GetCommF()
            if questGui and not questGui.Visible and commF then
                commF:InvokeServer("StartQuest", q[3], q[4])
            end
        end

        local enemy = Combat.FindEnemy(q[5])
        if enemy then
            Combat.Equip()
            Utils.Hover(enemy:FindFirstChild("HumanoidRootPart"), HubSettings.FarmOffset)
            Combat.Attack()
        end
    end)
end

----------------------------------------------------------------------
-- 5C. AUTO CHEST
----------------------------------------------------------------------
Starters.AutoChest = function()
    RunLoop("AutoChest", 0.5, function()
        local root = Utils.Root()
        if not root then return end
        local best, bestDist = nil, math.huge
        -- VERIFY: chest location. Falls back to scanning Workspace children.
        local sources = { Workspace }
        local chestFolder = Workspace:FindFirstChild("ChestModels")
        if chestFolder then table.insert(sources, chestFolder) end
        for _, src in ipairs(sources) do
            for _, obj in ipairs(src:GetChildren()) do
                if obj.Name:lower():find("chest") then
                    local part = Utils.ModelRoot(obj)
                    if part then
                        local d = (root.Position - part.Position).Magnitude
                        if d < bestDist then best, bestDist = part, d end
                    end
                end
            end
        end
        if best then Utils.TweenWait(best.Position + Vector3.new(0, 3, 0)) end
    end)
end

----------------------------------------------------------------------
-- 5D. AUTO HAKI
----------------------------------------------------------------------
Starters.AutoHaki = function()
    RunLoop("AutoHaki", 2, function()
        local char, commF = Utils.Char(), GetCommF()
        if char and commF and not char:FindFirstChild("HasBuso") then
            commF:InvokeServer("Buso") -- VERIFY remote args
        end
    end)
end

----------------------------------------------------------------------
-- 5E. PVP: AUTO KILL, AIM LOCK, SAFE RETREAT
----------------------------------------------------------------------
local function NearestPlayerChar(maxRange)
    local root = Utils.Root()
    if not root then return nil end
    local best, bestDist = nil, maxRange
    for _, plr in ipairs(Players:GetPlayers()) do
        local c = plr.Character
        if plr ~= LocalPlayer and c then
            local h, r = c:FindFirstChildOfClass("Humanoid"), c:FindFirstChild("HumanoidRootPart")
            if h and r and h.Health > 0 then
                local d = (root.Position - r.Position).Magnitude
                if d < bestDist then best, bestDist = c, d end
            end
        end
    end
    return best
end

Starters.AutoKillPlayer = function()
    RunLoop("AutoKillPlayer", Combat.AttackInterval, function()
        if HubSettings._Retreating then return end
        local target = NearestPlayerChar(HubSettings.KillRange)
        if target then
            Combat.Equip()
            Utils.Hover(target:FindFirstChild("HumanoidRootPart"), HubSettings.FarmOffset)
            Combat.Attack()
        end
    end)
end

Starters.AimLock = function()
    RunLoop("AimLock", 0, function()
        local center = Camera.ViewportSize / 2 -- screen centre (works on mobile)
        local best, bestDist = nil, HubSettings.AimFOV
        for _, plr in ipairs(Players:GetPlayers()) do
            local c = plr.Character
            local head = c and c:FindFirstChild("Head")
            local hum = c and c:FindFirstChildOfClass("Humanoid")
            if plr ~= LocalPlayer and head and hum and hum.Health > 0 then
                local sp, onScreen = Camera:WorldToViewportPoint(head.Position)
                if onScreen then
                    local d = (Vector2.new(sp.X, sp.Y) - center).Magnitude
                    if d < bestDist then best, bestDist = head, d end
                end
            end
        end
        if best then
            local goal = CFrame.lookAt(Camera.CFrame.Position, best.Position)
            Camera.CFrame = Camera.CFrame:Lerp(goal, 1 - HubSettings.AimSmooth / 100)
        end
    end)
end

Starters.SafeRetreat = function()
    RunLoop("SafeRetreat", 0.25, function()
        local hp = Utils.HealthPct()
        if hp <= HubSettings.RetreatHealthPct and not HubSettings._Retreating then
            HubSettings._Retreating = true
            Utils.TweenTo(SAFE_ZONE_POSITION, HubSettings.TweenSpeed * 1.5)
        elseif HubSettings._Retreating and hp >= 90 then
            HubSettings._Retreating = false
        end
    end)
end

----------------------------------------------------------------------
-- 5F. SEA EVENTS: TERRORSHARK, LEVIATHAN, SAILBOAT
----------------------------------------------------------------------
-- Searches likely containers for a sea monster by (partial) name.
local function FindSeaMonster(pattern)
    local containers = { Workspace:FindFirstChild("SeaBeasts"), Workspace:FindFirstChild("Enemies"), Workspace }
    for _, folder in ipairs(containers) do -- VERIFY container names
        if folder then
            for _, m in ipairs(folder:GetChildren()) do
                if m:IsA("Model") and m.Name:lower():find(pattern) then
                    local h = m:FindFirstChildOfClass("Humanoid")
                    if not h or h.Health > 0 then return m end
                end
            end
        end
    end
    return nil
end

local function SeaFightLoop(key, pattern)
    RunLoop(key, Combat.AttackInterval, function()
        if HubSettings._Retreating then return end
        local monster = FindSeaMonster(pattern)
        if monster then
            Combat.Equip()
            Utils.Hover(Utils.ModelRoot(monster), HubSettings.SeaOffset)
            Combat.Attack()
        end
    end)
end

Starters.AutoTerrorshark = function() SeaFightLoop("AutoTerrorshark", "terror") end
Starters.AutoLeviathan   = function() SeaFightLoop("AutoLeviathan", "leviathan") end

Starters.AutoBuyBoat = function()
    RunLoop("AutoBuyBoat", 5, function()
        local commF = GetCommF()
        -- Skip if you already own a boat near you
        local boats = Workspace:FindFirstChild("Boats")
        if boats and #boats:GetChildren() > 0 then return end
        if commF then
            commF:InvokeServer("BuyBoat", HubSettings.BoatName) -- VERIFY remote args
        end
    end)
end

Starters.AutoSail = function()
    RunLoop("AutoSail", 0.5, function()
        local hum, root = Utils.Hum(), Utils.Root()
        if not (hum and root) then return end
        local seat = hum.SeatPart
        if seat and seat:IsA("VehicleSeat") then
            seat.Throttle = 1 -- drive forward
            seat.Steer = 0
            return
        end
        -- Not seated: find the nearest boat seat and sit
        local boats = Workspace:FindFirstChild("Boats") -- VERIFY folder name
        if not boats then return end
        local best, bestDist = nil, 200
        for _, d in ipairs(boats:GetDescendants()) do
            if d:IsA("VehicleSeat") and not d.Occupant then
                local dist = (root.Position - d.Position).Magnitude
                if dist < bestDist then best, bestDist = d, dist end
            end
        end
        if best then best:Sit(hum) end
    end)
end

----------------------------------------------------------------------
-- 5G. ESP
----------------------------------------------------------------------
local ESPObjects, ItemObjects = {}, {}

local function RemovePlayerESP(plr)
    local o = ESPObjects[plr]
    if o then
        pcall(function() o.hl:Destroy() end)
        pcall(function() o.bb:Destroy() end)
        ESPObjects[plr] = nil
    end
end

local function CreatePlayerESP(plr)
    local char = plr.Character
    local head = char and char:FindFirstChild("Head")
    if not head or ESPObjects[plr] then return end

    local hl = Instance.new("Highlight")
    hl.Name = "NH_ESP"
    hl.FillTransparency = 0.7
    hl.OutlineColor = Color3.fromRGB(255, 50, 70)
    hl.Adornee = char
    hl.Parent = char

    local bb = Instance.new("BillboardGui")
    bb.Name = "NH_ESP_Tag"
    bb.Size = UDim2.fromOffset(170, 34)
    bb.StudsOffset = Vector3.new(0, 2.6, 0)
    bb.AlwaysOnTop = true
    bb.Adornee = head
    bb.Parent = head

    local label = Instance.new("TextLabel")
    label.Size = UDim2.fromScale(1, 1)
    label.BackgroundTransparency = 1
    label.TextColor3 = Color3.new(1, 1, 1)
    label.TextStrokeTransparency = 0.4
    label.Font = Enum.Font.GothamBold
    label.TextSize = 13
    label.Parent = bb

    ESPObjects[plr] = { hl = hl, bb = bb, label = label }
end

Starters.PlayerESP = function()
    RunLoop("PlayerESP", 0.5, function()
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer then
                local hum = plr.Character and plr.Character:FindFirstChildOfClass("Humanoid")
                if hum then
                    CreatePlayerESP(plr)
                    local o = ESPObjects[plr]
                    if o then
                        o.label.Text = string.format("%s [%d/%d]", plr.Name, math.floor(hum.Health), math.floor(hum.MaxHealth))
                    end
                else
                    RemovePlayerESP(plr)
                end
            end
        end
    end)
    -- cleanup watcher
    task.spawn(function()
        while HubSettings.PlayerESP and not HubSettings._Unloaded do task.wait(0.5) end
        for plr in pairs(ESPObjects) do RemovePlayerESP(plr) end
    end)
end

local function ClearItemESP()
    for item, hl in pairs(ItemObjects) do
        pcall(function() hl:Destroy() end)
        ItemObjects[item] = nil
    end
end

Starters.FruitChestESP = function()
    RunLoop("FruitChestESP", 1, function()
        for _, obj in ipairs(Workspace:GetChildren()) do
            local n = obj.Name:lower()
            if (n:find("fruit") or n:find("chest")) and (obj:IsA("Model") or obj:IsA("Tool")) and not ItemObjects[obj] then
                local hl = Instance.new("Highlight")
                hl.Name = "NH_ItemESP"
                hl.FillColor = Color3.fromRGB(255, 220, 0)
                hl.FillTransparency = 0.5
                hl.Adornee = obj
                hl.Parent = obj
                ItemObjects[obj] = hl
            end
        end
        for item, hl in pairs(ItemObjects) do
            if not item.Parent then hl:Destroy(); ItemObjects[item] = nil end
        end
    end)
    task.spawn(function()
        while HubSettings.FruitChestESP and not HubSettings._Unloaded do task.wait(0.5) end
        ClearItemESP()
    end)
end

----------------------------------------------------------------------
-- 5H. MISC
----------------------------------------------------------------------
table.insert(Connections, LocalPlayer.Idled:Connect(function()
    if HubSettings.AntiAFK then
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end)
    end
end))

local function TeleportToSelected()
    local pos = Locations[HubSettings.SelectedLocation]
    if not pos then return false, "Select a location first" end
    Utils.TweenTo(pos, HubSettings.TweenSpeed)
    return true
end

--====================================================================--
-- 6. GUI (sidebar + collapsible groups, logo button toggles the menu)
--====================================================================--

-- ====== LOGO SETTINGS (optional) ======
-- Roblox can't load a picture straight from a phone. Use ONE of these:
--  A) Upload your logo to Roblox (Create > Decal/Image), then paste the id:
--       LOGO_ASSET_ID = "rbxassetid://1234567890"
--  B) Put the logo on the web (GitHub raw / imgur direct link) and paste it:
--       LOGO_URL = "https://.../logo.png"
-- If both are empty, a red "NH" badge is drawn instead.
local LOGO_ASSET_ID = ""
local LOGO_URL      = "https://cdn.discordapp.com/attachments/1564094898926260224/1580116320035536957/image_195992dd-1.jpg?ex=6b1a4d7f&is=6b18fbff&hm=001264f901a6dfee791667788d1495cbb131b317589863245c0834d11fa75c1b&"
local APP_VERSION   = "2.1"

local function ResolveLogo()
    if LOGO_ASSET_ID ~= "" then return LOGO_ASSET_ID end
    if LOGO_URL ~= "" and writefile and getcustomasset then
        local ok, res = pcall(function()
            local data = game:HttpGet(LOGO_URL)
            if makefolder and isfolder and not isfolder(FOLDER) then makefolder(FOLDER) end
            writefile(FOLDER .. "/logo.png", data)
            return getcustomasset(FOLDER .. "/logo.png")
        end)
        if ok and res then return res end
    end
    return nil
end
local LogoImage = ResolveLogo()

-- ====== THEMES ======
local Themes = {
    ["NH Red"]     = { Accent = Color3.fromRGB(230, 30, 55),  Bg = Color3.fromRGB(12, 12, 16), Panel = Color3.fromRGB(20, 20, 26), Item = Color3.fromRGB(32, 32, 40), Text = Color3.fromRGB(240, 240, 245), Sub = Color3.fromRGB(150, 150, 160) },
    ["Ocean Blue"] = { Accent = Color3.fromRGB(40, 140, 255), Bg = Color3.fromRGB(10, 13, 19), Panel = Color3.fromRGB(17, 23, 33), Item = Color3.fromRGB(27, 36, 50), Text = Color3.fromRGB(235, 242, 250), Sub = Color3.fromRGB(140, 155, 175) },
    ["Violet"]     = { Accent = Color3.fromRGB(150, 80, 255), Bg = Color3.fromRGB(13, 11, 19), Panel = Color3.fromRGB(22, 19, 33), Item = Color3.fromRGB(33, 29, 47), Text = Color3.fromRGB(240, 236, 250), Sub = Color3.fromRGB(155, 148, 175) },
    ["Emerald"]    = { Accent = Color3.fromRGB(30, 200, 120), Bg = Color3.fromRGB(10, 15, 13), Panel = Color3.fromRGB(17, 26, 22), Item = Color3.fromRGB(27, 39, 34), Text = Color3.fromRGB(235, 250, 242), Sub = Color3.fromRGB(140, 170, 155) },
}
local Theme = Themes[HubSettings.Theme] or Themes["NH Red"]

local Refreshers = {}
local function Reg(fn) fn(); Refreshers[#Refreshers + 1] = fn end
local function ApplyTheme(name)
    if not Themes[name] then return end
    Theme = Themes[name]
    HubSettings.Theme = name
    for _, fn in ipairs(Refreshers) do pcall(fn) end
    MarkDirty()
end

local function New(class, props, parent)
    local i = Instance.new(class)
    for k, v in pairs(props) do i[k] = v end
    i.Parent = parent
    return i
end
local function Corner(parent, r) return New("UICorner", { CornerRadius = UDim.new(0, r or 6) }, parent) end

-- ====== ROOT GUI ======
local Gui = Instance.new("ScreenGui")
Gui.Name = "NAHIDULHUB"
Gui.ResetOnSpawn = false
Gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local okParent = pcall(function() Gui.Parent = (gethui and gethui()) or game:GetService("CoreGui") end)
if not okParent or not Gui.Parent then Gui.Parent = LocalPlayer:WaitForChild("PlayerGui") end

-- Round logo (image if available, otherwise a drawn "NH" badge)
local function MakeLogo(parent, size, pos)
    local holder = New("Frame", { Size = UDim2.fromOffset(size, size), Position = pos, BorderSizePixel = 0, ZIndex = 6 }, parent)
    Corner(holder, size / 2)
    Reg(function() holder.BackgroundColor3 = Theme.Bg end)
    local st = New("UIStroke", { Thickness = 2 }, holder)
    Reg(function() st.Color = Theme.Accent end)
    if LogoImage then
        local img = New("ImageLabel", {
            Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Image = LogoImage,
            ScaleType = Enum.ScaleType.Crop, ZIndex = 7,
        }, holder)
        Corner(img, size / 2)
    else
        local t = New("TextLabel", {
            Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "NH",
            Font = Enum.Font.GothamBlack, TextSize = math.floor(size * 0.42), ZIndex = 7,
        }, holder)
        Reg(function() t.TextColor3 = Theme.Accent end)
    end
    return holder
end

-- ====== MAIN WINDOW ======
local WIN_W, WIN_H = 540, 330
local Main = New("Frame", {
    Size = UDim2.fromOffset(WIN_W, WIN_H),
    Position = UDim2.new(0.5, -WIN_W / 2, 0.5, -WIN_H / 2),
    BorderSizePixel = 0, Visible = true,
}, Gui)
Corner(Main, 12)
Reg(function() Main.BackgroundColor3 = Theme.Bg end)
local mainStroke = New("UIStroke", { Thickness = 1.5 }, Main)
Reg(function() mainStroke.Color = Theme.Accent end)

local vp = Camera.ViewportSize
local baseScale = math.clamp(math.min((vp.X - 20) / WIN_W, (vp.Y - 30) / WIN_H), 0.5, 1)
local ScaleObj = New("UIScale", { Scale = baseScale }, Main)

local function SetOpen(open)
    if open then
        Main.Visible = true
        ScaleObj.Scale = baseScale * 0.85
        TweenService:Create(ScaleObj, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = baseScale }):Play()
    else
        Main.Visible = false
    end
end

-- Header (title left, close right, logo in the top centre)
local Header = New("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1 }, Main)
local Title = New("TextLabel", {
    Size = UDim2.new(0, 300, 1, 0), Position = UDim2.fromOffset(14, 0), BackgroundTransparency = 1,
    Text = "NAHIDULHUB  |  Version: " .. APP_VERSION, Font = Enum.Font.GothamBold, TextSize = 13,
    TextXAlignment = Enum.TextXAlignment.Left,
}, Header)
Reg(function() Title.TextColor3 = Theme.Accent end)

local Close = New("TextButton", {
    Size = UDim2.fromOffset(28, 24), Position = UDim2.new(1, -36, 0.5, -12),
    Text = "X", Font = Enum.Font.GothamBlack, TextSize = 16, BackgroundTransparency = 1,
}, Header)
Reg(function() Close.TextColor3 = Theme.Text end)
Close.MouseButton1Click:Connect(function() SetOpen(false) end)

MakeLogo(Main, 40, UDim2.new(0.5, -20, 0, -10))

-- Drag the window by the header
do
    local dragging, dragStart, startPos
    Header.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging, dragStart, startPos = true, i.Position, Main.Position
        end
    end)
    table.insert(Connections, UserInputService.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - dragStart
            Main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end))
    table.insert(Connections, UserInputService.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then dragging = false end
    end))
end

-- Sidebar
local Sidebar = New("Frame", { Size = UDim2.new(0, 132, 1, -46), Position = UDim2.fromOffset(8, 38), BorderSizePixel = 0 }, Main)
Corner(Sidebar, 8)
Reg(function() Sidebar.BackgroundColor3 = Theme.Panel end)

-- Profile row (avatar + masked name)
local Profile = New("Frame", { Size = UDim2.new(1, -12, 0, 34), Position = UDim2.fromOffset(6, 6), BackgroundTransparency = 1 }, Sidebar)
local Avatar = New("ImageLabel", { Size = UDim2.fromOffset(28, 28), Position = UDim2.fromOffset(0, 3), BorderSizePixel = 0 }, Profile)
Corner(Avatar, 14)
Reg(function() Avatar.BackgroundColor3 = Theme.Item end)
task.spawn(function()
    pcall(function()
        Avatar.Image = Players:GetUserThumbnailAsync(LocalPlayer.UserId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size48x48)
    end)
end)
local nm = LocalPlayer.Name
local NameLabel = New("TextLabel", {
    Size = UDim2.new(1, -34, 1, 0), Position = UDim2.fromOffset(34, 0), BackgroundTransparency = 1,
    Text = string.sub(nm, 1, 3) .. "********", Font = Enum.Font.GothamMedium, TextSize = 12,
    TextXAlignment = Enum.TextXAlignment.Left,
}, Profile)
Reg(function() NameLabel.TextColor3 = Theme.Text end)

local TabList = New("ScrollingFrame", {
    Size = UDim2.new(1, 0, 1, -46), Position = UDim2.fromOffset(0, 44), BackgroundTransparency = 1, BorderSizePixel = 0,
    ScrollBarThickness = 0, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, Sidebar)
New("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, TabList)
New("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }, TabList)

-- Content panel
local Content = New("Frame", { Size = UDim2.new(1, -156, 1, -46), Position = UDim2.fromOffset(148, 38), BorderSizePixel = 0 }, Main)
Corner(Content, 8)
Reg(function() Content.BackgroundColor3 = Theme.Panel end)

-- ====== TOASTS ======
local function Notify(text)
    local t = New("TextLabel", {
        Size = UDim2.fromOffset(260, 32), Position = UDim2.new(0.5, -130, 1, 40),
        Text = text, Font = Enum.Font.GothamMedium, TextSize = 13, BorderSizePixel = 0,
        BackgroundColor3 = Theme.Panel, TextColor3 = Theme.Text,
    }, Gui)
    Corner(t, 8)
    New("UIStroke", { Color = Theme.Accent, Thickness = 1 }, t)
    TweenService:Create(t, TweenInfo.new(0.3), { Position = UDim2.new(0.5, -130, 1, -56) }):Play()
    task.delay(2.5, function()
        local tw = TweenService:Create(t, TweenInfo.new(0.3), { Position = UDim2.new(0.5, -130, 1, 40) })
        tw:Play(); tw.Completed:Wait(); t:Destroy()
    end)
end

-- ====== CONTROL BUILDERS ======
local Pages, TabButtons, TabSelected = {}, {}, {}
local InfoLabels = {}

local function SelectTab(name)
    for n, p in pairs(Pages) do p.Visible = (n == name) end
    for n in pairs(TabButtons) do TabSelected[n] = (n == name) end
    for _, fn in ipairs(Refreshers) do pcall(fn) end
end

-- Builds the control methods for any container (a page or a collapsible group)
local function MakeControls(parent, scroller)
    local C = {}
    local order = 0

    local function Row(height)
        order += 1
        local r = New("Frame", { Size = UDim2.new(1, 0, 0, height), BorderSizePixel = 0, LayoutOrder = order }, parent)
        Corner(r, 7)
        Reg(function() r.BackgroundColor3 = Theme.Item end)
        return r
    end
    local function RowLabel(row, text)
        local l = New("TextLabel", {
            Size = UDim2.new(1, -70, 0, 34), Position = UDim2.fromOffset(10, 0), BackgroundTransparency = 1,
            Text = text, Font = Enum.Font.GothamMedium, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
        }, row)
        Reg(function() l.TextColor3 = Theme.Text end)
        return l
    end

    function C.Toggle(text, key)
        local row = Row(34)
        RowLabel(row, text)
        local track = New("Frame", { Size = UDim2.fromOffset(40, 20), Position = UDim2.new(1, -50, 0.5, -10), BorderSizePixel = 0 }, row)
        Corner(track, 10)
        local knob = New("Frame", { Size = UDim2.fromOffset(14, 14), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 }, track)
        Corner(knob, 7)
        local function render()
            local v = HubSettings[key]
            knob.Position = v and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3)
            track.BackgroundColor3 = v and Theme.Accent or Theme.Panel
        end
        Reg(render)
        local click = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, row)
        click.MouseButton1Click:Connect(function()
            HubSettings[key] = not HubSettings[key]
            render()
            if HubSettings[key] and Starters[key] then Starters[key]() end
            MarkDirty()
        end)
    end

    function C.Slider(text, key, min, max, suffix)
        suffix = suffix or ""
        local row = Row(48)
        RowLabel(row, text)
        local val = New("TextLabel", {
            Size = UDim2.fromOffset(90, 28), Position = UDim2.new(1, -100, 0, 0), BackgroundTransparency = 1,
            Font = Enum.Font.GothamBold, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Right,
        }, row)
        Reg(function() val.TextColor3 = Theme.Accent end)
        local bar = New("Frame", { Size = UDim2.new(1, -20, 0, 6), Position = UDim2.new(0, 10, 0, 34), BorderSizePixel = 0 }, row)
        Corner(bar, 3)
        Reg(function() bar.BackgroundColor3 = Theme.Panel end)
        local fill = New("Frame", { Size = UDim2.fromScale(0, 1), BorderSizePixel = 0 }, bar)
        Corner(fill, 3)
        Reg(function() fill.BackgroundColor3 = Theme.Accent end)

        local function render()
            local v = HubSettings[key]
            fill.Size = UDim2.fromScale(math.clamp((v - min) / (max - min), 0, 1), 1)
            val.Text = tostring(v) .. suffix
        end
        Reg(render)

        local dragging = false
        local function setFromX(x)
            local rel = math.clamp((x - bar.AbsolutePosition.X) / math.max(bar.AbsoluteSize.X, 1), 0, 1)
            HubSettings[key] = math.floor(min + (max - min) * rel + 0.5)
            render()
            MarkDirty()
        end
        local hit = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, row)
        hit.InputBegan:Connect(function(i)
            if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
                dragging = true
                scroller.ScrollingEnabled = false -- stop page scroll while dragging the slider
                setFromX(i.Position.X)
            end
        end)
        table.insert(Connections, UserInputService.InputChanged:Connect(function(i)
            if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
                setFromX(i.Position.X)
            end
        end))
        table.insert(Connections, UserInputService.InputEnded:Connect(function(i)
            if dragging and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
                dragging = false
                scroller.ScrollingEnabled = true
            end
        end))
    end

    function C.Dropdown(text, key, options, onPick)
        order += 1
        local holder = New("Frame", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = order,
        }, parent)
        New("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, holder)

        local head = New("Frame", { Size = UDim2.new(1, 0, 0, 34), BorderSizePixel = 0, LayoutOrder = 1 }, holder)
        Corner(head, 7)
        Reg(function() head.BackgroundColor3 = Theme.Item end)
        RowLabel(head, text)
        local cur = New("TextLabel", {
            Size = UDim2.fromOffset(150, 34), Position = UDim2.new(1, -160, 0, 0), BackgroundTransparency = 1,
            Font = Enum.Font.GothamBold, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Right,
        }, head)
        Reg(function()
            cur.TextColor3 = Theme.Accent
            local v = HubSettings[key]
            cur.Text = ((v == nil or v == "") and "Select" or tostring(v)) .. "  v"
        end)

        local list = New("Frame", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
            Visible = false, LayoutOrder = 2,
        }, holder)
        New("UIListLayout", { Padding = UDim.new(0, 3) }, list)
        for _, opt in ipairs(options) do
            local ob = New("TextButton", {
                Size = UDim2.new(1, -12, 0, 28), Text = tostring(opt), Font = Enum.Font.Gotham, TextSize = 12, BorderSizePixel = 0,
            }, list)
            Corner(ob, 6)
            Reg(function() ob.BackgroundColor3 = Theme.Bg; ob.TextColor3 = Theme.Text end)
            ob.MouseButton1Click:Connect(function()
                HubSettings[key] = opt
                cur.Text = tostring(opt) .. "  v"
                list.Visible = false
                if onPick then onPick(opt) end
                MarkDirty()
            end)
        end
        local click = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, head)
        click.MouseButton1Click:Connect(function() list.Visible = not list.Visible end)
    end

    function C.Button(text, callback)
        local row = Row(34)
        local b = New("TextButton", {
            Size = UDim2.fromScale(1, 1), Text = text, Font = Enum.Font.GothamBold, TextSize = 13, BorderSizePixel = 0,
        }, row)
        Corner(b, 7)
        Reg(function() b.BackgroundColor3 = Theme.Accent; b.TextColor3 = Color3.new(1, 1, 1) end)
        b.MouseButton1Click:Connect(function()
            local ok, err = pcall(callback)
            if not ok then warn("[NAHIDULHUB] button error: " .. tostring(err)) end
        end)
    end

    function C.Note(text)
        order += 1
        local l = New("TextLabel", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
            Text = text, Font = Enum.Font.Gotham, TextSize = 11, TextWrapped = true,
            TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = order,
        }, parent)
        Reg(function() l.TextColor3 = Theme.Sub end)
    end

    -- Live info line (refreshed once per second)
    function C.Info(getText)
        order += 1
        local l = New("TextLabel", {
            Size = UDim2.new(1, 0, 0, 20), BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = 12,
            TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = order,
        }, parent)
        Reg(function() l.TextColor3 = Theme.Text end)
        InfoLabels[#InfoLabels + 1] = { label = l, fn = getText }
    end

    -- Collapsible group (like the ">" rows in the reference menu)
    function C.Group(title)
        order += 1
        local holder = New("Frame", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = order,
        }, parent)
        New("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, holder)

        local head = New("Frame", { Size = UDim2.new(1, 0, 0, 36), BorderSizePixel = 0, LayoutOrder = 1 }, holder)
        Corner(head, 8)
        Reg(function() head.BackgroundColor3 = Theme.Item end)
        local t = New("TextLabel", {
            Size = UDim2.new(1, -40, 1, 0), Position = UDim2.fromOffset(12, 0), BackgroundTransparency = 1,
            Text = title, Font = Enum.Font.GothamBold, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
        }, head)
        Reg(function() t.TextColor3 = Theme.Text end)
        local arrow = New("TextLabel", {
            Size = UDim2.fromOffset(26, 36), Position = UDim2.new(1, -30, 0, 0), BackgroundTransparency = 1,
            Text = ">", Font = Enum.Font.GothamBlack, TextSize = 15,
        }, head)
        Reg(function() arrow.TextColor3 = Theme.Accent end)

        local body = New("Frame", {
            Size = UDim2.new(1, -8, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
            Visible = false, LayoutOrder = 2,
        }, holder)
        New("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }, body)
        New("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 4) }, body)

        local click = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, head)
        click.MouseButton1Click:Connect(function()
            body.Visible = not body.Visible
            arrow.Text = body.Visible and "v" or ">"
        end)
        return MakeControls(body, scroller)
    end

    return C
end

local tabOrder = 0
local function Tab(name)
    tabOrder += 1
    local btn = New("TextButton", {
        Size = UDim2.new(1, 0, 0, 30), Text = "  " .. name, Font = Enum.Font.GothamBold, TextSize = 12,
        BorderSizePixel = 0, LayoutOrder = tabOrder, AutoButtonColor = false, TextXAlignment = Enum.TextXAlignment.Left,
    }, TabList)
    Corner(btn, 6)
    TabButtons[name] = btn
    local bar = New("Frame", { Size = UDim2.new(0, 3, 0, 16), Position = UDim2.new(0, 3, 0.5, -8), BorderSizePixel = 0 }, btn)
    Corner(bar, 2)
    Reg(function()
        local sel = TabSelected[name]
        btn.BackgroundColor3 = sel and Theme.Item or Theme.Panel
        btn.TextColor3 = sel and Theme.Text or Theme.Sub
        bar.BackgroundColor3 = Theme.Accent
        bar.Visible = sel and true or false
    end)

    local page = New("ScrollingFrame", {
        Size = UDim2.new(1, -10, 1, -10), Position = UDim2.fromOffset(6, 5), BackgroundTransparency = 1, BorderSizePixel = 0,
        ScrollBarThickness = 3, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false,
    }, Content)
    Reg(function() page.ScrollBarImageColor3 = Theme.Accent end)
    New("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, page)
    New("UIPadding", { PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }, page)
    Pages[name] = page
    btn.MouseButton1Click:Connect(function() SelectTab(name) end)

    return MakeControls(page, page)
end

--====================================================================--
-- 7. BUILD TABS
--====================================================================--
-- ---- Home ----
local Home = Tab("Home")
do
    local g = Home.Group("Information")
    g.Info(function() return "Player: " .. string.sub(LocalPlayer.Name, 1, 3) .. "********" end)
    g.Info(function() return "Level: " .. tostring(PlayerLevel()) end)
    g.Info(function() return "Health: " .. math.floor(Utils.HealthPct()) .. "%" end)
    g.Note("Tap the round NH button any time to open or close this menu. You can drag it anywhere.")

    local cfg = Home.Group("Config")
    cfg.Toggle("Auto Save", "AutoSave")
    cfg.Button("Save Config Now", function()
        Notify(SaveConfig() and "Config saved" or "Saving not supported by executor")
    end)
    cfg.Button("Reset To Defaults", function()
        for k, v in pairs(Defaults) do HubSettings[k] = v end
        SaveConfig()
        Notify("Reset done. Re-execute to refresh the UI")
    end)

    local look = Home.Group("Appearance")
    local themeNames = {}
    for n in pairs(Themes) do themeNames[#themeNames + 1] = n end
    table.sort(themeNames)
    look.Dropdown("Theme", "Theme", themeNames, ApplyTheme)

    local misc = Home.Group("Misc")
    misc.Toggle("Anti AFK", "AntiAFK")
    -- Unload button is added after Unload() is defined (see section 8)
    Home._misc = misc
end

-- ---- Main (farming) ----
local Farm = Tab("Main")
do
    local g = Farm.Group("Level Farm")
    g.Toggle("Auto Farm Level", "AutoFarmLevel")
    g.Toggle("Auto Accept Quest", "AutoQuest")
    g.Toggle("Fast Attack", "FastAttack")
    g.Dropdown("Weapon", "Weapon", { "Melee", "Sword", "Fruit", "Gun" })
    g.Slider("Height Offset", "FarmOffset", 0, 30, " studs")

    local x = Farm.Group("Extras")
    x.Toggle("Auto Chest", "AutoChest")
    x.Toggle("Auto Haki", "AutoHaki")
end

-- ---- Sea Event ----
local Sea = Tab("Sea Event")
do
    local b = Sea.Group("Sailboat")
    b.Dropdown("Boat", "BoatName", { "Beast Hunter", "Pirate Brigade", "Pirate Sloop" })
    b.Toggle("Auto Buy Boat", "AutoBuyBoat")
    b.Toggle("Auto Sail", "AutoSail")

    local m = Sea.Group("Sea Monsters")
    m.Toggle("Auto Terrorshark", "AutoTerrorshark")
    m.Toggle("Auto Leviathan", "AutoLeviathan")
    m.Slider("Attack Height", "SeaOffset", 10, 80, " studs")
    m.Note("Boat names, folders and remotes differ per game version. See the VERIFY comments in the script.")
end

-- ---- PvP ----
local PvP = Tab("PvP")
do
    local c = PvP.Group("Combat")
    c.Toggle("Auto Kill Player", "AutoKillPlayer")
    c.Slider("Kill Range", "KillRange", 50, 2000, " studs")
    c.Toggle("Aim Lock", "AimLock")
    c.Slider("Aim FOV", "AimFOV", 50, 600, " px")
    c.Slider("Aim Smoothness", "AimSmooth", 0, 90, " %")

    local s = PvP.Group("Safety")
    s.Toggle("Safe-Zone Retreat", "SafeRetreat")
    s.Slider("Retreat At Health", "RetreatHealthPct", 5, 90, " %")
end

-- ---- Teleport ----
local TP = Tab("Teleport")
do
    local g = TP.Group("Tween Teleport")
    g.Dropdown("Location", "SelectedLocation", Utils.LocationNames())
    g.Slider("Tween Speed", "TweenSpeed", 50, 400, " st/s")
    g.Button("Tween To Location", function()
        local ok, msg = TeleportToSelected()
        if not ok then Notify(msg) end
    end)
    g.Button("Cancel Movement", Utils.CancelTween)
end

-- ---- Raid / ESP ----
local Vis = Tab("ESP")
do
    local g = Vis.Group("ESP")
    g.Toggle("Player ESP (Box/Name/Health)", "PlayerESP")
    g.Toggle("Fruit / Chest ESP", "FruitChestESP")
end

--====================================================================--
-- 8. FLOATING LOGO BUTTON + UNLOAD + START
--====================================================================--
-- Draggable logo button. A short tap opens/closes the menu.
local FloatSize = 54
local FloatHolder = New("Frame", {
    Size = UDim2.fromOffset(FloatSize, FloatSize), Position = UDim2.fromOffset(14, 110), BackgroundTransparency = 1,
}, Gui)
MakeLogo(FloatHolder, FloatSize, UDim2.fromOffset(0, 0))
local FloatBtn = New("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", ZIndex = 20 }, FloatHolder)

do
    local pressing, moved, startInput, startPos = false, 0, nil, nil
    FloatBtn.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            pressing, moved, startInput, startPos = true, 0, i.Position, FloatHolder.Position
        end
    end)
    table.insert(Connections, UserInputService.InputChanged:Connect(function(i)
        if pressing and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - startInput
            moved = math.max(moved, d.Magnitude)
            if moved > 8 then
                FloatHolder.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
            end
        end
    end))
    table.insert(Connections, UserInputService.InputEnded:Connect(function(i)
        if pressing and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
            pressing = false
            if moved <= 8 then SetOpen(not Main.Visible) end -- tap = toggle menu
        end
    end))
end

-- Refresh live info labels once a second
task.spawn(function()
    while not HubSettings._Unloaded do
        for _, info in ipairs(InfoLabels) do
            pcall(function() info.label.Text = info.fn() end)
        end
        task.wait(1)
    end
end)

local function Unload()
    HubSettings._Unloaded = true
    local keep = { AutoSave = true, AntiAFK = true, AutoQuest = true, FastAttack = true }
    for k in pairs(Defaults) do
        if type(HubSettings[k]) == "boolean" and not keep[k] then HubSettings[k] = false end
    end
    Utils.CancelTween()
    for plr in pairs(ESPObjects) do RemovePlayerESP(plr) end
    ClearItemESP()
    for _, c in ipairs(Connections) do pcall(function() c:Disconnect() end) end
    pcall(function() Gui:Destroy() end)
    getgenv().NH_Unload = nil
end
getgenv().NH_Unload = Unload
Home._misc.Button("Unload Hub", Unload)

SelectTab("Home")

-- Restart any feature that was ON in the saved config
for key, starter in pairs(Starters) do
    if HubSettings[key] then task.spawn(starter) end
end

Notify("NAHIDULHUB loaded. Tap the NH button to open/close")
