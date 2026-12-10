-- Misisipi Farmer v1.1 (Anime Champions X)
-- Key: KEYPREMUINMISIAUTOGK-SK8ZX
-- Repo: https://github.com/hfcmisisipi-bot/misisipi-autogk
-- Load: loadstring(game:HttpGet("https://raw.githubusercontent.com/hfcmisisipi-bot/misisipi-autogk/main/Farmer.lua"))()
--
-- v1.1 cambios:
--   * FIX bug critico "attempt to index function with '_last'" (linea 452)
--   * Buscar NPCs en Enemies/ y NPC/ (singular) ademas de Npcs/ — las islas usan Enemies/
--   * Buscar en TODAS las islas: champion_city, alien, pirate, ninja, city, ant
--   * AUTO KILL ya no usa Health=0 (server lo bloquea). Usa SetAutoAttack + UseChampionAbility
--   * AUTO PICKUP: intentar ClaimDrop RemoteEvent + mantener TP+Touch como fallback
--   * Filtro mejorado: excluye WindShakeGroups, Rig, Inventory_Default

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer
local KEY = "KEYPREMUINMISIAUTOGK-SK8ZX"

local env = _G
pcall(function() if getgenv then env = getgenv() end end)

if type(env.Misisipi_Farmer_Cleanup) == "function" then
    pcall(env.Misisipi_Farmer_Cleanup)
end

local CFG = {
    killRadius = 1500,       -- studs: rango para activar auto-attack
    pickupRadius = 5000,     -- studs: rango para recoger
    killInterval = 0.5,      -- cada cuantos segs re-activar auto-attack
    pickupInterval = 1.0,    -- cada cuantos segs hacer ciclo de pickup
    abilityInterval = 1.5,   -- cada cuantos segs disparar abilities
    tpDwellTime = 0.08,
    tpHeightOffset = 2.5,
    maxTPsPerSec = 20,
    -- Carpetas donde buscar NPCs enemigos (en orden de prioridad)
    enemyFolderNames = {"Enemies", "NPCs", "NPC"},
    -- Excluir por nombre
    excludeNPCNames = {"WindShakeGroup", "Rig", "Banner", "merchant", "evolution", "ascension", "traits", "stats", "tower_merchant", "gold_merchant", "raid_merchant", "shiny_transfer"},
    -- Drops
    dropKeywords = {"loot", "coin", "gem", "crystal", "chest", "drop"},
    dropExcludeNames = {"traitaura", "effects", "aura", "inventory_default"},
    -- Nombres de mapas a escanear (todas las islas + ciudad)
    mapNames = {"champion_city", "alien", "pirate", "ninja", "city", "ant"},
}

local active = false
local unlocked = false
local killOn = false
local pickupOn = false
local abilityOn = false
local diagOn = false

local lastKillCycle = 0
local lastPickupCycle = 0
local lastAbilityCycle = 0
local lastUpdate = 0  -- FIX: variable real, no update._last
local tpTimestamps = {}
local pickupRunning = false
local killRunning = false
local abilityRunning = false

local connections, statusLabel = {}, nil

local stats = { npcsFound = 0, dropsFound = 0, killed = 0, picked = 0, lastMethod = "n/a" }

-- ==========================================
-- REMOTES (cacheados al iniciar)
-- ==========================================
local Remotes = {}
local function cacheRemotes()
    local net = ReplicatedStorage:FindFirstChild("Network")
    if not net then return end
    local names = {
        "SetAutoAttack", "UseChampionAbility", "ClaimDrop", "OpenChest",
        "EngagePack", "AwardDrops", "Entity_TookDamage",
    }
    for _, n in ipairs(names) do
        local r = net:FindFirstChild(n)
        if r then Remotes[n] = r end
    end
end

local function setStatus(txt)
    if statusLabel and statusLabel.Parent then statusLabel.Text = txt end
end

local function bind(sig, fn)
    local c = sig:Connect(fn)
    table.insert(connections, c)
    return c
end

local function getHRP()
    return player.Character and player.Character:FindFirstChild("HumanoidRootPart")
end

-- ==========================================
-- FILTRO NPC (todas las islas + Enemies/NPCs/NPC)
-- ==========================================
local function isExcludedNPC(name)
    local ln = name:lower()
    for _, ex in ipairs(CFG.excludeNPCNames) do
        if ln:find(ex:lower(), 1, true) then return true end
    end
    return false
end

