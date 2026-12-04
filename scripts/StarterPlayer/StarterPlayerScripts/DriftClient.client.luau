-- Arcade drift car controller, chase camera, FX and HUD (client-side; the client owns its car).
-- Grip driving uses raycast suspension + tyre forces. Drifting is "assisted": once a drift starts
-- the car follows a smooth drift line and holds a big angle, so anyone can look like a pro.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local CAS = game:GetService("ContextActionService")
local RS = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

-- Driver input. Read keys / gamepad directly so the car never depends on Roblox's built-in
-- VehicleController (it silently stays off if the seat event fires before the PlayerModule loads).
-- The seat's own floats are still used as a fallback (touch thumbstick on mobile).
local function axis(pos, neg)
	return (pos and 1 or 0) - (neg and 1 or 0)
end
local function readDriverInput(seat)
	local K = Enum.KeyCode
	local thr, st = 0, 0
	if Players.LocalPlayer:GetAttribute("DevFreecam") then return 0, 0 end -- DevNotes plugin freecam is active
	if not UIS:GetFocusedTextBox() then
		thr = axis(UIS:IsKeyDown(K.W) or UIS:IsKeyDown(K.Up), UIS:IsKeyDown(K.S) or UIS:IsKeyDown(K.Down))
		st = axis(UIS:IsKeyDown(K.A) or UIS:IsKeyDown(K.Left), UIS:IsKeyDown(K.D) or UIS:IsKeyDown(K.Right))
	end
	local ok, states = pcall(UIS.GetGamepadState, UIS, Enum.UserInputType.Gamepad1)
	if ok and states then
		for _, io in ipairs(states) do
			if io.KeyCode == K.ButtonR2 and io.Position.Z > 0.1 then thr = math.max(thr, io.Position.Z) end
			if io.KeyCode == K.ButtonL2 and io.Position.Z > 0.1 then thr = math.min(thr, -io.Position.Z) end
			if io.KeyCode == K.Thumbstick1 and math.abs(io.Position.X) > 0.15 and st == 0 then st = -io.Position.X end
		end
	end
	if thr == 0 then thr = seat.ThrottleFloat end
	if st == 0 then st = -seat.SteerFloat end
	return math.clamp(thr, -1, 1), math.clamp(st, -1, 1)
end

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local carAction = RS:WaitForChild("CarAction")

------------------------------------------------------------------ tuning
local T = {
	travel = 1.0, damping = 0.5,
	topSpeed = 250, accel = 58, reverseAccel = 25, brakeAccel = 95, drag = 0.0016, rolling = 1.2,
	gripFront = 118, gripRear = 128, gripBlend = 3, latStiff = 12,
	maxSteer = math.rad(34), minSteer = math.rad(5), steerSpeed = 7,
	yawAssist = 0.9, maxYawRate = 2.6,
	-- arcade drift
	driftMinSpeed = 60,      -- auto-drift: hold steering above this speed
	autoDriftHold = 0.45,    -- seconds of hard steering before the tail kicks out
	driftTurn = 1.0,         -- drift line turn rate (rad/s)
	driftTurnInto = 0.75,    -- extra turn rate while steering into the drift
	driftAngle = math.rad(36),
	driftAngleInto = math.rad(18),
	driftSwing = 6,          -- how hard the body is pulled to the drift angle
	driftRelax = 0.4,        -- let go of steering this long and the drift ends
	driftFlip = 0.15,        -- hold the other way this long to swing into the opposite drift
	driftKeepSpeed = 75,     -- throttle holds at least this speed mid-drift
	camDist = 22, camHeight = 7.5,
}

local car, chassis, seat
local wheels = {}
local fx = nil
local steer, throttle, brake, handbrake = 0, 0, 0, false
local driftScore, driftTotal, driftTimer, driftCombo = 0, 0, 0, 1
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

------------------------------------------------------------------ HUD
local gui = Instance.new("ScreenGui")
gui.Name = "DriftHUD"; gui.ResetOnSpawn = false; gui.IgnoreGuiInset = true
gui.Parent = player:WaitForChild("PlayerGui")
local function label(name, pos, anchor, size, textSize, font)
	local l = Instance.new("TextLabel")
	l.Name = name; l.BackgroundTransparency = 1; l.Position = pos; l.AnchorPoint = anchor; l.Size = size
	l.Font = font or Enum.Font.GothamBlack; l.TextSize = textSize; l.TextColor3 = Color3.new(1, 1, 1)
	l.TextStrokeTransparency = 0.5; l.Text = ""
	l.Parent = gui
	return l
end
local function stroke(l, thick)
	local s = Instance.new("UIStroke")
	s.Thickness = thick; s.Color = Color3.fromRGB(20, 0, 30); s.Transparency = 0.1
	s.Parent = l
	l.TextStrokeTransparency = 1
	return s
