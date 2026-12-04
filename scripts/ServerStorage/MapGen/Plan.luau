local M = require(game.ServerStorage.MapGen.Lib:Clone())
local P = {}
P.M = M

local G = M.GRID
-- cell i covers x in [i*G, (i+1)*G]; i in -13..12 (clipped to map edge)
function P.cellBounds(i, j)
	local x0 = i * G + ((i >= -M.N) and M.lineW(i) / 2 or 0)
	local x1 = (i + 1) * G - ((i + 1 <= M.N) and M.lineW(i + 1) / 2 or 0)
	local z0 = j * G + ((j >= -M.N) and M.lineW(j) / 2 or 0)
	local z1 = (j + 1) * G - ((j + 1 <= M.N) and M.lineW(j + 1) / 2 or 0)
	x0 = math.max(x0, -M.EDGE); x1 = math.min(x1, M.EDGE)
	z0 = math.max(z0, -M.EDGE); z1 = math.min(z1, M.EDGE)
	return x0, z0, x1, z1
end

function P.cellDistrict(i, j)
	local cx, cz = (i + 0.5) * G, (j + 0.5) * G
	cx = math.clamp(cx, -M.EDGE + 1, M.EDGE - 1)
	cz = math.clamp(cz, -M.EDGE + 1, M.EDGE - 1)
	if M.superAt(cx, cz) then return "super" end
	return M.district(cx, cz)
end

local SPLIT = {
	shibuya = {nx = {0, 1, 1}, nz = {0, 1}, w = 26, sw = 14},
	shinjuku = {nx = {0, 0, 1}, nz = {0, 1}, w = 30, sw = 18},
	ginza = {nx = {0, 1}, nz = {1}, w = 26, sw = 16},
	residential = {nx = {1, 1, 2}, nz = {1, 2}, w = 22, sw = 5},
	industrial = {nx = {0, 1}, nz = {0}, w = 30, sw = 6},
}
P.SPLIT = SPLIT

-- returns list of sub-blocks {x0,z0,x1,z1} and the local street rects
function P.subBlocks(i, j)
	local d = P.cellDistrict(i, j)
	local s = SPLIT[d]
	if not s then return {}, {}, d end
	local x0, z0, x1, z1 = P.cellBounds(i, j)
	local r = M.rng(i, j, 7)
	local nx = M.pick(r, s.nx)
	local nz = M.pick(r, s.nz)
	if x1 - x0 < 260 then nx = 0 end
	if z1 - z0 < 260 then nz = 0 end
	local xs, zs = {x0}, {z0}
	for k = 1, nx do table.insert(xs, x0 + (x1 - x0) * k / (nx + 1) + r:NextNumber(-30, 30)) end
	for k = 1, nz do table.insert(zs, z0 + (z1 - z0) * k / (nz + 1) + r:NextNumber(-30, 30)) end
	table.insert(xs, x1); table.insert(zs, z1)
	local blocks, streets = {}, {}
	local hw = s.w / 2
	for a = 1, #xs - 1 do
		for b = 1, #zs - 1 do
			local bx0 = xs[a] + (a > 1 and hw or 0)
			local bx1 = xs[a + 1] - (a < #xs - 1 and hw or 0)
			local bz0 = zs[b] + (b > 1 and hw or 0)
			local bz1 = zs[b + 1] - (b < #zs - 1 and hw or 0)
			table.insert(blocks, {x0 = bx0, z0 = bz0, x1 = bx1, z1 = bz1, sw = s.sw, district = d, i = i, j = j, k = #blocks + 1})
		end
	end
	for a = 2, #xs - 1 do table.insert(streets, {axis = "z", c = xs[a], a0 = z0, a1 = z1, w = s.w}) end
	for b = 2, #zs - 1 do table.insert(streets, {axis = "x", c = zs[b], a0 = x0, a1 = x1, w = s.w}) end
	return blocks, streets, d
end

function P.forCells(fn)
	for j = -13, 12 do
		for i = -13, 12 do
			fn(i, j)
		end
	end
end

return P