local function getRealNPCs()
    local npcs = {}
    local maps = workspace:FindFirstChild("Maps")
    if not maps then return npcs end
    for _, mapName in ipairs(CFG.mapNames) do
        local mapModel = maps:FindFirstChild(mapName)
        if mapModel then
            for _, folderName in ipairs(CFG.enemyFolderNames) do
                local folder = mapModel:FindFirstChild(folderName)
                if folder then
                    for _, npcModel in ipairs(folder:GetChildren()) do
                        if npcModel:IsA("Model") then
                            local hum = npcModel:FindFirstChildOfClass("Humanoid")
                            local hrp = npcModel:FindFirstChild("HumanoidRootPart")
                            if hum and hrp and hum.Health > 0 and not isExcludedNPC(npcModel.Name) then
                                table.insert(npcs, { model = npcModel, humanoid = hum, hrp = hrp, mapName = mapName, folderName = folderName })
                            end
                        end
                    end
                end
            end
        end
    end
    return npcs
end

-- ==========================================
-- FILTRO DROPS
-- ==========================================
local function isExcludedDropPath(obj)
    local p = obj.Parent
    while p and p ~= workspace do
        local pn = p.Name:lower()
        for _, ex in ipairs(CFG.dropExcludeNames) do
            if pn:find(ex, 1, true) then return true end
        end
        p = p.Parent
    end
    return false
end

local function getRealDrops()
    local drops = {}
    local maps = workspace:FindFirstChild("Maps")
    if not maps then return drops end
    for _, mapName in ipairs(CFG.mapNames) do
        local mapModel = maps:FindFirstChild(mapName)
        if mapModel then
            local geo = mapModel:FindFirstChild("Geometry")
            if geo then
                for _, desc in ipairs(geo:GetDescendants()) do
                    if desc:IsA("BasePart") then
                        local n = desc.Name:lower()
                        local isDrop = false
                        for _, kw in ipairs(CFG.dropKeywords) do
                            if n:find(kw, 1, true) then isDrop = true; break end
                        end
                        if isDrop and not isExcludedDropPath(desc) then
                            table.insert(drops, desc)
                        end
                    end
                end
            end
        end
    end
    return drops
end

-- ==========================================
-- RATE LIMIT TPs
-- ==========================================
local function canTP()
    local now = os.clock()
    for i = #tpTimestamps, 1, -1 do
        if now - tpTimestamps[i] > 1.0 then
            table.remove(tpTimestamps, i)
        end
    end
    if #tpTimestamps >= CFG.maxTPsPerSec then return false end
    table.insert(tpTimestamps, now)
    return true
end

local function tpTo(pos)
    local hrp = getHRP()
    if not hrp then return false end
    if not canTP() then return false end
    pcall(function()
        hrp.CFrame = CFrame.new(pos + Vector3.new(0, CFG.tpHeightOffset, 0))
    end)
    return true
end

-- ==========================================
-- KILL CYCLE (SetAutoAttack ON)
-- ==========================================
local function killCycle()
    if killRunning then return end
    killRunning = true
    task.spawn(function()
        local hrp = getHRP()
        if not hrp then killRunning = false; return end
        local npcs = getRealNPCs()
        stats.npcsFound = #npcs
        -- Verificar que hay NPCs en rango
        local inRange = 0
        for _, npc in ipairs(npcs) do
            if npc.hrp and npc.hrp.Parent then
                local dist = (npc.hrp.Position - hrp.Position).Magnitude
                if dist <= CFG.killRadius then inRange = inRange + 1 end
            end
        end
        if inRange > 0 and Remotes.SetAutoAttack then
            pcall(function()
                Remotes.SetAutoAttack:FireServer(true)
            end)
            stats.lastMethod = "autoattack"
            stats.killed = stats.killed + inRange
        end
        killRunning = false
    end)
end

-- ==========================================
-- ABILITY CYCLE (disparar skills del champion)
-- ==========================================
local function abilityCycle()
    if abilityRunning then return end
    abilityRunning = true
    task.spawn(function()
        if not Remotes.UseChampionAbility then abilityRunning = false; return end
        -- Probar disparar abilities 1 a 4 (slots tipicos)
        for slot = 1, 4 do
            pcall(function()
                Remotes.UseChampionAbility:FireServer(slot)
            end)
        end
        stats.lastMethod = "ability"
        abilityRunning = false
    end)
end