end
local speedL = label("Speed", UDim2.new(1, -30, 1, -30), Vector2.new(1, 1), UDim2.fromOffset(260, 70), 58)
stroke(speedL, 3)
local unitL = label("Unit", UDim2.new(1, -30, 1, -14), Vector2.new(1, 1), UDim2.fromOffset(260, 20), 16, Enum.Font.GothamBold)
unitL.Text = "km/h"
local hpL = label("CarHP", UDim2.new(1, -30, 1, -104), Vector2.new(1, 1), UDim2.fromOffset(260, 22), 18, Enum.Font.GothamBold)
stroke(hpL, 2)
local driftL = label("Drift", UDim2.new(0.5, 0, 0, 150), Vector2.new(0.5, 0.5), UDim2.fromOffset(700, 70), 54)
stroke(driftL, 4)
local driftScale = Instance.new("UIScale"); driftScale.Parent = driftL
local driftGrad = Instance.new("UIGradient")
driftGrad.Color = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 60, 170)),
	ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 220, 90)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(80, 230, 255)),
})
driftGrad.Parent = driftL
local comboL = label("Combo", UDim2.new(0.5, 0, 0, 200), Vector2.new(0.5, 0.5), UDim2.fromOffset(500, 40), 30)
stroke(comboL, 3)
comboL.TextColor3 = Color3.fromRGB(255, 240, 120)
local totalL = label("Total", UDim2.new(0.5, 0, 0, 40), Vector2.new(0.5, 0), UDim2.fromOffset(500, 40), 26, Enum.Font.GothamBold)
stroke(totalL, 2)
local popL = label("Pop", UDim2.new(0.5, 0, 0.36, 0), Vector2.new(0.5, 0.5), UDim2.fromOffset(900, 110), 84)
local popStroke = stroke(popL, 5)
local popScale = Instance.new("UIScale"); popScale.Parent = popL
local subL = label("PopSub", UDim2.new(0.5, 0, 0.36, 70), Vector2.new(0.5, 0.5), UDim2.fromOffset(600, 50), 40)
local subStroke = stroke(subL, 3)
local helpL = label("Help", UDim2.new(0, 16, 1, -16), Vector2.new(0, 1), UDim2.fromOffset(560, 120), 14, Enum.Font.Gotham)
helpL.TextXAlignment = Enum.TextXAlignment.Left; helpL.TextYAlignment = Enum.TextYAlignment.Bottom
helpL.Text = "W/S gas / brake    A/D steer  (hold it at speed = DRIFT)    SPACE  handbrake drift\nwhile drifting: steer the other way = switch sides, let go = straighten\nM map   R reset   F exit/enter   G new car   C camera   N night/sunset/day\n1 Shibuya   2 Shinjuku   3 Touge pass   4 Harbor PA   5 Expressway   6 Ginza   7 Hill town   8 Hilltop   9 Roundabout   0 Back streets"

local popId = 0
local function popup(text, color, sub)
	popId += 1
	local id = popId
	popL.Text = text; popL.TextColor3 = color
	popL.TextTransparency = 0; popStroke.Transparency = 0.1
	subL.Text = sub or ""; subL.TextColor3 = Color3.new(1, 1, 1)
	subL.TextTransparency = 0; subStroke.Transparency = 0.1
	popScale.Scale = 2.2
	TweenService:Create(popScale, TweenInfo.new(0.4, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Scale = 1}):Play()
	task.delay(1.2, function()
		if popId ~= id then return end
		local ti = TweenInfo.new(0.5)
		TweenService:Create(popL, ti, {TextTransparency = 1}):Play()
		TweenService:Create(popStroke, ti, {Transparency = 1}):Play()
		TweenService:Create(subL, ti, {TextTransparency = 1}):Play()
		TweenService:Create(subStroke, ti, {Transparency = 1}):Play()
	end)
end
local function punch(amount)
	driftScale.Scale = 1 + amount
	TweenService:Create(driftScale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Scale = 1}):Play()
end

local RATINGS = {
	{0, "NICE!", Color3.fromRGB(120, 230, 255)},
	{600, "GREAT!", Color3.fromRGB(120, 255, 140)},
	{1800, "AWESOME!", Color3.fromRGB(255, 220, 80)},
	{4500, "INSANE!!", Color3.fromRGB(255, 120, 60)},
	{10000, "LEGENDARY!!!", Color3.fromRGB(255, 70, 200)},
	{25000, "DRIFT KING!!!", Color3.fromRGB(255, 40, 80)},
}
local function bankDrift()
	local pts = math.floor(driftScore)
	if pts >= 40 then
		driftTotal += pts
		local r = RATINGS[1]
		for _, x in ipairs(RATINGS) do if pts >= x[1] then r = x end end
		popup(r[2], r[3], "+" .. pts)
	end
	driftScore, driftCombo = 0, 1
end

------------------------------------------------------------------ car binding + FX
local function seq(points)
	local kps = {}
	for _, p in ipairs(points) do table.insert(kps, NumberSequenceKeypoint.new(p[1], p[2])) end
	return NumberSequence.new(kps)
end

local function attachment(parent, name, pos)
	local a = parent:FindFirstChild(name)
	if not a then
		a = Instance.new("Attachment"); a.Name = name; a.Parent = parent
	end
	a.Position = pos
	return a
end

