-- Hills: NE hill district (x 2908..5732, z -5732..-2908): winding streets climbing a big hill,
-- houses on terraces, a summit lookout. Deterministic; edit-time only. Built via Hills.* steps.
local Hl = {}
local M = require(script.Parent.Lib)
local V3, CF = Vector3.new, CFrame.new
local C, Mat = Color3.fromRGB, Enum.Material

Hl.X0, Hl.X1, Hl.Z0, Hl.Z1 = 2908, 5732, -5732, -2908
Hl.W = 28
Hl.GRADE = 0.12
Hl.SUMMIT = V3(4450, 0, -4450)
Hl.PLAZA_R = 62

local function ss(a, b, x)
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end
Hl.ss = ss

function Hl.edge(x, z)
	return math.min(x - Hl.X0, Hl.X1 - x, z - Hl.Z0, Hl.Z1 - z)
end

-- natural hill shape (before roads / pads are cut in)
function Hl.base(x, z)
	local e = Hl.edge(x, z)
	if e <= 0 then return 0.8 end
	local h = 165 * math.exp(-((x - 4450) ^ 2 + (z + 4450) ^ 2) / (2 * 720 ^ 2))
		+ 85 * math.exp(-((x - 3500) ^ 2 + (z + 5100) ^ 2) / (2 * 420 ^ 2))
		+ 70 * math.exp(-((x - 5250) ^ 2 + (z + 3500) ^ 2) / (2 * 380 ^ 2))
		+ 40 * math.exp(-((x - 3400) ^ 2 + (z + 3500) ^ 2) / (2 * 300 ^ 2))
	local n = math.noise(x / 380, z / 380, 4.2) * 30 + math.noise(x / 120, z / 120, 9.1) * 7
	h = math.max(h + n * ss(0, 300, e), 0)
	return 0.8 + h * ss(0, 420, e)
end

-- road network (control points x,z); endpoints on the zone edge meet the city grid at y=0,
-- other endpoints join an earlier road / the summit
Hl.ROADS = {
	{"A", {{2880,-3840},{3000,-3840},{3180,-3800},{3380,-3700},{3560,-3740},{3680,-3900},{3640,-4100},{3500,-4220},{3540,-4400},{3720,-4480},{3900,-4380},{4000,-4200},{4180,-4120},{4380,-4180},{4460,-4330},{4450,-4450}}},
	{"B", {{4450,-4450},{4600,-4560},{4800,-4520},{4920,-4340},{4880,-4140},{5040,-3980},{5240,-3960},{5360,-3800},{5260,-3600},{5040,-3540},{4860,-3420},{4780,-3220},{4800,-3040},{4800,-2880}}},
	{"C", {{4450,-4450},{4380,-4620},{4520,-4800},{4460,-5000},{4240,-5060},{4100,-4920},{3920,-4960},{3880,-5160},{4020,-5340},{3900,-5520},{3840,-5640},{3840,-5760}}},
	{"D", {{4920,-4340},{5100,-4440},{5260,-4620},{5200,-4860},{5360,-5060},{5300,-5300},{5280,-5500},{5280,-5640},{5280,-5760}}},
	{"E", {{2880,-4800},{3040,-4800},{3240,-4900},{3420,-5060},{3600,-5020},{3760,-4920},{3920,-4960}}},
	{"F", {{3360,-2880},{3360,-3040},{3300,-3240},{3420,-3440},{3380,-3700}}},
	{"G", {{4320,-2880},{4320,-3060},{4200,-3300},{4300,-3560},{4500,-3700},{4700,-3640},{4860,-3420}}},
}

local function cr(p0, p1, p2, p3, t)
	local t2, t3 = t * t, t * t * t
	return 0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)
