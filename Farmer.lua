-- Misisipi Farmer v1.0 (Anime Champions X tuned)
-- Key: KEYPREMUINMISIAUTOGK-SK8ZX
-- Repo: https://github.com/hfcmisisipi-bot/misisipi-autogk
-- Load: loadstring(game:HttpGet("https://raw.githubusercontent.com/hfcmisisipi-bot/misisipi-autogk/main/Farmer.lua"))()
--
-- Filtros basados en tu data:
--   NPCs reales: Workspace.Maps.<mapa>.Npcs.<name> (con Humanoid + HRP)
--   Drops reales: Workspace.Maps.<mapa>.Geometry.* (con nombre Loot/coins/gem/crystal/chest)
--   Excluidos: Workspace.Effects.TraitAura_* (son visuales, no drops)
--   Excluidos: WindShakeGroups, Rig (no son NPCs)

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")

local player = Players.LocalPlayer
local KEY = "KEYPREMUINMISIAUTOGK-SK8ZX"

local env = _G
pcall(function() if getgenv then env = getgenv() end end)

-- Limpieza de versiones anteriores
if type(env.Misisipi_Farmer_Cleanup) == "function" then
    pcall(env.Misisipi_Farmer_Cleanup)
end

local CFG = {
    -- Radio de accion
    killRadius = 600,        -- studs: matar NPCs dentro de este radio
    pickupRadius = 1500,     -- studs: recoger drops dentro de este radio

    -- Timing
    killInterval = 0.25,     -- segundos entre ciclos de kill
    pickupInterval = 0.30,   -- segundos entre ciclos de pickup

    -- Teletransporte (pickup por Touch)
    tpDwellTime = 0.05,      -- cuanto tiempo quedarse en el drop (para que dispare Touch)
    tpHeightOffset = 2.5,    -- offset vertical al TP (para no clavarse en el piso)
    maxTPsPerSec = 30,       -- limite anti-AC

    -- Deteccion de NPCs
    npcMapRootName = "Maps",
    npcFolderName = "Npcs",

    -- Deteccion de drops
    dropMapRootName = "Maps",
    dropFolderName = "Geometry",
    dropKeywords = {"loot", "coin", "gem", "crystal", "chest"},
    dropExcludeNames = {"traitaura", "effects", "aura"},
}

local active = false
local unlocked = false
local killOn = false
local pickupOn = false
local diagOn = false

local lastKillCycle = 0
local lastPickupCycle = 0
local tpTimestamps = {}
local pickupRunning = false
local killRunning = false

local connections, statusLabel = {}, nil

-- Estadisticas para UI
local stats = { npcsFound = 0, dropsFound = 0, killed = 0, picked = 0, lastMethod = "n/a" }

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

local function getHum()
    return player.Character and player.Character:FindFirstChildOfClass("Humanoid")
end

-- ==========================================
-- FILTROS
-- ==========================================

-- Solo NPCs reales: bajo Workspace.Maps.<mapa>.Npcs.<name>
local function getRealNPCs()
    local npcs = {}
    local maps = workspace:FindFirstChild(CFG.npcMapRootName)
    if not maps then return npcs end
    for _, mapModel in ipairs(maps:GetChildren()) do
        if mapModel:IsA("Model") or mapModel:IsA("Folder") then
            local npcsFolder = mapModel:FindFirstChild(CFG.npcFolderName)
            if npcsFolder then
                for _, npcModel in ipairs(npcsFolder:GetChildren()) do
                    local hum = npcModel:FindFirstChildOfClass("Humanoid")
                    local hrp = npcModel:FindFirstChild("HumanoidRootPart")
                    if hum and hrp and hum.Health > 0 then
                        table.insert(npcs, { model = npcModel, humanoid = hum, hrp = hrp })
                    end
                end
            end
        end
    end
    return npcs
end

-- Solo drops reales: bajo Workspace.Maps.<mapa>.Geometry.* con keyword
local function getRealDrops()
    local drops = {}
    local maps = workspace:FindFirstChild(CFG.dropMapRootName)
    if not maps then return drops end
    for _, mapModel in ipairs(maps:GetChildren()) do
        if mapModel:IsA("Model") or mapModel:IsA("Folder") then
            local geo = mapModel:FindFirstChild(CFG.dropFolderName)
            if geo then
                for _, desc in ipairs(geo:GetDescendants()) do
                    if desc:IsA("BasePart") then
                        local n = desc.Name:lower()
                        local isDrop = false
                        for _, kw in ipairs(CFG.dropKeywords) do
                            if n:find(kw, 1, true) then isDrop = true; break end
                        end
                        if isDrop then
                            -- excluir si algun ancestro tiene nombre excluido
                            local excluded = false
                            local p = desc.Parent
                            while p and p ~= workspace do
                                local pn = p.Name:lower()
                                for _, ex in ipairs(CFG.dropExcludeNames) do
                                    if pn:find(ex, 1, true) then excluded = true; break end
                                end
                                if excluded then break end
                                p = p.Parent
                            end
                            if not excluded then
                                table.insert(drops, desc)
                            end
                        end
                    end
                end
            end
        end
    end
    return drops
end