local function trail(parent, name, a0, a1)
	local t = parent:FindFirstChild(name)
	if not t then t = Instance.new("Trail"); t.Name = name; t.Parent = parent end
	t.Attachment0 = a0; t.Attachment1 = a1; t.Enabled = false
	return t
end

local function setupFX(model)
	fx = {skids = {}, streaks = {}}
	local body = model:FindFirstChild("Body")
	local paint = body and body.Color or Color3.fromRGB(255, 60, 170)
	fx.paint = paint
	for _, w in ipairs(wheels) do
		if not w.front then
			local sm = w.smoke
			if sm then
				sm.Texture = "rbxasset://textures/particles/smoke_main.dds"
				sm.Size = seq({{0, 2.5}, {0.35, 9}, {1, 20}})
				sm.Transparency = seq({{0, 0.3}, {0.5, 0.65}, {1, 1}})
				sm.Lifetime = NumberRange.new(1.8, 3)
				sm.Speed = NumberRange.new(4, 10)
				sm.SpreadAngle = Vector2.new(40, 40)
				sm.Drag = 1.5
				sm.Acceleration = Vector3.new(0, 4, 0)
				sm.Rotation = NumberRange.new(0, 360)
				sm.RotSpeed = NumberRange.new(-50, 50)
				sm.Color = ColorSequence.new(Color3.new(1, 1, 1):Lerp(paint, 0.3), Color3.fromRGB(235, 235, 245))
				sm.LightInfluence = 0.5; sm.LightEmission = 0.15
				sm.Rate = 0
			end
			-- tyre marks: a flat ribbon under each rear tyre
			local x, z = w.rest.X, w.rest.Z
			local tag = w.part.Name
			local a0 = attachment(chassis, tag .. "SkidA", Vector3.new(x - 0.65, -2.3, z))
			local a1 = attachment(chassis, tag .. "SkidB", Vector3.new(x + 0.65, -2.3, z))
			local tr = trail(chassis, tag .. "Skid", a0, a1)
			tr.FaceCamera = false; tr.Lifetime = 6; tr.MinLength = 0.25
			tr.Color = ColorSequence.new(Color3.fromRGB(12, 12, 14))
			tr.Transparency = seq({{0, 0.2}, {0.75, 0.45}, {1, 1}})
			tr.LightInfluence = 1; tr.LightEmission = 0
			table.insert(fx.skids, tr)
		end
	end
	-- neon light streaks from the tail lights
	for _, n in ipairs({"TailL", "TailR"}) do
		local tl = model:FindFirstChild(n)
		if tl then
			local p = chassis.CFrame:PointToObjectSpace(tl.Position)
			local a0 = attachment(chassis, n .. "StreakA", p + Vector3.new(0, 0.35, 0.2))
			local a1 = attachment(chassis, n .. "StreakB", p + Vector3.new(0, -0.35, 0.2))
			local tr = trail(chassis, n .. "Streak", a0, a1)
			tr.FaceCamera = false; tr.Lifetime = 0.55; tr.MinLength = 0.1
			tr.Color = ColorSequence.new(Color3.fromRGB(255, 30, 60), paint)
			tr.Transparency = seq({{0, 0.05}, {1, 1}})
			tr.LightEmission = 1; tr.LightInfluence = 0
			table.insert(fx.streaks, tr)
		end
	end
	local ug = model:FindFirstChild("Underglow")
	if ug then
		local pl = ug:FindFirstChildOfClass("PointLight")
		if pl then pl.Color = paint; pl.Brightness = 2; pl.Range = 12 end
	end
end

------------------------------------------------------------------ crashes, damage & breakables (state)
local CS = game:GetService("CollectionService")
local hitRE = RS:WaitForChild("TrafficHit")
local knockRE = RS:WaitForChild("Knock")
local CR = {hp = 100, prevVel = nil, lastDmg = 0, skipUntil = 0, shakeT = 0, hitCd = {}, knocked = setmetatable({}, {__mode = "k"})}
local BCELL = 32
local bgrid = {}
local function addBreakable(m)
	if not m:IsA("Model") then return end
	local p = m:GetPivot().Position
	local key = math.floor(p.X / BCELL) .. "," .. math.floor(p.Z / BCELL)
	local l = bgrid[key]
	if not l then l = {}; bgrid[key] = l end
	table.insert(l, {m = m, p = p, r = (m:GetAttribute("Kind") == "tree") and 2.2 or 1})
end
for _, m in ipairs(CS:GetTagged("Breakable")) do addBreakable(m) end
CS:GetInstanceAddedSignal("Breakable"):Connect(addBreakable)

local function bindCar(model)
	CR.hp, CR.prevVel = 100, nil
	car = model
	chassis = model:WaitForChild("Chassis")
	seat = model:WaitForChild("DriveSeat")
	rayParams.FilterDescendantsInstances = {workspace:FindFirstChild("Cars"), player.Character}
	wheels = {}
	for _, w in ipairs(model:GetChildren()) do
		if w.Name:sub(1, 5) == "Wheel" then
			local weld = w:WaitForChild("WheelWeld")
			local tag = w.Name:sub(6)
			table.insert(wheels, {
				part = w, weld = weld, base = weld.C0,
				rest = weld.C0.Position, front = tag:sub(1, 1) == "F", left = tag:sub(2, 2) == "L",
				spin = 0, len = T.travel, grounded = false,
				smoke = w:FindFirstChild("Smoke") and w.Smoke:FindFirstChild("Smoke"),
			})
		end
	end
	setupFX(model)
