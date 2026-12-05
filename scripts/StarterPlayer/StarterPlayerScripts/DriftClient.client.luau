-- Arcade drift car controller, chase camera, FX and HUD (client-side; the client owns its car).
-- Grip driving uses raycast suspension + tyre forces. Drifting is "assisted": once a drift starts
-- the car follows a smooth drift line and holds a big angle, so anyone can look like a pro.
-- Drifting charges the exhaust flame and the tail lights (red slowly turning blue). Letting go of the
-- steering ends the drift: a short drift stop (the tail swings back part of the way, the body rocks, the
-- exhaust crackles, the camera turns to the exit line), then the exhaust pops with a speed boost (bigger
-- the longer you drifted). After the boost the car stays 10% faster (top speed and pull) until you crash
-- or drop below buffKeepSpeed; drifting again keeps it but never stacks it.
-- Walls are part of the fun: hit one and it's as if you'd drifted into it: the tail swings round against the
-- wall, the car grinds along it in a stream of sparks on its momentum, and the tyres slowly pull it back out
-- onto the street. Only head-on hits are crashes.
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
	maxSteer = math.rad(34), minSteer = math.rad(8), steerSpeed = 10,
	steerFalloff = 170,      -- speed at which the steering lock is down to minSteer (higher = sharper at speed)
	yawAssist = 0.9, maxYawRate = 2.6,
	-- arcade drift
	driftMinSpeed = 60,      -- auto-drift: hold steering above this speed
	autoDriftHold = 0.45,    -- seconds of hard steering before the tail kicks out
	driftTurn = 1.0,         -- drift line turn rate (rad/s)
	driftTurnInto = 0.75,    -- extra turn rate while steering into the drift
	driftAngle = math.rad(36),
	driftAngleInto = math.rad(18),
	driftRelax = 0.1,        -- let go of steering and the drift ends (this tiny grace lets A -> D still switch)
	driftFlip = 0.15,        -- hold the other way this long to swing into the opposite drift
	-- how the body swings out (entry and switches): a damped spring chasing an eased target angle,
	-- so the tail builds up, swings through and settles with a touch of overshoot instead of snapping
	driftEase = 7,           -- how fast the target angle moves over to a new side (1/s)
	driftSwingHz = 0.9,      -- spring frequency: lower = heavier, lazier swings
	driftSwingDamp = 0.5,    -- below 1 = slight overshoot before it settles
	driftSwingMax = 3.5,     -- max body swing speed (rad/s)
	driftLineEase = 3,       -- how fast the drift line bends to a new direction (1/s)
	-- drift exit: first the drift stops (stopTime): the tail swings back part of the way while the travel
	-- direction turns the rest, so they meet on the launch line; the tyres scrub a little speed and the
	-- exhaust crackles. Then the exhaust pops and the boost fires.
	stopTime = 0.2,
	stopScrub = 0.08,        -- share of the speed scrubbed off while the drift stops
	launchFacing = 0.5,      -- exit line: 0 = the line you were travelling, 1 = where the nose pointed
	straightTime = 0.3,      -- after the drift stop the car holds the exit line this long unless you steer
	-- body lean (left / right): the cornering force pushes the body onto its outside wheels through a
	-- lightly damped spring, so it overshoots and rocks on drift entry, on every switch, when you push
	-- into the drift and when the drift lets go; normal cornering leans too, just less
	leanPerG = math.rad(4.5), -- lean per g of cornering force while drifting
	leanGrip = 0.3,          -- share of that when just turning (the tyres already roll the body a bit)
	leanMax = math.rad(6),   -- most lean the force asks for
	leanLimit = math.rad(7), -- hard limit incl. overshoot
	leanHz = 1.5,            -- rocking speed (swings per second)
	leanDamp = 0.15,         -- lower = rocks longer
	leanKick = 0.6,          -- how hard the body slams onto its outside wheels when a drift starts / switches (rad/s)
	driftKeepSpeed = 75,     -- throttle holds at least this speed mid-drift (and the entry speed, up to 140)
	-- charge: drifting builds it up (bigger, bluer exhaust flame, bluer tail lights); after the drift stop
	-- the exhaust pops for popTime and pushes the car forward (the boost), then the lasting speed buff starts
	nitroPerSec = 0.5,       -- charge earned per second of drifting
	nitroSwitchBonus = 0.2,  -- extra charge for every switch
	nitroMax = 2.5,          -- most charge (full = bluest)
	nitroMin = 0.3,          -- less than this: no pop, no boost, no buff
	popTime = 0.6,           -- how long the exhaust pop flames (and the boost pushes)
	boostAccel = 70,         -- boost push at full charge (studs/s^2, fades out over popTime: ~+21 speed at full)
	boostMinShare = 0.4,     -- share of that push the smallest charge still gets
	buffMult = 1.1,          -- after a boost: top speed x1.1 (and the pull to match), never stacks
	buffKeepSpeed = 50,      -- drop below this speed (or crash) and the buff is gone
	tailGlowRate = 1.5,      -- how fast the tail lights follow the charge (1/s): slow red -> blue and back
	-- walls: a hit shallower than wallGlance isn't a crash, it's a wall GRIND, as if you'd drifted into the
	-- wall: the wall takes the speed going into it, the tail swings round against it (smoothly, like a drift
	-- transition) until the nose points away, and the car slides on along the wall on its momentum, grinding
	-- sparks, while the tyres slowly win: the slide bends away from the wall and you drive back out onto the
	-- street. Steer away to peel off sooner, into the wall to ride it longer. Mid-drift the drift just carries
	-- on along the wall (a scrape). The drift, the boost and the speed buff all survive; only steeper, more
	-- head-on hits are crashes.
	wallGlance = math.rad(60),
	wallScrub = 0.25,        -- a hit at the steepest glancing angle costs this share of the speed (shallower: less)
	wallPushOff = 3,         -- a mid-drift scrape pushes you this fast (studs/s) off the wall
	wallHitDv = 10,          -- velocity jump in one frame (studs/s) that counts as hitting something
	grindAway = math.rad(22),      -- the nose settles this far away from the wall line (more after harder hits)
	grindAwaySteer = math.rad(16), -- steering moves that by up to this much
	grindSwingHz = 0.9,      -- the swing round: a damped spring (lower = heavier, lazier)
	grindSwingDamp = 0.8,
	grindSwingMax = 1.6,     -- max swing speed (rad/s): slower = the car rides the wall longer (a fast swing
	                         -- levers it straight off the wall)
	grindGrip = 1.1,         -- how fast the tyres bend the slide towards the nose (rad/s, once gripping fully)
	grindGripRamp = 0.5,     -- seconds after the hit until the tyres grip fully again
	grindScrub = 0.12,       -- share of the speed lost per second while grinding along the wall
	grindMaxTime = 2,        -- a grind never lasts longer than this
	sparkMinSpeed = 8,       -- scraping a wall slower than this makes no sparks
	exhaust = Vector3.new(-1.4, -1.27, 9.8), -- exhaust tip, chassis space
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
local buffL = label("SpeedBuff", UDim2.new(1, -30, 1, -130), Vector2.new(1, 1), UDim2.fromOffset(260, 22), 18, Enum.Font.GothamBold)
stroke(buffL, 2)
buffL.TextColor3 = Color3.fromRGB(110, 170, 255)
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
helpL.Text = "W/S gas / brake    A/D steer  (hold it at speed = DRIFT)    SPACE  handbrake drift\nwhile drifting: steer the other way = switch sides, let go = straighten\ndrifting lights up the exhaust and tail lights (they go blue); let go = BOOST, then you stay 10% faster until you crash or slow down\nM map   R reset   F exit/enter   G new car   C camera   N night/sunset/day\n1 Shibuya   2 Shinjuku   3 Touge pass   4 Harbor PA   5 Expressway   6 Ginza   7 Hill town   8 Hilltop   9 Roundabout   0 Back streets"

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
	-- nitro: a small flame that grows (and turns blue) while a drift charges it, and a jet when it fires
	local ex = attachment(chassis, "ExhaustTip", T.exhaust)
	local function flame(name)
		local e = ex:FindFirstChild(name) or Instance.new("ParticleEmitter")
		e.Name = name
		e.Texture = "rbxasset://textures/particles/fire_main.dds"
		e.EmissionDirection = Enum.NormalId.Back -- out of the tail pipe
		e.LockedToPart = true -- stays on the pipe at any speed
		e.LightEmission = 1; e.LightInfluence = 0
		e.Rotation = NumberRange.new(0, 360); e.RotSpeed = NumberRange.new(-200, 200)
		e.ZOffset = 0.5
		e.Rate = 0
		e.Parent = ex
		return e
	end
	fx.flame = flame("NitroFlame")
	fx.flame.Lifetime = NumberRange.new(0.06, 0.13)
	fx.flame.Speed = NumberRange.new(8, 14)
	fx.flame.SpreadAngle = Vector2.new(10, 10)
	fx.flame.Transparency = seq({{0, 0.15}, {0.6, 0.4}, {1, 1}})
	fx.flameLvl = nil
	fx.jet = flame("NitroJet")
	fx.jet.Lifetime = NumberRange.new(0.12, 0.2)
	fx.jet.Speed = NumberRange.new(30, 45)
	fx.jet.SpreadAngle = Vector2.new(5, 5)
	fx.jet.Size = seq({{0, 1.1}, {0.3, 1.7}, {1, 0.3}})
	fx.jet.Transparency = seq({{0, 0.05}, {0.7, 0.35}, {1, 1}})
	fx.jet.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(230, 245, 255)),
		ColorSequenceKeypoint.new(0.3, Color3.fromRGB(90, 150, 255)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(190, 70, 255)),
	})
	local light = ex:FindFirstChild("NitroLight") or Instance.new("PointLight")
	light.Name = "NitroLight"; light.Shadows = false; light.Enabled = false
	light.Parent = ex
	fx.nitroLight = light
	-- tail lights: the rear lamp bar of the body (running + brake light)
	fx.tails, fx.glow, fx.glowQ = {}, 0, 0
	local lamps = model:FindFirstChild("Lights", true)
	for _, n in ipairs({"R", "B"}) do
		local g = lamps and lamps:FindFirstChild(n)
		local lens = g and g:FindFirstChildWhichIsA("BasePart")
		if lens then table.insert(fx.tails, {part = lens, color = lens.Color, mat = lens.Material}) end
	end