-- ==========================================
-- RATE LIMIT TPs (anti-AC)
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
-- KILL CYCLE
-- ==========================================
local function killOne(npc, hrp)
    -- Metodo 1: Humanoid.Health = 0 (client-side, funciona si el server es permisivo)
    local ok = pcall(function()
        npc.humanoid.Health = 0
    end)
    if ok then
        stats.lastMethod = "health=0"
        return true
    end
    return false
end

local function killCycle()
    if killRunning then return end
    killRunning = true
    task.spawn(function()
        local hrp = getHRP()
        if not hrp then killRunning = false; return end
        local npcs = getRealNPCs()
        stats.npcsFound = #npcs
        local killedThisCycle = 0
        for _, npc in ipairs(npcs) do
            if not (active and killOn) then break end
            local dist = (npc.hrp.Position - hrp.Position).Magnitude
            if dist <= CFG.killRadius then
                if killOne(npc, hrp) then
                    killedThisCycle = killedThisCycle + 1
                    stats.killed = stats.killed + 1
                end
            end
        end
        killRunning = false
    end)
end

-- ==========================================
-- PICKUP CYCLE (TP a cada drop, return al final)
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
            local dist = (drop.Position - hrp.Position).Magnitude
            if dist <= CFG.pickupRadius then
                if drop.Parent then -- puede haber sido recogido
                    if tpTo(drop.Position) then
                        task.wait(CFG.tpDwellTime)
                        pickedThisCycle = pickedThisCycle + 1
                        stats.picked = stats.picked + 1
                    end
                end
            end
        end
        -- volver a la posicion original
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
gui.Name = "Misisipi Farmer"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local frame = Instance.new("Frame")
frame.Size = UDim2.new(0, 300, 0, 280)
frame.Position = UDim2.new(0.5, -150, 0.15, 0)
frame.BackgroundColor3 = Color3.fromRGB(20, 25, 35)
frame.Active = true
frame.Parent = gui
Instance.new("UICorner").Parent = frame

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -40, 0, 40)
title.Position = UDim2.new(0, 10, 0, 0)
title.BackgroundTransparency = 1
title.Text = "Misisipi Farmer"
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

-- Pre-unlock: key box
local keyBox = Instance.new("TextBox")
keyBox.Size = UDim2.new(0.8, 0, 0, 35)
keyBox.Position = UDim2.new(0.1, 0, 0.20, 0)
keyBox.BackgroundColor3 = Color3.fromRGB(40, 50, 65)
keyBox.TextColor3 = Color3.new(1,1,1)
keyBox.PlaceholderText = "Key"
keyBox.Text = ""
keyBox.Parent = frame
Instance.new("UICorner").Parent = keyBox

local btn = Instance.new("TextButton")
btn.Size = UDim2.new(0.8, 0, 0, 35)
btn.Position = UDim2.new(0.1, 0, 0.36, 0)
btn.BackgroundColor3 = Color3.fromRGB(40, 100, 180)
btn.Text = "DESBLOQUEAR"
btn.TextColor3 = Color3.new(1,1,1)
btn.Parent = frame
Instance.new("UICorner").Parent = btn

-- Post-unlock toggles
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

local killToggle = makeToggle("AUTO KILL", 0.20, function(s) killOn = s; if s then active = true end end)
local pickupToggle = makeToggle("AUTO PICKUP", 0.36, function(s) pickupOn = s; if s then active = true end end)
local diagToggle = makeToggle("DIAG MODE", 0.52, function(s) diagOn = s end)

statusLabel = Instance.new("TextLabel")
statusLabel.Size = UDim2.new(1, 0, 0, 30)
statusLabel.Position = UDim2.new(0, 0, 0.88, 0)
statusLabel.BackgroundTransparency = 1
statusLabel.Text = "Esperando Key..."
statusLabel.TextColor3 = Color3.fromRGB(150, 255, 150)
statusLabel.Font = Enum.Font.Gotham
statusLabel.TextSize = 11
statusLabel.Parent = frame

-- Hint para re-abrir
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
        pickupToggle.Visible = true
        diagToggle.Visible = true
        active = true
        setStatus("Desbloqueado. Activa toggles arriba.")
    else
        setStatus("Key incorrecta")
    end
end)

player.CharacterAdded:Connect(function()
    killOn = false
    pickupOn = false
    if killToggle then
        killToggle.Text = "AUTO KILL: OFF"
        killToggle.BackgroundColor3 = Color3.fromRGB(40, 50, 65)
    end
    if pickupToggle then
        pickupToggle.Text = "AUTO PICKUP: OFF"
        pickupToggle.BackgroundColor3 = Color3.fromRGB(40, 50, 65)
    end
end)

-- ==========================================
-- BUCLE PRINCIPAL
-- ==========================================
bind(RunService.Heartbeat, function()
    local now = os.clock()
    if now - (update._last or 0) >= 0.1 then
        update._last = now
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

-- LIMPIEZA FINAL
env.Misisipi_Farmer_Cleanup = function()
    active = false
    killOn = false
    pickupOn = false
    diagOn = false
    for _, c in ipairs(connections) do
        if c.Connected then c:Disconnect() end
    end
    if gui and gui.Parent then gui:Destroy() end
end

setStatus("Listo. Ingresa la key.")
