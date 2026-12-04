local P = require(game.ServerStorage.MapGen.Plan:Clone())
local B = require(game.ServerStorage.MapGen.Build:Clone())
local M = P.M
local F = {}

local PARAM = {
	shibuya = {minS = 34, maxS = 90, gap = 1},
	shinjuku = {minS = 100, maxS = 230, gap = 14},
	ginza = {minS = 60, maxS = 130, gap = 0},
	residential = {minS = 50, maxS = 105, gap = 6},
	industrial = {minS = 90, maxS = 190, gap = 14},
}

local function bsp(r, x0, z0, x1, z1, minS, maxS, out)
	local w, d = x1 - x0, z1 - z0
	if (w <= maxS and d <= maxS) or (w < 2 * minS and d < 2 * minS) then
		table.insert(out, {x0, z0, x1, z1})
		return
	end
	if w >= d and w >= 2 * minS then
		local s = x0 + w * r:NextNumber(0.38, 0.62)
		bsp(r, x0, z0, s, z1, minS, maxS, out); bsp(r, s, z0, x1, z1, minS, maxS, out)
	elseif d >= 2 * minS then
		local s = z0 + d * r:NextNumber(0.38, 0.62)
		bsp(r, x0, z0, x1, s, minS, maxS, out); bsp(r, x0, s, x1, z1, minS, maxS, out)
	else
		table.insert(out, {x0, z0, x1, z1})
	end
end

local function nearArterial(b, side)
	-- is this sub-block edge on an arterial line (cell boundary)?
	local x0, z0, x1, z1 = P.cellBounds(b.i, b.j)
	if side == "x0" then return math.abs(b.x0 - x0) < 1 end
	if side == "x1" then return math.abs(b.x1 - x1) < 1 end
	if side == "z0" then return math.abs(b.z0 - z0) < 1 end
	return math.abs(b.z1 - z1) < 1
end

function F.fillBlock(par, b)
	local prm = PARAM[b.district]
	if not prm then return 0 end
	local r = M.rng(b.i, b.j, 100 + b.k)
	local y0 = M.SIDEWALK
	local lx0, lz0, lx1, lz1 = b.x0 + b.sw, b.z0 + b.sw, b.x1 - b.sw, b.z1 - b.sw
	if lx1 - lx0 < 20 or lz1 - lz0 < 20 then return 0 end
	local parcels = {}
	bsp(r, lx0, lz0, lx1, lz1, prm.minS, prm.maxS, parcels)
	local n = 0
	for _, pc in ipairs(parcels) do
		local g = prm.gap / 2
		local x0, z0, x1, z1 = pc[1] + g, pc[2] + g, pc[3] - g, pc[4] - g
		-- front side = nearest lot edge
		local ds = {{pc[1] - lx0, {-1, 0}, "x0"}, {lx1 - pc[3], {1, 0}, "x1"}, {pc[2] - lz0, {0, -1}, "z0"}, {lz1 - pc[4], {0, 1}, "z1"}}
		table.sort(ds, function(a, c) return a[1] < c[1] end)
		local f, side = ds[1][2], ds[1][3]
		local interior = ds[1][1] > 3
		-- snap front to lot edge for frontage
		if x1 - x0 > 8 and z1 - z0 > 8 and M.rectFree(x0, z0, x1, z1) then
			local d = b.district
			local w = math.min(x1 - x0, z1 - z0)
			if d == "shibuya" then
				local t = r:NextNumber()
				local H = t < 0.5 and r:NextInteger(4, 9) * 12 + 13 or (t < 0.85 and r:NextInteger(9, 15) * 12 + 13 or r:NextInteger(15, 21) * 12 + 13)
				if interior then H = math.min(H, 100) end
				local st = r:NextNumber()
				if w < 46 and st < 0.25 then B.izakaya(par, r, x0, z0, x1, z1, r:NextInteger(16, 26), y0, f)
				elseif st < 0.85 or w < 50 then B.midrise(par, r, x0, z0, x1, z1, H, y0, f, {billboard = 0.4, signP = 0.85, bladeP = 0.7})
				else B.glassTower(par, r, x0, z0, x1, z1, H + 60, y0, f, {bigSign = r:NextNumber() < 0.4}) end
			elseif d == "shinjuku" then
				if r:NextNumber() < 0.72 and w > 70 then
					B.glassTower(par, r, x0, z0, x1, z1, r:NextInteger(26, 80) * 12, y0, f, {bigSign = r:NextNumber() < 0.3})
				else
					B.midrise(par, r, x0, z0, x1, z1, r:NextInteger(6, 16) * 12 + 13, y0, f, {billboard = 0.3, signP = 0.6})
				end
			elseif d == "ginza" then
				local H = r:NextInteger(9, 15) * 12 + 13
				if r:NextNumber() < 0.55 then
					B.midrise(par, r, x0, z0, x1, z1, H, y0, f, {billboard = 0.15, signP = 0.3, bladeP = 0.35})
				else
					B.glassTower(par, r, x0, z0, x1, z1, H, y0, f, {bigSign = r:NextNumber() < 0.5, lit = 0.6})
				end
			elseif d == "residential" then
				local art = nearArterial(b, side) and not interior
				if interior and r:NextNumber() < 0.7 then
					-- garden / parking left empty
				elseif art and r:NextNumber() < (math.max(math.abs(b.x0), math.abs(b.z0)) < 3600 and 0.45 or 0.22) then
					if r:NextNumber() < 0.5 then B.apartment(par, r, x0, z0, x1, z1, r:NextInteger(3, 6) * 11 + 6, y0, f)
					elseif w < 40 and r:NextNumber() < 0.4 then B.izakaya(par, r, x0, z0, x1, z1, r:NextInteger(16, 24), y0, f)
					else B.midrise(par, r, x0, z0, x1, z1, r:NextInteger(2, 5) * 12 + 13, y0, f, {cheap = true, signs = false, bladeP = 0.45}) end
				elseif r:NextNumber() < 0.06 then
					B.apartment(par, r, x0, z0, x1, z1, r:NextInteger(2, 4) * 11 + 6, y0, f)
				else
					local hx0, hz0, hx1, hz1 = x0 + 7, z0 + 7, x1 - 7, z1 - 7
					if f[1] == -1 then hx0 = x0 + 2 elseif f[1] == 1 then hx1 = x1 - 2 elseif f[2] == -1 then hz0 = z0 + 2 else hz1 = z1 - 2 end
					B.house(par, r, hx0, hz0, hx1, hz1, r:NextNumber(16, 24), y0, f)
				end
			elseif d == "industrial" then
				B.warehouse(par, r, x0, z0, x1, z1, r:NextNumber(28, 50), y0, f)
			end
			n += 1
		end
	end
	return n
end

-- fill every block of one district (or all) in cells row-by-row
function F.run(district)
	local root = M.root()
	local bf = M.folder(root, "Buildings")
	local df = bf:FindFirstChild(district)
	if df then df:Destroy() end
	df = Instance.new("Folder"); df.Name = district; df.Parent = bf
	local total = 0
	for j = -13, 12 do
		for i = -13, 12 do
			local bl = P.subBlocks(i, j)
			if #bl > 0 and bl[1].district == district then
				local mdl = Instance.new("Model")
				mdl.Name = string.format("C%d_%d", i, j)
				for _, b in ipairs(bl) do total += F.fillBlock(mdl, b) end
				pcall(function() mdl.LevelOfDetail = Enum.ModelLevelOfDetail.StreamingMesh end)
				mdl.Parent = df
				task.wait()
			end
		end
	end
	return total
end

return F