end

local TAIL_RED = Color3.fromRGB(255, 30, 60) -- the light streaks' red
local NITRO_BLUE = Color3.fromRGB(60, 140, 255)
-- g = 0..1: the tail lights light up red and turn blue as g rises (and back down as it falls)
local function setTailGlow(g)
	if not fx or not fx.tails then return end
	local q = math.floor(g * 60 + 0.5) -- only touch the parts when the colour visibly changes
	if q == fx.glowQ then return end
	fx.glowQ = q
	for _, t in ipairs(fx.tails) do
		if q > 0 then
			t.part.Material = Enum.Material.Neon
			t.part.Color = t.color:Lerp(NITRO_BLUE, g)
		else
			t.part.Material = t.mat
			t.part.Color = t.color
		end
	end
	for _, tr in ipairs(fx.streaks) do
		tr.Color = ColorSequence.new(TAIL_RED:Lerp(NITRO_BLUE, g), fx.paint:Lerp(NITRO_BLUE, g))
	end
end

------------------------------------------------------------------ crashes, damage & breakables (state)
local CS = game:GetService("CollectionService")
local hitRE = RS:WaitForChild("TrafficHit")
local knockRE = RS:WaitForChild("Knock")
-- prevVel / prevYaw = how the car was moving going into the last physics step (to spot impacts);
-- grind = grinding along a wall (nil when not; see grindStep)
-- skipUntil = no impact checks at all (reset, drift stop); knockUntil = just knocked a lamp / tree over: that
-- jolt isn't a crash, but a wall right behind it still counts
local CR = {hp = 100, prevVel = nil, prevYaw = 0, lastDmg = 0, skipUntil = 0, knockUntil = 0, shakeT = 0, grind = nil,
	hitCd = {}, knocked = setmetatable({}, {__mode = "k"})}
-- the car's outline in chassis space (measured when it's bound): half width, nose (-Z) and tail (+Z)
local CAR = {halfW = 3.8, front = -9.5, rear = 9.5}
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

------------------------------------------------------------------ wall sparks
local SPARK_COLOR = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 250, 225)),
	ColorSequenceKeypoint.new(0.25, Color3.fromRGB(255, 205, 90)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 80, 20)),
})
local function sparkEmitter(parent)
	local e = Instance.new("ParticleEmitter")
	e.Name = "Sparks"
	e.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	e.Color = SPARK_COLOR
	e.LightEmission = 1; e.LightInfluence = 0; e.Brightness = 3
	e.Size = seq({{0, 0.3}, {1, 0.04}})
	e.Squash = seq({{0, 2.2}, {1, 1.2}}) -- stretched along their flight: streaks, not dots
	e.Orientation = Enum.ParticleOrientation.VelocityParallel
	e.Lifetime = NumberRange.new(0.18, 0.5)
	e.Speed = NumberRange.new(18, 45)
	e.SpreadAngle = Vector2.new(30, 30)
	e.Acceleration = Vector3.new(0, -110, 0)
	e.Drag = 1.2
	e.ZOffset = 1
	e.Rate = 0
	e.Parent = parent
	return e
end
-- a frame at pos whose up axis (the direction a particle emitter shoots, EmissionDirection Top) is dir
local function upFrame(pos, dir)
	local ref = (math.abs(dir.Y) < 0.9) and Vector3.yAxis or Vector3.xAxis
	return CFrame.fromMatrix(pos, ref:Cross(dir).Unit, dir)
end

-- impact bursts: one emitter + flash light in the world, moved to wherever the car hits
local burstAtt = Instance.new("Attachment")
burstAtt.Name = "WallSparkBurst"
burstAtt.Parent = workspace.Terrain
local burstEm = sparkEmitter(burstAtt)
burstEm.Speed = NumberRange.new(25, 75)
burstEm.SpreadAngle = Vector2.new(70, 70)
burstEm.Lifetime = NumberRange.new(0.25, 0.7)
burstEm.Size = seq({{0, 0.45}, {1, 0.05}})
local burstLight = Instance.new("PointLight")
burstLight.Color = Color3.fromRGB(255, 170, 70); burstLight.Range = 16; burstLight.Shadows = false
burstLight.Enabled = false
burstLight.Parent = burstAtt
local burstFlash = 0
local function sparkBurst(pos, n, back, count)
	-- off the wall, up, and back along the car's path
	burstAtt.WorldCFrame = upFrame(pos + n * 0.3, (n * 0.8 + Vector3.yAxis * 0.6 + back * 0.6).Unit)
	burstEm:Emit(count)
	burstFlash = 0.18
end

-- scraping: probes along both sides (nose, middle, tail) and straight out of the nose and the tail; each
-- one has an emitter on the car that streams sparks while that spot rubs along a wall
local contacts = {}
local sparkLightAtt, sparkLight
local SPARK_PROBE_Y = -1.0 -- chassis space: low on the body (catches guard rails, misses kerbs)
local function setupSparks()
	contacts = {}
	for _, side in ipairs({-1, 1}) do
		for _, z in ipairs({CAR.front + 1.2, (CAR.front + CAR.rear) / 2, CAR.rear - 1.2}) do
			table.insert(contacts, {side = side, z = z})
		end
	end
	table.insert(contacts, {side = 0, z = -1}) -- straight out of the nose
	table.insert(contacts, {side = 0, z = 1})  -- straight out of the tail
	-- the four corners, cast diagonally out: they catch a wall the car touches at an angle (nose or tail first)
	for _, side in ipairs({-1, 1}) do
		for _, z in ipairs({CAR.front, CAR.rear}) do
			table.insert(contacts, {side = side, z = z, corner = true})
		end
	end
	for i, c in ipairs(contacts) do
		local a = attachment(chassis, "WallSpark" .. i, Vector3.zero)
		c.att = a
		c.em = a:FindFirstChild("Sparks") or sparkEmitter(a)
		c.em.VelocityInheritance = 0.25 -- they keep a bit of the car's speed: a long trail along the wall
	end
	sparkLightAtt = attachment(chassis, "WallSparkLight", Vector3.zero)
	sparkLight = sparkLightAtt:FindFirstChildOfClass("PointLight") or Instance.new("PointLight")
	sparkLight.Color = Color3.fromRGB(255, 170, 70); sparkLight.Range = 10; sparkLight.Shadows = false
	sparkLight.Enabled = false
	sparkLight.Parent = sparkLightAtt