end

local function myCar()
	local folder = workspace:FindFirstChild("Cars")
	if not folder then return nil end
	for _, m in ipairs(folder:GetChildren()) do
		if m:GetAttribute("OwnerId") == player.UserId then return m end
	end
end

local function isDriving()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum and seat and hum.SeatPart == seat
end

------------------------------------------------------------------ time of day presets (local only)
local Lighting = game:GetService("Lighting")
local atmo = Lighting:FindFirstChildOfClass("Atmosphere")
local PRESETS = {
	{name = "NIGHT", clock = Lighting.ClockTime, amb = Lighting.Ambient, out = Lighting.OutdoorAmbient, exp = Lighting.ExposureCompensation,
		ac = atmo and atmo.Color, ad = atmo and atmo.Decay, dens = atmo and atmo.Density, haze = atmo and atmo.Haze},
	{name = "SUNSET", clock = 17.9, amb = Color3.fromRGB(70, 55, 65), out = Color3.fromRGB(130, 105, 115), exp = 0.1,
		ac = Color3.fromRGB(235, 150, 120), ad = Color3.fromRGB(130, 80, 110), dens = 0.3, haze = 1.4},
	{name = "DAY", clock = 13.5, amb = Color3.fromRGB(75, 75, 80), out = Color3.fromRGB(128, 128, 135), exp = 0,
		ac = Color3.fromRGB(200, 212, 228), ad = Color3.fromRGB(110, 130, 165), dens = 0.28, haze = 0.8},
}
local presetIdx = 1
local function applyPreset(p)
	Lighting.ClockTime = p.clock; Lighting.Ambient = p.amb; Lighting.OutdoorAmbient = p.out; Lighting.ExposureCompensation = p.exp
	if atmo then atmo.Color = p.ac; atmo.Decay = p.ad; atmo.Density = p.dens; atmo.Haze = p.haze end
end

------------------------------------------------------------------ input
CAS:BindActionAtPriority("DriftHandbrake", function(_, state)
	if not isDriving() then return Enum.ContextActionResult.Pass end
	handbrake = (state == Enum.UserInputState.Begin)
	return Enum.ContextActionResult.Sink
end, false, 3000, Enum.KeyCode.Space, Enum.KeyCode.ButtonX)

local camMode = "chase"
local TELEPORTS = {
	[Enum.KeyCode.One] = CFrame.new(30, 4, 400),
	[Enum.KeyCode.Two] = CFrame.new(-1900, 4, -895) * CFrame.Angles(0, -2.061, 0),
	[Enum.KeyCode.Three] = CFrame.new(-3330, 4, -3360) * CFrame.Angles(0, math.rad(90), 0),
	[Enum.KeyCode.Four] = CFrame.new(3100, 4, 5000) * CFrame.Angles(0, math.rad(-90), 0),
	[Enum.KeyCode.Five] = CFrame.new(2416, 49, -300),
	[Enum.KeyCode.Six] = CFrame.new(1700, 4, 30) * CFrame.Angles(0, math.rad(90), 0),
	[Enum.KeyCode.Nine] = CFrame.new(-986, 4, 776) * CFrame.Angles(0, 2.851, 0),
	[Enum.KeyCode.Zero] = CFrame.new(-4214, 4, 1508) * CFrame.Angles(0, -2.930, 0),
	[Enum.KeyCode.Seven] = CFrame.new(2860, 4, -3840) * CFrame.Angles(0, math.rad(-90), 0),
	[Enum.KeyCode.Eight] = CFrame.new(4430, 177, -4430) * CFrame.Angles(0, math.rad(-54), 0),
}

local D = {active = false, dir = 1, flipT = 0, relaxT = 0, holdT = 0, airT = 0, entry = 0, angle = 0}

local function resetCar(cf)
	if not chassis then return end
	local pos = chassis.Position
	local look = chassis.CFrame.LookVector
	local yaw = math.atan2(-look.X, -look.Z)
	local target = cf or (CFrame.new(pos + Vector3.new(0, 5, 0)) * CFrame.Angles(0, yaw, 0))
	D.active = false
	CR.prevVel = nil
	CR.skipUntil = os.clock() + 0.5
	if CR.hp < 100 then
		carAction:FireServer("spawnAt", target)
		return
	end
	car:PivotTo(target)
	chassis.AssemblyLinearVelocity = Vector3.zero
	chassis.AssemblyAngularVelocity = Vector3.zero
end

