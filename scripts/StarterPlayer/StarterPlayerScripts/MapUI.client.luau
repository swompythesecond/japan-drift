-- Minimap (top right, turns with the camera) + full map (M or click the minimap).
-- The map is a flat copy of the roads (ReplicatedStorage.MapData) inside a ViewportFrame, seen from above.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local data = require(RS:WaitForChild("MapData"))

local MINI = math.clamp(math.floor(camera.ViewportSize.Y * 0.2), 200, 360) -- minimap size (px)
local MINI_SPAN = 1100    -- studs shown across the minimap
local FOV = 20
local TANF = math.tan(math.rad(FOV / 2))
local CH = 1000           -- culling chunk size (studs)

-- note: ViewportFrames lift every colour towards grey, so these are deliberately extreme
local COL = {
	bg = Color3.fromRGB(70, 92, 74), water = Color3.fromRGB(0, 45, 170), land = Color3.fromRGB(0, 0, 0),
	grass = Color3.fromRGB(0, 120, 20), lot = Color3.fromRGB(40, 40, 55),
	l = Color3.fromRGB(215, 215, 225), a = Color3.fromRGB(240, 240, 250), m = Color3.fromRGB(255, 255, 255),
	touge = Color3.fromRGB(255, 40, 150), hw = Color3.fromRGB(255, 120, 0),
}
local LAYER = {water = 0, land = 1, grass = 2, lot = 3, l = 4, a = 5, m = 6, touge = 7, hw = 8}

local SPOTS = {
	{"1", "Shibuya", Vector3.new(30, 4, 400), Enum.KeyCode.One}, {"2", "Shinjuku", Vector3.new(-1900, 4, -895), Enum.KeyCode.Two},
	{"3", "Touge pass", Vector3.new(-3330, 4, -3360), Enum.KeyCode.Three}, {"4", "Harbor PA", Vector3.new(3100, 4, 5000), Enum.KeyCode.Four},
	{"5", "Expressway", Vector3.new(2416, 49, -300), Enum.KeyCode.Five}, {"6", "Ginza", Vector3.new(1700, 4, 30), Enum.KeyCode.Six},
	{"7", "Hill town", Vector3.new(2860, 4, -3840), Enum.KeyCode.Seven}, {"8", "Hilltop", Vector3.new(4430, 177, -4430), Enum.KeyCode.Eight},
	{"9", "Roundabout", Vector3.new(-986, 4, 776), Enum.KeyCode.Nine}, {"0", "Back streets", Vector3.new(-4214, 4, 1508), Enum.KeyCode.Zero},
}

------------------------------------------------------------------ GUI
local gui = Instance.new("ScreenGui")
gui.Name = "MapHUD"; gui.ResetOnSpawn = false; gui.IgnoreGuiInset = true; gui.DisplayOrder = 5
gui.Parent = player:WaitForChild("PlayerGui")

local miniHolder = Instance.new("Frame")
miniHolder.Name = "Minimap"; miniHolder.AnchorPoint = Vector2.new(1, 0)
miniHolder.Position = UDim2.new(1, -24, 0, 24); miniHolder.Size = UDim2.fromOffset(MINI, MINI)
miniHolder.BackgroundTransparency = 1
miniHolder.Parent = gui

local vpf = Instance.new("ViewportFrame")
vpf.Name = "MapView"; vpf.Size = UDim2.fromScale(1, 1); vpf.BackgroundColor3 = COL.bg
vpf.Ambient = Color3.new(1, 1, 1); vpf.LightColor = Color3.new(0, 0, 0); vpf.BorderSizePixel = 0
vpf.Parent = miniHolder
local vcorner = Instance.new("UICorner"); vcorner.CornerRadius = UDim.new(0, 14); vcorner.Parent = vpf
local ring = Instance.new("UIStroke"); ring.Thickness = 3; ring.Color = Color3.fromRGB(255, 120, 190); ring.Parent = vpf
local vcam = Instance.new("Camera"); vcam.FieldOfView = FOV; vcam.Parent = vpf
vpf.CurrentCamera = vcam

-- overlay for arrows / labels (same rect as the viewport)
local over = Instance.new("Frame")
over.BackgroundTransparency = 1; over.Size = UDim2.fromScale(1, 1); over.ZIndex = 5; over.ClipsDescendants = true
over.Parent = vpf