end

local function stopSparks()
	for _, c in ipairs(contacts) do c.em.Rate = 0 end
	if sparkLight then sparkLight.Enabled = false end
	burstFlash, burstLight.Enabled = 0, false
end

local function updateSparks(dt, cf, vel)
	local touching, lightPos = 0, Vector3.zero
	for _, c in ipairs(contacts) do
		local origin, dir, reach
		if c.corner then
			local dl = Vector3.new(c.side, 0, (c.z < 0) and -1 or 1).Unit
			origin = cf:PointToWorldSpace(Vector3.new(c.side * CAR.halfW, SPARK_PROBE_Y, c.z) - dl * 1.2)
			dir, reach = cf:VectorToWorldSpace(dl), 1.2
		elseif c.side ~= 0 then
			origin = cf:PointToWorldSpace(Vector3.new(0, SPARK_PROBE_Y, c.z))
			dir, reach = cf.RightVector * c.side, CAR.halfW
		else
			origin = cf:PointToWorldSpace(Vector3.new(0, SPARK_PROBE_Y, 0))
			dir, reach = cf.LookVector * -c.z, (c.z < 0) and -CAR.front or CAR.rear
		end
		local rate = 0
		local hit = workspace:Raycast(origin, dir * (reach + 0.8), rayParams)
		if hit and math.abs(hit.Normal.Y) < 0.5 and hit.Distance < reach + 0.6 then
			local n = hit.Normal
			local slide = vel - n * vel:Dot(n) -- how fast this spot slides along the wall
			slide = Vector3.new(slide.X, 0, slide.Z)
			local s = slide.Magnitude
			if s > T.sparkMinSpeed then
				rate = math.clamp(s * 2, 40, 260)
				-- the wall streams past the car backwards: the sparks go that way, off the wall and up
				local fly = (-slide.Unit + n * 0.35 + Vector3.yAxis * 0.5).Unit
				c.att.CFrame = upFrame(cf:PointToObjectSpace(hit.Position + n * 0.2), cf:VectorToObjectSpace(fly))
				touching += 1
				lightPos += hit.Position
			end
		end
		c.em.Rate = rate
	end
	if sparkLight then
		sparkLight.Enabled = touching > 0
		if touching > 0 then
			sparkLightAtt.Position = cf:PointToObjectSpace(lightPos / touching + Vector3.yAxis)
			sparkLight.Brightness = 1.5 + math.random() * 2.5 -- flicker
		end
	end
	burstFlash = math.max(0, burstFlash - dt)
	burstLight.Enabled = burstFlash > 0
	burstLight.Brightness = 8 * burstFlash / 0.18
end

-- the car's outline, from its parts (wheels left out: they move): the bigger of the visible body and the
-- collision parts, so a car flush against a wall neither clips into it nor hangs off it
local function measureCar(model)
	local inv = chassis.CFrame:Inverse()
	local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
	for _, p in ipairs(model:GetDescendants()) do
		local isWheel = false
		for _, w in ipairs(wheels) do
			if p == w.part or p:IsDescendantOf(w.part) then isWheel = true end
		end
		if p:IsA("BasePart") and not isWheel and (p.CanCollide or p.Transparency < 0.95) then
			local rel = inv * p.CFrame
			local h = p.Size / 2
			for _, sx in ipairs({-1, 1}) do
				for _, sz in ipairs({-1, 1}) do
					for _, sy in ipairs({-1, 1}) do
						local q = rel * Vector3.new(h.X * sx, h.Y * sy, h.Z * sz)
						minX, maxX = math.min(minX, q.X), math.max(maxX, q.X)
						minZ, maxZ = math.min(minZ, q.Z), math.max(maxZ, q.Z)
					end
				end
			end
		end
	end
	if minX < maxX and minZ < maxZ then
		CAR.halfW = math.clamp(math.max(-minX, maxX), 2, 6)
		CAR.front = math.clamp(minZ, -14, -4)
		CAR.rear = math.clamp(maxZ, 4, 14)
	end
end

-- The car's inertia about its centre of mass (chassis space), for the wheel force sub-steps. Recomputed
-- whenever the assembly's mass changes (getting in / out puts the driver's weight in or takes it out).
local INR = {mass = -1}
local function computeInertia()
	local cfC = chassis.CFrame
	local root = chassis.AssemblyRootPart
	local comL = cfC:PointToObjectSpace(chassis.AssemblyCenterOfMass)
	local a, b, c, d, e, f = 0, 0, 0, 0, 0, 0 -- xx, yy, zz, xy, xz, yz
	for _, p in ipairs(chassis:GetConnectedParts(true)) do
		if p:IsA("BasePart") and not p.Massless and p.AssemblyRootPart == root then
			local m, s = p.Mass, p.Size
			local R = cfC:ToObjectSpace(p.CFrame)
			local px, py, pz = m * (s.Y * s.Y + s.Z * s.Z) / 12, m * (s.X * s.X + s.Z * s.Z) / 12, m * (s.X * s.X + s.Y * s.Y) / 12
			local u, v, w = R.XVector, R.YVector, R.ZVector
			local r = R.Position - comL
			a += px * u.X * u.X + py * v.X * v.X + pz * w.X * w.X + m * (r.Y * r.Y + r.Z * r.Z)
			b += px * u.Y * u.Y + py * v.Y * v.Y + pz * w.Y * w.Y + m * (r.X * r.X + r.Z * r.Z)
			c += px * u.Z * u.Z + py * v.Z * v.Z + pz * w.Z * w.Z + m * (r.X * r.X + r.Y * r.Y)
			d += px * u.X * u.Y + py * v.X * v.Y + pz * w.X * w.Y - m * r.X * r.Y
			e += px * u.X * u.Z + py * v.X * v.Z + pz * w.X * w.Z - m * r.X * r.Z
			f += px * u.Y * u.Z + py * v.Y * v.Z + pz * w.Y * w.Z - m * r.Y * r.Z
		end
	end
	local det = a * (b * c - f * f) - d * (d * c - f * e) + e * (d * f - b * e)
	if det <= 1e-6 then -- shouldn't happen; fall back to a solid box the chassis' size
		local m, s = chassis.AssemblyMass, chassis.Size
		a, b, c = m * (s.Y * s.Y + s.Z * s.Z) / 12, m * (s.X * s.X + s.Z * s.Z) / 12, m * (s.X * s.X + s.Y * s.Y) / 12
		d, e, f = 0, 0, 0
		det = a * b * c
	end
	INR.mass = chassis.AssemblyMass
	INR[1], INR[2], INR[3] = (b * c - f * f) / det, (e * f - d * c) / det, (d * f - b * e) / det
	INR[4], INR[5], INR[6] = (a * c - e * e) / det, (d * e - a * f) / det, (a * b - d * d) / det
end
-- world torque -> world angular acceleration (rot: the chassis CFrame)
local function invInertia(rot, t)
	local l = rot:VectorToObjectSpace(t)
	return rot:VectorToWorldSpace(Vector3.new(
		INR[1] * l.X + INR[2] * l.Y + INR[3] * l.Z,
		INR[2] * l.X + INR[4] * l.Y + INR[5] * l.Z,
		INR[3] * l.X + INR[5] * l.Y + INR[6] * l.Z))
end