UIS.InputBegan:Connect(function(input, processed)
	if processed or player:GetAttribute("DevFreecam") then return end
	local k = input.KeyCode
	if k == Enum.KeyCode.R then
		resetCar()
	elseif k == Enum.KeyCode.F then
		local char = player.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hum then
			if isDriving() then
				hum.Sit = false
				hum.Jump = true
			else
				carAction:FireServer("enter")
			end
		end
	elseif k == Enum.KeyCode.N then
		presetIdx = presetIdx % #PRESETS + 1
		applyPreset(PRESETS[presetIdx])
	elseif k == Enum.KeyCode.G then
		carAction:FireServer("respawn")
	elseif k == Enum.KeyCode.C then
		camMode = (camMode == "chase") and "free" or "chase"
		if camMode == "free" then camera.CameraType = Enum.CameraType.Custom end
	elseif TELEPORTS[k] and isDriving() then
		local cf = TELEPORTS[k]
		task.spawn(function()
			pcall(function() player:RequestStreamAroundAsync(cf.Position, 5) end)
			resetCar(cf)
		end)
	end
end)
-- the full map (MapUI) can send you to a teleport spot
local mapTp = Instance.new("BindableEvent")
mapTp.Name = "MapTeleport"; mapTp.Parent = script
mapTp.Event:Connect(function(k)
	local cf = TELEPORTS[k]
	if cf and isDriving() then
		task.spawn(function()
			pcall(function() player:RequestStreamAroundAsync(cf.Position, 5) end)
			resetCar(cf)
		end)
	end
end)

------------------------------------------------------------------ physics
local rearGrip = T.gripRear
local prevSpeed = 0

local function startDrift(dir, speed)
	if not D.active then
		D.entry = speed
		if driftTimer <= 0 then driftScore, driftCombo = 0, 1 end
		punch(0.4)
	end
	D.active = true; D.dir = dir; D.flipT = 0; D.relaxT = 0; D.airT = 0
	driftTimer = 1.4
end

local function endDrift()
	if D.active then
		D.active = false
		rearGrip = 80 -- grip comes back smoothly, no snap
	end
end

-- smashing into NPC traffic: the car explodes (server) and it costs you points
local CRASH_PENALTY = 250
hitRE.OnClientEvent:Connect(function(kind)
	if kind ~= "boom" then return end
	local lost = math.floor(driftScore) -- the drift you were building is gone
	local pen = math.min(CRASH_PENALTY, driftTotal)
	driftTotal -= pen
	driftScore, driftCombo, driftTimer = 0, 1, 0
	endDrift()
	CR.shakeT = math.max(CR.shakeT, 0.8)
	local total = lost + pen
	popup("CRASH!", Color3.fromRGB(255, 70, 50), total > 0 and ("-" .. total) or "")
end)

