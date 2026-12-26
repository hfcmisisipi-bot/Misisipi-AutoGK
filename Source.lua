-- Misisipi AutoGK v1.8-TRIVELA (curvas fuertes y prominentes al 100% + reaccion instantanea v1.7)
-- Key: KEY-PREMUIN-MISIAUTOGK-SK8ZX
-- Repo: https://github.com/hfcmisisipi-bot/misisipi-autogk
-- Load: loadstring(game:HttpGet("https://raw.githubusercontent.com/hfcmisisipi-bot/misisipi-autogk/main/Source.lua"))()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")

local player = Players.LocalPlayer
local KEY = "KEY-PREMUIN-MISIAUTOGK-SK8ZX"

local env = _G
pcall(function() if getgenv then env = getgenv() end end)

-- Limpieza profunda de versiones anteriores para evitar consumo doble
if type(env.HLHUB_GK_Cleanup) == "function" then
    pcall(env.HLHUB_GK_Cleanup)
end

local CFG = {
    GoalHalfWidth = 25,
    GoalHeight = 22,        -- Altura de seguimiento del arco
    DiveMaxHeight = 19,     -- Anti amague: por encima de esto NO bucear (salvo picado claro)
    MaxDistance = 120,
    Horizon = 2.5,          -- Ampliado de 2.0: detectar vaselinas y tiros lejanos antes
    Step = 1 / 30,

    LeadLow = 0.15,
    LeadHigh = 0.20,
    MinLead = 0.10,
    MaxLead = 0.70,         -- (antes 0.50) tiros rapidos necesitan ventana de estirada mas amplia

    HighThreshold = 1.5,
    DiveCooldown = 0.15,
    SideToQPause = 0.025,
    FastSpeed = 45,

    EmergencyTime = 0.55,   -- Curva activa + queda menos de esto: bucear YA

    -- Reaccion instantanea a habilidades (v1.7 RAYO)
    RapidShot = 65,         -- velocidad a partir de la cual el tiro es de habilidad
    RapidGoalbound = 35,    -- y yendo DE VERDAD al arco: salta la guarda de posesion
    EmergencyRapid = 0.70,  -- tiro rapido con curva: comprometerse YA, no esperar sombra

    -- Curvas fuertes al 100% (v1.8 TRIVELA)
    CurveStrongAccel = 115,  -- aceleracion lateral medida a partir de la cual la curva es FUERTE
    CurveStrongSpeed = 38,   -- y la bola ya volando (no un regate pegado)
    EmergencyCurve = 0.68,   -- curva fuerte: comprometerse casi tan pronto como un tiro rapido
    CurveLeadBonus = 0.10,   -- estirada con mas antelacion cuando la curva es fuerte
    ShadowStrong = 14,       -- sombra mas amplia en curvas fuertes (el clamp 8 se quedaba corto)
    FrameMarginCurve = 12,   -- aceptar cruces pronosticados mas afuera: la curva los esta trayendo de vuelta

    -- Anti curvas cerradas + roturas bruscas (v1.6 COBRA)
    CurveShiftThreshold = 1.6,  -- (antes 2.0) el cruce se mueve menos y ya cuenta como curva
    CurveStableFrames = 2,      -- frames estables consecutivos para confiar en la prediccion
    MagnusBoost = 1.6,          -- proyeccion de la curva medida sobre la trayectoria futura
    CurveEMA = 0.8,             -- peso de la muestra nueva: reaccion en 1-2 frames (antes 0.6)
    CurveSpike = 40,            -- salto brusco de aceleracion lateral = la curva acabo de romper
    CurveAccelCap = 360,        -- techo de aceleracion lateral (v1.8: 260 recortaba las curvas mas fuertes)
    JerkHorizon = 0.45,         -- extrapolacion del CRECIMIENTO de la curva (banana kicks)
    HomeTolerance = 4,         -- studs del centro: si queda mas lejos, volver a la linea

    -- Anti amague con control aereo (v1.5)
    KickResetSpeed = 20,       -- cambio brusco de velocidad = nuevo toque: reset de historial
    PossessionRadius = 7,      -- rival a <= 7 studs del balon = posesion: NO tirarse
    PossessionTight = 4.5,     -- rival pegadisimo: no tirarse aunque la bola vaya rapida
    PossessionSpeedMax = 30,   -- por debajo de esto la bola esta "en control", no viajando
    MinDiveSpeed = 14,         -- bola libre y lenta: acompanar, no gastar la estirada
}

local active = false
local unlocked = false
local busy = false
local tracking = false

local goalPos, goalFwd, goalRight
local cachedBall, lastScan = nil, 0
local lastGKUpdate = 0
local posHistory = {}
local lastDive = -math.huge
local actionToken, heldKeys = 0, {}
local connections, statusLabel = {}, nil

local lastBallVel = Vector3.zero

-- Estado de curva (anti curvas cerradas + roturas bruscas)
local curveAccel = Vector3.zero   -- EMA de la aceleracion lateral medida
local curveJerk = Vector3.zero    -- cuanto esta CRECIENDO la curva (cambio de aceleracion)
local lastALat = Vector3.zero     -- ultima aceleracion lateral medida cruda
local lastSpikeT = 0              -- anti rebote: no permitir dos roturas seguidas muy juntas
local lastPredictedX = nil
local stableFrames = 0
local curveUnstable = false

-- RAYCAST OPTIMIZADO (Se crea una sola vez en memoria)
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function setStatus(txt)
    if statusLabel and statusLabel.Parent then statusLabel.Text = txt end
end

local function bind(sig, fn)
    local c = sig:Connect(fn)
    table.insert(connections, c)
    return c
end