local function bindCar(model)
	CR.hp, CR.prevVel = 100, nil
	INR.mass = -1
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
	-- slippery, non-bouncy body, so brushing a wall slides along it instead of grabbing. The grip comes from
	-- the raycast tyres, not from these parts, so the handling doesn't change. (We own the car's physics, so
	-- setting this here on the client is enough.)
	for _, p in ipairs(model:GetDescendants()) do
		local isWheel = false
		for _, w in ipairs(wheels) do
			if p == w.part or p:IsDescendantOf(w.part) then isWheel = true end
		end
		if p:IsA("BasePart") and p.CanCollide and not isWheel then
			p.CustomPhysicalProperties = PhysicalProperties.new(p.CurrentPhysicalProperties.Density, 0.05, 0, 100, 100)
		end
	end
	measureCar(model)
	CR.grind = nil
	setupFX(model)
	setupSparks()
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
		ac = atmo and atmo.Color, ad = atmo and atmo.Decay, dens = atmo and atmo.Density, haze = atmo and atmo.Haze, glow = 1.4},
	{name = "SUNSET", clock = 17.9, amb = Color3.fromRGB(70, 55, 65), out = Color3.fromRGB(130, 105, 115), exp = 0.1,
		ac = Color3.fromRGB(235, 150, 120), ad = Color3.fromRGB(130, 80, 110), dens = 0.3, haze = 1.4, glow = 0.8},
	{name = "DAY", clock = 13.5, amb = Color3.fromRGB(75, 75, 80), out = Color3.fromRGB(128, 128, 135), exp = 0,
		ac = Color3.fromRGB(200, 212, 228), ad = Color3.fromRGB(110, 130, 165), dens = 0.28, haze = 0.8, glow = 0.25},
}
local presetIdx = 1
local function applyPreset(p)
	Lighting.ClockTime = p.clock; Lighting.Ambient = p.amb; Lighting.OutdoorAmbient = p.out; Lighting.ExposureCompensation = p.exp
	if atmo then atmo.Color = p.ac; atmo.Decay = p.ad; atmo.Density = p.dens; atmo.Haze = p.haze end
	-- the building facades' lit windows (emissive, see MapGen.Facades): bright at night, faint by day
	for _, mv in ipairs(game:GetService("MaterialService"):GetChildren()) do
		if mv:IsA("MaterialVariant") and mv.Name:sub(1, 3) == "JD_" then mv.EmissiveStrength = p.glow end
	end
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

-- drift state: omega = drift line turn rate, angleT = eased target body angle, speed = held drift speed
-- drift stop: stopT = time left, slip0 = the drift angle it stopped from, carry = the drift's leftover body
-- rotation (rad/s), yaw0 = body heading and v0 = speed when it started, launchDir = the line it launches on
local D = {active = false, dir = 1, flipT = 0, relaxT = 0, holdT = 0, airT = 0, entry = 0, speed = 0, omega = 0, angleT = 0,
	stopT = 0, straightT = 0, slip0 = 0, carry = 0, yaw0 = 0, v0 = 0, launchDir = nil}