local northL = Instance.new("TextLabel")
northL.BackgroundColor3 = Color3.fromRGB(30, 15, 45); northL.Size = UDim2.fromOffset(20, 20); northL.AnchorPoint = Vector2.new(0.5, 0.5)
northL.Font = Enum.Font.GothamBlack; northL.TextSize = 13; northL.Text = "N"; northL.TextColor3 = Color3.new(1, 1, 1)
northL.ZIndex = 8; northL.Parent = miniHolder
Instance.new("UICorner", northL).CornerRadius = UDim.new(0.5, 0)

local miniBtn = Instance.new("TextButton")
miniBtn.BackgroundTransparency = 1; miniBtn.Text = ""; miniBtn.Size = UDim2.fromScale(1, 1); miniBtn.ZIndex = 10
miniBtn.Parent = miniHolder
local mHint = Instance.new("TextLabel")
mHint.BackgroundTransparency = 1; mHint.AnchorPoint = Vector2.new(0.5, 0); mHint.Position = UDim2.new(0.5, 0, 1, 6)
mHint.Size = UDim2.fromOffset(MINI, 16); mHint.Font = Enum.Font.GothamBold; mHint.TextSize = 13
mHint.TextColor3 = Color3.new(1, 1, 1); mHint.TextStrokeTransparency = 0.4; mHint.Text = "M  map"; mHint.Parent = miniHolder

local full = Instance.new("Frame")
full.Name = "FullMap"; full.Size = UDim2.fromScale(1, 1); full.BackgroundColor3 = Color3.fromRGB(10, 8, 18)
full.BackgroundTransparency = 0.1; full.Visible = false; full.Active = true
full.Parent = gui
local fullView = Instance.new("Frame")  -- the map viewport sits here while the full map is open
fullView.BackgroundTransparency = 1; fullView.AnchorPoint = Vector2.new(0.5, 0.5)
fullView.Position = UDim2.fromScale(0.5, 0.52); fullView.Size = UDim2.new(1, -48, 1, -140)
fullView.Parent = full
local function text(parent, pos, anchor, size, font, str)
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1; t.Position = pos; t.AnchorPoint = anchor; t.Size = UDim2.fromOffset(900, size + 8)
	t.TextXAlignment = Enum.TextXAlignment.Left; t.Font = font; t.TextSize = size
	t.TextColor3 = Color3.new(1, 1, 1); t.RichText = true; t.Text = str; t.ZIndex = 20; t.Parent = parent
	return t
end
text(full, UDim2.fromOffset(28, 16), Vector2.zero, 32, Enum.Font.GothamBlack, "MAP")
text(full, UDim2.fromOffset(120, 26), Vector2.zero, 15, Enum.Font.GothamBold,
	'<font color="#DCD2EB">M / Esc close     scroll = zoom     drag = move     click a place to drive there</font>')
text(full, UDim2.new(0, 28, 1, -14), Vector2.new(0, 1), 15, Enum.Font.GothamBold,
	'<font color="#FFA537">■ Expressway</font>     <font color="#FF8CB4">■ Mountain pass</font>     <font color="#DCDCE6">■ Roads</font>     <font color="#4A8A4A">■ Park</font>     <font color="#3A6AA8">■ Sea</font>     <font color="#FFE63C">▲ You</font>')

------------------------------------------------------------------ build the flat map
local chunks, always = {}, Instance.new("Model")
always.Parent = vpf
local function chunkFor(x, z)
	local k = math.floor(x / CH) .. "," .. math.floor(z / CH)
	local c = chunks[k]
	if not c then
		c = {m = Instance.new("Model"), cx = math.floor(x / CH), cz = math.floor(z / CH), on = false}
		chunks[k] = c
	end
	return c.m
end
local function slab(parent, cf, sx, sz, kind)
	local p = Instance.new("Part")
	p.Anchored = true; p.CanCollide = false; p.CanQuery = false; p.CanTouch = false; p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic; p.Color = COL[kind] or COL.lot
	p.Size = Vector3.new(sx, 0.4, sz)
	p.CFrame = cf + Vector3.new(0, (LAYER[kind] or 3) * 0.5, 0)
	p.Parent = parent
end

for i = 0, 5 do -- sea along the south coast (parts max out at 2048 studs)
	slab(always, CFrame.new(-5000 + i * 2000, 0, 4057), 2010, 1310, "water")
	slab(always, CFrame.new(-5000 + i * 2000, 0, 5360), 2010, 1310, "water")