local function physics(dt)
	if not (car and car.Parent and chassis and isDriving()) then
		if D.active then endDrift() end
		return
	end
	dt = math.min(dt, 1 / 12)
	local mass = chassis.AssemblyMass
	local g = workspace.Gravity
	local k = mass * g / (4 * T.travel)
	local c = T.damping * 2 * math.sqrt(k * mass / 4)
	local cf = chassis.CFrame
	local up, look, right = cf.UpVector, cf.LookVector, cf.RightVector
	local vel = chassis.AssemblyLinearVelocity
	local fwdSpeed = vel:Dot(look)
	local speed = vel.Magnitude

	-- driver input from the VehicleSeat (keyboard, gamepad, touch); st > 0 = left
	local thr, st = readDriverInput(seat)
	throttle, brake = 0, 0
	if thr > 0 then
		if fwdSpeed < -3 then brake = thr else throttle = thr end
	elseif thr < 0 then
		if fwdSpeed > 3 then brake = -thr else throttle = thr end
	end

	-- slip angle: + = car moving towards its right (nose pointing left of travel)
	local latV = vel:Dot(right)
	local slip = (speed > 5) and math.atan2(latV, fwdSpeed) or 0
	local slipAbs = math.abs(slip)

	-- drift entry: handbrake tap, or just hold the steering at speed
	if not D.active then
		if handbrake and fwdSpeed > 25 then
			local d = (math.abs(st) > 0.1) and math.sign(st) or ((chassis.AssemblyAngularVelocity:Dot(up) >= 0) and 1 or -1)
			startDrift(d, speed)
		elseif fwdSpeed > T.driftMinSpeed and math.abs(st) > 0.85 and brake < 0.3 then
			D.holdT += dt
			if D.holdT > T.autoDriftHold then startDrift(math.sign(st), speed) end
		else
			D.holdT = 0
		end
	else
		D.holdT = 0
	end

	-- grip-mode steering (less lock at speed)
	local lock = T.maxSteer + (T.minSteer - T.maxSteer) * math.clamp(speed / 140, 0, 1)
	local want = st * lock
	if not D.active and speed > 15 and fwdSpeed > 0 then want -= math.clamp(slip, -0.6, 0.6) * 0.8 end
	if D.active then want = math.clamp(-slip * 0.9, -math.rad(50), math.rad(50)) end -- show counter-steer
	steer += (want - steer) * math.clamp(T.steerSpeed * 1.5 * dt, 0, 1)
	rearGrip += (T.gripRear - rearGrip) * math.clamp(T.gripBlend * dt, 0, 1)

	local grounded = 0
	local staticN = mass * g / 4
	for _, w in ipairs(wheels) do
		local attach = cf:PointToWorldSpace(w.rest + Vector3.new(0, T.travel, 0))
		local maxLen = T.travel * 2
		local WR = 1.45
		local hit = workspace:Raycast(attach, -up * (maxLen + WR), rayParams)
		local len = maxLen
		w.grounded = hit ~= nil
		if hit then
			len = math.clamp((attach - hit.Position):Dot(up) - WR, 0, maxLen)
			grounded += 1
			local contact = hit.Position
			local pv = chassis:GetVelocityAtPosition(contact)
			local compVel = (w.len - len) / dt
			local N = math.max(0, k * (maxLen - len) + c * compVel)
			if len <= 0.01 then N = math.max(N, staticN * 2) end
			chassis:ApplyImpulseAtPosition(hit.Normal * N * dt, attach)

			local wf = look
			if w.front then wf = (CFrame.fromAxisAngle(up, steer) * look) end
			local n = hit.Normal
			wf = (wf - n * wf:Dot(n)).Unit
			local wr = wf:Cross(n).Unit
			local vLong = pv:Dot(wf)
			local vLat = pv:Dot(wr)

			if not D.active then
				-- grip driving: lateral tyre force with a friction circle
				local load = math.clamp(N / staticN, 0.4, 2)
				local m4 = mass / 4
				local grip = w.front and T.gripFront or rearGrip
				local cap = m4 * grip * load
				local fLat = -vLat * m4 * T.latStiff
				local fLong = 0
				if not w.front then
					if throttle > 0 then
						local a = T.accel * math.clamp(1 - math.max(fwdSpeed, 0) / T.topSpeed, 0, 1) ^ 0.7
						a *= (CR.hp <= 0 and 0) or (CR.hp < 50 and (0.55 + 0.45 * CR.hp / 50)) or 1
						fLong = throttle * m4 * a * 2
					elseif throttle < 0 then
						fLong = throttle * m4 * T.reverseAccel * 2 * math.clamp(1 + fwdSpeed / 40, 0, 1)
					end
					if handbrake then fLong = -math.sign(vLong) * math.min(math.abs(vLong) / dt * m4, m4 * 40) end
				end
				if brake > 0 then
					fLong -= math.sign(vLong) * math.min(math.abs(vLong) / dt * m4 * 0.5, m4 * T.brakeAccel * brake)
				end
				fLong -= vLong * m4 * 0.02 * T.rolling
				if throttle == 0 and brake == 0 and not handbrake and math.abs(fwdSpeed) < 4 then
					fLong -= vLong / dt * m4 * 0.25 -- parked: don't creep or roll away
				end
				local mag = math.sqrt(fLat * fLat + (fLong * 0.35) ^ 2)
				if mag > cap then
					local sc = cap / mag
					fLat *= sc
					fLong *= math.max(sc, 0.8)
				end
				chassis:ApplyImpulseAtPosition((wr * fLat + wf * fLong) * dt, contact + up * 1.6)
			end

			if w.smoke then
				local rate = 0
				if D.active then
					rate = 110 + math.min(speed, 150) * 0.6
				elseif (math.abs(vLat) > 14 and speed > 18) or (handbrake and speed > 20) then
					rate = math.clamp(math.abs(vLat) * 1.5, 25, 90)
				end
				w.smoke.Rate = rate
			end
			w.spin += (D.active and (vLong + 60) or vLong) / WR * dt -- wheels spin up while drifting
		else
			if w.smoke then w.smoke.Rate = 0 end
			w.spin += (fwdSpeed / 1.45) * dt * 0.98
		end
		w.spin %= math.pi * 2
		w.len = len
		local steerRot = w.front and CFrame.Angles(0, steer, 0) or CFrame.new()
		w.weld.C0 = CFrame.new(w.rest + Vector3.new(0, T.travel - len, 0)) * steerRot * CFrame.Angles(-w.spin, 0, 0)
	end

	-- aero drag
	if speed > 1 then
		chassis:ApplyImpulse(-vel * speed * T.drag * mass * dt)
	end

	if D.active then
		if grounded >= 2 then D.airT = 0 else D.airT += dt end
		local into = st * D.dir
		-- swing into the other direction (manji / feint)
		if into < -0.5 then D.flipT += dt else D.flipT = 0 end
		if D.flipT > T.driftFlip then
			D.dir = -D.dir; D.flipT = 0; into = -into
			driftCombo = math.min(driftCombo + 0.5, 9)
			punch(0.5)
			popup("SWITCH!", Color3.fromRGB(120, 240, 255))
		end
		if math.abs(st) < 0.1 then D.relaxT += dt else D.relaxT = 0 end
		local hitWall = prevSpeed > 35 and speed < prevSpeed * 0.75
		if D.relaxT > T.driftRelax or speed < 20 or brake > 0.5 or hitWall or D.airT > 0.6 or fwdSpeed < -5 then
			endDrift()
		elseif grounded >= 2 then
			local fade = 1 - math.clamp(D.relaxT / T.driftRelax, 0, 1)
			local intoP = math.max(into, 0)
			local omega = D.dir * (T.driftTurn + T.driftTurnInto * intoP) * fade
			local angle = D.dir * (T.driftAngle + T.driftAngleInto * intoP) * fade
			D.angle = angle
			-- the car's travel direction follows the drift line
			local vUp = up * vel:Dot(up)
			local vPl = vel - vUp
			local s = vPl.Magnitude
			local target = (throttle > 0) and math.max(T.driftKeepSpeed, math.min(D.entry, 140)) or 30
			if s < target then s = math.min(target, s + 22 * dt) else s = math.max(target, s - 30 * dt) end
			if vPl.Magnitude > 0.1 then
				vPl = (CFrame.fromAxisAngle(up, omega * dt) * vPl.Unit) * s
			end
			chassis.AssemblyLinearVelocity = vPl + vUp
			-- and the body swings out to the drift angle
			local yawWant = math.clamp(omega + (angle - slip) * T.driftSwing, -4.5, 4.5)
			local av = chassis.AssemblyAngularVelocity
			local avUp = av:Dot(up)
			local newUp = avUp + (yawWant - avUp) * math.clamp(14 * dt, 0, 1)
			chassis.AssemblyAngularVelocity = (av - up * avUp) * 0.9 + up * newUp
		end
		chassis:ApplyImpulse(-up * math.min(speed, 250) * 0.5 * mass * dt)
	elseif grounded >= 2 then
		local av = chassis.AssemblyAngularVelocity
		local yawRate = av:Dot(up)
		local assist = (math.abs(st) < 0.1 and slipAbs < math.rad(12)) and T.yawAssist or 0.15
		chassis:ApplyAngularImpulse(-up * yawRate * assist * mass * 6 * dt)
		if math.abs(yawRate) > T.maxYawRate then
			chassis.AssemblyAngularVelocity = av + up * (math.sign(yawRate) * T.maxYawRate - yawRate)
		end
		chassis:ApplyImpulse(-up * math.min(speed, 250) * 0.5 * mass * dt)
	else
		local axis = up:Cross(Vector3.yAxis)
		chassis:ApplyAngularImpulse(axis * mass * 30 * dt)
	end
	prevSpeed = speed

	-- crashes: a sudden horizontal velocity jump that driving forces can't make = we hit something
	if CR.prevVel and os.clock() > CR.skipUntil then
		local dv = vel - CR.prevVel
		local dvh = Vector3.new(dv.X, 0, dv.Z)
		if dvh.Magnitude > 20 and os.clock() - CR.lastDmg > 0.25 then
			CR.lastDmg = os.clock()
			local lv = cf:VectorToObjectSpace(-dvh)
			local zone
			if math.abs(lv.Z) > math.abs(lv.X) then zone = (lv.Z < 0) and "front" or "rear" else zone = (lv.X < 0) and "left" or "right" end
			local strength = dvh.Magnitude
			CR.shakeT = math.max(CR.shakeT, math.min(0.7, strength / 100))
		end
	end
	CR.prevVel = vel
	-- NPC traffic: predict the contact a moment early so the server can turn that car into free physics
	local tf = workspace:FindFirstChild("Traffic")
	if tf and speed > 12 then
		local myPos = cf.Position
		for _, m in ipairs(tf:GetChildren()) do
			local r = m:IsA("Model") and m.PrimaryPart
			if r and not (CR.hitCd[m] and os.clock() - CR.hitCd[m] < 2) then
				local d = r.Position - myPos
				if d.Magnitude < 45 then
					local rel = vel - r.AssemblyLinearVelocity
					if d.Magnitude > 0.1 and rel:Dot(d.Unit) > 12 then
						local lp = r.CFrame:PointToObjectSpace(myPos + rel * 0.15)
						if math.abs(lp.X) < r.Size.X / 2 + 5 and math.abs(lp.Z) < r.Size.Z / 2 + 7 and math.abs(lp.Y) < 7 then
							CR.hitCd[m] = os.clock()
							hitRE:FireServer(m, vel)
						end
					end
				end
			end
		end
	end
	-- trees and street lamps: drive straight through them, they fall over
	if speed > 12 then
		local p = cf.Position
		local cx, cz = math.floor(p.X / BCELL), math.floor(p.Z / BCELL)
		for i = -1, 1 do
			for j = -1, 1 do
				local l = bgrid[(cx + i) .. "," .. (cz + j)]
				if l then
					for n = #l, 1, -1 do
						local b = l[n]
						if not b.m.Parent then
							table.remove(l, n)
						elseif not CR.knocked[b.m] then
							local lp = cf:PointToObjectSpace(b.p)
							if math.abs(lp.X) < 3.8 + b.r and math.abs(lp.Z) < 9.5 + b.r and lp.Y > -7 and lp.Y < 3 then
								CR.knocked[b.m] = true
								knockRE:FireServer(b.m, vel)
								chassis:ApplyImpulse(-vel * mass * (b.r > 1.5 and 0.1 or 0.04))
								CR.skipUntil = os.clock() + 0.2
								CR.shakeT = math.max(CR.shakeT, b.r > 1.5 and 0.35 or 0.2)
							end
						end
					end
				end
			end
		end
	end

	-- FX
	if fx then
		for i, tr in ipairs(fx.skids) do
			local w = nil
			for _, ww in ipairs(wheels) do if not ww.front and ww.part.Name .. "Skid" == tr.Name then w = ww end end
			tr.Enabled = (D.active or (slipAbs > math.rad(14) and speed > 20)) and w ~= nil and w.grounded
		end
		for _, tr in ipairs(fx.streaks) do tr.Enabled = D.active or speed > 120 end
	end

	-- drift scoring
	if D.active and grounded >= 2 then
		local deg = math.deg(math.min(slipAbs, math.rad(70)))
		local before = math.floor(driftScore / 500)
		driftScore += deg * speed * dt * 0.06 * driftCombo
		driftCombo = math.min(driftCombo + dt * 0.25, 9)
		driftTimer = 1.4
		if math.floor(driftScore / 500) > before then punch(0.35) end
	elseif driftTimer > 0 then
		driftTimer -= dt
		if driftTimer <= 0 then bankDrift() end
	end
