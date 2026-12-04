local TG = {}
local store = game.ServerStorage.MapGen.TougeData
local pts = {}
for _, sv in ipairs(store:GetChildren()) do
	for x, y, z in sv.Value:gmatch("([%-%d%.]+),([%-%d%.]+),([%-%d%.]+)") do
		table.insert(pts, Vector3.new(tonumber(x), tonumber(y), tonumber(z)))
	end
end
-- spatial hash
local CS = 150
local hash = {}
for _, p in ipairs(pts) do
	local k = math.floor(p.X / CS) .. "," .. math.floor(p.Z / CS)
	hash[k] = hash[k] or {}
	table.insert(hash[k], p)
end
function TG.nearest(x, z)
	local cx, cz = math.floor(x / CS), math.floor(z / CS)
	local best, by = 1e9, 0
	for a = -1, 1 do
		for b = -1, 1 do
			local l = hash[(cx + a) .. "," .. (cz + b)]
			if l then
				for _, p in ipairs(l) do
					local dx, dz = p.X - x, p.Z - z
					local d = dx * dx + dz * dz
					if d < best then best = d; by = p.Y end
				end
			end
		end
	end
	return math.sqrt(best), by
end

local function ss(a, b, x)
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end
TG.ss = ss
local MX, MZ = -3388, -2908
-- coarse road-height field (inverse distance weighting), 32-stud grid
local sub = {}
for i = 1, #pts, 4 do table.insert(sub, pts[i]) end
local GX0, GZ0, GS = -7000, -7000, 32
local GN = math.ceil(4200 / GS)
local field = {}
for gi = 0, GN do
	field[gi] = {}
	for gk = 0, GN do
		local x, z = GX0 + gi * GS, GZ0 + gk * GS
		local sw, sy = 0, 0
		for _, p in ipairs(sub) do
			local d2 = (p.X - x) ^ 2 + (p.Z - z) ^ 2 + 900
			local w = 1 / (d2 * d2)
			sw += w; sy += w * p.Y
		end
		field[gi][gk] = sy / sw
	end
end
function TG.field(x, z)
	local fx, fz = (x - GX0) / GS, (z - GZ0) / GS
	local i, k = math.clamp(math.floor(fx), 0, GN - 1), math.clamp(math.floor(fz), 0, GN - 1)
	local u, v = math.clamp(fx - i, 0, 1), math.clamp(fz - k, 0, 1)
	local a = field[i][k] * (1 - u) + field[i + 1][k] * u
	local b = field[i][k + 1] * (1 - u) + field[i + 1][k + 1] * u
	return a * (1 - v) + b * v
end
function TG.natural(x, z, dmin)
	local e = math.min(MX - x, MZ - z)
	local base = TG.field(x, z)
	local away = math.clamp((dmin or 400) - 40, 0, 400)
	local bump = away * 0.55 + math.noise(x / 500, z / 500, 1.3) * 60 * ss(20, 200, away)
	local peak = 260 * math.exp(-((x + 5150) ^ 2 + (z + 5450) ^ 2) / (2 * 500 ^ 2)) * ss(60, 260, away)
	local n = math.noise(x / 160, z / 160, 3.7) * 14 + math.noise(x / 55, z / 55, 7.1) * 4
	local h = base + bump + peak + n
	h = h * ss(0, 260, e)
	local out = math.max(-6000 - x, -6000 - z)
	if out > 0 then h = h * (1 - ss(0, 700, out)) - 30 * ss(300, 800, out) end
	return h
end
function TG.height(x, z)
	local d, ry = TG.nearest(x, z)
	local h = TG.natural(x, z, d)
	if d < 1e8 then
		if d < 27 then
			h = ry - 4.6
		elseif d < 95 then
			local t = ss(27, 95, d)
			h = (ry - 4.6) * (1 - t) + h * t
		end
	end
	return h, d
end

-- write region [x0,x1) x [z0,z1) in chunks of 64 studs
function TG.write(x0, z0, x1, z1)
	local terr = workspace.Terrain
	local R = 4
	local SEA = -4
	local Air, Water, Grass, Rock, Ground, Slate = Enum.Material.Air, Enum.Material.Water, Enum.Material.Grass, Enum.Material.Rock, Enum.Material.Ground, Enum.Material.Slate
	local LeafyGrass, Mud = Enum.Material.LeafyGrass, Enum.Material.Mud
	local CH = 64
	local n = 0
	for cx = x0, x1 - 1, CH do
		for cz = z0, z1 - 1, CH do
			local nx, nz = CH / R, CH / R
			local hs, ds = {}, {}
			local mn, mx = 1e9, -1e9
			for i = 0, nx + 1 do
				hs[i] = {}; ds[i] = {}
				for k = 0, nz + 1 do
					local h, d = TG.height(cx + (i - 0.5) * R, cz + (k - 0.5) * R)
					hs[i][k] = h; ds[i][k] = d
				end
			end
			for i = 1, nx do for k = 1, nz do
				local h = hs[i][k]
				if h < mn then mn = h end
				if h > mx then mx = h end
			end end
			local mn2 = mn
			for i = 0, nx + 1 do for k = 0, nz + 1 do if hs[i][k] < mn2 then mn2 = hs[i][k] end end end
			local yb = math.floor((math.min(mn2, SEA) - 14) / R) * R
			local yt = math.ceil((math.max(mx, SEA) + 4) / R) * R
			local ny = (yt - yb) / R
			local mats, occ = {}, {}
			for i = 1, nx do
				mats[i], occ[i] = {}, {}
				for j = 1, ny do mats[i][j], occ[i][j] = {}, {} end
				for k = 1, nz do
					local h = hs[i][k]
					local sl = math.max(math.abs(hs[i + 1][k] - hs[i - 1][k]), math.abs(hs[i][k + 1] - hs[i][k - 1])) / (2 * R)
					local d = ds[i][k]
					local lo = math.min(h, hs[i + 1][k], hs[i - 1][k], hs[i][k + 1], hs[i][k - 1]) - 10
					local mat
					if d < 30 then mat = Ground
					elseif sl > 1.4 then mat = Rock
					elseif sl > 0.95 then mat = Slate
					elseif h > 470 then mat = (math.noise(cx / 40 + i, cz / 40 + k) > 0.1) and Rock or Grass
					elseif h < 6 then mat = Mud
					else mat = (math.noise((cx + i * R) / 90, (cz + k * R) / 90, 2) > 0.25) and LeafyGrass or Grass end
					for j = 1, ny do
						local vb = yb + (j - 1) * R
						local o = math.clamp((h - vb) / R, 0, 1)
						if o > 0 and vb > lo then
							mats[i][j][k] = mat; occ[i][j][k] = o
						elseif o <= 0 and vb < SEA then
							mats[i][j][k] = Water; occ[i][j][k] = 1
						else
							mats[i][j][k] = Air; occ[i][j][k] = 0
						end
					end
				end
			end
			local reg = Region3.new(Vector3.new(cx, yb, cz), Vector3.new(cx + CH, yt, cz + CH))
			terr:WriteVoxels(reg, R, mats, occ)
			n += 1
			if n % 6 == 0 then task.wait() end
		end
	end
	return n
end
return TG
