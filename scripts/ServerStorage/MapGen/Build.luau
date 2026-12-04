local M = require(game.ServerStorage.MapGen.Lib:Clone())
local C, Mat = M.C, M.Mat
local V3, CF = Vector3.new, CFrame.new
local B = {}
B.M = M

local DARKGLASS = {C(26, 32, 42), C(20, 26, 34), C(34, 44, 56), C(30, 38, 48), C(24, 36, 40)}
local LIT = {C(72, 60, 42), C(80, 70, 52), C(54, 60, 68), C(68, 64, 58), C(62, 50, 34), C(48, 54, 64), C(84, 74, 56), C(60, 60, 58)}
local WALL = {
	{C(165, 160, 152), Mat.Concrete}, {C(120, 120, 120), Mat.Concrete}, {C(185, 172, 150), Mat.CeramicTiles},
	{C(130, 100, 80), Mat.CeramicTiles}, {C(205, 205, 200), Mat.Plaster}, {C(95, 95, 100), Mat.Concrete},
	{C(150, 135, 115), Mat.Brick}, {C(175, 175, 170), Mat.Marble}, {C(70, 72, 78), Mat.Slate},
	{C(200, 190, 170), Mat.Plaster}, {C(110, 85, 70), Mat.Brick}, {C(140, 145, 150), Mat.Metal},
}
B.WALL = WALL
local SOLID = M.SOLID
local DECO = M.DECO