-- ==========================================
-- PICKUP CYCLE (ClaimDrop + TP fallback)
-- ==========================================
local function pickupCycle()
    if pickupRunning then return end
    pickupRunning = true
    task.spawn(function()
        local hrp = getHRP()
        if not hrp then pickupRunning = false; return end
        local originalPos = hrp.Position
        local drops = getRealDrops()
        stats.dropsFound = #drops
        local pickedThisCycle = 0
        for _, drop in ipairs(drops) do
            if not (active and pickupOn) then break end
            if drop.Parent then
                local dist = (drop.Position - hrp.Position).Magnitude
                if dist <= CFG.pickupRadius then
                    -- Metodo 1: ClaimDrop con el drop como argumento
                    if Remotes.ClaimDrop then
                        pcall(function()
                            Remotes.ClaimDrop:FireServer(drop)
                        end)
                        pcall(function()
                            Remotes.ClaimDrop:FireServer(drop.Name)
                        end)
                    end
                    -- Metodo 2: TP al drop para disparar Touch
                    if tpTo(drop.Position) then
                        task.wait(CFG.tpDwellTime)
                        pickedThisCycle = pickedThisCycle + 1
                        stats.picked = stats.picked + 1
                    end
                end
            end
        end
        pcall(function() hrp.CFrame = CFrame.new(originalPos) end)
        pickupRunning = false
    end)
end

-- ==========================================
-- UPDATE LOOP
-- ==========================================
local function update()
    if not active then return end
    local now = os.clock()
    if killOn and (now - lastKillCycle) >= CFG.killInterval then
        lastKillCycle = now
        killCycle()
    end
    if abilityOn and (now - lastAbilityCycle) >= CFG.abilityInterval then
        lastAbilityCycle = now
        abilityCycle()
    end
    if pickupOn and (now - lastPickupCycle) >= CFG.pickupInterval then
        lastPickupCycle = now
        pickupCycle()
    end
    if diagOn then
        setStatus(string.format("NPCs:%d Drops:%d | Killed:%d Picked:%d | %s",
            stats.npcsFound, stats.dropsFound, stats.killed, stats.picked, stats.lastMethod))
    end
end

-- ==========================================
-- UI
-- ==========================================
local gui = Instance.new("ScreenGui")
gui.Name = "Misisipi Farmer v1.1"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local frame = Instance.new("Frame")
frame.Size = UDim2.new(0, 300, 0, 320)
frame.Position = UDim2.new(0.5, -150, 0.10, 0)
frame.BackgroundColor3 = Color3.fromRGB(20, 25, 35)
frame.Active = true
frame.Parent = gui
Instance.new("UICorner").Parent = frame

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -40, 0, 40)
title.Position = UDim2.new(0, 10, 0, 0)
title.BackgroundTransparency = 1
title.Text = "Misisipi Farmer v1.1"
title.TextColor3 = Color3.fromRGB(100, 200, 255)
title.Font = Enum.Font.GothamBold
title.TextSize = 18
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = frame

local closeBtn = Instance.new("TextButton")
closeBtn.Size = UDim2.new(0, 30, 0, 30)
closeBtn.Position = UDim2.new(1, -35, 0, 5)
closeBtn.BackgroundColor3 = Color3.fromRGB(200, 50, 50)
closeBtn.Text = "X"
closeBtn.TextColor3 = Color3.new(1,1,1)
closeBtn.Font = Enum.Font.GothamBold
closeBtn.Parent = frame
Instance.new("UICorner").Parent = closeBtn

local keyBox = Instance.new("TextBox")
keyBox.Size = UDim2.new(0.8, 0, 0, 35)
keyBox.Position = UDim2.new(0.1, 0, 0.16, 0)
keyBox.BackgroundColor3 = Color3.fromRGB(40, 50, 65)
keyBox.TextColor3 = Color3.new(1,1,1)
keyBox.PlaceholderText = "Key"
keyBox.Text = ""
keyBox.Parent = frame
Instance.new("UICorner").Parent = keyBox

local btn = Instance.new("TextButton")
btn.Size = UDim2.new(0.8, 0, 0, 35)
btn.Position = UDim2.new(0.1, 0, 0.30, 0)
btn.BackgroundColor3 = Color3.fromRGB(40, 100, 180)
btn.Text = "DESBLOQUEAR"
btn.TextColor3 = Color3.new(1,1,1)
btn.Parent = frame
Instance.new("UICorner").Parent = btn

local function makeToggle(text, posY, onClick)
    local t = Instance.new("TextButton")
    t.Size = UDim2.new(0.8, 0, 0, 35)
    t.Position = UDim2.new(0.1, 0, posY, 0)
    t.BackgroundColor3 = Color3.fromRGB(40, 50, 65)
    t.Text = text .. ": OFF"
    t.TextColor3 = Color3.new(1,1,1)
    t.Font = Enum.Font.GothamBold
    t.TextSize = 14
    t.Visible = false
    t.Parent = frame
    Instance.new("UICorner").Parent = t
    local state = false
    t.MouseButton1Click:Connect(function()
        state = not state
        t.Text = text .. ": " .. (state and "ON" or "OFF")
        t.BackgroundColor3 = state and Color3.fromRGB(40, 150, 80) or Color3.fromRGB(40, 50, 65)
        onClick(state)
    end)
    return t
end

