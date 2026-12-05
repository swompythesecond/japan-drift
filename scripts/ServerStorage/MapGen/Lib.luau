-- Japan Drift map generator library (deterministic; edit-time only)
local M = {}

M.GRID = 480
M.N = 12            -- arterial lines at i*GRID for i = -N..N
M.EDGE = 6000       -- map half-size
M.COAST_Z = 3400    -- bay shoreline (for x > COAST_X)
M.COAST_X = -1880
M.ISLAND = {x0 = 1440, x1 = 5280, z0 = 4800, z1 = 5880}
M.MTN = {x = -3388, z = -2908} -- mountain is x < MTN.x and z < MTN.z
M.HWY_Y = 56        -- top of elevated expressway deck
M.SIDEWALK = 0.8

local V3, CF = Vector3.new, CFrame.new
M.C = Color3.fromRGB
M.Mat = Enum.Material

M.DECO = {CanCollide = false, CanTouch = false, CanQuery = false, CastShadow = false}
M.SOLID = {CanTouch = false}

function M.lineW(i)
	if i == 0 or i == 5 or i == -5 then return 120 end
	return 56
end
function M.isMajor(i) return i == 0 or i == 5 or i == -5 end

function M.district(x, z)
	if x < M.MTN.x and z < M.MTN.z then return "mountain" end
	if math.abs(x) > M.EDGE or math.abs(z) > M.EDGE then return "out" end
	if z > M.COAST_Z and x > M.COAST_X then
		local I = M.ISLAND
		if x > I.x0 and x < I.x1 and z > I.z0 and z < I.z1 then return "harbor" end
		return "water"
	end
	if math.abs(x) < 1000 and math.abs(z) < 1000 then return "shibuya" end
	if x > -3360 and x < -1100 and z > -2400 and z < 960 then return "shinjuku" end
	if x > 1100 and x < 3360 and z > -1440 and z < 1440 then return "ginza" end
	if x > -1440 and x < 480 and z > 1440 and z < 2880 then return "park" end
	if z > 2400 and x > 480 then return "industrial" end
	return "residential"
end

-- special super-blocks (aligned to arterial lines); roads inside are removed
M.SUPER = {
	{name = "park", x0 = -1440, x1 = 480, z0 = 1440, z1 = 2880},
}
function M.superAt(x, z)
	for _, s in ipairs(M.SUPER) do
		if x > s.x0 and x < s.x1 and z > s.z0 and z < s.z1 then return s end
	end
end

-- reserved capsules (segments with radius) that buildings must avoid
M.RESERVE = {
	-- elevated railway (N-S)
	{ax = -240, az = -5900, bx = -240, bz = 3300, r = 26, maxH = 0},
}
-- expressway ring corner curves (radius 300) + bridge spur, buildings near them capped
do
	local R = 300
	for _, sx in ipairs({-1, 1}) do
		for _, sz in ipairs({-1, 1}) do
			local cx, cz = sx * (2400 - R), sz * (2400 - R)
			for k = 0, 5 do
				local a0, a1 = k / 6 * math.pi / 2, (k + 1) / 6 * math.pi / 2
				table.insert(M.RESERVE, {
					ax = cx + sx * R * math.cos(a0), az = cz + sz * R * math.sin(a0),
					bx = cx + sx * R * math.cos(a1), bz = cz + sz * R * math.sin(a1),
					r = 48, maxH = 0,
				})
			end
		end
	end
end

local function segDist(px, pz, ax, az, bx, bz)
	local dx, dz = bx - ax, bz - az
	local l2 = dx * dx + dz * dz
	local t = l2 > 0 and math.clamp(((px - ax) * dx + (pz - az) * dz) / l2, 0, 1) or 0
	local qx, qz = ax + t * dx - px, az + t * dz - pz
	return math.sqrt(qx * qx + qz * qz)
end
M.segDist = segDist

-- returns false if rect collides with a reservation
M.RESERVE_RECT = {
	{x0 = -470, z0 = -470, x1 = -40, z1 = -40},  -- Shibuya station
	{x0 = 50, z0 = -230, x1 = 230, z1 = -50},     -- crossing NE corner
	{x0 = -230, z0 = 50, x1 = -50, z1 = 230},     -- crossing SW corner
	{x0 = 50, z0 = 50, x1 = 230, z1 = 230},       -- crossing SE corner
}
function M.rectFree(x0, z0, x1, z1)
	for _, q in ipairs(M.RESERVE_RECT) do
		if x0 < q.x1 and x1 > q.x0 and z0 < q.z1 and z1 > q.z0 then return false end
	end
	local cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
	local hd = math.sqrt((x1 - x0) ^ 2 + (z1 - z0) ^ 2) / 2
	for _, r in ipairs(M.RESERVE) do
		if segDist(cx, cz, r.ax, r.az, r.bx, r.bz) < r.r + hd then
			-- finer test: sample rect corners + center
			local hit = false
			for _, p in ipairs({{x0, z0}, {x1, z0}, {x0, z1}, {x1, z1}, {cx, cz}, {cx, z0}, {cx, z1}, {x0, cz}, {x1, cz}}) do
				if segDist(p[1], p[2], r.ax, r.az, r.bx, r.bz) < r.r then hit = true break end
			end
			if not hit then
				-- segment passing through the rect
				local mx, mz = (r.ax + r.bx) / 2, (r.az + r.bz) / 2
				if (mx > x0 and mx < x1 and mz > z0 and mz < z1) or (r.ax > x0 and r.ax < x1 and r.az > z0 and r.az < z1) then hit = true end
			end
			if hit then return false end
		end
	end
	return true