local function getHRP() return player.Character and player.Character:FindFirstChild("HumanoidRootPart") end
local function getHum() return player.Character and player.Character:FindFirstChildOfClass("Humanoid") end

local function keyEvent(key, down)
    if down then
        if heldKeys[key] then return end
        pcall(function() VIM:SendKeyEvent(true, key, false, game) end)
        heldKeys[key] = true
    elseif heldKeys[key] then
        pcall(function() VIM:SendKeyEvent(false, key, false, game) end)
        heldKeys[key] = nil
    end
end

local function releaseKeys()
    keyEvent(Enum.KeyCode.Q, false)
    keyEvent(Enum.KeyCode.Space, false)
    keyEvent(Enum.KeyCode.A, false)
    keyEvent(Enum.KeyCode.D, false)
end

local function stopTracking()
    if tracking and getHum() then getHum():Move(Vector3.zero, false) end
    tracking = false
end

-- Volver al centro de la linea de gol (evita quedarse regalado tras una estirada)
local function homeReturn(hrp, hum)
    if not goalPos or not goalRight then stopTracking(); return end
    local err = (goalPos - hrp.Position):Dot(goalRight)
    if math.abs(err) > CFG.HomeTolerance then
        hum:Move(goalRight * (err > 0 and 1 or -1), false)
        tracking = true
    else
        stopTracking()
    end
end

local function cancelActions()
    actionToken = actionToken + 1
    busy = false
    stopTracking()
    releaseKeys()
end

local function lockGoal()
    local hrp = getHRP()
    if not hrp then return false end
    cancelActions()
    goalPos = hrp.Position
    local look = hrp.CFrame.LookVector
    local flat = Vector3.new(look.X, 0, look.Z)
    if flat.Magnitude < 0.001 then flat = Vector3.new(0, 0, -1) end
    goalFwd = flat.Unit
    goalRight = Vector3.new(-goalFwd.Z, 0, goalFwd.X)
    curveAccel = Vector3.zero
    curveJerk = Vector3.zero
    lastALat = Vector3.zero
    lastSpikeT = 0
    lastPredictedX = nil
    stableFrames = 0
    curveUnstable = false
    setStatus("Linea de gol fijada")
    return true
end

local function resolveBall(inst)
    if not inst then return nil end
    if inst:IsA("BasePart") then return inst end
    if inst:IsA("Model") then return inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true) end
    return nil
end

local function findBall()
    if cachedBall and cachedBall:IsDescendantOf(workspace) then return cachedBall end
    for _, name in ipairs({"Football", "Ball", "SoccerBall"}) do
        local b = resolveBall(workspace:FindFirstChild(name, true))
        if b then cachedBall = b; return b end
    end
    return nil
end

local function ballHeld(ball)
    local p = ball.Parent
    if p and p:FindFirstChildOfClass("Humanoid") then return true end
    for _, j in ipairs(ball:GetChildren()) do
        if j:IsA("Weld") or j:IsA("WeldConstraint") or j:IsA("Motor6D") then
            local o = j.Part0 == ball and j.Part1 or j.Part0
            if o and o.Parent and o.Parent:FindFirstChildOfClass("Humanoid") then return true end
        end
    end
    return false
end

-- Distancia del rival mas cercano al balon (para detectar posesion / amagues)
local function nearestRivalDist(ball)
    local bpos = ball.Position
    local best = math.huge
    for _, pl in ipairs(Players:GetPlayers()) do
        if pl ~= player then
            local char = pl.Character
            local h = char and char:FindFirstChild("HumanoidRootPart")
            if h then
                local d = (h.Position - bpos).Magnitude
                if d < best then best = d end
            end
        end
    end
    return best
end