-- charge = exhaust/tail-light charge, boostT/boostMax = the exhaust pop's (and boost push's) timer
-- armed = charge waiting to fire at the end of the drift stop, boostPow = 0..1 strength of the current push
-- buff = the lasting speed buff after a boost (on/off, so it can't stack)
local N = {charge = 0, armed = 0, boostT = 0, boostMax = 1, boostPow = 0, popT = 0, buff = false}
-- body lean spring: phi = lean (rad, + = right side down), vel = its rate; grounded = wheels on the ground last frame
local L = {phi = 0, vel = 0, grounded = 4}

-- body heading around the world up axis (0 = facing -Z, positive = turned left), and angle wrap to -pi..pi
local function heading(lv) return math.atan2(-lv.X, -lv.Z) end
local function wrap(a) return (a + math.pi) % (2 * math.pi) - math.pi end

local function resetCar(cf)
	if not chassis then return end
	local pos = chassis.Position
	local look = chassis.CFrame.LookVector
	local yaw = math.atan2(-look.X, -look.Z)
	local target = cf or (CFrame.new(pos + Vector3.new(0, 5, 0)) * CFrame.Angles(0, yaw, 0))
	D.active, D.stopT = false, 0
	L.phi, L.vel = 0, 0
	N.charge, N.armed, N.boostT, N.buff = 0, 0, 0, false
	CR.prevVel, CR.grind = nil, nil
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
		D.entry, D.speed = speed, speed
		-- pick up from how the car is already moving, so the drift eases in instead of jumping
		local cf = chassis.CFrame
		local v = chassis.AssemblyLinearVelocity
		D.omega = math.clamp(chassis.AssemblyAngularVelocity:Dot(cf.UpVector), -T.driftTurn, T.driftTurn)
		D.angleT = math.atan2(v:Dot(cf.RightVector), v:Dot(cf.LookVector))
		-- boost still running: the unused part goes back in the tank
		N.charge = math.min(N.charge + N.armed, T.nitroMax)
		N.armed, N.boostT = 0, 0
		D.stopT, D.straightT = 0, 0
		if driftTimer <= 0 then driftScore, driftCombo = 0, 1 end
		punch(0.4)
		L.vel += dir * T.leanKick -- the tail kicks out: the body slams onto its outside wheels and rocks
	end
	D.active = true; D.dir = dir; D.flipT = 0; D.relaxT = 0; D.airT = 0
	driftTimer = 1.4
end

local function popExhaust()
	-- the drift stop is over: the exhaust pops and the boost pushes (stronger the more charge), and the
	-- lasting speed buff switches on (on/off only, so drifting again refreshes it but never stacks it)
	N.boostT, N.boostMax = T.popTime, T.popTime
	local fill = math.clamp(N.armed / T.nitroMax, 0, 1)
	N.boostPow = T.boostMinShare + (1 - T.boostMinShare) * fill
	N.buff = true
	if fx and fx.jet then fx.jet:Emit(22) end
	CR.shakeT = math.max(CR.shakeT, 0.15)
end

-- clean = the driver let go of the steering (drift stop, then the nitro); otherwise (crash, brake, spin)
-- the charge is lost
local function endDrift(clean)
	if D.active then
		D.active = false
		rearGrip = 80 -- grip comes back smoothly, no snap
		if clean then
			local cf = chassis.CFrame
			local up = cf.UpVector
			local v = chassis.AssemblyLinearVelocity
			local vPl = v - up * v:Dot(up)
			D.slip0 = math.clamp(math.atan2(v:Dot(cf.RightVector), v:Dot(cf.LookVector)), -math.rad(70), math.rad(70))
			D.carry = chassis.AssemblyAngularVelocity:Dot(up)
			D.yaw0, D.v0 = heading(cf.LookVector), vPl.Magnitude
			D.launchDir = (vPl.Magnitude > 1) and (CFrame.fromAxisAngle(up, T.launchFacing * D.slip0) * vPl).Unit or cf.LookVector
			D.stopT = T.stopTime
			D.straightT = T.stopTime + T.straightTime
			N.armed = (N.charge >= T.nitroMin) and N.charge or 0
			CR.skipUntil = os.clock() + T.stopTime + 0.05 -- the drift stop is not a crash
		end
	end
	N.charge = 0
end

-- smashing into NPC traffic: the car explodes (server) and it costs you points
local CRASH_PENALTY = 250
hitRE.OnClientEvent:Connect(function(kind)
	if kind ~= "boom" then return end
	local lost = math.floor(driftScore) -- the drift you were building is gone
	local pen = math.min(CRASH_PENALTY, driftTotal)
	driftTotal -= pen
	driftScore, driftCombo, driftTimer = 0, 1, 0
	endDrift(false)
	N.armed, N.boostT, D.stopT, D.straightT = 0, 0, 0, 0
	N.buff, CR.grind = false, nil -- crashed: the speed buff is gone
	CR.shakeT = math.max(CR.shakeT, 0.8)
	local total = lost + pen
	popup("CRASH!", Color3.fromRGB(255, 70, 50), total > 0 and ("-" .. total) or "")
end)

-- walls & crashes. An impact shows up as a velocity jump the driving forces can't make. Probe for the wall
-- it came from. Hit at a shallow angle (under wallGlance) it's no crash: the wall takes the speed going into
-- it and the spin the hit gave is taken out again, then
--   driving forwards: a GRIND (see grindStep), as if you'd drifted into the wall;
--   mid-drift (the drift carries on along the wall) or rolling backwards: a SCRAPE.
-- Steeper hits that cost a lot of speed are crashes. Returns "grind", "scrape", "crash" or nil.
local WALL_PROBE_Y = {-1.2, 0.5}    -- chassis space: low (guard rails), body height
local WALL_PROBE_Z = {-8, 0, 8}     -- nose, middle, tail
local function findWall(cf, dir)
	for _, y in ipairs(WALL_PROBE_Y) do
		for _, z in ipairs(WALL_PROBE_Z) do
			local hit = workspace:Raycast(cf:PointToWorldSpace(Vector3.new(0, y, z)), dir * 9, rayParams)
			if hit and math.abs(hit.Normal.Y) < 0.5 then -- something upright, not the road or a ramp
				return Vector3.new(hit.Normal.X, 0, hit.Normal.Z).Unit, hit.Position
			end
		end
	end
	return nil, nil
end

local function wallHit(dt, cf, up, vel)
	if not CR.prevVel or os.clock() <= CR.skipUntil then return nil end
	local dv = vel - CR.prevVel
	local dvh = Vector3.new(dv.X, 0, dv.Z)
	if dvh.Magnitude < math.max(T.wallHitDv, 400 * dt) then return nil end
	local pv = Vector3.new(CR.prevVel.X, 0, CR.prevVel.Z)
	local ps = pv.Magnitude
	local n, wallPos = findWall(cf, -dvh.Unit) -- the hit pushed us away from it
	-- already grinding along this wall: that's the grind's business
	if n and CR.grind and n:Dot(CR.grind.n) > 0.9 then return nil end
	if n and ps > 20 then
		local back = -pv.Unit
		local intoV = math.max(-pv:Dot(n), 0) -- how fast we were going into the wall
		local angleIn = math.asin(math.clamp(intoV / ps, 0, 1))
		if angleIn < T.wallGlance then
			local along = (pv + n * intoV).Unit -- the wall line, the way we were going
			local s = ps * (1 - T.wallScrub * angleIn / T.wallGlance)
			local strength = math.clamp(angleIn / math.rad(25), 0.3, 1.6)
			local av = chassis.AssemblyAngularVelocity
			chassis.AssemblyAngularVelocity = av + up * (CR.prevYaw - av:Dot(up))
			local look = cf.LookVector
			local flat = Vector3.new(look.X, 0, look.Z)
			flat = (flat.Magnitude > 0.1) and flat.Unit or along
			if D.active or flat:Dot(along) < 0 then
				chassis.AssemblyLinearVelocity = along * s + n * T.wallPushOff + Vector3.new(0, vel.Y, 0)
				sparkBurst(wallPos, n, back, math.floor(20 + 30 * strength))
				CR.shakeT = math.max(CR.shakeT, 0.12)
				return "scrape"
			end
			chassis.AssemblyLinearVelocity = along * s + Vector3.new(0, vel.Y, 0)
			local side = (cf.RightVector:Dot(-n) > 0) and 1 or -1 -- the wall is on our right (1) or left (-1)
			CR.grind = {t = 0, n = n, p = wallPos, dir = along, away = side, scale = math.clamp(strength, 0.6, 1.4)}
			sparkBurst(wallPos, n, back, math.floor(25 + 40 * strength))
			CR.shakeT = math.max(CR.shakeT, 0.1 + 0.12 * strength)
			L.vel += side * T.leanKick * strength -- the body rolls into the wall and rocks back
			return "grind"
		end
	end
	if dvh.Magnitude > 20 and os.clock() - CR.lastDmg > 0.25 and os.clock() > CR.knockUntil then
		CR.lastDmg = os.clock()
		CR.shakeT = math.max(CR.shakeT, math.min(0.7, dvh.Magnitude / 100))
		-- a jolt that didn't cost much speed (a hard landing, a kerb) only shakes the camera
		if Vector3.new(vel.X, 0, vel.Z).Magnitude < ps * 0.8 then
			if n then sparkBurst(wallPos, n, (ps > 1) and -pv.Unit or Vector3.zero, 90) end
			return "crash"
		end
	end
	return nil
end

-- the grind: as if you'd drifted into the wall. A damped spring swings the body round, carrying the car's own
-- rotation (no snap), until the nose points away from the wall with the tail against it. Meanwhile the car
-- slides on along the wall on its momentum, grinding (losing a little speed per second), and the tyres,
-- gripping more and more, bend the slide towards the nose, so the car peels away from the wall and drives
-- back out. The wall never lets the car into it, and the swinging tail is kept just touching it. Once the
-- slide lines up with the nose again, normal driving takes over (nothing left to snap).
local function grindStep(dt, cf, up, st)
	local G = CR.grind
	G.t += dt
	local vel = chassis.AssemblyLinearVelocity
	local vh = Vector3.new(vel.X, 0, vel.Z)
	local s = vh.Magnitude
	if s < 15 or brake > 0.5 then CR.grind = nil return end -- slowed right down / braking: normal driving
	local look = cf.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	if flatLook.Magnitude < 0.1 then CR.grind = nil return end
	flatLook = flatLook.Unit
	local hNow = heading(flatLook)
	-- the body: where the nose wants to be is away from the wall line; steering away peels off sooner,
	-- steering into the wall rides it longer
	local steerAway = math.clamp(st * G.away, -1, 1)
	local hT = heading(G.dir) + G.away * (T.grindAway * G.scale + T.grindAwaySteer * steerAway)
	local av = chassis.AssemblyAngularVelocity
	local yaw = av:Dot(up)
	local w = 2 * math.pi * T.grindSwingHz
	yaw += (w * w * wrap(hT - hNow) - 2 * T.grindSwingDamp * w * yaw) * dt
	yaw = math.clamp(yaw, -T.grindSwingMax, T.grindSwingMax)
	chassis.AssemblyAngularVelocity = av + up * (yaw - av:Dot(up))
	-- the wall: how far the car's nearest corner is from it (if it's still there: walls end)
	local rightF = flatLook:Cross(Vector3.yAxis)
	local nearest = math.huge
	for _, x in ipairs({-CAR.halfW, CAR.halfW}) do
		for _, z in ipairs({CAR.front, CAR.rear}) do
			nearest = math.min(nearest, (rightF * x - flatLook * z):Dot(G.n))
		end
	end
	local dCentre = (cf.Position - G.p):Dot(G.n)
	local gap = dCentre + nearest - 0.15
	-- (cast low as well as at the centre: kerb-high ledges and guard rails count too)
	local wall = workspace:Raycast(cf:PointToWorldSpace(Vector3.new(0, WALL_PROBE_Y[1], 0)), -G.n * (dCentre + 3), rayParams) ~= nil
		or workspace:Raycast(cf.Position, -G.n * (dCentre + 3), rayParams) ~= nil
	local touching = wall and gap < 0.6
	-- the slide: the tyres bend it towards the nose, harder as they find their grip again (but while the
	-- nose still points into the wall, the wall wins)
	local dir = vh / s
	local slip = wrap(hNow - heading(dir))
	local rate = T.grindGrip * math.clamp(G.t / T.grindGripRamp, 0, 1)
	if wall and slip * G.away < 0 then rate = 0 end
	dir = CFrame.fromAxisAngle(Vector3.yAxis, math.clamp(slip, -rate * dt, rate * dt)) * dir
	if touching then s *= 1 - T.grindScrub * dt end
	if throttle > 0 then s = math.min(s + T.accel * 0.25 * throttle * dt, T.topSpeed) end
	local v = dir * s
	if wall then
		local vn = v:Dot(G.n)
		local noseAway = wrap(hNow - heading(G.dir)) * G.away -- > 0: the nose points away from the wall line
		if noseAway < math.rad(5) then
			-- still swinging round: the car stays pressed to the wall (its nearest corner just touching), which
			-- also soaks up the bounce of the hit
			v += G.n * (math.clamp(-gap / dt, -20, 25) - vn)
		else
			-- nose away: nothing goes into the wall, and a tail that would clip it is pushed back out
			local vnMin = (gap < 0) and math.min(-gap / dt, 25) or -gap / dt
			if vn < vnMin then v += G.n * (vnMin - vn) end
		end
	end
	chassis.AssemblyLinearVelocity = v + Vector3.new(0, vel.Y, 0)
	-- done once the nose has swung away, the slide has lined up with it and the car is off the wall
	local settled = math.abs(wrap(hT - hNow)) < math.rad(6) and math.abs(slip) < math.rad(4)
	if (G.t > 0.3 and settled and not touching) or G.t > T.grindMaxTime then
		CR.grind = nil -- back to normal driving, heading away from the wall
	end
end