local killToggle = makeToggle("AUTO KILL (auto-attack)", 0.16, function(s) killOn = s; if s then active = true end end)
local abilityToggle = makeToggle("AUTO ABILITY (skills)", 0.30, function(s) abilityOn = s; if s then active = true end end)
local pickupToggle = makeToggle("AUTO PICKUP (ClaimDrop+TP)", 0.44, function(s) pickupOn = s; if s then active = true end end)
local diagToggle = makeToggle("DIAG MODE", 0.58, function(s) diagOn = s end)

statusLabel = Instance.new("TextLabel")
statusLabel.Size = UDim2.new(1, 0, 0, 30)
statusLabel.Position = UDim2.new(0, 0, 0.88, 0)
statusLabel.BackgroundTransparency = 1
statusLabel.Text = "Esperando Key..."
statusLabel.TextColor3 = Color3.fromRGB(150, 255, 150)
statusLabel.Font = Enum.Font.Gotham
statusLabel.TextSize = 11
statusLabel.Parent = frame

local showHint = Instance.new("TextLabel")
showHint.Size = UDim2.new(0, 220, 0, 30)
showHint.Position = UDim2.new(0, 10, 1, -40)
showHint.BackgroundColor3 = Color3.fromRGB(20, 25, 35)
showHint.BackgroundTransparency = 0.5
showHint.Text = "Presiona [K] para abrir el menú"
showHint.TextColor3 = Color3.fromRGB(255, 255, 255)
showHint.Visible = false
showHint.Parent = gui
Instance.new("UICorner").Parent = showHint

-- Arrastre
local dragging, dragInput, dragStart, startPos
frame.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = input.Position
        startPos = frame.Position
        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then dragging = false end
        end)
    end
end)
frame.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
        dragInput = input
    end
end)
bind(UIS.InputChanged, function(input)
    if input == dragInput and dragging then
        local delta = input.Position - dragStart
        frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
    end
end)

local function hideGui()
    gui.Enabled = false
    local hintGui = Instance.new("ScreenGui")
    hintGui.Name = "MisisipiFarmer_HintGui"
    hintGui.ResetOnSpawn = false
    hintGui.Parent = player:WaitForChild("PlayerGui")
    local hintLabel = showHint:Clone()
    hintLabel.Parent = hintGui
    hintLabel.Visible = true
    task.spawn(function()
        while not gui.Enabled do task.wait(0.5) end
        hintGui:Destroy()
    end)
end

closeBtn.MouseButton1Click:Connect(hideGui)

btn.MouseButton1Click:Connect(function()
    if keyBox.Text:upper() == KEY then
        unlocked = true
        keyBox.Visible = false
        btn.Visible = false
        killToggle.Visible = true
        abilityToggle.Visible = true
        pickupToggle.Visible = true
        diagToggle.Visible = true
        active = true
        cacheRemotes()
        setStatus("Desbloqueado. Remotes: " .. (Remotes.SetAutoAttack and "OK" or "FALTA"))
    else
        setStatus("Key incorrecta")
    end
end)

player.CharacterAdded:Connect(function()
    killOn = false
    pickupOn = false
    abilityOn = false
    if killToggle then killToggle.Text = "AUTO KILL (auto-attack): OFF"; killToggle.BackgroundColor3 = Color3.fromRGB(40, 50, 65) end
    if pickupToggle then pickupToggle.Text = "AUTO PICKUP (ClaimDrop+TP): OFF"; pickupToggle.BackgroundColor3 = Color3.fromRGB(40, 50, 65) end
    if abilityToggle then abilityToggle.Text = "AUTO ABILITY (skills): OFF"; abilityToggle.BackgroundColor3 = Color3.fromRGB(40, 50, 65) end
end)

-- ==========================================
-- BUCLE PRINCIPAL (FIX: variable lastUpdate real)
-- ==========================================
bind(RunService.Heartbeat, function()
    local now = os.clock()
    if now - lastUpdate >= 0.1 then
        lastUpdate = now
        local ok, err = pcall(update)
        if not ok then warn("[Misisipi Farmer ERROR]", err) end
    end
end)

bind(UIS.InputBegan, function(input, processed)
    if input.KeyCode == Enum.KeyCode.K then
        if not UIS:GetFocusedTextBox() then
            gui.Enabled = not gui.Enabled
        end
    end
end)

env.Misisipi_Farmer_Cleanup = function()
    active = false
    killOn = false
    pickupOn = false
    abilityOn = false
    diagOn = false
    if Remotes.SetAutoAttack then pcall(function() Remotes.SetAutoAttack:FireServer(false) end) end
    for _, c in ipairs(connections) do
        if c.Connected then c:Disconnect() end
    end
    if gui and gui.Parent then gui:Destroy() end
end

setStatus("Listo. Ingresa la key.")