-- PREDICCION OPTIMIZADA
local function predictCrossing(ball, overrideAhead)
    if not goalPos or not goalFwd then return nil end
    local ahead = overrideAhead or 0.3
    local pos = ball.Position
    local vel = ball.AssemblyLinearVelocity
    local plane = goalPos + goalFwd * ahead
    local prevDist = (pos - plane):Dot(goalFwd)

    if prevDist <= 0 then
        plane = goalPos
        prevDist = (pos - plane):Dot(goalFwd)
        if prevDist <= 0 then return pos + vel * 0.05, 0.05 end
    end

    local gravity = Vector3.new(0, -workspace.Gravity, 0)
    local useCurve = false
    if #posHistory >= 3 then
        local p0 = posHistory[#posHistory-2]
        local p1 = posHistory[#posHistory-1]
        local p2 = { pos = pos, time = os.clock() }

        local dt1 = p1.time - p0.time
        local dt2 = p2.time - p1.time

        if dt1 > 0.005 and dt2 > 0.005 then
            local v1 = (p1.pos - p0.pos) / dt1
            local v2 = (p2.pos - p1.pos) / dt2
            local aLat = (v2 - v1) / dt2
            local aLatFlat = Vector3.new(aLat.X, 0, aLat.Z)
            if aLatFlat.Magnitude > CFG.CurveAccelCap then
                aLatFlat = aLatFlat.Unit * CFG.CurveAccelCap
            end
            useCurve = true

            local jump = (aLatFlat - curveAccel).Magnitude
            if dt2 > 0.12 then
                -- Hueco de muestras (p.ej. justo tras una estirada): medir limpio
                -- sin mezclar basura vieja en el EMA
                curveAccel = aLatFlat
                curveJerk = Vector3.zero
            elseif jump > CFG.CurveSpike and aLatFlat.Magnitude > 12 and os.clock() - lastSpikeT > 0.08 then
                -- ROTURA BRUSCA: la curva acaba de romper de golpe. Confiamos casi
                -- al 100% en la aceleracion nueva YA; esperar al EMA llegaba tarde
                curveAccel = curveAccel * 0.1 + aLatFlat * 0.9
                curveJerk = curveJerk * 0.2 + (aLatFlat - lastALat) * 0.8
                lastSpikeT = os.clock()
            else
                -- EMA agresivo hacia la muestra nueva: la curva Magnus crece durante
                -- el vuelo, el ultimo tramo medido es el mas representativo
                curveAccel = curveAccel * (1 - CFG.CurveEMA) + aLatFlat * CFG.CurveEMA
                curveJerk = curveJerk * 0.6 + (aLatFlat - lastALat) * 0.4
            end
            lastALat = aLatFlat
        end
    end

    local radius = math.max(ball.Size.X, ball.Size.Y, ball.Size.Z) * 0.5

    -- Actualizamos el filtro de raycast UNA sola vez por cálculo (no en el bucle)
    rayParams.FilterDescendantsInstances = {ball, player.Character}

    local groundH, dt = nil, CFG.Step
    local steps = math.ceil(CFG.Horizon / dt)

    for i = 1, steps do
        local oldPos = pos
        local accel = gravity
        if useCurve then
            -- Proyeccion con crecimiento de curva: si la aceleracion lateral sigue
            -- subiendo (banana kick), extrapolamos ese crecimiento hacia adelante
            local magnus = curveAccel + curveJerk * math.min(i * dt, CFG.JerkHorizon)
            if magnus.Magnitude > CFG.CurveAccelCap then
                magnus = magnus.Unit * CFG.CurveAccelCap
            end
            accel = accel + magnus * CFG.MagnusBoost
        end
        vel = vel + accel * dt
        pos = pos + vel * dt

        -- Raycast cada 8 pasos (antes era cada 4) para ahorrar memoria
        if i % 8 == 1 or not groundH then
            local ray = workspace:Raycast(pos + Vector3.new(0, 4, 0), Vector3.new(0, -40, 0), rayParams)
            groundH = ray and ray.Position.Y or nil
        end

        if groundH and pos.Y <= groundH + radius then
            pos = Vector3.new(pos.X, groundH + radius, pos.Z)
            if vel.Y < -6 then
                vel = Vector3.new(vel.X * 0.8, -vel.Y * 0.44, vel.Z * 0.8)
            else
                local flat = Vector3.new(vel.X, 0, vel.Z)
                local speed = flat.Magnitude
                local newSpeed = math.max(0, speed - 13 * dt)
                flat = speed > 0.001 and flat * (newSpeed / speed) or Vector3.zero
                vel = flat
            end
        end

        local dist = (pos - plane):Dot(goalFwd)
        if prevDist > 0 and dist <= 0 then
            local frac = prevDist / (prevDist - dist)
            return oldPos:Lerp(pos, frac), (i - 1 + frac) * dt
        end
        prevDist = dist
    end
    return nil
end

local function executeDive(hrp, hum, ball, target, now, isEmergency)
    if busy then return end
    busy = true
    actionToken = actionToken + 1
    local token = actionToken
    lastDive = now

    -- Timer de seguridad para liberar el busy si algo falla
    local safeTimer = task.delay(0.8, function() if token == actionToken then busy = false end end)

    -- Blindaje: NADA puede romper executeDive antes de la estirada
    -- (un error aqui bloqueaba el GK 0.8s sin tirarse nunca)
    local high, isFast = false, false
    pcall(function()
        high = (target - hrp.Position).Y >= CFG.HighThreshold
        local bvel = ball.AssemblyLinearVelocity
        isFast = Vector3.new(bvel.X, 0, bvel.Z).Magnitude > CFG.FastSpeed
    end)

    setStatus(high and "Clavada Alta" or "Clavada Baja")

    task.spawn(function()
        local sideKey, pushed = nil, false
        local ok, err = pcall(function()
            if token ~= actionToken or not active then return end

            local cam = workspace.CurrentCamera
            local lateralWorld = (target - hrp.Position):Dot(goalRight)
            local camRight = cam and cam.CFrame.RightVector or hrp.CFrame.RightVector
            local map = goalRight:Dot(Vector3.new(camRight.X, 0, camRight.Z))

            local pressD = (lateralWorld > 0) == (map > 0)

            if math.abs(lateralWorld) >= 1.0 then
                if pressD then
                    sideKey = Enum.KeyCode.D
                    hum:Move(camRight, false)
                else
                    sideKey = Enum.KeyCode.A
                    hum:Move(-camRight, false)
                end
                keyEvent(sideKey, true)
                pushed = true
            end

            if not isEmergency and not isFast and math.abs(lateralWorld) >= 1.0 then
                task.wait(CFG.SideToQPause)
            end
            if token ~= actionToken or not active then return end

            if high then
                keyEvent(Enum.KeyCode.Space, true)
                task.wait(0.04)
                keyEvent(Enum.KeyCode.Q, true)
                task.wait(0.15)
                keyEvent(Enum.KeyCode.Q, false)
                keyEvent(Enum.KeyCode.Space, false)
            else
                keyEvent(Enum.KeyCode.Q, true)
                task.wait(0.10)
                keyEvent(Enum.KeyCode.Q, false)
                if isFast then
                    task.wait(0.02)
                    keyEvent(Enum.KeyCode.Q, true)
                    task.wait(0.08)
                    keyEvent(Enum.KeyCode.Q, false)
                end
            end
        end)

        if token == actionToken then
            keyEvent(Enum.KeyCode.Q, false)
            keyEvent(Enum.KeyCode.Space, false)
            if sideKey then keyEvent(sideKey, false) end
            if pushed then stopTracking() end
            busy = false
        end
        if not ok then
            releaseKeys()
            if token == actionToken then busy = false end
            warn("[Misisipi AutoGK]", err)
        end
    end)
end

local function updateGK()
    if not active or busy then return end
    local hrp, hum = getHRP(), getHum()
    if not hrp or not hum or hum.Health <= 0 then return end
    if not goalPos then if not lockGoal() then return end end

    local now = os.clock()
    if now - lastScan > 0.1 then cachedBall = nil; lastScan = now end
    local ball = findBall()
    if not ball or ballHeld(ball) then
        posHistory = {}
        curveAccel = Vector3.zero
        curveJerk = Vector3.zero
        lastALat = Vector3.zero
        lastSpikeT = 0
        lastPredictedX = nil
        stableFrames = 0
        curveUnstable = false
        homeReturn(hrp, hum)
        return
    end

    -- DETECCION DE GOLPE: un toque fuerte cambia la velocidad de golpe.
    -- Sin este reset, el historial queda lleno de muestras del regate/amague
    -- y la curva se predice con basura -> estiradas al lado equivocado.
    local velNow = ball.AssemblyLinearVelocity
    if (velNow - lastBallVel).Magnitude > CFG.KickResetSpeed then
        posHistory = { { pos = ball.Position, time = now } }
        curveAccel = Vector3.zero
        curveJerk = Vector3.zero
        lastALat = Vector3.zero
        lastSpikeT = 0
        lastPredictedX = nil
        stableFrames = 0
        curveUnstable = false
    end
    lastBallVel = velNow

    table.insert(posHistory, { pos = ball.Position, time = now })
    if #posHistory > 6 then table.remove(posHistory, 1) end

    local crossing, arrival = predictCrossing(ball)
    if not crossing then homeReturn(hrp, hum); return end

    local goalX = (crossing - goalPos):Dot(goalRight)
    local goalY = crossing.Y - goalPos.Y
    local lateralError = (crossing - hrp.Position):Dot(goalRight)
    local high = (crossing.Y - hrp.Position.Y) >= CFG.HighThreshold
    local vel = ball.AssemblyLinearVelocity
    local speed = Vector3.new(vel.X, 0, vel.Z).Magnitude
    local toGoalSpeed = Vector3.new(vel.X, 0, vel.Z):Dot(goalFwd)

    -- TIRO RAPIDO DE HABILIDAD (v1.7): bola volando de verdad hacia el arco.
    -- Antes la guarda de posesion bloqueaba el buceo 1-2 frames (o del todo en
    -- tiros a quemarropa) porque el tirador seguia pegado al balon al disparar.
    local rapidShot = speed >= CFG.RapidShot and toGoalSpeed >= CFG.RapidGoalbound

    -- CURVA FUERTE (v1.8 TRIVELA): la curva medida es de las que rompen de verdad.
    -- Estas curvas se comian porque la guarda de posesion, el filtro de altura o
    -- la espera de sombra llegaban tarde: se tratan casi como un tiro rapido.
    local curveStrong = curveAccel.Magnitude >= CFG.CurveStrongAccel and speed >= CFG.CurveStrongSpeed

    -- Filtro de marco: con curva fuerte se acepta un cruce pronosticado mas afuera
    -- (el efecto lo esta trayendo de vuelta al arco; cortar el seguimiento ahi
    -- era comerse las trivelas que entran por la esquina)
    local frameMargin = curveStrong and CFG.FrameMarginCurve or 6
    if math.abs(goalX) > CFG.GoalHalfWidth + frameMargin or goalY > CFG.GoalHeight or goalY < -2 then
        homeReturn(hrp, hum)
        return
    end

    -- GUARDA ANTI AMAGUE AEREO (posesion rival)
    -- El rival lleva la bola o se la esta jugando en el aire: la trayectoria
    -- apunta al arco un instante pero el rival sigue tocandola. Si nos tiramos
    -- ahi, el arco queda abierto y la meten facil. Solo seguir de costado.
    -- Excepcion v1.8: curva fuerte = tiro ya liberado con efecto; no es un regate
    local rivalDist = nearestRivalDist(ball)
    if not rapidShot and not curveStrong and rivalDist <= CFG.PossessionRadius and (speed < CFG.PossessionSpeedMax or rivalDist <= CFG.PossessionTight) then
        if math.abs(lateralError) > 0.5 then
            hum:Move(goalRight * (lateralError > 0 and 1 or -1), false)
            tracking = true
        else
            stopTracking()
        end
        return
    end

    -- ESTABILIDAD DE PREDICCION (anti curvas cerradas)
    -- Si el punto de cruce sigue moviendose entre frames, la curva Magnus esta
    -- activa: no comprometerse todavia, sombrear hacia el lado del giro.
    local lateralNow = (crossing - goalPos):Dot(goalRight)
    if lastPredictedX then
        if math.abs(lateralNow - lastPredictedX) > CFG.CurveShiftThreshold then
            curveUnstable = true
            stableFrames = 0
        else
            stableFrames = stableFrames + 1
            if stableFrames >= CFG.CurveStableFrames then
                curveUnstable = false
            end
        end
    end
    lastPredictedX = lateralNow

    -- GUARDA ANTI AMAGUE (palo de arriba)
    -- Tiros que pasan un poquito por encima del travesaño: NO bucear y no
    -- quedar regalado. Solo seguir de pie bajo el punto de cruce por si pica.
    -- Excepcion: pelota bajando fuerte (= picado que si entra bajo el palo).
    -- Excepcion v1.7: tiro rapido de habilidad DENTRO del marco = estirada igual.
    -- Excepcion v1.8: curva fuerte pronosticada DENTRO del marco = estirada igual
    -- (las curvas al angulo suben antes de bajar; esperar a que caigan era tarde)
    if goalY > CFG.DiveMaxHeight and vel.Y > -10 and not rapidShot and not (curveStrong and goalY <= CFG.GoalHeight - 0.5) then
        if math.abs(lateralError) > 0.5 then
            hum:Move(goalRight * (lateralError > 0 and 1 or -1), false)
            tracking = true
        else
            stopTracking()
        end
        return
    end

    local emergency = false
    if curveUnstable then
        -- Tiro rapido: no hay tiempo de sombrear y reintentar; se compromete YA
        -- con la mejor prediccion COBRA disponible (spike-snap sigue activo)
        -- v1.8: curva fuerte casi igual de urgente que un tiro rapido
        local emergT = CFG.EmergencyTime
        if curveStrong then emergT = CFG.EmergencyCurve end
        if rapidShot then emergT = CFG.EmergencyRapid end
        if arrival > emergT then
            local pingW = 0
            pcall(function() pingW = player:GetNetworkPing() end)
            local leadW = math.clamp((high and CFG.LeadHigh or CFG.LeadLow) + pingW, CFG.MinLead, CFG.MaxLead)
            if arrival > leadW + 0.06 then
                -- Sombras: moverse hacia el lado hacia donde la curva esta girando,
                -- NO hacia el punto de cruce inicial (que sigue en movimiento).
                -- v1.6: sombra PROPORCIONAL a la fuerza de la rotura; si la curva
                -- rompe al lado contrario, la sombra se invierte al instante.
                -- v1.8: en curvas fuertes la sombra se amplifica (el clamp 8 se quedaba corto)
                local curveSide = curveAccel:Dot(goalRight)
                local shadeCap = curveStrong and CFG.ShadowStrong or 8
                local shade = math.clamp(curveSide * (curveStrong and 0.5 or 0.4), -shadeCap, shadeCap)
                if math.abs(shade) > 0.5 then
                    hum:Move(goalRight * (shade > 0 and 1 or -1), false)
                    tracking = true
                else
                    stopTracking()
                end
                return
            end
        end
        -- Queda poco tiempo: bucear YA con la mejor prediccion disponible
        -- (esperar mas garantiza comerse el tiro)
        emergency = true
    end

    local distToGoal = (ball.Position - goalPos).Magnitude

    -- Filtro anti-regate (no tirarse en medio campo)
    -- Override: si la pelota ya viaja al arco con velocidad real, no bloquear
    -- (toGoalSpeed junto a rapidShot; v1.8: tampoco bloquear con curva fuerte)
    if distToGoal > 55 and speed < 45 and toGoalSpeed < 20 and not emergency and not curveStrong then
        if math.abs(lateralError) > 0.5 then
            hum:Move(goalRight * (lateralError > 0 and 1 or -1), false)
            tracking = true
        else
            stopTracking()
        end
        return
    end

    -- Bola libre pero lenta: acompanarla de pie, no gastar la estirada.
    -- Excepcion: picado cayendo fuerte (vel.Y <= -14) = si estirarse.
    if speed < CFG.MinDiveSpeed and vel.Y > -14 and not emergency then
        if math.abs(lateralError) > 0.5 then
            hum:Move(goalRight * (lateralError > 0 and 1 or -1), false)
            tracking = true
        else
            stopTracking()
        end
        return
    end

    if arrival > 0.8 and not emergency then
        if math.abs(lateralError) > 0.5 then
            hum:Move(goalRight * (lateralError > 0 and 1 or -1), false)
            tracking = true
        else
            stopTracking()
        end
        return
    end

    -- v1.8: curva fuerte cuyo cruce sigue pronosticado fuera del marco
    -- acompanar de pie; tirarse ahi regalaba el arco (salvo emergencia)
    if curveStrong and math.abs(goalX) > CFG.GoalHalfWidth + 5 and not emergency then
        if math.abs(lateralError) > 0.5 then
            hum:Move(goalRight * (lateralError > 0 and 1 or -1), false)
            tracking = true
        else
            stopTracking()
        end
        return
    end

    local ping = 0
    pcall(function() ping = player:GetNetworkPing() end)

    local baseLead = high and CFG.LeadHigh or CFG.LeadLow
    if speed > 70 then baseLead = baseLead + 0.05 end
    if rapidShot then baseLead = baseLead + 0.10 end  -- habilidad: estirada con mas antelacion
    if curveStrong then baseLead = baseLead + CFG.CurveLeadBonus end  -- el efecto sigue llevando la bola mas alla del punto previsto
    -- Esquinas lejanas: empezar la estirada antes para llegar al balon
    if lateralError > 10 or lateralError < -10 then baseLead = baseLead + 0.08 end

    local lead = math.clamp(baseLead + ping, CFG.MinLead, CFG.MaxLead)

    if arrival > lead and not emergency then
        if math.abs(lateralError) > 0.5 then
            hum:Move(goalRight * (lateralError > 0 and 1 or -1), false)
            tracking = true
        else
            stopTracking()
        end
        return
    end

    stopTracking()
    if now - lastDive < CFG.DiveCooldown then return end

    executeDive(hrp, hum, ball, crossing, now, arrival < 0.15 or emergency)
end

-- ==========================================
-- UI ELITE v1.6 (moderna, elegante, animada)
-- ==========================================
local TweenService = game:GetService("TweenService")

local gui = Instance.new("ScreenGui")
gui.Name = "Misisipi AutoGK ULTRA"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local function round(inst, r)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, r)
    c.Parent = inst
    return c
end

local function stroke(inst, color, transp, thick)
    local s = Instance.new("UIStroke")
    s.Color = color
    s.Transparency = transp
    s.Thickness = thick or 1
    s.Parent = inst
    return s
end

local function grad2(inst, c1, c2)
    local g = Instance.new("UIGradient")
    g.Color = ColorSequence.new(c1, c2)
    g.Parent = inst
    return g
end

-- Ventana principal (entra con animacion al cargar)
local frame = Instance.new("Frame")
frame.Size = UDim2.new(0, 320, 0, 270)
frame.Position = UDim2.new(0.5, -160, 0.22, 0)
frame.BackgroundColor3 = Color3.fromRGB(13, 16, 26)
frame.BackgroundTransparency = 0.35
frame.Active = true
frame.Parent = gui
round(frame, 16)
stroke(frame, Color3.fromRGB(70, 110, 200), 0.45, 1.5)

local entrance = Instance.new("UIScale")
entrance.Scale = 0.5
entrance.Parent = frame
TweenService:Create(entrance, TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Scale = 1}):Play()
TweenService:Create(frame, TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {BackgroundTransparency = 0.05}):Play()