end
local n = 0
for _, r in ipairs(data.rects) do
	local x, z, sx, sz, ry, kind = r[1], r[2], r[3], r[4], r[5], r[6]
	local parent = (sx > 300 or sz > 300) and always or chunkFor(x, z)
	slab(parent, CFrame.new(x, 0, z) * CFrame.Angles(0, math.rad(ry), 0), sx, sz, kind)
	n += 1
	if n % 500 == 0 then task.wait() end
end
for _, r in ipairs(data.roads) do
	local cls, w, p = r[1], r[2], r[3]
	local width = math.max(w, cls == "l" and 13 or 16)
	for i = 1, #p - 2, 2 do
		local x1, z1, x2, z2 = p[i], p[i + 1], p[i + 2], p[i + 3]
		local d = Vector3.new(x2 - x1, 0, z2 - z1)
		local len = d.Magnitude
		if len > 0.01 then
			local pieces = math.max(1, math.ceil(len / 300)) -- split long pieces so chunk culling works
			for k = 0, pieces - 1 do
				local c = Vector3.new(x1, 0, z1) + d * ((k + 0.5) / pieces)
				slab(chunkFor(c.X, c.Z), CFrame.lookAt(c, c + d), width, len / pieces + width * 0.6, cls)
				n += 1
			end
		end
	end
	if n > 500 then n = 0; task.wait() end
end

local function setChunks(fn)
	for _, c in pairs(chunks) do
		local on = fn(c)
		if on ~= c.on then c.on = on; c.m.Parent = on and vpf or nil end
	end
end

------------------------------------------------------------------ markers
local function arrow(color, size)
	local a = Instance.new("TextLabel")
	a.BackgroundTransparency = 1; a.AnchorPoint = Vector2.new(0.5, 0.5); a.Size = UDim2.fromOffset(size, size)
	a.Font = Enum.Font.GothamBlack; a.TextSize = size; a.Text = "▲"; a.TextColor3 = color
	a.TextStrokeTransparency = 0; a.TextStrokeColor3 = Color3.fromRGB(20, 0, 30); a.ZIndex = 7
	a.Parent = over
	return a
end
local me = arrow(Color3.fromRGB(255, 230, 60), 24)
local others = {}

local open = false
local setOpen
local labels = {}
for _, s in ipairs(SPOTS) do
	local b = Instance.new("TextButton")
	b.AutoButtonColor = true; b.AnchorPoint = Vector2.new(0.5, 0.5); b.Size = UDim2.fromOffset(140, 28)
	b.BackgroundColor3 = Color3.fromRGB(30, 15, 45); b.BackgroundTransparency = 0.1
	b.Font = Enum.Font.GothamBold; b.TextSize = 14; b.TextColor3 = Color3.new(1, 1, 1)
	b.Text = "[" .. s[1] .. "]  " .. s[2]; b.ZIndex = 6; b.Visible = false; b.Parent = over
	Instance.new("UICorner", b).CornerRadius = UDim.new(0, 8)
	local st = Instance.new("UIStroke"); st.Color = Color3.fromRGB(255, 120, 190); st.Thickness = 2
	st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border; st.Parent = b
	b.Activated:Connect(function()
		local dc = script.Parent:FindFirstChild("DriftClient")
		local ev = dc and dc:FindFirstChild("MapTeleport")
		if ev then ev:Fire(s[4]) end
		setOpen(false)
	end)
	table.insert(labels, {b = b, p = s[3]})
end

------------------------------------------------------------------ open / close, zoom, pan
local fullCenter, fullSpan = Vector3.zero, 12200 -- span = studs shown top to bottom
setOpen = function(v)
	open = v
	full.Visible = v
	vpf.Parent = v and fullView or miniHolder
	vcorner.Parent = v and nil or vpf
	ring.Parent = v and nil or vpf
	miniHolder.Visible = not v
	for _, l in ipairs(labels) do l.b.Visible = v end
	if v then
		fullCenter, fullSpan = Vector3.new(0, 0, 0), 12400
		setChunks(function() return true end)
	end
end
miniBtn.Activated:Connect(function() setOpen(true) end)
UIS.InputBegan:Connect(function(input)
	if input.KeyCode == Enum.KeyCode.M and not UIS:GetFocusedTextBox() then
		if player:GetAttribute("DevFreecam") then return end
		setOpen(not open)
	elseif input.KeyCode == Enum.KeyCode.Escape and open then
		setOpen(false)
	end
end)

local function pxPerStud() return vpf.AbsoluteSize.Y / fullSpan end
local dragging, dragFrom, centerFrom = false, nil, nil
full.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging, dragFrom, centerFrom = true, Vector2.new(input.Position.X, input.Position.Y), fullCenter
	end