local function litCol(r) return LIT[r:NextInteger(1, #LIT)] end

-- window core split into lit / dark chunks by floors
function B.core(par, r, x0, z0, x1, z1, y0, y1, litProb, fh, cmin, cmax)
	local y = y0
	while y < y1 - 0.01 do
		local yy = math.min(y1, y + r:NextInteger(cmin or 1, cmax or 4) * fh)
		if y1 - yy < fh * 0.5 then yy = y1 end
		if r:NextNumber() < litProb then
			M.box(par, x0, y, z0, x1, yy, z1, litCol(r), Mat.Neon, SOLID)
		else
			local p = M.box(par, x0, y, z0, x1, yy, z1, M.pick(r, DARKGLASS), Mat.Glass, SOLID)
			p.Reflectance = 0.12
		end
		y = yy
	end
end

function B.bands(par, x0, z0, x1, z1, y0, y1, fh, bh, e, col, mat)
	local y = y0
	while y < y1 - 0.5 do
		M.box(par, x0 - e, y, z0 - e, x1 + e, math.min(y + bh, y1), z1 + e, col, mat, SOLID)
		y += fh
	end
end

function B.fins(par, x0, z0, x1, z1, y0, y1, sp, fw, e, col, mat)
	local nx = math.max(1, math.floor((x1 - x0) / sp))
	for k = 1, nx - 1 do
		local x = x0 + (x1 - x0) * k / nx
		M.box(par, x - fw / 2, y0, z0 - e, x + fw / 2, y1, z1 + e, col, mat, DECO)
	end
	local nz = math.max(1, math.floor((z1 - z0) / sp))
	for k = 1, nz - 1 do
		local z = z0 + (z1 - z0) * k / nz
		M.box(par, x0 - e, y0, z - fw / 2, x1 + e, y1, z + fw / 2, col, mat, DECO)
	end
end

-- face helpers: f = {x,z} unit outward
local function faceInfo(x0, z0, x1, z1, f)
	local cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
	if f[1] == 1 then return V3(x1, 0, cz), V3(0, 0, -1), z1 - z0
	elseif f[1] == -1 then return V3(x0, 0, cz), V3(0, 0, 1), z1 - z0
	elseif f[2] == 1 then return V3(cx, 0, z1), V3(1, 0, 0), x1 - x0
	else return V3(cx, 0, z0), V3(-1, 0, 0), x1 - x0 end
end
B.faceInfo = faceInfo

local function faceCF(pos, f)
	local fv = V3(f[1], 0, f[2])
	return CFrame.lookAt(pos, pos + fv)
end

-- part flush on a face: offset along face tangent u, height y0..y1, width w, sticking out by d
function B.facePanel(par, x0, z0, x1, z1, f, u, w, y0, y1, d, col, mat, opts)
	local c, t = faceInfo(x0, z0, x1, z1, f)
	local fv = V3(f[1], 0, f[2])
	local pos = c + t * u + fv * (d / 2) + V3(0, (y0 + y1) / 2, 0)
	return M.part(par, V3(w, y1 - y0, d), faceCF(pos, f), col, mat, opts or DECO)
end

function B.faceSign(par, x0, z0, x1, z1, f, u, w, y0, y1, text, r, vertical)
	local c, t = faceInfo(x0, z0, x1, z1, f)
	local fv = V3(f[1], 0, f[2])
	local pos = c + t * u + fv * 0.6 + V3(0, (y0 + y1) / 2, 0)
	if r:NextNumber() < 0.6 then
		local lb = M.LIGHTBOX[r:NextInteger(1, #M.LIGHTBOX)]
		return M.sign(par, faceCF(pos, f), w, y1 - y0, text, "lightbox", lb.bg, lb.fg, vertical)
	else
		return M.sign(par, faceCF(pos, f), w, y1 - y0, text, "neon", M.NEON[r:NextInteger(1, #M.NEON)], nil, vertical)
	end
end

-- vertical blade sign sticking out from the facade, readable along the street (both sides)
function B.bladeSign(par, x0, z0, x1, z1, f, u, y0, y1, text, r)
	local c, t = faceInfo(x0, z0, x1, z1, f)
	local fv = V3(f[1], 0, f[2])
	local w = 6
	local pos = c + t * u + fv * (w / 2 + 0.5) + V3(0, (y0 + y1) / 2, 0)
	local cf = CFrame.lookAt(pos, pos + t)
	local s
	if r:NextNumber() < 0.55 then
		local lb = M.LIGHTBOX[r:NextInteger(1, #M.LIGHTBOX)]
		s = M.sign(par, cf, w, y1 - y0, text, "lightbox", lb.bg, lb.fg, true, 1.2)
	else
		s = M.sign(par, cf, w, y1 - y0, text, "neon", M.NEON[r:NextInteger(1, #M.NEON)], nil, true, 1.2)
	end
	local g = s:FindFirstChildOfClass("SurfaceGui"):Clone()
	g.Face = Enum.NormalId.Back
	g.Parent = s
	return s
end

local function roofStuff(par, r, x0, z0, x1, z1, y)
	local w, d = x1 - x0, z1 - z0
	-- parapet cap
	M.box(par, x0 - 0.5, y, z0 - 0.5, x1 + 0.5, y + 1.5, z1 + 0.5, C(110, 110, 108), Mat.Concrete, SOLID)
	local n = r:NextInteger(1, 3)
	for k = 1, n do
		local bw, bd = r:NextNumber(4, math.max(5, w * 0.35)), r:NextNumber(4, math.max(5, d * 0.35))
		local bx, bz = r:NextNumber(x0 + 2, math.max(x0 + 3, x1 - bw - 2)), r:NextNumber(z0 + 2, math.max(z0 + 3, z1 - bd - 2))
		M.box(par, bx, y + 1.5, bz, bx + bw, y + 1.5 + r:NextNumber(3, 9), bz + bd, C(140, 140, 138), Mat.Metal, DECO)
	end
	if r:NextNumber() < 0.3 and w > 16 and d > 16 then
		-- water tank
		local p = M.cylPart(par, x0 + 8, y + 1.5, z0 + 8, y + 9, 7, C(170, 170, 165), Mat.Metal, DECO)
	end
end

------------------------------------------------------------------ styles
-- f = outward front direction; H total height; y0 base
function B.glassTower(par, r, x0, z0, x1, z1, H, y0, f, opt)
	opt = opt or {}
	local w, d = x1 - x0, z1 - z0
	local podH = 0
	if w > 90 and d > 90 and r:NextNumber() < 0.8 then
		podH = r:NextInteger(3, 5) * 12
		local wc = WALL[r:NextInteger(1, #WALL)]
		M.box(par, x0, y0, z0, x1, y0 + podH, z1, wc[1], wc[2], SOLID)
		-- lit lobby on all sides
		M.box(par, x0 - 0.3, y0, z0 - 0.3, x1 + 0.3, y0 + 14, z1 + 0.3, C(62, 58, 50), Mat.Neon, DECO)
		M.box(par, x0 - 1, y0 + 14, z0 - 1, x1 + 1, y0 + 16, z1 + 1, wc[1], wc[2], DECO)
		local inset = r:NextNumber(10, math.min(w, d) * 0.2)
		x0, z0, x1, z1 = x0 + inset, z0 + inset, x1 - inset, z1 - inset
		w, d = x1 - x0, z1 - z0
	end
	local tiers = (H > 350 and r:NextNumber() < 0.6) and r:NextInteger(2, 3) or 1
	local y = y0 + podH
	local frame = r:NextNumber() < 0.5 and C(190, 195, 200) or C(80, 85, 92)
	local fmat = r:NextNumber() < 0.5 and Mat.Metal or Mat.Concrete
	local fh = 12
	local bandEvery = H > 400 and 24 or 12
	local finSp = r:NextNumber(9, 16)
	local litP = opt.lit or r:NextNumber(0.2, 0.42)
	for t = 1, tiers do
		local top = (t == tiers) and (y0 + H) or (y + (y0 + H - y) * r:NextNumber(0.45, 0.65))
		top = y + math.max(fh, math.floor((top - y) / fh) * fh)
		B.core(par, r, x0, z0, x1, z1, y, top, litP, fh, 2, 6)
		B.bands(par, x0, z0, x1, z1, y, top, bandEvery, 1.6, 0.5, frame, fmat)
		B.fins(par, x0, z0, x1, z1, y, top, finSp, 0.9, 0.4, frame, fmat)
		-- corner columns
		for _, cx in ipairs({x0, x1}) do
			for _, cz in ipairs({z0, z1}) do
				M.box(par, cx - 1.2, y, cz - 1.2, cx + 1.2, top, cz + 1.2, frame, fmat, DECO)
			end
		end
		y = top
		if t < tiers then
			local s = math.min(w, d) * r:NextNumber(0.1, 0.18)
			M.box(par, x0 - 0.5, y, z0 - 0.5, x1 + 0.5, y + 2, z1 + 0.5, frame, fmat, SOLID)
			x0, z0, x1, z1 = x0 + s, z0 + s, x1 - s, z1 - s
			w, d = x1 - x0, z1 - z0
		end
	end
	-- crown
	local crown = r:NextInteger(1, 4)
	if crown == 1 then
		M.box(par, x0 + 3, y, z0 + 3, x1 - 3, y + 14, z1 - 3, C(60, 62, 66), Mat.Metal, SOLID)
		M.box(par, x0 - 0.6, y + 12, z0 - 0.6, x1 + 0.6, y + 13, z1 + 0.6, M.NEON[r:NextInteger(1, #M.NEON)], Mat.Neon, DECO)
	elseif crown == 2 then
		-- helipad
		M.box(par, x0 - 0.5, y, z0 - 0.5, x1 + 0.5, y + 2, z1 + 0.5, C(70, 70, 70), Mat.Concrete, SOLID)
		M.cylPart(par, (x0 + x1) / 2, y + 2, (z0 + z1) / 2, y + 2.2, math.min(w, d) * 0.6, C(220, 220, 220), Mat.SmoothPlastic, DECO)
	else
		roofStuff(par, r, x0, z0, x1, z1, y)
	end
	if H > 250 then
		-- aviation lights + antenna
		for _, cx in ipairs({x0 + 1, x1 - 1}) do
			for _, cz in ipairs({z0 + 1, z1 - 1}) do
				M.ball(par, V3(cx, y + 3, cz), 1.6, C(255, 20, 20), Mat.Neon, DECO)
			end
		end
		if r:NextNumber() < 0.5 then
			M.box(par, (x0 + x1) / 2 - 0.5, y, (z0 + z1) / 2 - 0.5, (x0 + x1) / 2 + 0.5, y + r:NextNumber(30, 80), (z0 + z1) / 2 + 0.5, C(180, 180, 180), Mat.Metal, DECO)
		end
	end
	if opt.bigSign then
		local text = M.BIGTEXT[r:NextInteger(1, #M.BIGTEXT)]
		local c, tv, fw = faceInfo(x0, z0, x1, z1, f)
		B.faceSign(par, x0, z0, x1, z1, f, 0, math.min(fw * 0.7, 60), y - 30, y - 6, text, r, false)
	end
end

-- Shibuya / Shinjuku style mixed-use building with storefront + stacked signs
function B.midrise(par, r, x0, z0, x1, z1, H, y0, f, opt)
	opt = opt or {}
	local w, d = x1 - x0, z1 - z0
	local wc = WALL[r:NextInteger(1, #WALL)]
	local fh = 12
	local gH = 13
	-- ground floor body
	M.box(par, x0, y0, z0, x1, y0 + gH, z1, wc[1], wc[2], SOLID)
	local c, t, fw = faceInfo(x0, z0, x1, z1, f)
	-- shopfront glow + fascia sign
	B.facePanel(par, x0, z0, x1, z1, f, 0, fw * 0.86, y0, y0 + 9, 0.3, M.pick(r, {C(125, 115, 94), C(104, 114, 124), C(132, 120, 100)}), Mat.Neon)
	B.faceSign(par, x0, z0, x1, z1, f, 0, fw * 0.8, y0 + 9.5, y0 + 12.5, M.pick(r, M.SIGNS), r, false)
	-- awning sometimes
	if r:NextNumber() < 0.35 then
		B.facePanel(par, x0, z0, x1, z1, f, 0, fw * 0.9, y0 + 8.6, y0 + 9.4, 4, M.NEON[r:NextInteger(1, #M.NEON)]:Lerp(C(40, 40, 40), 0.5), Mat.Fabric)
	end
	-- upper floors
	local style = opt.cheap and 1 or r:NextInteger(1, 3)
	local yb = y0 + gH
	local top = y0 + H
	if style == 1 then
		-- ribbon windows: core + thick wall bands
		B.core(par, r, x0 + 0.3, z0 + 0.3, x1 - 0.3, z1 - 0.3, yb, top, opt.lit or 0.32, fh, 1, 3)
		B.bands(par, x0, z0, x1, z1, yb, top, fh, fh * 0.5, 0, wc[1], wc[2])
	elseif style == 2 then
		-- punched windows: core + bands + fins in wall material
		B.core(par, r, x0 + 0.3, z0 + 0.3, x1 - 0.3, z1 - 0.3, yb, top, opt.lit or 0.3, fh, 1, 3)
		B.bands(par, x0, z0, x1, z1, yb, top, fh, fh * 0.45, 0, wc[1], wc[2])
		B.fins(par, x0, z0, x1, z1, yb, top, r:NextNumber(7, 11), 2.4, 0, wc[1], wc[2])
	else
		-- glass curtain facade, light frame
		B.core(par, r, x0 + 0.3, z0 + 0.3, x1 - 0.3, z1 - 0.3, yb, top, opt.lit or 0.36, fh, 1, 4)
		B.bands(par, x0, z0, x1, z1, yb, top, fh, 1.2, 0.3, C(200, 200, 200), Mat.Metal)
		B.fins(par, x0, z0, x1, z1, yb, top, r:NextNumber(6, 10), 0.6, 0.3, C(200, 200, 200), Mat.Metal)
	end
	-- stacked floor signs on the front ("zakkyo" building)
	local floors = math.floor((top - yb) / fh)
	if opt.signs ~= false and fw > 14 and r:NextNumber() < (opt.signP or 0.7) then
		local u = (r:NextNumber() < 0.5 and -1 or 1) * (fw / 2 - 5)
		for k = 0, math.min(floors - 1, 9) do
			if r:NextNumber() < 0.75 then
				B.faceSign(par, x0, z0, x1, z1, f, u, 8, yb + k * fh + 2, yb + k * fh + 9, M.pick(r, M.SIGNS), r, false)
			end
		end
	end
	-- blade sign
	if opt.blade ~= false and H > 30 and r:NextNumber() < (opt.bladeP or 0.6) then
		local side = (r:NextNumber() < 0.5 and -1 or 1)
		local len = math.min(H - gH - 4, r:NextNumber(24, 60))
		B.bladeSign(par, x0, z0, x1, z1, f, side * (fw / 2 - 3), yb + 2, yb + 2 + len, M.pick(r, M.SIGNS), r)
	end
	roofStuff(par, r, x0, z0, x1, z1, top)
	-- rooftop billboard
	if opt.billboard and r:NextNumber() < opt.billboard and fw > 24 then
		local bw = math.min(fw * 0.9, 50)
		local bh = bw * 0.4
		local cc = c + V3(0, top + 6 + bh / 2, 0) - V3(f[1], 0, f[2]) * 3
		local cfb = CFrame.lookAt(cc, cc + V3(f[1], 0, f[2]))
		local lb = M.LIGHTBOX[r:NextInteger(1, #M.LIGHTBOX)]
		M.sign(par, cfb, bw, bh, M.pick(r, M.BIGTEXT), "lightbox", lb.bg, lb.fg, false, 1.5)
		for _, s in ipairs({-1, 1}) do
			local lp = c + t * (s * bw * 0.35) - V3(f[1], 0, f[2]) * 4
			M.box(par, lp.X - 0.6, top, lp.Z - 0.6, lp.X + 0.6, top + 6, lp.Z + 0.6, C(60, 60, 60), Mat.Metal, DECO)
		end
	end
end

-- small 2-3 storey izakaya / shop with lanterns
function B.izakaya(par, r, x0, z0, x1, z1, H, y0, f)
	local wood = r:NextNumber() < 0.5
	local wc = wood and {C(90, 60, 40), Mat.Wood} or WALL[r:NextInteger(1, #WALL)]
	M.box(par, x0, y0, z0, x1, y0 + H, z1, wc[1], wc[2], SOLID)
	local c, t, fw = faceInfo(x0, z0, x1, z1, f)
	B.facePanel(par, x0, z0, x1, z1, f, 0, fw * 0.8, y0, y0 + 8, 0.3, C(170, 115, 55), Mat.Neon)
	-- noren curtain
	B.facePanel(par, x0, z0, x1, z1, f, 0, fw * 0.5, y0 + 6, y0 + 8.5, 0.6, M.pick(r, {C(30, 40, 90), C(140, 20, 20), C(30, 30, 30)}), Mat.Fabric)
	B.faceSign(par, x0, z0, x1, z1, f, 0, fw * 0.75, y0 + 9, y0 + 13, M.pick(r, {"居酒屋", "焼鳥", "らーめん", "おでん", "酒", "炉端焼", "立ち飲み", "串カツ"}), r, false)
	-- red lanterns
	local fv = V3(f[1], 0, f[2])
	for _, s in ipairs({-1, 1}) do
		local p = c + t * (s * fw * 0.42) + fv * 2 + V3(0, y0 + 9, 0)
		local l = M.part(par, V3(2.4, 3.2, 2.4), CF(p), C(255, 40, 30), Mat.Neon, DECO)
		l.Shape = Enum.PartType.Ball
		l.Size = V3(2.6, 2.6, 2.6)
	end
	-- upper window strip
	if H > 16 then
		B.facePanel(par, x0, z0, x1, z1, f, 0, fw * 0.7, y0 + 15, y0 + 19, 0.2, r:NextNumber() < 0.5 and litCol(r) or C(30, 30, 35), Mat.Neon)
	end
	-- simple roof
	if r:NextNumber() < 0.6 then
		M.gableRoof(par, x0 - 1, z0 - 1, x1 + 1, z1 + 1, y0 + H, math.min(x1 - x0, z1 - z0) * 0.25, C(50, 52, 58), Mat.ClayRoofTiles, SOLID)
	else
		roofStuff(par, r, x0, z0, x1, z1, y0 + H)
	end
end

-- apartment block (mansion) with balconies on the front
function B.apartment(par, r, x0, z0, x1, z1, H, y0, f)
	local wc = M.pick(r, {{C(220, 215, 205), Mat.Plaster}, {C(200, 190, 170), Mat.CeramicTiles}, {C(170, 160, 150), Mat.CeramicTiles}, {C(185, 185, 180), Mat.Concrete}, {C(150, 110, 90), Mat.Brick}})
	M.box(par, x0, y0, z0, x1, y0 + H, z1, wc[1], wc[2], SOLID)
	local c, t, fw = faceInfo(x0, z0, x1, z1, f)
	local fh = 11
	local y = y0 + 4
	local n = 0
	while y + fh <= y0 + H - 2 do
		-- window strip
		local lit = r:NextNumber() < 0.45
		B.facePanel(par, x0, z0, x1, z1, f, 0, fw * 0.9, y + 1, y + 8, 0.2, lit and litCol(r) or M.pick(r, DARKGLASS), lit and Mat.Neon or Mat.Glass)
		local fv = V3(f[1], 0, f[2])
		local cc = c + fv * 2.5 + V3(0, y + 2.6, 0)
		M.part(par, V3(fw * 0.96, 3.6, 0.4), CFrame.lookAt(cc, cc + fv), M.pick(r, {C(80, 85, 90), C(200, 200, 200), C(120, 140, 150)}), Mat.Metal, DECO).Transparency = 0.15
		y += fh
		n += 1
	end
	-- side windows (lit columns)
	local others = {{-f[2], f[1]}, {f[2], -f[1]}}
	for _, of in ipairs(others) do
		if r:NextNumber() < 0.6 then
			local _, _, ow = faceInfo(x0, z0, x1, z1, of)
			B.facePanel(par, x0, z0, x1, z1, of, r:NextNumber(-ow * 0.3, ow * 0.3), 3, y0 + 4, y0 + H - 4, 0.2, M.pick(r, DARKGLASS), Mat.Glass)
		end
	end
	roofStuff(par, r, x0, z0, x1, z1, y0 + H)
end

-- detached house
local ROOFC = {C(45, 50, 60), C(60, 45, 40), C(70, 72, 78), C(40, 60, 80), C(95, 60, 45), C(55, 55, 55)}
local HOUSEC = {C(225, 220, 205), C(200, 195, 180), C(180, 175, 165), C(215, 205, 185), C(160, 150, 140), C(140, 130, 115), C(235, 230, 225), C(190, 200, 205)}
function B.house(par, r, x0, z0, x1, z1, H, y0, f)
	local col = M.pick(r, HOUSEC)
	local mat = r:NextNumber() < 0.75 and Mat.Plaster or Mat.WoodPlanks
	M.box(par, x0, y0, z0, x1, y0 + H, z1, col, mat, SOLID)
	local c, t, fw = faceInfo(x0, z0, x1, z1, f)
	-- window(s)
	local lit = r:NextNumber() < 0.55
	B.facePanel(par, x0, z0, x1, z1, f, r:NextNumber(-fw * 0.2, fw * 0.2), math.min(fw * 0.4, 9), y0 + H * 0.55, y0 + H * 0.55 + 5, 0.2, lit and C(110, 82, 45) or C(30, 34, 40), lit and Mat.Neon or Mat.Glass)
	local roofT = r:NextNumber()
	if roofT < 0.7 then
		M.gableRoof(par, x0 - 1.5, z0 - 1.5, x1 + 1.5, z1 + 1.5, y0 + H, math.min(x1 - x0, z1 - z0) * r:NextNumber(0.22, 0.32), M.pick(r, ROOFC), Mat.ClayRoofTiles, SOLID)
	else
		M.box(par, x0 - 0.3, y0 + H, z0 - 0.3, x1 + 0.3, y0 + H + 1.2, z1 + 0.3, col:Lerp(C(0, 0, 0), 0.2), Mat.Concrete, SOLID)
	end
	-- front block wall
	if r:NextNumber() < 0.2 then
		local fv = V3(f[1], 0, f[2])
		local cc = c + fv * 2.5 + V3(0, y0 + 2, 0)
		M.part(par, V3(fw, 4, 0.8), CFrame.lookAt(cc, cc + fv), C(150, 148, 140), Mat.Concrete, SOLID)
	end
end

function B.warehouse(par, r, x0, z0, x1, z1, H, y0, f)
	local col = M.pick(r, {C(150, 160, 170), C(190, 190, 185), C(110, 130, 150), C(170, 150, 120), C(120, 140, 120)})
	M.box(par, x0, y0, z0, x1, y0 + H, z1, col, Mat.CorrodedMetal, SOLID)
	M.gableRoof(par, x0 - 1, z0 - 1, x1 + 1, z1 + 1, y0 + H, math.min(x1 - x0, z1 - z0) * 0.12, col:Lerp(C(0, 0, 0), 0.3), Mat.Metal, SOLID)
	local c, t, fw = faceInfo(x0, z0, x1, z1, f)
	local nd = math.max(1, math.floor(fw / 30))
	for k = 1, nd do
		local u = -fw / 2 + fw * (k - 0.5) / nd
		B.facePanel(par, x0, z0, x1, z1, f, u, 16, y0, y0 + 18, 0.3, C(80, 85, 90), Mat.DiamondPlate)
		B.facePanel(par, x0, z0, x1, z1, f, u, 4, y0 + 19, y0 + 20, 0.6, C(255, 230, 170), Mat.Neon)
	end
	-- company stripe
	B.facePanel(par, x0, z0, x1, z1, f, 0, fw, y0 + H - 6, y0 + H - 3, 0.2, M.pick(r, {C(30, 60, 140), C(170, 30, 30), C(30, 120, 60), C(220, 160, 30)}), Mat.SmoothPlastic)
end

return B