-- Titulo con degradado cyan -> violeta
local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -160, 0, 32)
title.Position = UDim2.new(0, 14, 0, 6)
title.BackgroundTransparency = 1
title.Text = "MISISIP AUTOGK"
title.TextColor3 = Color3.fromRGB(255, 255, 255)
title.Font = Enum.Font.GothamBlack
title.TextSize = 19
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = frame
grad2(title, Color3.fromRGB(80, 220, 255), Color3.fromRGB(170, 110, 255))

local verTag = Instance.new("TextLabel")
verTag.Size = UDim2.new(0, 110, 0, 18)
verTag.Position = UDim2.new(1, -146, 0, 13)
verTag.BackgroundTransparency = 1
verTag.Text = "v1.8-TRIVELA"
verTag.TextColor3 = Color3.fromRGB(130, 190, 255)
verTag.Font = Enum.Font.GothamBold
verTag.TextSize = 12
verTag.TextXAlignment = Enum.TextXAlignment.Right
verTag.Parent = frame

local closeBtn = Instance.new("TextButton")
closeBtn.Size = UDim2.new(0, 26, 0, 26)
closeBtn.Position = UDim2.new(1, -34, 0, 6)
closeBtn.BackgroundColor3 = Color3.fromRGB(210, 55, 70)
closeBtn.Text = "X"
closeBtn.TextColor3 = Color3.new(1, 1, 1)
closeBtn.Font = Enum.Font.GothamBold
closeBtn.TextSize = 13
closeBtn.AutoButtonColor = false
closeBtn.Parent = frame
round(closeBtn, 8)