end)
UIS.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then dragging = false end
end)
UIS.InputChanged:Connect(function(input)
	if not open then return end
	if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
		if dragging then
			local d = (Vector2.new(input.Position.X, input.Position.Y) - dragFrom) / pxPerStud()
			fullCenter = centerFrom - Vector3.new(d.X, 0, d.Y)
		end
	elseif input.UserInputType == Enum.UserInputType.MouseWheel then
		-- zoom around the cursor
		local m = Vector2.new(input.Position.X, input.Position.Y) - (vpf.AbsolutePosition + vpf.AbsoluteSize / 2)
		local k0 = pxPerStud()
		local world = fullCenter + Vector3.new(m.X / k0, 0, m.Y / k0)
		fullSpan = math.clamp(fullSpan * (input.Position.Z > 0 and 0.8 or 1.25), 600, 14000)
		local k1 = pxPerStud()
		fullCenter = world - Vector3.new(m.X / k1, 0, m.Y / k1)
	end
end)

------------------------------------------------------------------ per frame
local function subject()
	local ch = player.Character
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	local part = (hum and hum.SeatPart) or (ch and ch:FindFirstChild("HumanoidRootPart"))
	return part
end
local lastCull = 0

RunService.RenderStepped:Connect(function()
	local part = subject()
	if not part then return end
	local pos = part.Position
	local size = vpf.AbsoluteSize

	-- camera basis: forward (screen up) and right, both flat
	local fwd
	if open then
		fwd = Vector3.new(0, 0, -1)
	else
		local lv = camera.CFrame.LookVector
		fwd = Vector3.new(lv.X, 0, lv.Z)
		fwd = fwd.Magnitude > 0.01 and fwd.Unit or Vector3.new(0, 0, -1)
	end
	local right = Vector3.new(-fwd.Z, 0, fwd.X)
	local center = open and fullCenter or Vector3.new(pos.X, 0, pos.Z)
	local span = open and fullSpan or MINI_SPAN * size.Y / size.X
	if not open then span = MINI_SPAN end
	local h = (span / 2) / TANF
	vcam.CFrame = CFrame.lookAt(center + Vector3.new(0, h, 0), center, fwd)
	local k = size.Y / span

	local function toScreen(p)
		local d = Vector3.new(p.X - center.X, 0, p.Z - center.Z)
		return Vector2.new(size.X / 2 + d:Dot(right) * k, size.Y / 2 - d:Dot(fwd) * k)
	end
	local function rotOf(look)
		local f = Vector3.new(look.X, 0, look.Z)
		return math.deg(math.atan2(-f:Dot(fwd), f:Dot(right))) + 90
	end

	local sp = toScreen(pos)
	me.Position = UDim2.fromOffset(sp.X, sp.Y)
	me.Rotation = rotOf(part.CFrame.LookVector)

	for _, pl in ipairs(Players:GetPlayers()) do
		if pl ~= player then
			local o = others[pl]
			if not o then o = arrow(Color3.fromRGB(80, 200, 255), 18); others[pl] = o end
			local r = pl.Character and pl.Character:FindFirstChild("HumanoidRootPart")
			o.Visible = r ~= nil
			if r then
				local s = toScreen(r.Position)
				o.Position = UDim2.fromOffset(s.X, s.Y)
				o.Rotation = rotOf(r.CFrame.LookVector)
			end
		end
	end
	for pl, o in pairs(others) do if not pl.Parent then o:Destroy(); others[pl] = nil end end

	if open then
		for _, l in ipairs(labels) do
			local s = toScreen(l.p)
			l.b.Position = UDim2.fromOffset(s.X, s.Y - 26)
		end
	else
		-- north marker on the minimap edge
		local nd = toScreen(pos + Vector3.new(0, 0, -100000)) - Vector2.new(size.X / 2, size.Y / 2)
		local u = nd.Unit
		local t = math.min((size.X / 2 - 10) / math.max(math.abs(u.X), 1e-3), (size.Y / 2 - 10) / math.max(math.abs(u.Y), 1e-3))
		northL.Position = UDim2.fromOffset(size.X / 2 + u.X * t, size.Y / 2 + u.Y * t)
		local now = os.clock()
		if now - lastCull > 0.5 then
			lastCull = now
			local cx, cz = math.floor(pos.X / CH), math.floor(pos.Z / CH)
			setChunks(function(c) return math.abs(c.cx - cx) <= 1 and math.abs(c.cz - cz) <= 1 end)
		end
	end
end)