end

function M.rng(a, b, c)
	return Random.new((a or 0) * 1000003 + (b or 0) * 10007 + (c or 0) * 101 + 20261201)
end
function M.pick(r, t) return t[r:NextInteger(1, #t)] end

function M.folder(parent, name)
	local f = parent:FindFirstChild(name)
	if not f then
		f = Instance.new("Folder")
		f.Name = name
		f.Parent = parent
	end
	return f
end
function M.model(parent, name)
	local f = Instance.new("Model")
	f.Name = name
	f.Parent = parent
	return f
end
function M.root()
	return M.folder(workspace, "Map")
end

function M.part(parent, size, cf, color, mat, opts, cls)
	local p = Instance.new(cls or "Part")
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = mat or Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanTouch = false
	if opts then for k, v in pairs(opts) do p[k] = v end end
	p.Parent = parent
	return p
end

-- axis-aligned box by bounds
function M.box(parent, x0, y0, z0, x1, y1, z1, color, mat, opts)
	if x1 < x0 then x0, x1 = x1, x0 end
	if y1 < y0 then y0, y1 = y1, y0 end
	if z1 < z0 then z0, z1 = z1, z0 end
	return M.part(parent, V3(x1 - x0, y1 - y0, z1 - z0), CF((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2), color, mat, opts)
end

-- large axis-aligned slab, split into <=2000 pieces
function M.bigBox(parent, x0, y0, z0, x1, y1, z1, color, mat, opts)
	local S = 2000
	local nx, nz = math.ceil((x1 - x0) / S), math.ceil((z1 - z0) / S)
	for i = 0, nx - 1 do
		for j = 0, nz - 1 do
			local a0 = x0 + (x1 - x0) * i / nx
			local a1 = x0 + (x1 - x0) * (i + 1) / nx
			local b0 = z0 + (z1 - z0) * j / nz
			local b1 = z0 + (z1 - z0) * (j + 1) / nz
			M.box(parent, a0, y0, b0, a1, y1, b1, color, mat, opts)
		end
	end
end

-- oriented strip from p0 to p1 (Vector3s at the TOP surface centre line)
function M.strip(parent, p0, p1, width, thick, color, mat, opts)
	local d = p1 - p0
	local len = d.Magnitude
	local mid = (p0 + p1) / 2
	local look = CFrame.lookAt(mid, p1)
	local cf = look * CF(0, -thick / 2, 0)
	return M.part(parent, V3(width, thick, len), cf, color, mat, opts)
end

-- vertical cylinder
function M.cyl(parent, x, y0, z, y1, dia, color, mat, opts)
	local h = y1 - y0
	return M.part(parent, V3(h, dia, dia), CF(x, (y0 + y1) / 2, z) * CFrame.Angles(0, 0, math.pi / 2), color, mat, opts, nil)
end
function M.cylPart(parent, x, y0, z, y1, dia, color, mat, opts)
	local p = M.cyl(parent, x, y0, z, y1, dia, color, mat, opts)
	p.Shape = Enum.PartType.Cylinder
	return p
end
function M.ball(parent, pos, dia, color, mat, opts)
	local p = M.part(parent, V3(dia, dia, dia), CF(pos), color, mat, opts)
	p.Shape = Enum.PartType.Ball
	return p
end

-- Gable roof made of 2 wedges over rect, ridge along the longer axis
function M.gableRoof(parent, x0, z0, x1, z1, y, h, color, mat, opts)
	local w, d = x1 - x0, z1 - z0
	local cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
	if w >= d then
		-- ridge along X: wedges slope toward +z and -z
		M.part(parent, V3(w, h, d / 2), CF(cx, y + h / 2, cz + d / 4) * CFrame.Angles(0, 0, 0), color, mat, opts, "WedgePart")
		M.part(parent, V3(w, h, d / 2), CF(cx, y + h / 2, cz - d / 4) * CFrame.Angles(0, math.pi, 0), color, mat, opts, "WedgePart")
	else
		M.part(parent, V3(d, h, w / 2), CF(cx + w / 4, y + h / 2, cz) * CFrame.Angles(0, math.pi / 2, 0), color, mat, opts, "WedgePart")
		M.part(parent, V3(d, h, w / 2), CF(cx - w / 4, y + h / 2, cz) * CFrame.Angles(0, -math.pi / 2, 0), color, mat, opts, "WedgePart")
	end
end

-- Japanese sign texts
M.SIGNS = {
	"ラーメン", "寿司", "居酒屋", "カラオケ", "焼肉", "薬", "ホテル", "喫茶店", "牛丼", "うどん", "そば",
	"天ぷら", "酒場", "電気", "カメラ", "書店", "歯科", "美容室", "24時間", "営業中", "焼鳥", "餃子",
	"中華", "定食", "和食", "古着", "楽器", "時計", "眼鏡", "診療所", "不動産", "ゲーム", "漫画",
	"居酒屋 一番", "らーめん 龍", "すし 匠", "焼肉 炎", "バー", "スナック", "麻雀", "ビデオ", "銭湯",
	"花屋", "パン屋", "珈琲", "宝石", "靴", "鞄", "家具", "質屋", "英会話", "塾", "整体", "占い",
}
M.BIGTEXT = {"東京", "渋谷", "新宿", "銀座", "夜", "走り屋", "ドリフト", "ネオン", "未来", "夢", "桜", "光"}
M.NEON = {
	Color3.fromRGB(255, 40, 90), Color3.fromRGB(255, 120, 0), Color3.fromRGB(0, 200, 255),
	Color3.fromRGB(180, 60, 255), Color3.fromRGB(255, 220, 40), Color3.fromRGB(40, 255, 140),
	Color3.fromRGB(255, 60, 200), Color3.fromRGB(80, 120, 255), Color3.fromRGB(255, 255, 255),
}
M.LIGHTBOX = {
	{bg = Color3.fromRGB(255, 250, 235), fg = Color3.fromRGB(200, 20, 30)},
	{bg = Color3.fromRGB(255, 235, 60), fg = Color3.fromRGB(20, 20, 20)},
	{bg = Color3.fromRGB(220, 30, 40), fg = Color3.fromRGB(255, 255, 255)},
	{bg = Color3.fromRGB(20, 60, 160), fg = Color3.fromRGB(255, 255, 255)},
	{bg = Color3.fromRGB(255, 255, 255), fg = Color3.fromRGB(20, 40, 120)},
	{bg = Color3.fromRGB(30, 30, 30), fg = Color3.fromRGB(255, 200, 40)},
	{bg = Color3.fromRGB(0, 140, 90), fg = Color3.fromRGB(255, 255, 255)},
	{bg = Color3.fromRGB(255, 120, 20), fg = Color3.fromRGB(255, 255, 255)},
}

local function chars(s)
	local t = {}
	for _, c in utf8.codes(s) do table.insert(t, utf8.char(c)) end
	return t
end
M.chars = chars

-- A sign panel. cf: centre, LookVector = direction the text faces.
-- style: "lightbox" (bright panel, dark text) or "neon" (dark panel, glowing text)
function M.sign(parent, cf, w, h, text, style, colorA, colorB, vertical, depth)
	depth = depth or 0.8
	local p = M.part(parent, Vector3.new(w, h, depth), cf, Color3.fromRGB(18, 18, 22), Enum.Material.SmoothPlastic, M.DECO)
	local g = Instance.new("SurfaceGui")
	g.Face = Enum.NormalId.Front
	g.LightInfluence = 0
	g.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	g.PixelsPerStud = math.clamp(120 / math.min(w, h), 1.2, 20)
	g.MaxDistance = 300 -- (signs further away are not drawn: they cost a draw call or three each)
	local fr = Instance.new("Frame")
	fr.Size = UDim2.fromScale(1, 1)
	fr.BorderSizePixel = 0
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Size = UDim2.fromScale(0.86, 0.86)
	t.Position = UDim2.fromScale(0.07, 0.07)
	t.TextScaled = true
	t.Font = Enum.Font.GothamBlack
	t.Text = vertical and table.concat(chars(text), "\n") or text
	t.LineHeight = vertical and 0.85 or 1
	if style == "neon" then
		g.Brightness = 2.2
		fr.BackgroundColor3 = Color3.fromRGB(12, 12, 16)
		t.TextColor3 = colorA
		local st = Instance.new("UIStroke")
		st.Color = colorA
		st.Thickness = 4
		st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		st.Parent = fr
	else
		g.Brightness = 1.25
		fr.BackgroundColor3 = colorA
		t.TextColor3 = colorB
	end
	t.Parent = fr
	fr.Parent = g
	g.Parent = p
	return p
end

return M