-- Linea de acento
local accent = Instance.new("Frame")
accent.Size = UDim2.new(1, -28, 0, 3)
accent.Position = UDim2.new(0, 14, 0, 42)
accent.BackgroundColor3 = Color3.fromRGB(0, 190, 255)
accent.BorderSizePixel = 0
accent.Parent = frame
round(accent, 2)
grad2(accent, Color3.fromRGB(0, 190, 255), Color3.fromRGB(150, 80, 255))

-- ---------- PANEL DE BLOQUEO ----------
local lockPanel = Instance.new("Frame")
lockPanel.Name = "LockPanel"
lockPanel.Size = UDim2.new(1, 0, 1, -56)
lockPanel.Position = UDim2.new(0, 0, 0, 54)
lockPanel.BackgroundTransparency = 1
lockPanel.Parent = frame

local keyBox = Instance.new("TextBox")
keyBox.Size = UDim2.new(1, -28, 0, 38)
keyBox.Position = UDim2.new(0, 14, 0, 10)
keyBox.BackgroundColor3 = Color3.fromRGB(24, 30, 48)
keyBox.TextColor3 = Color3.new(1, 1, 1)
keyBox.PlaceholderText = "Ingresa tu key..."
keyBox.PlaceholderColor3 = Color3.fromRGB(115, 125, 160)
keyBox.Text = ""
keyBox.Font = Enum.Font.Gotham
keyBox.TextSize = 14
keyBox.ClearTextOnFocus = false
keyBox.Parent = lockPanel
round(keyBox, 10)
stroke(keyBox, Color3.fromRGB(70, 110, 200), 0.6)