local function physics(dt)
	if not (car and car.Parent and chassis and isDriving()) then
		if D.active then endDrift(false) end
		N.charge, N.armed, N.boostT, D.stopT, D.straightT = 0, 0, 0, 0, 0
		N.buff = false
		CR.prevVel, CR.grind = nil, nil -- no stale "impact" when you get back in
		stopSparks()
		L.phi, L.vel = 0, 0
		if fx and fx.flame then
			fx.flame.Rate, fx.jet.Rate, fx.nitroLight.Enabled = 0, 0, false
			fx.glow = 0
			setTailGlow(0)
		end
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
	-- walls: a grind or a scrape keeps you going (drift, boost and buff included); a real crash costs the
	-- boost and the buff
	local impact = wallHit(dt, cf, up, vel)
	if impact == "scrape" or impact == "grind" then
		vel = chassis.AssemblyLinearVelocity
		fwdSpeed, speed = vel:Dot(look), vel.Magnitude
	elseif impact == "crash" then
		N.buff, N.boostT = false, 0
	end
	-- speed buff: top speed x buffMult, and the pull x buffMult^2 so it still beats the (speed^2) air drag
	-- there: the whole speed curve sits ~10% higher
	local mult = N.buff and T.buffMult or 1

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
		elseif not CR.grind and fwdSpeed > T.driftMinSpeed and math.abs(st) > 0.85 and brake < 0.3 then
			D.holdT += dt
			if D.holdT > T.autoDriftHold then startDrift(math.sign(st), speed) end
		else
			D.holdT = 0
		end
	else
		D.holdT = 0
	end

	-- grip-mode steering (less lock at speed)
	local lock = T.maxSteer + (T.minSteer - T.maxSteer) * math.clamp(speed / T.steerFalloff, 0, 1)
	local want = st * lock
	if not D.active and speed > 15 and fwdSpeed > 0 then want -= math.clamp(slip, -0.6, 0.6) * 0.8 end
	if D.active then want = math.clamp(-slip * 0.9, -math.rad(50), math.rad(50)) end -- show counter-steer
	if D.stopT > 0 then want = 0 end -- drift stop: the wheels unwind to straight for the launch
	steer += (want - steer) * (1 - math.exp(-(D.stopT > 0 and 22 or T.steerSpeed * 1.5) * dt))
	rearGrip += (T.gripRear - rearGrip) * math.clamp(T.gripBlend * dt, 0, 1)

	-- body lean: the springs get a target lean, so the cornering force shows on the body. While drifting
	-- it follows how hard the body itself is swinging (so the snap of an entry or a switch spikes it), when
	-- just turning a share of the turn's force, nothing in the drift stop or the air. It goes through a
	-- lightly damped spring, so every change of force makes the body rock.
	local leanForce = 0
	if D.active then
		leanForce = T.leanPerG * chassis.AssemblyAngularVelocity:Dot(up) * D.speed / g
	elseif CR.grind then -- sliding along a wall: the body rolls like in a drift
		leanForce = T.leanPerG * chassis.AssemblyAngularVelocity:Dot(up) * speed / g
	elseif D.stopT <= 0 and L.grounded >= 2 then
		leanForce = T.leanPerG * T.leanGrip * chassis.AssemblyAngularVelocity:Dot(up) * speed / g
	end
	leanForce = math.clamp(leanForce, -T.leanMax, T.leanMax)
	local lw = 2 * math.pi * T.leanHz
	L.vel += (lw * lw * (leanForce - L.phi) - 2 * T.leanDamp * lw * L.vel) * dt
	L.phi = math.clamp(L.phi + L.vel * dt, -T.leanLimit, T.leanLimit)
	-- wheels: raycast suspension + tyre forces. The forces are worked out in short sub-steps (<= 1/120 s)
	-- on a model of the car (its mass and inertia), each sub-step seeing the velocities the previous ones
	-- left, and the summed impulses are applied once. Worked out once per frame instead, the damping and
	-- the tyre grip overshoot when the frame rate drops (the car's roll and yaw are light next to them):
	-- under ~30 fps the body starts rocking back and forth every frame, under ~20 it shakes itself apart.
	if math.abs(mass - INR.mass) > 0.01 then computeInertia() end
	local grounded = 0
	local staticN = mass * g / 4
	local m4 = mass / 4
	local WR = 1.45
	local maxLen = T.travel * 2
	local com = chassis.AssemblyCenterOfMass
	local tyres = not D.active and D.stopT <= 0 and not CR.grind -- grip driving (off while drifting / grinding)
	local contacts = {}
	for _, w in ipairs(wheels) do
		local attach = cf:PointToWorldSpace(w.rest + Vector3.new(0, T.travel, 0))
		local hit = workspace:Raycast(attach, -up * (maxLen + WR), rayParams)
		local len = maxLen
		w.grounded = hit ~= nil
		if hit then
			len = math.clamp((attach - hit.Position):Dot(up) - WR, 0, maxLen)
			grounded += 1
			local n = hit.Normal
			local wf = look
			if w.front then wf = (CFrame.fromAxisAngle(up, steer) * look) end
			wf = (wf - n * wf:Dot(n)).Unit
			local aim = -L.phi * w.rest.X -- lean: let the outside wheels' springs down, push the inside up
			table.insert(contacts, {
				w = w, n = n, wf = wf, wr = wf:Cross(n).Unit, bottom = len <= 0.01,
				spring = k * (maxLen - len + aim),
				rA = attach - com,                         -- the spring pushes here
				rC = hit.Position - com,                   -- the contact patch (where the slip is)
				rT = hit.Position + up * 1.6 - com,        -- where the tyre force pushes (a bit up: less body roll)
				jN = Vector3.zero, jT = Vector3.zero, vLat = 0, vLong = 0,
			})
		end
		w.len = len
	end
	if #contacts > 0 then
		local nSub = math.clamp(math.ceil(dt * 120 - 0.01), 1, 10)
		local h = dt / nSub
		local v, av = chassis.AssemblyLinearVelocity, chassis.AssemblyAngularVelocity
		local gv = Vector3.new(0, -g, 0)
		for s = 1, nSub do
			local F, Tq = Vector3.zero, Vector3.zero
			for _, ct in ipairs(contacts) do
				-- suspension: spring (from this frame's compression) + damper (on the current motion)
				local compVel = -(v + av:Cross(ct.rA)):Dot(ct.n)
				local N = math.max(0, ct.spring + c * compVel)
				if ct.bottom then N = math.max(N, staticN * 2) end
				local fN = ct.n * N
				F += fN
				Tq += ct.rA:Cross(fN)
				ct.jN += fN * h
				local pv = v + av:Cross(ct.rC)
				local vLong, vLat = pv:Dot(ct.wf), pv:Dot(ct.wr)
				if s == 1 then ct.vLong, ct.vLat = vLong, vLat end
				if tyres then
					-- grip driving: lateral tyre force with a friction circle
					local front = ct.w.front
					local load = math.clamp(N / staticN, 0.4, 2)
					local cap = m4 * (front and T.gripFront or rearGrip) * load
					local fLat = -vLat * m4 * T.latStiff
					local fLong = 0
					if not front then
						if throttle > 0 then
							local a = T.accel * mult * mult * math.clamp(1 - math.max(fwdSpeed, 0) / (T.topSpeed * mult), 0, 1) ^ 0.7
							a *= (CR.hp <= 0 and 0) or (CR.hp < 50 and (0.55 + 0.45 * CR.hp / 50)) or 1
							fLong = throttle * m4 * a * 2
						elseif throttle < 0 then
							fLong = throttle * m4 * T.reverseAccel * 2 * math.clamp(1 + fwdSpeed / 40, 0, 1)
						end
						if handbrake then fLong = -math.sign(vLong) * math.min(math.abs(vLong) / h * m4, m4 * 40) end
					end
					if brake > 0 then
						fLong -= math.sign(vLong) * math.min(math.abs(vLong) / h * m4 * 0.5, m4 * T.brakeAccel * brake)
					end
					fLong -= vLong * m4 * 0.02 * T.rolling
					if throttle == 0 and brake == 0 and not handbrake and math.abs(fwdSpeed) < 4 then
						fLong -= vLong / h * m4 * 0.25 -- parked: don't creep or roll away
					end
					local mag = math.sqrt(fLat * fLat + (fLong * 0.35) ^ 2)
					if mag > cap then
						local sc = cap / mag
						fLat *= sc
						fLong *= math.max(sc, 0.8)
					end
					local fT = ct.wr * fLat + ct.wf * fLong
					F += fT
					Tq += ct.rT:Cross(fT)
					ct.jT += fT * h
				end
			end
			v += (F / mass + gv) * h
			av += invInertia(cf, Tq) * h
		end
		for _, ct in ipairs(contacts) do
			chassis:ApplyImpulseAtPosition(ct.jN, com + ct.rA)
			if tyres then chassis:ApplyImpulseAtPosition(ct.jT, com + ct.rT) end
		end
	end
	-- wheel visuals: smoke, spin, suspension travel and steering
	local byWheel = {}
	for _, ct in ipairs(contacts) do byWheel[ct.w] = ct end
	for _, w in ipairs(wheels) do
		local ct = byWheel[w]
		if ct then
			if w.smoke then
				local rate = 0
				if D.active then
					rate = 110 + math.min(speed, 150) * 0.6
				elseif (math.abs(ct.vLat) > 14 and speed > 18) or (handbrake and speed > 20) then
					rate = math.clamp(math.abs(ct.vLat) * 1.5, 25, 90)
				end
				w.smoke.Rate = rate
			end
			w.spin += (D.active and (ct.vLong + 60) or ct.vLong) / WR * dt -- wheels spin up while drifting
		else
			if w.smoke then w.smoke.Rate = 0 end
			w.spin += (fwdSpeed / 1.45) * dt * 0.98
		end
		w.spin %= math.pi * 2
		local steerRot = w.front and CFrame.Angles(0, steer, 0) or CFrame.new()
		w.weld.C0 = CFrame.new(w.rest + Vector3.new(0, T.travel - w.len, 0)) * steerRot * CFrame.Angles(-w.spin, 0, 0)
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
			L.vel += D.dir * T.leanKick * 1.2 -- the weight throws over to the new outside
			driftCombo = math.min(driftCombo + 0.5, 9)
			N.charge = math.min(N.charge + T.nitroSwitchBonus, T.nitroMax)
			punch(0.5)
			popup("SWITCH!", Color3.fromRGB(120, 240, 255))
		end
		if math.abs(st) < 0.1 then D.relaxT += dt else D.relaxT = 0 end
		local hitWall = impact ~= "scrape" and prevSpeed > 35 and speed < prevSpeed * 0.75
		if hitWall then N.buff = false end -- crashed mid-drift (a scrape doesn't count)
		if speed < 20 or brake > 0.5 or hitWall or fwdSpeed < -5 then
			endDrift(false) -- bogged down, braked, crashed or spun: the charge is lost
		elseif D.relaxT > T.driftRelax or D.airT > 0.6 then
			endDrift(true) -- let go of the steering: the drift ends right here and the nitro fires
		elseif grounded >= 2 then
			local fade = 1 - math.clamp(D.relaxT / T.driftRelax, 0, 1)
			N.charge = math.min(N.charge + T.nitroPerSec * dt * fade, T.nitroMax)
			local intoP = math.max(into, 0)
			-- the drift line (travel direction) bends smoothly towards its new turn rate
			local omegaWant = D.dir * (T.driftTurn + T.driftTurnInto * intoP) * fade
			D.omega += (omegaWant - D.omega) * (1 - math.exp(-T.driftLineEase * dt))
			local angleWant = D.dir * (T.driftAngle + T.driftAngleInto * intoP) * fade
			D.angleT += (angleWant - D.angleT) * (1 - math.exp(-T.driftEase * dt))
			-- speed: on the throttle the drift holds its entry speed (up to 140) and pulls you up to at least
			-- driftKeepSpeed (both 10% higher with the speed buff); off the throttle it bleeds down towards 30
			local vUp = up * vel:Dot(up)
			local vPl = vel - vUp
			local s = vPl.Magnitude
			local target = (throttle > 0) and math.max(T.driftKeepSpeed * mult, math.min(D.entry, 140 * mult)) or 30
			if s < target then s = math.min(target, s + 22 * dt) else s = math.max(target, s - 30 * dt) end
			D.speed = s
			if vPl.Magnitude > 0.1 then
				vPl = (CFrame.fromAxisAngle(up, D.omega * dt) * vPl.Unit) * s
			end
			chassis.AssemblyLinearVelocity = vPl + vUp
			-- the body: a damped spring swings the tail to the drift angle, carrying its own momentum
			local av = chassis.AssemblyAngularVelocity
			local avUp = av:Dot(up)
			local w = 2 * math.pi * T.driftSwingHz
			local swing = avUp - D.omega -- how fast the body turns relative to the travel direction
			swing += (w * w * (D.angleT - slip) - 2 * T.driftSwingDamp * w * swing) * dt
			swing = math.clamp(swing, -T.driftSwingMax, T.driftSwingMax)
			local avRoll = look * av:Dot(look) -- roll is left to the lean spring
			chassis.AssemblyAngularVelocity = (av - up * avUp - avRoll) * 0.9 + avRoll + up * (D.omega + swing)
		end
		chassis:ApplyImpulse(-up * math.min(speed, 250) * 0.5 * mass * dt)
	elseif D.stopT > 0 and grounded >= 2 then
		-- the drift stops: the tail swings back part of the way while the travel direction turns the rest,
		-- meeting on the launch line; eased in and out, with the drift's leftover rotation carrying the tail
		-- a touch further first (weight). Tyre forces stay off meanwhile.
		if brake > 0.5 or speed < prevSpeed * 0.8 then
			D.stopT, N.armed = 0, 0 -- braked or hit something: no launch
		else
			D.stopT = math.max(0, D.stopT - dt)
			local p = 1 - D.stopT / T.stopTime
			local e = p * p * (3 - 2 * p)
			local tau = 0.06
			local bump = D.carry * tau * (1 - math.exp(-p * T.stopTime / tau)) * (1 - e)
			-- body: from the drift angle, (1 - launchFacing) of the way back towards the old line
			local bodyWant = -(1 - T.launchFacing) * D.slip0 * e + bump
			local bodyRate = math.clamp((bodyWant - wrap(heading(look) - D.yaw0)) / dt, -6, 6)
			if D.stopT <= 0 then bodyRate = 0 end -- lined up: hand over to the launch without any spin left
			local av = chassis.AssemblyAngularVelocity
			chassis.AssemblyAngularVelocity = av + up * (bodyRate - av:Dot(up))
			-- travel direction: keep its angle to the nose on schedule (the bump stays in the body, so the
			-- path itself bends smoothly), and scrub a little speed
			local wantSlip = D.slip0 * (1 - e) + bump
			local v = chassis.AssemblyLinearVelocity
			local vUp = up * v:Dot(up)
			local vPl = v - vUp
			if vPl.Magnitude > 0.1 then
				local s = math.min(vPl.Magnitude, D.v0 * (1 - T.stopScrub * e))
				chassis.AssemblyLinearVelocity = (CFrame.fromAxisAngle(up, slip + bodyRate * dt - wantSlip) * vPl).Unit * s + vUp
			end
		end
		chassis:ApplyImpulse(-up * math.min(speed, 250) * 0.5 * mass * dt)
	elseif grounded >= 2 then
		if not CR.grind then -- (a wall grind steers the body itself)
			local av = chassis.AssemblyAngularVelocity
			local yawRate = av:Dot(up)
			local assist = (math.abs(st) < 0.1 and slipAbs < math.rad(12)) and T.yawAssist or 0.15
			chassis:ApplyAngularImpulse(-up * yawRate * assist * mass * 6 * dt)
			if D.straightT > 0 and math.abs(st) < 0.1 then
				-- just out of a drift and no steering: keep it dead straight on the exit line
				chassis.AssemblyAngularVelocity = av + up * (yawRate * math.exp(-12 * dt) - yawRate)
			end
			if math.abs(yawRate) > T.maxYawRate then
				chassis.AssemblyAngularVelocity = av + up * (math.sign(yawRate) * T.maxYawRate - yawRate)
			end
		end
		chassis:ApplyImpulse(-up * math.min(speed, 250) * 0.5 * mass * dt)
	else
		local axis = up:Cross(Vector3.yAxis)
		chassis:ApplyAngularImpulse(axis * mass * 30 * dt)
	end
	-- grinding along a wall overrides the yaw and the slide (a drift starting cancels it)
	if CR.grind and D.active then CR.grind = nil end
	if CR.grind then grindStep(dt, cf, up, st) end
	if D.stopT > 0 and grounded < 2 then D.stopT = math.max(0, D.stopT - dt) end
	if D.straightT > 0 then D.straightT = math.max(0, D.straightT - dt) end
	-- the drift stop is over: the exhaust pops
	if D.stopT <= 0 and N.armed > 0 then
		popExhaust()
		N.armed = 0
	end
	if N.boostT > 0 then
		-- the boost: a forward push that fades out with the pop (only on the ground, not while braking)
		if not D.active and grounded >= 2 and brake < 0.3 then
			local fwd = look - up * look:Dot(up)
			if fwd.Magnitude > 0.1 then
				chassis:ApplyImpulse(fwd.Unit * T.boostAccel * N.boostPow * (N.boostT / N.boostMax) * mass * dt)
			end
		end
		N.boostT = math.max(0, N.boostT - dt)
	end
	-- the speed buff lasts until you slow down (crashes switch it off where they're detected)
	if N.buff and speed < T.buffKeepSpeed and not D.active and D.stopT <= 0 and N.boostT <= 0 then
		N.buff = false
	end
	prevSpeed = speed
	L.grounded = grounded

	-- sparks wherever the body rubs along a wall
	updateSparks(dt, cf, chassis.AssemblyLinearVelocity)
	-- wall state on the chassis (local only), for test drives / debugging
	if impact then chassis:SetAttribute("LastImpact", impact) end
	if (CR.grind ~= nil) ~= chassis:GetAttribute("Grind") then chassis:SetAttribute("Grind", CR.grind ~= nil) end
	-- remember how the car moves going into the physics step, so wallHit can spot what the step did to it
	CR.prevVel = chassis.AssemblyLinearVelocity
	CR.prevYaw = chassis.AssemblyAngularVelocity:Dot(up)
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
								CR.knockUntil = os.clock() + 0.2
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
		for _, tr in ipairs(fx.streaks) do tr.Enabled = D.active or speed > 120 or N.boostT > 0 end
		if fx.flame then
			local fill = N.charge / T.nitroMax
			if D.active and N.charge > 0 then
				local lvl = math.floor(fill * 8 + 0.5) -- re-build the sequences only when the level changes
				if lvl ~= fx.flameLvl then
					fx.flameLvl = lvl
					local lk = lvl / 8
					local sz = 0.45 + 0.9 * lk
					fx.flame.Size = seq({{0, sz}, {0.5, sz * 0.8}, {1, sz * 0.2}})
					fx.flame.Color = ColorSequence.new(
						Color3.fromRGB(255, 190, 90):Lerp(Color3.fromRGB(190, 225, 255), lk),
						Color3.fromRGB(255, 80, 30):Lerp(Color3.fromRGB(70, 110, 255), lk))
				end
				fx.flame.Rate = 40 + 70 * fill
				N.popT -= dt
				if N.popT <= 0 then -- backfire crackle
					N.popT = 0.25 + math.random() * 0.5
					fx.flame:Emit(3 + math.floor(5 * fill))
				end
			elseif D.stopT > 0 and N.armed > 0 then
				-- about to fire: the exhaust flickers and crackles
				fx.flame.Rate = (math.random() < 0.5) and 0 or 160
				N.popT -= dt
				if N.popT <= 0 then
					N.popT = 0.04 + math.random() * 0.05
					fx.flame:Emit(math.random(4, 8))
				end
			else
				fx.flame.Rate = 0
			end
			local boosting = N.boostT > 0
			local armed = D.stopT > 0 and N.armed > 0
			local left = boosting and N.boostT / N.boostMax or 0 -- the pop dies down
			fx.jet.Rate = boosting and 50 + 110 * left or 0
			-- tail lights light up red, slowly turn blue with the charge, then fade back after the drift
			local glowWant = (D.active and fill) or (armed and N.armed / T.nitroMax) or left
			fx.glow += (glowWant - fx.glow) * (1 - math.exp(-T.tailGlowRate * dt))
			setTailGlow(fx.glow)
			-- flame light: short range, so it lights the pipe and the road, not the whole paint job
			local l = fx.nitroLight
			l.Enabled = boosting or (D.active and N.charge > 0) or (armed and math.random() < 0.6)
			if armed then
				l.Color = Color3.fromRGB(110, 150, 255); l.Range = 5; l.Brightness = 0.5 + math.random() * 2.5
			elseif boosting then
				l.Color = Color3.fromRGB(110, 150, 255); l.Range = 6; l.Brightness = (1.5 + math.random()) * (0.5 + 0.5 * left)
			else
				l.Color = Color3.fromRGB(255, 130, 50):Lerp(Color3.fromRGB(110, 150, 255), fill)
				l.Range = 3 + 3 * fill; l.Brightness = (0.5 + 1.5 * fill) * (0.7 + math.random() * 0.3)
			end
		end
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
local camDir, camDistS, camY = nil, 0, 0 -- smoothed chase direction, distance and height
local camLag, camPrevSpeed = 0, 0       -- extra distance from hard acceleration
local camRoll = 0
local fovBoost = 0
RunService.RenderStepped:Connect(function(dt)
	if not (car and car.Parent and chassis) then
		local m = myCar()
		if m then bindCar(m) end
		speedL.Text, driftL.Text, comboL.Text, buffL.Text = "", "", "", ""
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
	buffL.Text = (driving and N.buff) and string.format("BOOST  +%d%%", math.floor((T.buffMult - 1) * 100 + 0.5)) or ""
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
		local launching = (D.stopT > 0 or D.straightT > 0) and D.launchDir ~= nil
		local ld = launching and Vector3.new(D.launchDir.X, 0, D.launchDir.Z)
		if ld and ld.Magnitude > 0.1 then
			-- drift stop + wind-up: the camera already looks down the launch line, so the tail swinging
			-- back into it reads as the car settling in rather than being turned
			dir = ld.Unit
		elseif flatVel.Magnitude > 20 and flatVel.Unit:Dot(flatLook) > -0.3 then
			-- while drifting the camera follows the travel direction, so you see the car sideways
			local wv = (D.active or CR.grind) and 0.8 or 0.45
			dir = (flatLook * (1 - wv) + flatVel.Unit * wv).Unit
		end
		-- the camera swings round smoothly but stays at a set distance (it used to trail further behind the
		-- faster you went: ~60 studs at nitro speed); hard acceleration pushes it back a few studs and it
		-- springs back in, so the boost still kicks without losing the car
		local rate = (D.active and 5) or (launching and 4) or 7
		local fresh = camCF == nil
		camDir = (fresh or not camDir) and dir or camDir:Lerp(dir, 1 - math.exp(-dt * rate))
		if camDir.Magnitude < 0.1 then camDir = dir end
		camDir = camDir.Unit
		local accel = fresh and 0 or (speed - camPrevSpeed) / math.max(dt, 1 / 240)
		camPrevSpeed = speed
		camLag += (math.clamp(accel * 0.06, -2, 8) - camLag) * (1 - math.exp(-dt * 4))
		local dist = T.camDist + math.clamp(speed / 40, 0, 6) + (D.active and 3 or 0) + (D.stopT > 0 and -1.5 or 0) + camLag
		camDistS = fresh and dist or camDistS + (dist - camDistS) * (1 - math.exp(-dt * 3))
		local target = chassis.Position + Vector3.new(0, 3, 0)
		camY = fresh and target.Y or camY + (target.Y - camY) * (1 - math.exp(-dt * 10)) -- soak up bumps
		target = Vector3.new(target.X, camY, target.Z)
		camCF = CFrame.lookAt(target - camDir * camDistS + Vector3.new(0, T.camHeight, 0), target + camDir * 8)
		-- the roll follows the body's swing, so a switch rocks the camera through with the car
		camRoll += ((D.active and -(D.angleT / T.driftAngle) * math.rad(4) or 0) - camRoll) * math.clamp(dt * 6, 0, 1)
		-- drifting widens the view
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