end
local function sample2(ctrl, step)
	local P = {}
	for k, c in ipairs(ctrl) do P[k] = V3(c[1], 0, c[2]) end
	local out = {}
	for k = 1, #P - 1 do
		local p0 = P[math.max(1, k - 1)]
		local p1, p2 = P[k], P[k + 1]
		local p3 = P[math.min(#P, k + 2)]
		local n = math.max(2, math.ceil((p2 - p1).Magnitude / step))
		for s = 0, n - 1 do table.insert(out, cr(p0, p1, p2, p3, s / n)) end
	end
	table.insert(out, P[#P])
	return out
end

-- spatial hash of road samples
local CS = 100
local rhash = {}
local function hkey(x, z) return math.floor(x / CS) .. "," .. math.floor(z / CS) end
local function hadd(p, idx)
	local k = hkey(p.X, p.Z)
	rhash[k] = rhash[k] or {}
	table.insert(rhash[k], {p.X, p.Y, p.Z, idx})
end
function Hl.nearest(x, z)
	local cx, cz = math.floor(x / CS), math.floor(z / CS)
	local best, by, bi = 1e18, 0, 0
	for a = -1, 1 do
		for b = -1, 1 do
			local l = rhash[(cx + a) .. "," .. (cz + b)]
			if l then
				for _, q in ipairs(l) do
					local dx, dz = q[1] - x, q[3] - z
					local d = dx * dx + dz * dz
					if d < best then best = d; by = q[2]; bi = q[4] end
				end
			end
		end
	end
	return math.sqrt(best), by, bi
end

------------------------------------------------------------------ plan roads (y by smoothing + grade limit)
Hl.roads = {}
Hl.report = {}
local summitY = nil
for idx, def in ipairs(Hl.ROADS) do
	local all = sample2(def[2], 8)
	local pts = {}
	for _, p in ipairs(all) do if Hl.edge(p.X, p.Z) > -2 then table.insert(pts, p) end end
	local n = #pts
	local raw, ys = {}, {}
	for i, p in ipairs(pts) do raw[i] = Hl.base(p.X, p.Z) end
	for i = 1, n do
		local s, c = 0, 0
		for j = math.max(1, i - 10), math.min(n, i + 10) do s += raw[j]; c += 1 end
		ys[i] = s / c
	end
	local pins = {}
	local function pinEnd(i, step)
		local p = pts[i]
		if Hl.edge(p.X, p.Z) < 6 then
			local acc, j = 0, i
			while j >= 1 and j <= n and acc < 40 do
				pins[j] = 0
				local q = pts[j + step]
				if not q then break end
				acc += (q - pts[j]).Magnitude
				j += step
			end
		elseif summitY and (p - Hl.SUMMIT).Magnitude < 5 then
			pins[i] = summitY
		else
			local d, y = Hl.nearest(p.X, p.Z)
			if d < 30 then pins[i] = y end
		end
	end
	pinEnd(1, 1); pinEnd(n, -1)
	local G = Hl.GRADE
	for pass = 1, 8 do
		for i, y in pairs(pins) do ys[i] = y end
		for i = 2, n do
			local ds = (pts[i] - pts[i - 1]).Magnitude
			ys[i] = math.clamp(ys[i], ys[i - 1] - G * ds, ys[i - 1] + G * ds)
		end
		for i, y in pairs(pins) do ys[i] = y end
		for i = n - 1, 1, -1 do
			local ds = (pts[i] - pts[i + 1]).Magnitude
			ys[i] = math.clamp(ys[i], ys[i + 1] - G * ds, ys[i + 1] + G * ds)
		end
	end
	for i, y in pairs(pins) do ys[i] = y end
	-- light smoothing of kinks (keep pins)
	for pass = 1, 3 do
		local ny = table.clone(ys)
		for i = 2, n - 1 do if pins[i] == nil then ny[i] = (ys[i - 1] + 2 * ys[i] + ys[i + 1]) / 4 end end
		ys = ny
	end
	local maxG, len = 0, 0
	for i = 1, n do
		pts[i] = V3(pts[i].X, ys[i], pts[i].Z)
		if i > 1 then
			local dh = Vector2.new(pts[i].X - pts[i - 1].X, pts[i].Z - pts[i - 1].Z).Magnitude
			len += dh
			maxG = math.max(maxG, math.abs(ys[i] - ys[i - 1]) / math.max(dh, 0.01))
		end
	end
	if def[1] == "A" then summitY = ys[n] end
	for _, p in ipairs(pts) do hadd(p, idx) end
	Hl.roads[idx] = {name = def[1], pts = pts}
	table.insert(Hl.report, string.format("%s n=%d len=%d maxGrade=%.3f yMin=%.1f yMax=%.1f", def[1], n, len, maxG, math.min(table.unpack(ys)), math.max(table.unpack(ys))))
end
Hl.summitY = summitY
Hl.SUMMIT = V3(Hl.SUMMIT.X, summitY, Hl.SUMMIT.Z)

------------------------------------------------------------------ house pads along the roads
Hl.pads = {}
local PS = 80
local phash = {}
local function padNear(x, z, r)
	local cx, cz = math.floor(x / PS), math.floor(z / PS)
	for a = -1, 1 do for b = -1, 1 do
		local l = phash[(cx + a) .. "," .. (cz + b)]
		if l then for _, p in ipairs(l) do
			if (p.c.X - x) ^ 2 + (p.c.Z - z) ^ 2 < (r + p.r) ^ 2 then return true end
		end end
	end end
	return false
end
local function padAdd(p)
	local k = math.floor(p.c.X / PS) .. "," .. math.floor(p.c.Z / PS)
	phash[k] = phash[k] or {}
	table.insert(phash[k], p)
	table.insert(Hl.pads, p)
end
for ri, road in ipairs(Hl.roads) do
	local pts = road.pts
	local r = M.rng(77, ri, 1)
	local acc = 0
	for i = 3, #pts - 2 do
		acc += (pts[i] - pts[i - 1]).Magnitude
		if acc >= 28 then
			acc = r:NextNumber(0, 6)
			local p = pts[i]
			local t = pts[i + 2] - pts[i - 2]
			t = V3(t.X, 0, t.Z).Unit
			local nrm = V3(-t.Z, 0, t.X)
			for _, slot in ipairs({{-1, 0}, {1, 0}, {-1, 1}, {1, 1}}) do
				local side, row = slot[1], slot[2]
				if r:NextNumber() < (row == 0 and 0.88 or 0.6) then
					local apt = r:NextNumber() < (row == 0 and 0.14 or 0.25)
					local w = apt and r:NextNumber(30, 40) or r:NextNumber(17, 25)
					local d = apt and r:NextNumber(22, 28) or r:NextNumber(15, 21)
					local off = Hl.W / 2 + 7 + d / 2 + row * 34
					local c = V3(p.X, 0, p.Z) + nrm * side * off
					local ok = Hl.edge(c.X, c.Z) > 34 and (Vector2.new(c.X - Hl.SUMMIT.X, c.Z - Hl.SUMMIT.Z)).Magnitude > Hl.PLAZA_R + 45
					if ok then
						for _, sx in ipairs({-1, 1}) do for _, sz in ipairs({-1, 1}) do
							local q = c + t * sx * (w / 2 + 2) + nrm * side * sz * (d / 2 + 2)
							local dq = Hl.nearest(q.X, q.Z)
							if dq < Hl.W / 2 + 4 then ok = false end
						end end
					end
					if ok then
						local dc = Hl.nearest(c.X, c.Z)
						if dc < off - 3 then ok = false end
					end
					if ok and math.abs(Hl.base(c.X, c.Z) - p.Y) > 24 then ok = false end
					local rad = math.max(w, d) / 2 + 3
					if ok and padNear(c.X, c.Z, rad) then ok = false end
					if ok then
						padAdd({c = V3(c.X, p.Y, c.Z), w = w, d = d, r = rad, t = t, n = nrm * side, apt = apt,
							H = apt and r:NextNumber(26, 44) or r:NextNumber(13, 20), seed = ri * 100000 + i * 10 + (side + 1) + row * 3})
					end
				end
			end
		end
	end
end
table.insert(Hl.report, "pads " .. #Hl.pads)

------------------------------------------------------------------ terrain height
-- returns height, distance to nearest road, surface kind
function Hl.height(x, z)
	local h = Hl.base(x, z)
	local kind = "nat"
	local ds = math.sqrt((x - Hl.SUMMIT.X) ^ 2 + (z - Hl.SUMMIT.Z) ^ 2)
	if ds < Hl.PLAZA_R + 90 then
		local t = ss(Hl.PLAZA_R, Hl.PLAZA_R + 90, ds)
		h = (summitY - 0.15) * (1 - t) + h * t
		if ds < Hl.PLAZA_R then kind = "plaza" end
	end
	local d, ry = Hl.nearest(x, z)
	if d < 85 then
		local target = ry - 4.5 + 3.0 * ss(10, 15, d) + 0.9 * ss(15, 24, d)
		local t = ss(22, 85, d)
		h = target * (1 - t) + h * t
		if d < 22 then kind = "road" end
	end
	local cx, cz = math.floor(x / PS), math.floor(z / PS)
	for a = -1, 1 do for b = -1, 1 do
		local l = phash[(cx + a) .. "," .. (cz + b)]
		if l then for _, p in ipairs(l) do
			local dx, dz = x - p.c.X, z - p.c.Z
			local lx = math.abs(dx * p.t.X + dz * p.t.Z) - p.w / 2
			local lz = math.abs(dx * p.n.X + dz * p.n.Z) - p.d / 2
			local ex = math.max(lx, lz)
			if ex < 26 then
				local tgt = p.c.Y - 0.3
				if ex < 5 then h = tgt; kind = "pad"
				else
					local t = ss(5, 26, ex)
					h = tgt * (1 - t) + h * t
				end
			end
		end end
	end end
	-- never let terrain rise above the road surface next to a road
	if d < 26 then
		local cap = ry - 4.5 + 3.0 * ss(10, 15, d) + 0.9 * ss(15, 24, d) + math.max(0, d - 24) * 0.6
		if h > cap then h = cap end
		if d < 22 then kind = "road" end
	end
	return h, d, kind
end

-- write terrain for [x0,x1) x [z0,z1) (multiples of 64 from the zone origin)
function Hl.write(x0, z0, x1, z1)
	local terr = workspace.Terrain
	local R = 4
	local CH = 64
	local Air = Mat.Air
	local n = 0
	for cx = x0, x1 - 1, CH do
		for cz = z0, z1 - 1, CH do
			local nx, nz = CH / R, CH / R
			local hs, ks = {}, {}
			for i = 0, nx + 1 do
				hs[i] = {}; ks[i] = {}
				for k = 0, nz + 1 do
					local h, _, kind = Hl.height(cx + (i - 0.5) * R, cz + (k - 0.5) * R)
					hs[i][k] = h; ks[i][k] = kind
				end
			end
			local mn, mx = 1e9, -1e9
			for i = 0, nx + 1 do for k = 0, nz + 1 do
				local h = hs[i][k]
				if h < mn then mn = h end
				if h > mx then mx = h end
			end end
			local yb = math.floor((mn - 14) / R) * R
			local yt = math.ceil((mx + 4) / R) * R
			local ny = (yt - yb) / R
			local mats, occ = {}, {}
			for i = 1, nx do
				mats[i], occ[i] = {}, {}
				for j = 1, ny do mats[i][j], occ[i][j] = {}, {} end
				for k = 1, nz do
					local h = hs[i][k]
					local sl = math.max(math.abs(hs[i + 1][k] - hs[i - 1][k]), math.abs(hs[i][k + 1] - hs[i][k - 1])) / (2 * R)
					local kind = ks[i][k]
					local wx, wz = cx + (i - 0.5) * R, cz + (k - 0.5) * R
					local mat
					if kind == "road" or kind == "pad" or kind == "plaza" then
						mat = (sl > 0.8) and Mat.Slate or Mat.Pavement
					elseif sl > 1.25 then mat = Mat.Rock
					elseif sl > 0.85 then mat = Mat.Slate
					else
						local nz2 = math.noise(wx / 90, wz / 90, 2.3)
						mat = (nz2 > 0.3) and Mat.Ground or ((nz2 > -0.05) and Mat.LeafyGrass or Mat.Grass)
					end
					local lo = math.min(h, hs[i + 1][k], hs[i - 1][k], hs[i][k + 1], hs[i][k - 1]) - 10
					for j = 1, ny do
						local vb = yb + (j - 1) * R
						local o = math.clamp((h - vb) / R, 0, 1)
						if o > 0 and vb > lo then
							mats[i][j][k] = mat; occ[i][j][k] = o
						else
							mats[i][j][k] = Air; occ[i][j][k] = 0
						end
					end
				end
			end
			terr:WriteVoxels(Region3.new(V3(cx, yb, cz), V3(cx + CH, yt, cz + CH)), R, mats, occ)
			n += 1
			if n % 4 == 0 then task.wait() end
		end
	end
	return n
end

------------------------------------------------------------------ builders
local ASPH = C(84, 84, 90)
local WHITE, YEL = C(225, 225, 220), C(240, 190, 40)
local RAIL = C(225, 228, 230)
local DECO, SOLID = M.DECO, M.SOLID

local function heading(pts, i, span)
	i = math.clamp(i, 1, #pts)
	local a = pts[math.max(1, i - span)]
	local b = pts[math.min(#pts, i + span)]
	local d = b - a
	return math.atan2(d.X, d.Z)
end
local function angDiff(a, b)
	local d = (a - b) % (2 * math.pi)
	if d > math.pi then d -= 2 * math.pi end
	return d
end

local function mirror(par, pos, face)
	-- orange curve mirror (カーブミラー)
	M.part(par, V3(0.5, 9, 0.5), CF(pos + V3(0, 4.5, 0)), C(240, 110, 30), Mat.Metal, DECO)
	local mc = pos + V3(0, 9.6, 0)
	local cf = CFrame.lookAt(mc, mc + face) * CFrame.Angles(0, math.pi / 2, 0)
	local rim = M.part(par, V3(0.35, 3.6, 3.6), cf, C(240, 110, 30), Mat.SmoothPlastic, DECO)
	rim.Shape = Enum.PartType.Cylinder
	local gl = M.part(par, V3(0.2, 3.1, 3.1), cf * CF(-0.15, 0, 0) , C(200, 215, 230), Mat.Foil, DECO)
	gl.Shape = Enum.PartType.Cylinder
	gl.Reflectance = 0.4
end

local function chevron(par, pos, face, leftTurn)
	local c = pos + V3(0, 3.2, 0)
	local cf = CFrame.lookAt(c, c + face)
	M.part(par, V3(0.3, 3.2, 0.3), CF(pos + V3(0, 1.6, 0)), C(80, 80, 80), Mat.Metal, DECO)
	M.part(par, V3(2.6, 2.6, 0.2), cf, C(250, 200, 20), Mat.SmoothPlastic, DECO)
	local s = leftTurn and 1 or -1
	for _, dy in ipairs({0.45, -0.45}) do
		M.part(par, V3(1.3, 0.35, 0.25), cf * CF(0, dy, -0.05) * CFrame.Angles(0, 0, s * (dy > 0 and 0.75 or -0.75)), C(20, 20, 20), Mat.SmoothPlastic, DECO)
	end
end

local function pole(par, pos)
	M.cylPart(par, pos.X, pos.Y, pos.Z, pos.Y + 28, 1.1, C(150, 148, 142), Mat.Concrete, DECO)
	return pos + V3(0, 26, 0)
end

-- true if a roadside prop at p would stand on a road or in the summit plaza
local function onRoad(p, margin)
	local dn = Hl.nearest(p.X, p.Z)
	if dn < Hl.W / 2 + (margin or 1.5) then return true end
	if Vector2.new(p.X - Hl.SUMMIT.X, p.Z - Hl.SUMMIT.Z).Magnitude < Hl.PLAZA_R + 3 then return true end
	return false
end

function Hl.buildRoads(par)
	local PR = require(script.Parent.Props)
	for idx, road in ipairs(Hl.roads) do
		local f = M.folder(par, "Road" .. road.name)
		local pts = road.pts
		local n = #pts
		local top = 0.06 + 0.02 * idx
		local lampAcc, poleAcc, mirAcc, chevAcc = 40, 0, 999, 999
		local lampSide = 1
		local lastPole = nil
		for i = 1, n - 1 do
			local a, b = pts[i] + V3(0, top, 0), pts[i + 1] + V3(0, top, 0)
			local d = b - a
			local len = d.Magnitude
			if len > 0.05 then
				local h0 = (i > 1) and (pts[i] - pts[i - 1]) or d
				local h1 = (i < n - 1) and (pts[i + 2] - pts[i + 1]) or d
				local u0, u1 = V3(h0.X, 0, h0.Z).Unit, V3(h1.X, 0, h1.Z).Unit
				local ang = math.acos(math.clamp(u0:Dot(u1), -1, 1))
				local ext = Hl.W * math.tan(math.min(ang, 1.2) / 2) * 0.6 + 0.5
				local mid = (a + b) / 2
				local cf = CFrame.lookAt(mid, b)
				M.part(f, V3(Hl.W, 2, len + ext), cf * CF(0, -1, 0), ASPH, Mat.Asphalt, SOLID)
				local ml = len + ext * 0.4
				for _, x in ipairs({-Hl.W / 2 + 1.2, Hl.W / 2 - 1.2}) do
					M.part(f, V3(0.6, 0.1, ml), cf * CF(x, 0.03, 0), WHITE, Mat.SmoothPlastic, DECO)
				end
				M.part(f, V3(0.45, 0.1, ml), cf * CF(-0.4, 0.03, 0), YEL, Mat.SmoothPlastic, DECO)
				M.part(f, V3(0.45, 0.1, ml), cf * CF(0.4, 0.03, 0), YEL, Mat.SmoothPlastic, DECO)

				local hd = V3(d.X, 0, d.Z).Unit
				local nrm = V3(-hd.Z, 0, hd.X)
				-- guard rails on the downhill side
				for _, side in ipairs({-1, 1}) do
					local q = mid + nrm * side * 34
					if Hl.base(q.X, q.Z) < mid.Y - 7 and Hl.edge(q.X, q.Z) > 0 then
						local dn = Hl.nearest(q.X, q.Z)
						if dn > 20 and not onRoad(mid + nrm * side * (Hl.W / 2 + 1.6), 1) then
							M.part(f, V3(0.35, 1.1, len + ext * 0.5), cf * CF(side * (Hl.W / 2 + 1.6), 2.3, 0), RAIL, Mat.Metal, SOLID)
							if i % 2 == 0 then
								M.part(f, V3(0.5, 3.2, 0.5), cf * CF(side * (Hl.W / 2 + 1.9), 0.9, 0), C(140, 140, 140), Mat.Metal, DECO)
							end
						end
					end
				end
				-- curvature for mirrors / chevrons
				local turn = angDiff(heading(pts, i + 4, 2), heading(pts, i - 4, 2))
				mirAcc += len; chevAcc += len; lampAcc += len; poleAcc += len
				local outer = (turn > 0) and -1 or 1 -- outside of the bend
				if math.abs(turn) > math.rad(60) and chevAcc > 22 then
					chevAcc = 0
					local p = mid + nrm * outer * (Hl.W / 2 + 3) - V3(0, top, 0)
					if not onRoad(p) then chevron(f, p, -nrm * outer, turn > 0) end
				end
				if math.abs(turn) > math.rad(40) and mirAcc > 160 then
					mirAcc = 0
					local p = mid + nrm * outer * (Hl.W / 2 + 4) - V3(0, top, 0)
					if not onRoad(p) then mirror(f, p, -nrm * outer + hd * 0.3) end
				end
				if lampAcc > 88 then
					lampAcc = 0
					lampSide = -lampSide
					local p = mid + nrm * lampSide * (Hl.W / 2 + 3) - V3(0, top, 0)
					if not onRoad(p) then PR.lamp(f, p, -nrm * lampSide, true, idx % 2 == 0) end
				end
				if poleAcc > 56 then
					poleAcc = 0
					local p = mid + nrm * (-lampSide) * (Hl.W / 2 + 5) - V3(0, top, 0)
					if onRoad(p) then
						lastPole = nil
					else
						local tp = pole(f, p)
						if lastPole and (lastPole - tp).Magnitude < 90 then
							PR.wire(f, lastPole, tp, {V3(0, 0, 0), V3(0, -1.6, 0)})
						end
						lastPole = tp
					end
				end
			end
			if i % 300 == 0 then task.wait() end
		end
	end
end

-- curb along the zone boundary (gaps where the hill roads leave the zone)
function Hl.buildPerimeter(par)
	local f = M.folder(par, "Perimeter")
	local exits = {}
	for _, road in ipairs(Hl.roads) do
		for _, p in ipairs({road.pts[1], road.pts[#road.pts]}) do
			if Hl.edge(p.X, p.Z) < 8 then table.insert(exits, p) end
		end
	end
	local function blocked(x, z)
		for _, e in ipairs(exits) do
			if math.abs(e.X - x) < Hl.W / 2 + 6 and math.abs(e.Z - z) < Hl.W / 2 + 6 then return true end
		end
		return false
	end
	local S = 2
	local sides = {
		{Hl.X0, Hl.Z0, Hl.X0, Hl.Z1}, {Hl.X1, Hl.Z0, Hl.X1, Hl.Z1},
		{Hl.X0, Hl.Z0, Hl.X1, Hl.Z0}, {Hl.X0, Hl.Z1, Hl.X1, Hl.Z1},
	}
	for _, s in ipairs(sides) do
		local x0, z0, x1, z1 = s[1], s[2], s[3], s[4]
		local L = math.max(math.abs(x1 - x0), math.abs(z1 - z0))
		local vertical = x0 == x1
		local inward = vertical and ((x0 == Hl.X0) and 1 or -1) or ((z0 == Hl.Z0) and 1 or -1)
		local runStart = nil
		for t = 0, L, S do
			local x = vertical and x0 or x0 + t
			local z = vertical and z0 + t or z0
			local free = not blocked(x, z) and t < L
			if free and not runStart then runStart = t end
			if (not free) and runStart then
				local a, b = runStart, t - S
				if vertical then
					M.box(f, x0 + inward * 0.0, 0, z0 + a, x0 + inward * 7, 0.8, z0 + b, C(170, 168, 160), Mat.Concrete, SOLID)
					M.box(f, x0 + inward * 7, 0, z0 + a, x0 + inward * 8, 2.2, z0 + b, C(130, 128, 122), Mat.Cobblestone, SOLID)
				else
					M.box(f, x0 + a, 0, z0, x0 + b, 0.8, z0 + inward * 7, C(170, 168, 160), Mat.Concrete, SOLID)
					M.box(f, x0 + a, 0, z0 + inward * 7, x0 + b, 2.2, z0 + inward * 8, C(130, 128, 122), Mat.Cobblestone, SOLID)
				end
				runStart = nil
			end
		end
	end
end

function Hl.buildHouses(par)
	local B = require(script.Parent.Build)
	local f = M.folder(par, "Houses")
	for k, p in ipairs(Hl.pads) do
		local r = Random.new(p.seed)
		local mdl = Instance.new("Model")
		mdl.Name = p.apt and "Apartment" or "House"
		local hw, hd = p.w / 2, p.d / 2
		-- foundation down into the slope
		M.box(mdl, -hw - 2, -18, -hd - 2, hw + 2, 0.4, hd + 2, C(150, 146, 138), Mat.Concrete, SOLID)
		if p.apt then
			B.apartment(mdl, r, -hw, -hd, hw, hd, p.H, 0.4, {0, -1})
		else
			B.house(mdl, r, -hw, -hd, hw, hd, p.H, 0.4, {0, -1})
			-- garden hedge / wall on the road side, gap for the gate
			if r:NextNumber() < 0.7 then
				local hedge = r:NextNumber() < 0.5
				local col = hedge and C(60, 95, 50) or C(160, 156, 148)
				local mat = hedge and Mat.Grass or Mat.Concrete
				M.box(mdl, -hw - 1.5, 0.4, -hd - 4.5, -2.5, 3.6, -hd - 3.7, col, mat, SOLID)
				M.box(mdl, 2.5, 0.4, -hd - 4.5, hw + 1.5, 3.6, -hd - 3.7, col, mat, SOLID)
			end
			if r:NextNumber() < 0.35 then
				-- small kei car in the driveway
				local cc = M.pick(r, {C(240, 240, 240), C(30, 30, 35), C(200, 40, 40), C(70, 120, 200), C(220, 200, 120)})
				local x = r:NextNumber() < 0.5 and -hw - 4 or hw + 4
				M.box(mdl, x - 2.6, 1.2, -hd + 0.5, x + 2.6, 4.2, -hd + 10.5, cc, Mat.SmoothPlastic, SOLID)
				M.box(mdl, x - 2.3, 4.2, -hd + 3, x + 2.3, 6.4, -hd + 9, C(40, 45, 55), Mat.Glass, DECO)
			end
		end
		mdl.WorldPivot = CF()
		mdl:PivotTo(CFrame.lookAt(p.c, p.c - p.n))
		mdl.LevelOfDetail = Enum.ModelLevelOfDetail.StreamingMesh
		mdl.Parent = f
		if k % 40 == 0 then task.wait() end
	end
end

function Hl.buildTrees(par)
	local f = M.folder(par, "Trees")
	local r = M.rng(91, 3, 7)
	local S = 30
	local n = 0
	for x = Hl.X0 + 20, Hl.X1 - 20, S do
		for z = Hl.Z0 + 20, Hl.Z1 - 20, S do
			local px, pz = x + r:NextNumber(-12, 12), z + r:NextNumber(-12, 12)
			local roll = r:NextNumber()
			local kindRoll = r:NextNumber()
			local hs = r:NextNumber(0.8, 1.25)
			local dens = 0.06 + 0.86 * ss(-0.05, 0.3, math.noise(px / 260, pz / 260, 5.5))
			if math.noise(px / 700, pz / 700, 8.8) > 0.15 then kindRoll = kindRoll * 0.5 end -- cedar groves
			if roll < dens then
				local h, d, kind = Hl.height(px, pz)
				if kind == "nat" and d > 30 and Hl.edge(px, pz) > 14 then
					local base = V3(px, h - 0.6, pz)
					if kindRoll < 0.45 then
						local th = 30 * hs
						M.cylPart(f, px, base.Y, pz, base.Y + th * 0.45, 1.7, C(75, 55, 40), Mat.Wood, DECO)
						local cn = M.part(f, V3(th * 0.75, th * 0.3, th * 0.3), CF(px, base.Y + th * 0.62, pz) * CFrame.Angles(0, 0, math.pi / 2), M.pick(r, {C(32, 58, 36), C(28, 52, 34), C(40, 66, 40)}), Mat.Grass, DECO)
						cn.Shape = Enum.PartType.Cylinder
					elseif kindRoll < 0.86 then
						local th = 22 * hs
						M.cylPart(f, px, base.Y, pz, base.Y + th * 0.5, 1.5, C(85, 66, 48), Mat.Wood, DECO)
						M.ball(f, base + V3(0, th * 0.72, 0), th * 0.7, M.pick(r, {C(60, 100, 45), C(75, 110, 50), C(55, 90, 40), C(95, 120, 55)}), Mat.Grass, DECO)
					else
						local th = 18 * hs
						M.cylPart(f, px, base.Y, pz, base.Y + th * 0.5, 1.4, C(70, 50, 45), Mat.Wood, DECO)
						M.ball(f, base + V3(0, th * 0.72, 0), th * 0.8, M.pick(r, {C(250, 190, 210), C(245, 175, 200), C(255, 205, 220)}), Mat.Grass, DECO)
					end
					n += 1
					if n % 300 == 0 then task.wait() end
				end
			end
		end
	end
	return n
end

-- summit lookout: railing, lamps, shrine, observation deck, vending machines
function Hl.buildSummit(par)
	local PR = require(script.Parent.Props)
	local f = M.folder(par, "Summit")
	local S = Hl.SUMMIT
	local y = Hl.summitY - 0.15
	local R = Hl.PLAZA_R
	-- railing around the plaza except where roads leave
	local steps = 72
	for k = 0, steps - 1 do
		local a0, a1 = k / steps * 2 * math.pi, (k + 1) / steps * 2 * math.pi
		local p0 = S + V3(math.cos(a0) * R, 0, math.sin(a0) * R)
		local p1 = S + V3(math.cos(a1) * R, 0, math.sin(a1) * R)
		local pm = (p0 + p1) / 2
		local blocked = false
		for _, road in ipairs(Hl.roads) do
			for _, q in ipairs(road.pts) do
				if (V3(q.X, 0, q.Z) - V3(pm.X, 0, pm.Z)).Magnitude < Hl.W / 2 + 6 then blocked = true break end
			end
			if blocked then break end
		end
		if not blocked then
			local a, b = V3(p0.X, y, p0.Z), V3(p1.X, y, p1.Z)
			M.part(f, V3(0.4, 0.4, (b - a).Magnitude + 0.3), CFrame.lookAt((a + b) / 2 + V3(0, 3.4, 0), b + V3(0, 3.4, 0)), C(120, 80, 50), Mat.Wood, SOLID)
			M.part(f, V3(0.5, 3.6, 0.5), CF(a + V3(0, 1.8, 0)), C(110, 75, 45), Mat.Wood, SOLID)
		end
	end
	-- observation tower (展望台) on the north side of the plaza
	local tp = S + V3(0, 0, -R - 22)
	local ty = Hl.height(tp.X, tp.Z)
	M.box(f, tp.X - 9, ty - 8, tp.Z - 9, tp.X + 9, ty + 1, tp.Z + 9, C(150, 146, 138), Mat.Concrete, SOLID)
	M.cylPart(f, tp.X, ty, tp.Z, ty + 46, 7, C(200, 200, 195), Mat.Concrete, SOLID)
	local deck = M.part(f, V3(3, 24, 24), CF(tp.X, ty + 47, tp.Z) * CFrame.Angles(0, 0, math.pi / 2), C(205, 205, 200), Mat.Concrete, SOLID)
	deck.Shape = Enum.PartType.Cylinder
	local glass = M.part(f, V3(7, 22, 22), CF(tp.X, ty + 52, tp.Z) * CFrame.Angles(0, 0, math.pi / 2), C(150, 190, 220), Mat.Glass, SOLID)
	glass.Shape = Enum.PartType.Cylinder
	glass.Transparency = 0.45
	local cap = M.part(f, V3(1.2, 25, 25), CF(tp.X, ty + 56, tp.Z) * CFrame.Angles(0, 0, math.pi / 2), C(190, 60, 50), Mat.SmoothPlastic, SOLID)
	cap.Shape = Enum.PartType.Cylinder
	local beacon = M.ball(f, V3(tp.X, ty + 58, tp.Z), 1.6, C(255, 40, 40), Mat.Neon, DECO)
	M.sign(f, CFrame.lookAt(V3(tp.X, ty + 30, tp.Z + 3.8), V3(tp.X, ty + 30, tp.Z + 10)), 4, 14, "展望台", "lightbox", C(250, 250, 245), C(30, 60, 140), true, 0.6)
	-- small shrine (torii + hokora) on the east side
	local sp = S + V3(R + 20, 0, 6)
	local sy = Hl.height(sp.X, sp.Z)
	local red = C(200, 40, 30)
	M.box(f, sp.X - 12, sy - 6, sp.Z - 14, sp.X + 12, sy + 0.6, sp.Z + 14, C(160, 156, 148), Mat.Cobblestone, SOLID)
	for _, dz in ipairs({-5.5, 5.5}) do M.cylPart(f, sp.X - 9, sy, sp.Z + dz, sy + 14, 1.2, red, Mat.SmoothPlastic, SOLID) end
	M.box(f, sp.X - 9.8, sy + 13, sp.Z - 8.5, sp.X - 8.2, sy + 14.4, sp.Z + 8.5, C(30, 30, 30), Mat.SmoothPlastic, SOLID)
	M.box(f, sp.X - 9.6, sy + 11, sp.Z - 7, sp.X - 8.4, sy + 11.9, sp.Z + 7, red, Mat.SmoothPlastic, SOLID)
	M.box(f, sp.X + 2, sy + 0.6, sp.Z - 4, sp.X + 9, sy + 7, sp.Z + 4, C(150, 110, 70), Mat.Wood, SOLID)
	M.gableRoof(f, sp.X + 1, sp.Z - 5, sp.X + 10, sp.Z + 5, sy + 7, 3, C(60, 60, 65), Mat.ClayRoofTiles, SOLID)
	-- lamps around the plaza and vending machines
	for k = 0, 7 do
		local a = k / 8 * 2 * math.pi + 0.2
		local p = S + V3(math.cos(a) * (R + 2.5), 0, math.sin(a) * (R + 2.5))
		local blocked = false
		for _, road in ipairs(Hl.roads) do
			local dn = Hl.nearest(p.X, p.Z)
			if dn < Hl.W / 2 + 4 then blocked = true end
		end
		if not blocked then
			local by = Hl.height(p.X, p.Z)
			PR.lamp(f, V3(p.X, math.max(by, y - 3), p.Z), (S - p).Unit, true, true)
		end
	end
	local vm = S + V3(-R - 6, 0, 10)
	local vy = Hl.height(vm.X, vm.Z)
	M.box(f, vm.X - 4, vy - 6, vm.Z - 4, vm.X + 4, y + 0.1, vm.Z + 14, C(160, 156, 148), Mat.Concrete, SOLID)
	for k = 0, 2 do
		local col = ({C(220, 30, 30), C(30, 80, 200), C(240, 240, 240)})[k + 1]
		local pos = V3(vm.X, y + 3.6, vm.Z + k * 4.4)
		local cf = CFrame.lookAt(pos, pos + V3(1, 0, 0))
		M.part(f, V3(4, 7.2, 3), cf, col, Mat.SmoothPlastic, SOLID)
		M.part(f, V3(3, 4.6, 0.2), cf * CF(0, 0.8, -1.55), C(210, 215, 225), Mat.Neon, DECO)
	end
	-- giant drift-spot sign
	local sg = V3(S.X - 24, 0, S.Z + R + 14)
	local sgy = Hl.height(sg.X, sg.Z)
	for _, dx in ipairs({-10, 10}) do M.part(f, V3(0.8, y + 12 - sgy, 0.8), CF(sg.X + dx, (y + 12 + sgy) / 2, sg.Z), C(60, 60, 65), Mat.Metal, SOLID) end
	M.sign(f, CFrame.lookAt(V3(sg.X, y + 15, sg.Z), V3(sg.X, y + 15, S.Z)), 26, 6, "青葉台 展望広場", "neon", C(255, 80, 170), C(80, 230, 255), false, 0.6)
end

return Hl