local unlockBtn = Instance.new("TextButton")
unlockBtn.Size = UDim2.new(1, -28, 0, 40)
unlockBtn.Position = UDim2.new(0, 14, 0, 58)
unlockBtn.BackgroundColor3 = Color3.fromRGB(30, 90, 220)
unlockBtn.Text = "DESBLOQUEAR"
unlockBtn.TextColor3 = Color3.new(1, 1, 1)
unlockBtn.Font = Enum.Font.GothamBold
unlockBtn.TextSize = 15
unlockBtn.AutoButtonColor = false
unlockBtn.Parent = lockPanel
round(unlockBtn, 10)
grad2(unlockBtn, Color3.fromRGB(25, 105, 240), Color3.fromRGB(125, 70, 245))
local unlockStroke = stroke(unlockBtn, Color3.fromRGB(150, 190, 255), 0.4)

-- ---------- PANEL DEL MENU ----------
local menuPanel = Instance.new("Frame")
menuPanel.Name = "MenuPanel"
menuPanel.Size = UDim2.new(1, 0, 1, -56)
menuPanel.Position = UDim2.new(0, 0, 0, 54)
menuPanel.BackgroundTransparency = 1
menuPanel.Visible = false
menuPanel.Parent = frame
local menuScale = Instance.new("UIScale")
menuScale.Scale = 1
menuScale.Parent = menuPanel

local toggle = Instance.new("TextButton")
toggle.Size = UDim2.new(1, -28, 0, 46)
toggle.Position = UDim2.new(0, 14, 0, 8)
toggle.BackgroundColor3 = Color3.fromRGB(30, 36, 56)
toggle.Text = "AUTO GK: OFF"
toggle.TextColor3 = Color3.new(1, 1, 1)
toggle.Font = Enum.Font.GothamBold
toggle.TextSize = 16
toggle.AutoButtonColor = false
toggle.Parent = menuPanel
round(toggle, 12)
stroke(toggle, Color3.fromRGB(90, 110, 150), 0.5)