end

RunService.PreSimulation:Connect(physics)

------------------------------------------------------------------ camera + HUD
local camCF
local camRoll = 0
local fovBoost = 0
RunService.RenderStepped:Connect(function(dt)
	if not (car and car.Parent and chassis) then
		local m = myCar()
		if m then bindCar(m) end
		speedL.Text, driftL.Text, comboL.Text = "", "", ""
		return
	end
	local driving = isDriving()
	local vel = chassis.AssemblyLinearVelocity
	local speed = vel.Magnitude
	speedL.Text = driving and tostring(math.floor(speed)) or ""
	if driving and CR.hp < 100 then
		hpL.Text = CR.hp <= 0 and "WRECKED  -  press R to repair" or string.format("CAR %d%%  (R = repair)", math.ceil(CR.hp))
		hpL.TextColor3 = Color3.fromRGB(255, 255, 255):Lerp(Color3.fromRGB(255, 60, 50), 1 - CR.hp / 100)
	else
		hpL.Text = ""
	end
	unitL.Visible = driving
	if driftScore > 1 then
		driftL.Text = string.format("DRIFT  %d", math.floor(driftScore))
		comboL.Text = string.format("x%.1f", driftCombo)
		driftGrad.Rotation = (os.clock() * 120) % 360
	else
		driftL.Text, comboL.Text = "", ""
	end
	totalL.Text = driftTotal > 0 and ("SCORE  " .. driftTotal) or ""

	if player:GetAttribute("DevFreecam") then
		camCF = nil -- DevNotes plugin owns the camera
	elseif driving and camMode == "chase" then
		camera.CameraType = Enum.CameraType.Scriptable
		local cf = chassis.CFrame
		local flatLook = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
		if flatLook.Magnitude < 0.1 then flatLook = Vector3.new(0, 0, -1) end
		flatLook = flatLook.Unit
		local flatVel = Vector3.new(vel.X, 0, vel.Z)
		local dir = flatLook
		if flatVel.Magnitude > 20 and flatVel.Unit:Dot(flatLook) > -0.3 then
			-- while drifting the camera follows the travel direction, so you see the car sideways
			local wv = D.active and 0.8 or 0.45
			dir = (flatLook * (1 - wv) + flatVel.Unit * wv).Unit
		end
		local target = chassis.Position + Vector3.new(0, 3, 0)
		local dist = T.camDist + math.clamp(speed / 40, 0, 6) + (D.active and 3 or 0)
		local desired = CFrame.lookAt(target - dir * dist + Vector3.new(0, T.camHeight, 0), target + dir * 8)
		camCF = camCF and camCF:Lerp(desired, 1 - math.exp(-dt * (D.active and 5 or 7))) or desired
		camRoll += ((D.active and -D.dir * math.rad(4) or 0) - camRoll) * math.clamp(dt * 4, 0, 1)
		fovBoost += ((D.active and 12 or 0) - fovBoost) * math.clamp(dt * 3, 0, 1)
		local shake = CFrame.new()
		if CR.shakeT > 0 then
			CR.shakeT = math.max(0, CR.shakeT - dt)
			local a = CR.shakeT * 1.6
			shake = CFrame.new(math.noise(os.clock() * 23, 5) * a, math.noise(os.clock() * 23, 6) * a, 0)
		end
		if D.active then
			local a = 0.12 + math.min(speed, 150) / 1500
			shake = CFrame.new(math.noise(os.clock() * 9, 1) * a, math.noise(os.clock() * 9, 2) * a, 0)
		end
		camera.CFrame = camCF * shake * CFrame.Angles(0, 0, camRoll)
		camera.FieldOfView = 70 + math.clamp(speed / 12, 0, 16) + fovBoost
	else
		if camera.CameraType == Enum.CameraType.Scriptable then
			camera.CameraType = Enum.CameraType.Custom
		end
		camera.FieldOfView = 70
		camCF = nil
	end
end)

player.CharacterAdded:Connect(function()
	car, chassis, seat = nil, nil, nil
end)