local fixBtn = Instance.new("TextButton")
fixBtn.Size = UDim2.new(1, -28, 0, 38)
fixBtn.Position = UDim2.new(0, 14, 0, 64)
fixBtn.BackgroundColor3 = Color3.fromRGB(25, 70, 175)
fixBtn.Text = "FIJAR ARCO"
fixBtn.TextColor3 = Color3.new(1, 1, 1)
fixBtn.Font = Enum.Font.GothamBold
fixBtn.TextSize = 14
fixBtn.AutoButtonColor = false
fixBtn.Parent = menuPanel
round(fixBtn, 10)
grad2(fixBtn, Color3.fromRGB(25, 95, 210), Color3.fromRGB(65, 65, 215))
local fixStroke = stroke(fixBtn, Color3.fromRGB(130, 170, 255), 0.4)

local tipLabel = Instance.new("TextLabel")
tipLabel.Size = UDim2.new(1, -28, 0, 60)
tipLabel.Position = UDim2.new(0, 14, 0, 110)
tipLabel.BackgroundTransparency = 1
tipLabel.Text = "K: ocultar el menu\nFija el arco de pie en la linea de gol"
tipLabel.TextColor3 = Color3.fromRGB(130, 145, 180)
tipLabel.Font = Enum.Font.Gotham
tipLabel.TextSize = 12
tipLabel.TextWrapped = true
tipLabel.Parent = menuPanel

-- ---------- PANEL DE CARGA (animacion epica) ----------
local loadingPanel = Instance.new("Frame")
loadingPanel.Name = "LoadingPanel"
loadingPanel.Size = UDim2.new(1, 0, 1, 0)
loadingPanel.BackgroundColor3 = Color3.fromRGB(13, 16, 26)
loadingPanel.BackgroundTransparency = 0.02
loadingPanel.Visible = false
loadingPanel.Parent = frame
round(loadingPanel, 16)

local spinner = Instance.new("Frame")
spinner.Size = UDim2.new(0, 36, 0, 36)
spinner.Position = UDim2.new(0.5, -18, 0, 26)
spinner.BackgroundTransparency = 1
spinner.Parent = loadingPanel

local spinDot = Instance.new("Frame")
spinDot.Size = UDim2.new(0, 36, 0, 5)
spinDot.Position = UDim2.new(0, 0, 0.5, -2.5)
spinDot.BackgroundColor3 = Color3.fromRGB(0, 190, 255)
spinDot.BorderSizePixel = 0
spinDot.Parent = spinner
round(spinDot, 3)
grad2(spinDot, Color3.fromRGB(0, 190, 255), Color3.fromRGB(150, 80, 255))

local logo = Instance.new("TextLabel")
logo.Size = UDim2.new(1, 0, 0, 34)
logo.Position = UDim2.new(0, 0, 0, 76)
logo.BackgroundTransparency = 1
logo.Text = "MISISIP AUTOGK"
logo.TextColor3 = Color3.new(1, 1, 1)
logo.Font = Enum.Font.GothamBlack
logo.TextSize = 23
logo.Parent = loadingPanel
grad2(logo, Color3.fromRGB(80, 220, 255), Color3.fromRGB(170, 110, 255))

local loadText = Instance.new("TextLabel")
loadText.Size = UDim2.new(1, 0, 0, 22)
loadText.Position = UDim2.new(0, 0, 0, 112)
loadText.BackgroundTransparency = 1
loadText.Text = "CARGANDO"
loadText.TextColor3 = Color3.fromRGB(205, 225, 255)
loadText.Font = Enum.Font.GothamBold
loadText.TextSize = 14
loadText.Parent = loadingPanel

local stepText = Instance.new("TextLabel")
stepText.Size = UDim2.new(1, 0, 0, 18)
stepText.Position = UDim2.new(0, 0, 0, 132)
stepText.BackgroundTransparency = 1
stepText.Text = ""
stepText.TextColor3 = Color3.fromRGB(140, 160, 200)
stepText.Font = Enum.Font.Gotham
stepText.TextSize = 12
stepText.Parent = loadingPanel

local barBG = Instance.new("Frame")
barBG.Size = UDim2.new(1, -64, 0, 8)
barBG.Position = UDim2.new(0, 32, 0, 166)
barBG.BackgroundColor3 = Color3.fromRGB(30, 38, 60)
barBG.BorderSizePixel = 0
barBG.Parent = loadingPanel
round(barBG, 4)

local barFill = Instance.new("Frame")
barFill.Size = UDim2.new(0, 0, 1, 0)
barFill.BackgroundColor3 = Color3.fromRGB(0, 190, 255)
barFill.BorderSizePixel = 0
barFill.Parent = barBG
round(barFill, 4)
grad2(barFill, Color3.fromRGB(0, 190, 255), Color3.fromRGB(150, 80, 255))

-- Estado (abajo de todo)
statusLabel = Instance.new("TextLabel")
statusLabel.Size = UDim2.new(1, -24, 0, 22)
statusLabel.Position = UDim2.new(0, 12, 1, -30)
statusLabel.BackgroundTransparency = 1
statusLabel.Text = "Esperando Key..."
statusLabel.TextColor3 = Color3.fromRGB(150, 255, 170)
statusLabel.Font = Enum.Font.Gotham
statusLabel.TextSize = 13
statusLabel.Parent = frame

local showHint = Instance.new("TextLabel")
showHint.Size = UDim2.new(0, 210, 0, 30)
showHint.Position = UDim2.new(0, 12, 1, -42)
showHint.BackgroundColor3 = Color3.fromRGB(13, 16, 26)
showHint.BackgroundTransparency = 0.25
showHint.Text = " [K] Abrir menu"
showHint.TextColor3 = Color3.fromRGB(235, 242, 255)
showHint.Font = Enum.Font.GothamBold
showHint.TextSize = 13
showHint.Visible = false
showHint.Parent = gui
round(showHint, 10)
stroke(showHint, Color3.fromRGB(70, 110, 200), 0.5)

-- ---------- SECUENCIA DE CARGA AL PONER LA KEY ----------
local function playUnlockSequence()
    lockPanel.Visible = false
    loadingPanel.Visible = true
    barFill.Size = UDim2.new(0, 0, 1, 0)
    spinner.Rotation = 0
    local spinTween = TweenService:Create(spinner, TweenInfo.new(0.9, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, -1), {Rotation = 360})
    spinTween:Play()
    setStatus("Cargando...")
    task.spawn(function()
        local dotLoop = true
        task.spawn(function()
            local dots = 0
            while dotLoop do
                dots = (dots % 3) + 1
                loadText.Text = "CARGANDO" .. string.rep(".", dots)
                task.wait(0.28)
            end
        end)
        local steps = {
            {0.32, "Validando key...", 0.32},
            {0.66, "Cargando reflejos...", 0.32},
            {1.0, "Activando modo clutch...", 0.38},
        }
        for _, st in ipairs(steps) do
            stepText.Text = st[2]
            TweenService:Create(barFill, TweenInfo.new(st[3], Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Size = UDim2.new(st[1], 0, 1, 0)}):Play()
            task.wait(st[3] + 0.05)
        end
        dotLoop = false
        spinTween:Cancel()
        loadText.Text = "LISTO"
        task.wait(0.18)
        loadingPanel.Visible = false
        menuPanel.Visible = true
        menuScale.Scale = 0.5
        TweenService:Create(menuScale, TweenInfo.new(0.55, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Scale = 1}):Play()
        setStatus("Desbloqueado - Activa el Auto GK")
    end)
end

-- ---------- ARRASTRE ----------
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
    hintGui.Name = "Misisipi_HintGui"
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

-- ---------- EVENTOS ----------
local function tryUnlock()
    if keyBox.Text:upper() == KEY then
        unlocked = true
        playUnlockSequence()
    else
        setStatus("Key incorrecta")
        statusLabel.TextColor3 = Color3.fromRGB(255, 120, 120)
        task.spawn(function()
            local orig = frame.Position
            for i = 1, 6 do
                frame.Position = orig + UDim2.new(0, (i % 2 == 0) and 7 or -7, 0, 0)
                task.wait(0.035)
            end
            frame.Position = orig
            task.wait(1.5)
            statusLabel.TextColor3 = Color3.fromRGB(150, 255, 170)
        end)
    end
end

unlockBtn.MouseButton1Click:Connect(tryUnlock)
keyBox.FocusLost:Connect(function(enter)
    if enter then tryUnlock() end
end)

toggle.MouseButton1Click:Connect(function()
    active = not active
    if active then
        lockGoal()
        toggle.Text = "AUTO GK: ON"
        TweenService:Create(toggle, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {BackgroundColor3 = Color3.fromRGB(25, 165, 85)}):Play()
    else
        cancelActions()
        toggle.Text = "AUTO GK: OFF"
        TweenService:Create(toggle, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {BackgroundColor3 = Color3.fromRGB(30, 36, 56)}):Play()
    end
end)

fixBtn.MouseButton1Click:Connect(lockGoal)

-- Efectos hover
unlockBtn.MouseEnter:Connect(function()
    TweenService:Create(unlockStroke, TweenInfo.new(0.15), {Transparency = 0}):Play()
end)
unlockBtn.MouseLeave:Connect(function()
    TweenService:Create(unlockStroke, TweenInfo.new(0.15), {Transparency = 0.4}):Play()
end)
fixBtn.MouseEnter:Connect(function()
    TweenService:Create(fixStroke, TweenInfo.new(0.15), {Transparency = 0}):Play()
end)
fixBtn.MouseLeave:Connect(function()
    TweenService:Create(fixStroke, TweenInfo.new(0.15), {Transparency = 0.4}):Play()
end)
closeBtn.MouseEnter:Connect(function()
    TweenService:Create(closeBtn, TweenInfo.new(0.15), {BackgroundColor3 = Color3.fromRGB(240, 95, 105)}):Play()
end)
closeBtn.MouseLeave:Connect(function()
    TweenService:Create(closeBtn, TweenInfo.new(0.15), {BackgroundColor3 = Color3.fromRGB(210, 55, 70)}):Play()
end)

closeBtn.MouseButton1Click:Connect(hideGui)

player.CharacterAdded:Connect(function()
    active = false
    cancelActions()
    toggle.Text = "AUTO GK: OFF"
    toggle.BackgroundColor3 = Color3.fromRGB(30, 36, 56)
end)

-- ==========================================
-- BUCLE PRINCIPAL OPTIMIZADO
-- ==========================================
bind(RunService.Heartbeat, function()
    -- ~33 FPS de reaccion (0.03s): detecta el golpe y bucea antes (v1.7)
    local now = os.clock()
    if now - lastGKUpdate >= 0.03 then
        lastGKUpdate = now
        if active then
            local ok, err = pcall(updateGK)
            if not ok then warn("[GK ERROR]", err) end
        end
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
env.HLHUB_GK_Cleanup = function()
    active = false
    cancelActions()
    for _, c in ipairs(connections) do
        if c.Connected then c:Disconnect() end
    end
    if gui and gui.Parent then gui:Destroy() end
end
