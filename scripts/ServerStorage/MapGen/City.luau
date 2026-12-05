-- City: procedural street network for the flat city (replaces the old 480 grid).
-- Lattice nodes are jittered, edges curve, ~1/3 of crossings become T's, some become staggered
-- jogs or roundabouts, dead-end corners become sweeping bends, and winding lanes split blocks.
local Ci = {}
local M = require(script.Parent.Lib)
local V3, CF = Vector3.new, CFrame.new
local C, Mat = Color3.fromRGB, Enum.Material
local L = 480
local function ss(a, b, x)
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end
Ci.ss = ss
Ci.HW = {major = 55, art = 22, lane = 12}
Ci.TOP = {major = 0.10, art = 0.08, lane = 0.06}
local HW = Ci.HW

local function inHills(x, z) return x > 2881 and x < 5759 and z > -5759 and z < -2881 end
local function inMtn(x, z) return x < -3361 and z < -2881 end
local function inPark(x, z) return x > -1439 and x < 479 and z > 1441 and z < 2879 end
local function inWater(x, z) return x > -1880 and z > 3400 end
local function outside(x, z) return math.abs(x) > 5761 or math.abs(z) > 5761 end
Ci.inPark = inPark
function Ci.blocked(x, z)
	return inHills(x, z) or inMtn(x, z) or inPark(x, z) or inWater(x, z) or outside(x, z)
end

local function isMajor(k) return k == 0 or k == 5 or k == -5 end
local function vStraight(i, z)
	if isMajor(i) then
		if math.abs(z) <= 2400 then return true end
		if i == 0 and z >= 0 then return true end
		if i == 5 and z >= 2400 then return true end
		return false
	end
	if i == 6 and z <= -2880 then return true end
	if i == -7 and z <= -2880 then return true end
	if (i == -3 or i == 1) and z >= 1440 and z <= 2880 then return true end
	if i == -4 and z >= 3360 then return true end
	if math.abs(i) == 12 then return true end
	return false
end
local function hStraight(j, x)
	if isMajor(j) then
		if math.abs(x) <= 2400 then return true end
		if j == -5 and x <= -2400 then return true end
		return false
	end
	if j == -6 and (x >= 2880 or x <= -3360) then return true end
	if (j == 3 or j == 6) and x >= -1440 and x <= 480 then return true end
	if j == 7 and x >= -1920 then return true end
	if math.abs(j) == 12 then return true end
	return false
end
-- lines carrying elevated structures: junctions must stay on the old 480 spots (pier gaps / ramps)
local function vFixed(i, z) return (math.abs(i) == 5 and math.abs(z) <= 2400) or (i == 5 and z >= 2400) end
local function hFixed(j, x) return (math.abs(j) == 5 and math.abs(x) <= 2400) or (j == -5 and x <= -2400) end
local ANCHOR = {["6,-8"] = true, ["6,-10"] = true, ["7,-6"] = true, ["9,-6"] = true, ["10,-6"] = true,
	["8,-12"] = true, ["11,-12"] = true, ["-7,-7"] = true, ["-8,-6"] = true}
local function sweepV(i, z) return (i == 0 and 100 or 160) * math.sin(z / 1150 + i * 1.7) * ss(2400, 2950, math.abs(z)) end
local function sweepH(j, x) return 160 * math.sin(x / 1150 + j * 2.3) * ss(2400, 2950, math.abs(x)) end

local function cr(p0, p1, p2, p3, t)
	local t2, t3 = t * t, t * t * t
	return 0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)
end
local function resample(raw, step)
	local out = {raw[1]}
	local acc, prev = 0, raw[1]
	for k = 2, #raw do
		local q = raw[k]
		local seg = (q - prev).Magnitude
		while seg > 0 and acc + seg >= step do
			local t = (step - acc) / seg
			prev = prev:Lerp(q, t)
			table.insert(out, prev)
			seg = (q - prev).Magnitude
			acc = 0
		end
		acc += seg
		prev = q
	end
	local last = raw[#raw]
	if (out[#out] - last).Magnitude > 2 then table.insert(out, last) else out[#out] = last end
	return out
end
local function splineSample(ctrl, step)
	local raw = {}
	for k = 2, #ctrl - 2 do
		local p0, p1, p2, p3 = ctrl[k - 1], ctrl[k], ctrl[k + 1], ctrl[k + 2]
		local n = math.max(4, math.ceil((p2 - p1).Magnitude / 3))
		for s = 0, n - 1 do table.insert(raw, cr(p0, p1, p2, p3, s / n)) end
	end
	table.insert(raw, ctrl[#ctrl - 1])
	return resample(raw, step)
end
Ci.resample = resample
local function lineSample(a, b, step)
	local n = math.max(1, math.ceil((b - a).Magnitude / step))
	local out = {}
	for k = 0, n do table.insert(out, a:Lerp(b, k / n)) end
	return out
end

function Ci.plan()
	local nodes, nodeAt, edges = {}, {}, {}
	local rr = M.rng(31, 41, 59)
	local function newNode(p, info)
		local n = {id = #nodes + 1, p = p, edges = {}, alive = true}
		if info then for k, v in pairs(info) do n[k] = v end end
		nodes[n.id] = n
		return n
	end
	local function addEdge(a, b, info)
		local e = {id = #edges + 1, a = a, b = b, alive = true}
		for k, v in pairs(info) do e[k] = v end
		edges[e.id] = e
		a.edges[e] = true; b.edges[e] = true
		return e
	end
	local function removeEdge(e) e.alive = false; e.a.edges[e] = nil; e.b.edges[e] = nil end
	local function restoreEdge(e) e.alive = true; e.a.edges[e] = true; e.b.edges[e] = true end
	local function deg(n) local c = 0 for _ in pairs(n.edges) do c += 1 end return c end
	local function other(e, n) return (e.a == n) and e.b or e.a end
	Ci.deg, Ci.other = deg, other

	-------------------------------------------------- nodes
	for j = -12, 12 do
		for i = -12, 12 do
			local x, z = i * L, j * L
			local okPark = (i == 0) and inPark(x, z)
			if okPark or not Ci.blocked(x, z) then
				local r = M.rng(i, j, 4242)
				local A = 100
				if math.abs(x) < 1000 and math.abs(z) < 1000 then A = 80 end
				if math.abs(x) <= 480 and math.abs(z) <= 480 then A = 0 end
				local dx, dz = r:NextNumber(-A, A), r:NextNumber(-A, A)
				local vs, hs = vStraight(i, z), hStraight(j, x)
				if vs then dx = 0; dz *= 0.6 end
				if hs then dz = 0; dx *= 0.6 end
				if vs and hs then dx, dz = 0, 0 end
				if isMajor(i) and not vs then dx = sweepV(i, z) end
				if isMajor(j) and not hs then dz = sweepH(j, x) end
				if vFixed(i, z) then dz = 0 end
				if hFixed(j, x) then dx = 0 end
				local key = i .. "," .. j
				if ANCHOR[key] then dx, dz = 0, 0 end
				local n = newNode(V3(x + dx, 0, z + dz), {i = i, j = j, anchor = ANCHOR[key] == true, vs = vs, hs = hs,
					major = isMajor(i) or isMajor(j)})
				nodeAt[key] = n
			end
		end
	end
	Ci.nodeAt = nodeAt
	-------------------------------------------------- lattice edges
	local byKey = {}
	for j = -12, 12 do
		for i = -12, 12 do
			local n = nodeAt[i .. "," .. j]
			if n then
				for _, dl in ipairs({{1, 0}, {0, 1}}) do
					local m = nodeAt[(i + dl[1]) .. "," .. (j + dl[2])]
					if m then
						local vert = dl[1] == 0
						local mx, mz = (i + dl[1] * 0.5) * L, (j + dl[2] * 0.5) * L
						if (vert and i == 0) or not Ci.blocked(mx, mz) then
							local major = (vert and isMajor(i)) or ((not vert) and isMajor(j))
							local straight
							if vert then straight = vStraight(i, j * L) and vStraight(i, (j + 1) * L) and vStraight(i, mz)
							else straight = hStraight(j, i * L) and hStraight(j, (i + 1) * L) and hStraight(j, mx) end
							local key = i .. "," .. j .. (vert and "v" or "h")
							local e = addEdge(n, m, {cls = major and "major" or "art", straight = straight, vert = vert,
								line = vert and i or j, key = key, lattice = true})
							byKey[key] = e
						end
					end
				end
			end
		end
	end
	-------------------------------------------------- remove ~1/3 of the minor links (T-junctions, long blocks)
	local cand = {}
	for _, e in ipairs(edges) do
		if e.cls == "art" and not e.straight and not e.a.anchor and not e.b.anchor then table.insert(cand, e) end
	end
	for k = #cand, 2, -1 do local s = rr:NextInteger(1, k); cand[k], cand[s] = cand[s], cand[k] end
	local PREM = {shibuya = 0.12, shinjuku = 0.3, ginza = 0.2, residential = 0.36, industrial = 0.42}
	local removed = {}
	for _, e in ipairs(cand) do
		local mp = (e.a.p + e.b.p) / 2
		local pr = PREM[M.district(mp.X, mp.Z)] or 0.3
		if rr:NextNumber() < pr and deg(e.a) >= 3 and deg(e.b) >= 3 then
			removeEdge(e); table.insert(removed, e)
		end
	end
	local function components()
		local comp, c = {}, 0
		for _, n in ipairs(nodes) do
			if n.alive and not comp[n] and deg(n) > 0 then
				c += 1
				local stack = {n}; comp[n] = c
				while #stack > 0 do
					local x = table.remove(stack)
					for e in pairs(x.edges) do
						local o = other(e, x)
						if not comp[o] then comp[o] = c; table.insert(stack, o) end
					end
				end
			end
		end
		return comp, c
	end
	local comp, nc = components()
	if nc > 1 then
		for _, e in ipairs(removed) do
			if comp[e.a] ~= comp[e.b] then
				restoreEdge(e)
				comp, nc = components()
				if nc == 1 then break end
			end
		end
	end
	Ci.components = nc
	local function edgeTo(n, i, j)
		for e in pairs(n.edges) do
			local o = other(e, n)
			if o.i == i and o.j == j then return e end
		end
	end
	local function touchesMajor(n)
		for e in pairs(n.edges) do if e.cls == "major" then return true end end
		return false
	end
	-------------------------------------------------- staggered crossroads (two offset T's)
	local nStag = 0
	for idx = 1, #nodes do
		local n = nodes[idx]
		if n.i and not n.anchor and not n.vs and not n.hs and deg(n) == 4 and not touchesMajor(n) then
			local d = M.district(n.p.X, n.p.Z)
			if d ~= "shibuya" and rr:NextNumber() < 0.4 then
				local N, S = edgeTo(n, n.i, n.j - 1), edgeTo(n, n.i, n.j + 1)
				local W, E = edgeTo(n, n.i - 1, n.j), edgeTo(n, n.i + 1, n.j)
				if N and S and W and E then
					local through, sides
					if rr:NextNumber() < 0.5 then through, sides = {W, E}, {N, S} else through, sides = {N, S}, {W, E} end
					local o1, o2 = other(through[1], n), other(through[2], n)
					local u = (o2.p - o1.p).Unit
					local s = rr:NextNumber(34, 58)
					local nb = newNode(n.p + u * s, {stag = true})
					n.p = n.p - u * s
					n.stag = true
					local function reattach(e, from, to)
						from.edges[e] = nil
						if e.a == from then e.a = to else e.b = to end
						to.edges[e] = true
					end
					reattach(through[2], n, nb)
					reattach(rr:NextNumber() < 0.5 and sides[1] or sides[2], n, nb)
					addEdge(n, nb, {cls = "art", straight = true, link = true})
					nStag += 1
				end
			end
		end
	end
	-------------------------------------------------- roundabouts
	Ci.rounds = {}
	for _, n in ipairs(nodes) do
		if n.i and not n.anchor and not n.vs and not n.hs and not n.stag and deg(n) >= 3 and not touchesMajor(n) then
			local d = M.district(n.p.X, n.p.Z)
			if d ~= "shibuya" and rr:NextNumber() < 0.2 then
				local ok = true
				for _, q in ipairs(Ci.rounds) do if (q.p - n.p).Magnitude < 1000 then ok = false end end
				if ok then n.round = rr:NextNumber(40, 52); table.insert(Ci.rounds, n) end
			end
		end
	end
	-------------------------------------------------- edge geometry
	local AMP = {shibuya = 32, shinjuku = 45, ginza = 35, residential = 60, industrial = 45}
	local function shape(e)
		local a, b = e.a.p, e.b.p
		if e.straight then e.pts = lineSample(a, b, 8); return end
		if e.cls == "major" then
			local ai, aj, bi, bj = e.a.i, e.a.j, e.b.i, e.b.j
			local pa = nodeAt[(2 * ai - bi) .. "," .. (2 * aj - bj)]
			local pb = nodeAt[(2 * bi - ai) .. "," .. (2 * bj - aj)]
			local p0 = pa and pa.p or (a - (b - a))
			local p3 = pb and pb.p or (b + (b - a))
			e.pts = splineSample({p0, a, b, p3}, 8)
			return
		end
		local r = M.rng(e.id, 7, 77)
		local v = b - a
		local len = v.Magnitude
		local u = v / len
		local nrm = V3(-u.Z, 0, u.X)
		local mp = (a + b) / 2
		local amp = (AMP[M.district(mp.X, mp.Z)] or 50) * (e.cls == "lane" and 0.6 or 1)
		local sign = r:NextNumber() < 0.5 and -1 or 1
		local st = r:NextNumber()
		local o1, o2
		if st < 0.28 then
			local s = r:NextNumber(0.5, 1) * amp * sign; o1, o2 = s, -s
		elseif st < 0.75 then
			local s = r:NextNumber(0.4, 1) * amp * sign; o1, o2 = s, s * r:NextNumber(0.6, 1.2)
		else
			o1, o2 = r:NextNumber(-0.25, 0.25) * amp, r:NextNumber(-0.25, 0.25) * amp
		end
		if len < 260 then o1 *= len / 260; o2 *= len / 260 end
		local c1 = a + v * 0.33 + nrm * o1
		local c2 = a + v * 0.67 + nrm * o2
		e.pts = splineSample({a - (c1 - a), a, c1, c2, b, b + (b - c2)}, 8)
	end
	for _, e in ipairs(edges) do if e.alive then shape(e) end end
	-------------------------------------------------- winding lanes through blocks
	local PLANE = {shibuya = 0.7, shinjuku = 0.25, ginza = 0.5, residential = 0.55, industrial = 0.15}
	local splits = {} -- edge -> list of {k, lane, endTag}
	local laneDefs = {}
	local function arcAt(e, k)
		local s = 0
		for q = 2, k do s += (e.pts[q] - e.pts[q - 1]).Magnitude end
		return s
	end
	local function pickSplit(e)
		if not e or not e.alive or e.cls ~= "art" or e.link then return nil end
		local n = #e.pts
		for attempt = 1, 4 do
			local k = math.floor(n * rr:NextNumber(0.33, 0.67))
			local s = arcAt(e, k)
			local total = arcAt(e, n)
			if s > 90 and total - s > 90 then
				local ok = true
				for _, q in ipairs(splits[e] or {}) do if math.abs(arcAt(e, q.k) - s) < 80 then ok = false end end
				if ok then return k end
			end
		end
		return nil
	end
	for j = -12, 11 do
		for i = -12, 11 do
			local cx, cz = (i + 0.5) * L, (j + 0.5) * L
			if not Ci.blocked(cx, cz) then
				local d = M.district(cx, cz)
				if rr:NextNumber() < (PLANE[d] or 0) then
					local top, bot = byKey[i .. "," .. j .. "h"], byKey[i .. "," .. (j + 1) .. "h"]
					local lef, rig = byKey[i .. "," .. j .. "v"], byKey[(i + 1) .. "," .. j .. "v"]
					local pairsList = rr:NextNumber() < 0.5 and {{top, bot}, {lef, rig}} or {{lef, rig}, {top, bot}}
					for _, pr in ipairs(pairsList) do
						local e1, e2 = pr[1], pr[2]
						local k1, k2 = pickSplit(e1), pickSplit(e2)
						if k1 and k2 then
							splits[e1] = splits[e1] or {}; splits[e2] = splits[e2] or {}
							local def = {}
							table.insert(splits[e1], {k = k1, def = def, tag = 1})
							table.insert(splits[e2], {k = k2, def = def, tag = 2})
							table.insert(laneDefs, def)
							break
						end
					end
				end
			end
		end
	end
	-- perform splits (highest index first so earlier indices stay valid)
	local splitEdges = {}
	for e in pairs(splits) do table.insert(splitEdges, e) end
	table.sort(splitEdges, function(x, y) return x.id < y.id end)
	for _, e in ipairs(splitEdges) do
		local list = splits[e]
		table.sort(list, function(x, y) return x.k > y.k end)
		for _, q in ipairs(list) do
			local p = e.pts[q.k]
			local nn = newNode(p, {laneJoin = true})
			local tail = {}
			for t = q.k, #e.pts do table.insert(tail, e.pts[t]) end
			local head = {}
			for t = 1, q.k do table.insert(head, e.pts[t]) end
			local b = e.b
			e.b.edges[e] = nil
			e.b = nn; nn.edges[e] = true
			e.pts = head
			local e2 = addEdge(nn, b, {cls = e.cls, straight = e.straight, pts = tail})
			q.def[q.tag] = nn
		end
	end
	for _, def in ipairs(laneDefs) do
		local a, b = def[1], def[2]
		if a and b then
			local e = addEdge(a, b, {cls = "lane"})
			shape(e)
		end
	end
	-------------------------------------------------- dead-end corners -> sweeping bends
	local nBend = 0
	for _, n in ipairs(nodes) do
		if n.alive and deg(n) == 2 and not n.anchor and not n.round and not n.laneJoin then
			local es = {}
			for e in pairs(n.edges) do table.insert(es, e) end
			table.sort(es, function(x, y) return x.id < y.id end)
			local e1, e2 = es[1], es[2]
			if e1.cls ~= "major" and e2.cls ~= "major" and other(e1, n) ~= other(e2, n) then
				local A, B = other(e1, n), other(e2, n)
				local p1 = {}
				if e1.b == n then p1 = e1.pts else for t = #e1.pts, 1, -1 do table.insert(p1, e1.pts[t]) end end
				local p2 = {}
				if e2.a == n then p2 = e2.pts else for t = #e2.pts, 1, -1 do table.insert(p2, e2.pts[t]) end end
				local d1 = (p1[#p1 - 2] - n.p).Unit
				local d2 = (p2[3] - n.p).Unit
				local ang = math.acos(math.clamp(d1:Dot(d2), -1, 1))
				if ang < math.rad(155) then
					local len1, len2 = (#p1 - 1) * 8, (#p2 - 1) * 8
					local D = math.min(rr:NextNumber(70, 130), 0.42 * len1, 0.42 * len2)
					local k1 = math.max(2, #p1 - math.floor(D / 8))
					local k2 = math.min(#p2 - 1, 1 + math.floor(D / 8))
					local Q1, Q2 = p1[k1], p2[k2]
					local pts = {}
					for t = 1, k1 do table.insert(pts, p1[t]) end
					local raw = {}
					for s = 1, 24 do
						local t = s / 24
						table.insert(raw, Q1 * (1 - t) ^ 2 + n.p * 2 * (1 - t) * t + Q2 * t * t)
					end
					for _, q in ipairs(raw) do table.insert(pts, q) end
					for t = k2 + 1, #p2 do table.insert(pts, p2[t]) end
					removeEdge(e1); removeEdge(e2)
					n.alive = false
					local cls = (e1.cls == "lane" and e2.cls == "lane") and "lane" or "art"
					addEdge(A, B, {cls = cls, pts = resample(pts, 8), bend = true})
					nBend += 1
				end
			end
		end
	end
	-------------------------------------------------- finalize
	Ci.nodes, Ci.edges = {}, {}
	for _, n in ipairs(nodes) do if n.alive and deg(n) > 0 then table.insert(Ci.nodes, n) end end
	for _, e in ipairs(edges) do
		if e.alive then
			e.hw = HW[e.cls]
			local len = 0
			e.cum = {0}
			for t = 2, #e.pts do len += (e.pts[t] - e.pts[t - 1]).Magnitude; e.cum[t] = len end
			e.len = len
			table.insert(Ci.edges, e)
		end
	end
	local stats = {nodes = #Ci.nodes, edges = #Ci.edges, removed = #removed, stag = nStag, rounds = #Ci.rounds,
		lanes = #laneDefs, bends = nBend, comps = Ci.components}
	local total = {major = 0, art = 0, lane = 0}
	local degs = {0, 0, 0, 0, 0, 0}
	for _, e in ipairs(Ci.edges) do total[e.cls] += e.len end
	for _, n in ipairs(Ci.nodes) do local d = deg(n); degs[d] = (degs[d] or 0) + 1 end
	stats.len = total
	stats.degs = degs
	return stats
end

------------------------------------------------------------------ occupancy raster (4-stud cells)
local RX0, RZ0, RC = -5960, -5960, 4
local RN = 2980
local function rIdx(x, z)
	local ix, iz = math.floor((x - RX0) / RC), math.floor((z - RZ0) / RC)
	if ix < 0 or iz < 0 or ix >= RN or iz >= RN then return nil end
	return iz * RN + ix
end
Ci.rIdx = rIdx

-- point / tangent at arc length s along an edge
function Ci.pointAt(e, s)
	local cum, pts = e.cum, e.pts
	s = math.clamp(s, 0, e.len)
	local lo, hi = 1, #pts
	while hi - lo > 1 do
		local mid = (lo + hi) // 2
		if cum[mid] <= s then lo = mid else hi = mid end
	end
	local seg = cum[hi] - cum[lo]
	local t = seg > 0 and (s - cum[lo]) / seg or 0
	local p = pts[lo]:Lerp(pts[hi], t)
	local tan = (pts[hi] - pts[lo])
	tan = V3(tan.X, 0, tan.Z)
	tan = tan.Magnitude > 0 and tan.Unit or V3(1, 0, 0)
	return p, tan
end

-- junction geometry: arms sorted by angle, corner fillets, trims
function Ci.junctions(rng)
	local deg, other = Ci.deg, Ci.other
	for _, n in ipairs(Ci.nodes) do
		local arms = {}
		for e in pairs(n.edges) do
			local fromA = (e.a == n)
			local dist = math.min(26, e.len / 3)
			local q = Ci.pointAt(e, fromA and dist or (e.len - dist))
			local d = V3(q.X - n.p.X, 0, q.Z - n.p.Z)
			d = d.Magnitude > 0 and d.Unit or V3(1, 0, 0)
			table.insert(arms, {e = e, fromA = fromA, d = d, hw = e.hw, ang = math.atan2(d.Z, d.X), trimL = 0, trimR = 0})
		end
		table.sort(arms, function(a, b) return a.ang < b.ang end)
		n.arms = arms
		n.corners = {}
		local hwMax = 0
		for _, a in ipairs(arms) do hwMax = math.max(hwMax, a.hw) end
		n.hwMax = hwMax
		local plateR = hwMax + 1
		n.scramble = (n.i == 0 and n.j == 0)
		if #arms >= 3 and not n.round and not n.scramble then
			local r = M.rng(n.id, 3, 9)
			for k = 1, #arms do
				local A, B = arms[k], arms[k % #arms + 1]
				local g = (B.ang - A.ang) % (2 * math.pi)
				if g > 1e-3 and g < math.rad(165) then
					local nA = V3(-A.d.Z, 0, A.d.X)   -- A's side facing B
					local nB = V3(B.d.Z, 0, -B.d.X)   -- B's side facing A
					-- intersection of the two edge lines
					local pA, pB = n.p + nA * A.hw, n.p + nB * B.hw
					local den = A.d.X * B.d.Z - A.d.Z * B.d.X
					if math.abs(den) > 1e-4 then
						local dx, dz = pB.X - pA.X, pB.Z - pA.Z
						local t = (dx * B.d.Z - dz * B.d.X) / den
						local P = pA + A.d * t
						local cls = (A.e.cls == "lane" and B.e.cls == "lane") and "lane" or ((A.e.cls == "major" or B.e.cls == "major") and "major" or "art")
						local rc = cls == "lane" and r:NextNumber(5, 12) or (cls == "major" and r:NextNumber(14, 30) or r:NextNumber(8, 34))
						local tdist = rc / math.tan(g / 2)
						if tdist > 70 then tdist = 70; rc = tdist * math.tan(g / 2) end
						local T1, T2 = P + A.d * tdist, P + B.d * tdist
						local bis = (A.d + B.d)
						bis = bis.Magnitude > 1e-3 and bis.Unit or nA
						local Cc = P + bis * (rc / math.sin(g / 2))
						local arc = {T1}
						local a1 = math.atan2(T1.Z - Cc.Z, T1.X - Cc.X)
						local a2 = math.atan2(T2.Z - Cc.Z, T2.X - Cc.X)
						local da = (a2 - a1 + math.pi) % (2 * math.pi) - math.pi
						local aa = a1 + da / 2
						table.insert(arc, Cc + V3(math.cos(aa), 0, math.sin(aa)) * rc)
						table.insert(arc, T2)
						table.insert(n.corners, {P = P, arc = arc, A = A, B = B})
						A.trimL = math.max(A.trimL, (T1 - n.p):Dot(A.d))
						B.trimR = math.max(B.trimR, (T2 - n.p):Dot(B.d))
						plateR = math.max(plateR, math.min((P - n.p).Magnitude, 90))
					end
				end
			end
		end
		n.plateR = plateR
		for _, a in ipairs(arms) do
			local mt
			if n.round then
				mt = n.round + 13 + 6
				a.trimL, a.trimR = n.round + 11, n.round + 11
			elseif #arms >= 3 then
				local oth = 0
				for _, b in ipairs(arms) do if b ~= a then oth = math.max(oth, b.hw) end end
				mt = math.max(a.trimL, a.trimR, oth + 2) + 2
			else
				mt = 0
			end
			a.mt = mt
			-- store on the edge end
			if a.fromA then a.e.trimA = a else a.e.trimB = a end
		end
	end
end

-- reserved / blocked test for a world point
local function padBlocked(x, z)
	if Ci.blocked(x, z) then return true end
	local d = M.district(x, z)
	return not (d == "shibuya" or d == "shinjuku" or d == "ginza" or d == "residential" or d == "industrial")
end

function Ci.rasterize()
	local buf = buffer.create(RN * RN)
	Ci.buf = buf
	local function mark(x, z, v)
		local i = rIdx(x, z)
		if i then buffer.writeu8(buf, i, v) end
	end
	local function disc(c, R, v)
		for x = c.X - R, c.X + R, 3 do
			for z = c.Z - R, c.Z + R, 3 do
				if (x - c.X) ^ 2 + (z - c.Z) ^ 2 <= R * R then mark(x, z, v) end
			end
		end
	end
	Ci.mark, Ci.disc = mark, disc
	for _, e in ipairs(Ci.edges) do
		local R = e.hw + 2
		local s = 0
		while s <= e.len do
			local p, t = Ci.pointAt(e, s)
			local nrm = V3(-t.Z, 0, t.X)
			for o = -R, R, 2.5 do mark(p.X + nrm.X * o, p.Z + nrm.Z * o, 1) end
			s += 2.5
		end
	end
	for _, n in ipairs(Ci.nodes) do
		if n.round then disc(n.p, n.round + 13 + 8, 1)
		elseif #n.arms >= 3 then
			disc(n.p, n.plateR + 6, 1)
			for _, cnr in ipairs(n.corners) do disc(cnr.P, 9, 1) end
		end
	end
	-- reserved capsules (railway, ring corners) and landmark rects
	for _, rs in ipairs(M.RESERVE) do
		local a, b = V3(rs.ax, 0, rs.az), V3(rs.bx, 0, rs.bz)
		local len = (b - a).Magnitude
		local steps = math.max(1, math.ceil(len / 6))
		for k = 0, steps do disc(a:Lerp(b, k / steps), rs.r + 4, 3) end
	end
	for _, q in ipairs(M.RESERVE_RECT) do
		for x = q.x0 - 4, q.x1 + 4, 3 do for z = q.z0 - 4, q.z1 + 4, 3 do mark(x, z, 3) end end
	end
end

-- test / mark an oriented rectangle
local function rectFree(c, t, n, w, d)
	local buf = Ci.buf
	local hw, hd = w / 2, d / 2
	for _, cc in ipairs({{-1, -1}, {1, -1}, {-1, 1}, {1, 1}}) do
		local p = c + t * hw * cc[1] + n * hd * cc[2]
		if padBlocked(p.X, p.Z) then return false end
	end
	local u = -hw
	while true do
		local v = -hd
		while true do
			local i = rIdx(c.X + t.X * u + n.X * v, c.Z + t.Z * u + n.Z * v)
			if not i or buffer.readu8(buf, i) ~= 0 then return false end
			if v >= hd then break end
			v = math.min(v + 3, hd)
		end
		if u >= hw then break end
		u = math.min(u + 3, hw)
	end
	return true
end
local function rectMark(c, t, n, w, d, val)
	local hw, hd = w / 2, d / 2
	local u = -hw
	while u <= hw do
		local v = -hd
		while v <= hd do
			Ci.mark(c.X + t.X * u + n.X * v, c.Z + t.Z * u + n.Z * v, val)
			v += 2
		end
		u += 2
	end
end

------------------------------------------------------------------ building plots along every street
local DP = {
	shibuya = {fw = {26, 48}, fd = {24, 40}, set = 3, gap = 1, rows = 2},
	shinjuku = {fw = {60, 110}, fd = {55, 100}, set = 10, gap = 12, rows = 2},
	ginza = {fw = {40, 70}, fd = {36, 60}, set = 3, gap = 0, rows = 2},
	residential = {fw = {22, 34}, fd = {16, 24}, set = 4, gap = 3, rows = 2},
	industrial = {fw = {60, 120}, fd = {40, 80}, set = 10, gap = 10, rows = 2},
}
Ci.DP = DP
function Ci.makePads()
	local pads = {}
	Ci.pads = pads
	local order = {}
	for _, e in ipairs(Ci.edges) do table.insert(order, e) end
	local rank = {major = 1, art = 2, lane = 3}
	table.sort(order, function(a, b) if rank[a.cls] ~= rank[b.cls] then return rank[a.cls] < rank[b.cls] end return a.id < b.id end)
	for _, e in ipairs(order) do
		local r = M.rng(e.id, 55, 5)
		for _, side in ipairs({1, -1}) do
			local s0 = (e.trimA and e.trimA.mt or 0) + 4
			local s1 = e.len - (e.trimB and e.trimB.mt or 0) - 4
			local s = s0
			while s < s1 - 10 do
				local p0, t0 = Ci.pointAt(e, s)
				local nrm0 = V3(-t0.Z, 0, t0.X) * side
				local probe = p0 + nrm0 * (e.hw + 25)
				local dist = M.district(probe.X, probe.Z)
				local prm = DP[dist]
				if not prm or padBlocked(probe.X, probe.Z) then
					s += 16
				else
					local res = (dist == "residential")
					local big = res and (e.cls ~= "lane") and r:NextNumber() < 0.3
					local w = big and r:NextNumber(26, 44) or r:NextNumber(prm.fw[1], prm.fw[2])
					local d = big and r:NextNumber(22, 36) or r:NextNumber(prm.fd[1], prm.fd[2])
					if s + w > s1 then w = s1 - s end
					local placed = false
					for attempt = 1, 3 do
						if w >= 12 then
							local pc, tc = Ci.pointAt(e, s + w / 2)
							local nc = V3(-tc.Z, 0, tc.X) * side
							local off = e.hw + prm.set + 4 + d / 2
							local c = pc + nc * off
							if rectFree(c, tc, nc, w, d) then
								rectMark(c, tc, nc, w + prm.gap, d + prm.gap, 2)
								table.insert(pads, {c = c, t = tc, n = nc, w = w, d = d, dist = dist, row = 0, big = big,
									cls = e.cls, seed = e.id * 1000 + #pads})
								placed = true
								-- rows behind (fill the block interior)
								local offk, dk = off, d
								for row = 1, prm.rows - 1 do
									local w2 = res and r:NextNumber(prm.fw[1], prm.fw[2]) or w * r:NextNumber(0.8, 1.1)
									local d2 = res and r:NextNumber(prm.fd[1], prm.fd[2]) or r:NextNumber(prm.fd[1], prm.fd[2])
									local o2 = offk + dk / 2 + prm.gap + 2 + d2 / 2
									local c2 = pc + nc * o2
									if rectFree(c2, tc, nc, w2, d2) then
										rectMark(c2, tc, nc, w2 + prm.gap, d2 + prm.gap, 2)
										table.insert(pads, {c = c2, t = tc, n = nc, w = w2, d = d2, dist = dist, row = row,
											cls = e.cls, seed = e.id * 1000 + #pads})
										offk, dk = o2, d2
									else
										break
									end
								end
								break
							end
						end
						w *= 0.65; d *= 0.8
					end
					s += placed and (w + prm.gap + 0.5) or 7
				end
			end
		end
	end
	return #pads
end

------------------------------------------------------------------ builders
local B = require(script.Parent.Build)
local PR = require(script.Parent.Props)
local DECO, SOLID = M.DECO, M.SOLID
local ASPH = C(84, 84, 90)
local WHITE, YEL = C(228, 228, 222), C(240, 190, 40)
local CURB = C(178, 175, 168)
Ci.ASPH = ASPH

local function chords(pts, maxLen, tol)
	local out = {}
	local s = 1
	while s < #pts do
		local e = s + 1
		while e + 1 <= #pts do
			local cand = e + 1
			local a, b = pts[s], pts[cand]
			local ab = V3(b.X - a.X, 0, b.Z - a.Z)
			local l = ab.Magnitude
			if l > maxLen then break end
			local u = ab / l
			local ok = true
			for k = s + 1, cand - 1 do
				local v = V3(pts[k].X - a.X, 0, pts[k].Z - a.Z)
				if (v - u * v:Dot(u)).Magnitude > tol then ok = false break end
			end
			if not ok then break end
			e = cand
		end
		table.insert(out, {s, e})
		s = e
	end
	return out
end

local function subPts(e, sa, sb)
	if sb - sa < 1 then return nil end
	local out = {}
	local p0 = Ci.pointAt(e, sa)
	table.insert(out, p0)
	for k = 1, #e.pts do
		local s = e.cum[k]
		if s > sa + 0.5 and s < sb - 0.5 then table.insert(out, e.pts[k]) end
	end
	local p1 = Ci.pointAt(e, sb)
	table.insert(out, p1)
	return out
end

-- ribbon of oriented boxes following pts, laterally offset by off
local function strips(par, pts, off, width, thick, top, color, mat, opts, maxLen, extend)
	if not pts or #pts < 2 then return end
	local ch = chords(pts, math.max(maxLen or 180, 180), 0.6)
	for idx, c in ipairs(ch) do
		local a, b = pts[c[1]], pts[c[2]]
		local d = V3(b.X - a.X, 0, b.Z - a.Z)
		local len = d.Magnitude
		if len > 0.05 then
			local u = d / len
			local nrm = V3(-u.Z, 0, u.X)
			local ext = 0
			if extend then
				local nxt = ch[idx + 1]
				if nxt then
					local d2 = pts[nxt[2]] - pts[nxt[1]]
					d2 = V3(d2.X, 0, d2.Z)
					if d2.Magnitude > 0 then
						local ang = math.acos(math.clamp(u:Dot(d2.Unit), -1, 1))
						ext = width * math.tan(math.min(ang, 1.2) / 2) + 0.4
					end
				end
			end
			local mid = (a + b) / 2 + nrm * off
			local y = top - thick / 2
			M.part(par, V3(width, thick, len + ext), CFrame.lookAt(V3(mid.X, y, mid.Z), V3(mid.X + u.X, y, mid.Z + u.Z)), color, mat, opts)
		end
	end
end
Ci.strips = strips

local function disc(par, p, R, top, thick, color, mat, opts)
	local d = M.part(par, V3(thick, R * 2, R * 2), CF(p.X, top - thick / 2, p.Z) * CFrame.Angles(0, 0, math.pi / 2), color, mat, opts)
	d.Shape = Enum.PartType.Cylinder
	return d
end

local function tri(par, a, b, c, top, thick, color, mat, opts)
	local y = top - thick / 2
	a, b, c = V3(a.X, y, a.Z), V3(b.X, y, b.Z), V3(c.X, y, c.Z)
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then c, a = a, c
	elseif acd > bcd and acd > abd then a, b = b, a end
	ab, ac, bc = b - a, c - a, c - b
	local right = ac:Cross(ab)
	if right.Magnitude < 1e-3 then return end
	right = right.Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	if height < 0.05 then return end
	M.part(par, V3(thick, height, math.max(0.05, math.abs(ab:Dot(back)))), CFrame.fromMatrix((a + b) / 2, right, up, back), color, mat, opts, "WedgePart")
	M.part(par, V3(thick, height, math.max(0.05, math.abs(ac:Dot(back)))), CFrame.fromMatrix((a + c) / 2, -right, up, -back), color, mat, opts, "WedgePart")
end
Ci.tri = tri

local function arcRing(par, p, rr, width, top, thick, color, mat, opts, segs, every, skip)
	for k = 0, segs - 1, every or 1 do
		local a0, a1 = k / segs * 2 * math.pi, (k + 1) / segs * 2 * math.pi
		local am = (a0 + a1) / 2
		if not (skip and skip(am)) then
			local q0 = p + V3(math.cos(a0), 0, math.sin(a0)) * rr
			local q1 = p + V3(math.cos(a1), 0, math.sin(a1)) * rr
			local mid = (q0 + q1) / 2
			local y = top - thick / 2
			M.part(par, V3(width, thick, (q1 - q0).Magnitude + 0.3), CFrame.lookAt(V3(mid.X, y, mid.Z), V3(q1.X, y, q1.Z)), color, mat, opts)
		end
	end
end

local CENTRAL = {shibuya = true, shinjuku = true, ginza = true}
local function centralAt(p)
	return CENTRAL[M.district(p.X, p.Z)] == true
end

-- under the elevated expressway / spurs (no median trees there)
local function underDeck(p)
	local x, z = p.X, p.Z
	if math.abs(math.abs(x) - 2400) < 70 and math.abs(z) <= 2460 then return true end
	if math.abs(math.abs(z) - 2400) < 70 and math.abs(x) <= 2460 then return true end
	if math.abs(z + 2400) < 70 and x < -2400 then return true end
	if math.abs(x - 2400) < 70 and z > 2400 then return true end
	return false
end
Ci.underDeck = underDeck

function Ci.buildEdge(par, e)
	local top = Ci.TOP[e.cls] + 0.012 * (e.id % 4)
	local hw = e.hw
	local tA, tB = e.trimA, e.trimB
	local sa = (tA and e.a.round) and (e.a.round + 11) or 0
	local sb = e.len - ((tB and e.b.round) and (e.b.round + 11) or 0)
	-- asphalt
	strips(par, subPts(e, sa, sb), 0, hw * 2, 2, top, ASPH, Mat.Asphalt, SOLID, e.cls == "major" and 200 or 140, true)
	-- markings window
	local ma = tA and tA.mt or 0
	local mb = e.len - (tB and tB.mt or 0)
	local cwA = tA and tA.crosswalk
	local cwB = tB and tB.crosswalk
	if cwA then ma += 10 end
	if cwB then mb -= 10 end
	local mp = subPts(e, ma, mb)
	local mtop = top + 0.06
	if mp then
		strips(par, mp, hw - 1.4, 0.55, 0.1, mtop, WHITE, Mat.SmoothPlastic, DECO, 140)
		strips(par, mp, -(hw - 1.4), 0.55, 0.1, mtop, WHITE, Mat.SmoothPlastic, DECO, 140)
		if e.cls == "art" then
			local res = not centralAt(e.pts[math.max(1, #e.pts // 2)])
			strips(par, mp, 0, 0.5, 0.1, mtop, res and WHITE or YEL, Mat.SmoothPlastic, DECO, 140)
		elseif e.cls == "major" then
			-- planted median + dashed lane lines
			local mid = e.pts[math.max(1, #e.pts // 2)]
			strips(par, mp, 0, 8, 0.75, top + 0.65, CURB, Mat.Concrete, SOLID, 200)
			if not underDeck(mid) then
				strips(par, mp, 0, 6.6, 0.2, top + 0.72, C(70, 108, 55), Mat.Grass, DECO, 200)
			end
			for _, off in ipairs({29.5, -29.5}) do
				local s = ma + 6
				while s + 10 < mb do
					local p1, t1 = Ci.pointAt(e, s)
					local p2 = Ci.pointAt(e, s + 10)
					local nrm = V3(-t1.Z, 0, t1.X)
					local q1, q2 = p1 + nrm * off, p2 + nrm * off
					local midp = (q1 + q2) / 2
					M.part(par, V3(0.5, 0.1, 10), CFrame.lookAt(V3(midp.X, mtop - 0.05, midp.Z), V3(q2.X, mtop - 0.05, q2.Z)), WHITE, Mat.SmoothPlastic, DECO)
					s += 36
				end
			end
		end
	end
	-- curbs (each side trimmed by the corner fillet at that end)
	local function trims(arm, sideIsLeftOfArm)
		if not arm then return 0 end
		return sideIsLeftOfArm and arm.trimL or arm.trimR
	end
	-- +nrm side: left of arm at A, right of arm at B
	local c1a, c1b = trims(tA, true), trims(tB, false)
	local c2a, c2b = trims(tA, false), trims(tB, true)
	strips(par, subPts(e, c1a, e.len - c1b), hw + 0.4, 0.9, 0.35, 0.3, CURB, Mat.Concrete, DECO, 140)
	strips(par, subPts(e, c2a, e.len - c2b), -(hw + 0.4), 0.9, 0.35, 0.3, CURB, Mat.Concrete, DECO, 140)
	-- crosswalks
	for _, cw in ipairs({{tA, true}, {tB, false}}) do
		local arm, atA = cw[1], cw[2]
		if arm and arm.crosswalk then
			local sC = atA and (arm.mt + 4) or (e.len - arm.mt - 4)
			local p, t = Ci.pointAt(e, sC)
			local nrm = V3(-t.Z, 0, t.X)
			local o = -hw + 3
			while o <= hw - 3 do
				local q = p + nrm * o
				M.part(par, V3(2.2, 0.1, 7), CFrame.lookAt(V3(q.X, mtop - 0.05, q.Z), V3(q.X + t.X, mtop - 0.05, q.Z + t.Z)), WHITE, Mat.SmoothPlastic, DECO)
				o += 4.6
			end
			-- stop line
			local sS = atA and (arm.mt + 9) or (e.len - arm.mt - 9)
			local ps, ts = Ci.pointAt(e, sS)
			local ns = V3(-ts.Z, 0, ts.X)
			local side = atA and 1 or -1
			local q = ps + ns * side * (hw / 2)
			M.part(par, V3(hw - 2, 0.1, 0.9), CFrame.lookAt(V3(q.X, mtop - 0.05, q.Z), V3(q.X + ts.X, mtop - 0.05, q.Z + ts.Z)), WHITE, Mat.SmoothPlastic, DECO)
		end
	end
end

local ISLAND = {"tree", "fountain", "monument", "sakura", "torii"}
function Ci.buildNode(par, n)
	if n.round then
		local R = n.round
		local Ro, Ri = R + 13, R - 13
		local p = n.p
		disc(par, p, Ro, 0.125, 2, ASPH, Mat.Asphalt, SOLID)
		disc(par, p, Ri, 0.8, 1.5, CURB, Mat.Concrete, SOLID)
		disc(par, p, Ri - 1.2, 0.86, 0.2, C(72, 112, 58), Mat.Grass, DECO)
		arcRing(par, p, R, 0.5, 0.2, 0.1, WHITE, Mat.SmoothPlastic, DECO, 36, 2)
		arcRing(par, p, Ri + 1.4, 0.5, 0.2, 0.1, WHITE, Mat.SmoothPlastic, DECO, 30)
		local function inArm(am)
			for _, a in ipairs(n.arms) do
				local da = math.abs((am - a.ang + math.pi) % (2 * math.pi) - math.pi)
				if da < math.asin(math.min(1, (a.hw + 4) / Ro)) then return true end
			end
			return false
		end
		arcRing(par, p, Ro - 1.4, 0.5, 0.2, 0.1, WHITE, Mat.SmoothPlastic, DECO, 40, 1, inArm)
		arcRing(par, p, Ro + 0.4, 0.9, 0.3, 0.35, CURB, Mat.Concrete, DECO, 40, 1, inArm)
		-- island decoration
		local r = M.rng(n.id, 8, 1)
		local kind = ISLAND[r:NextInteger(1, #ISLAND)]
		local base = p + V3(0, 0.86, 0)
		if kind == "tree" or kind == "sakura" then
			local h = kind == "tree" and 34 or 26
			M.cylPart(par, p.X, base.Y, p.Z, base.Y + h * 0.5, 2.4, C(85, 62, 45), Mat.Wood, DECO)
			M.ball(par, base + V3(0, h * 0.75, 0), h * 0.9, kind == "tree" and C(60, 100, 45) or C(250, 185, 210), Mat.Grass, DECO)
			for k = 0, 3 do
				local a = k * math.pi / 2 + 0.4
				local q = base + V3(math.cos(a), 0, math.sin(a)) * (Ri - 5)
				M.part(par, V3(1.6, 3, 1.6), CF(q + V3(0, 1.5, 0)), C(150, 148, 140), Mat.Slate, DECO)
				local lamp = M.part(par, V3(1.4, 1.2, 1.4), CF(q + V3(0, 3.6, 0)), C(255, 210, 140), Mat.Neon, DECO)
			end
		elseif kind == "fountain" then
			disc(par, p, Ri - 6, base.Y + 1.6, 1.6, C(160, 158, 150), Mat.Slate, DECO)
			disc(par, p, Ri - 7.5, base.Y + 1.7, 0.2, C(60, 140, 200), Mat.Glass, DECO).Transparency = 0.2
			M.cylPart(par, p.X, base.Y, p.Z, base.Y + 9, 3, C(170, 168, 160), Mat.Slate, DECO)
			local spray = M.part(par, V3(2, 10, 2), CF(p + V3(0, base.Y + 13 - p.Y, 0)), C(170, 220, 255), Mat.Neon, DECO)
			spray.Transparency = 0.5
			local pl = Instance.new("PointLight"); pl.Color = C(120, 200, 255); pl.Range = 30; pl.Brightness = 2; pl.Parent = spray
		elseif kind == "monument" then
			M.part(par, V3(6, 4, 6), CF(base + V3(0, 2, 0)), C(150, 148, 140), Mat.Granite, DECO)
			M.part(par, V3(3.2, 34, 3.2), CF(base + V3(0, 21, 0)), C(200, 198, 190), Mat.Marble, DECO)
			local tip = M.part(par, V3(1.4, 1.4, 1.4), CF(base + V3(0, 39, 0)), C(255, 60, 60), Mat.Neon, DECO)
		else
			local red = C(200, 40, 30)
			for _, dx in ipairs({-7, 7}) do M.cylPart(par, p.X + dx, base.Y, p.Z, base.Y + 18, 1.6, red, Mat.SmoothPlastic, DECO) end
			M.box(par, p.X - 10, base.Y + 17, p.Z - 1, p.X + 10, base.Y + 18.6, p.Z + 1, C(30, 30, 30), Mat.SmoothPlastic, DECO)
			M.box(par, p.X - 8.5, base.Y + 14.4, p.Z - 0.7, p.X + 8.5, base.Y + 15.4, p.Z + 0.7, red, Mat.SmoothPlastic, DECO)
		end
		return
	end
	if #n.arms < 3 or n.scramble then return end
	local hwMin = 1e9
	for _, a in ipairs(n.arms) do hwMin = math.min(hwMin, a.hw) end
	disc(par, n.p, hwMin - 1, 0.15, 2, ASPH, Mat.Asphalt, SOLID)
	for _, cn in ipairs(n.corners) do
		local arc = cn.arc
		for k = 1, #arc - 1 do
			tri(par, cn.P, arc[k], arc[k + 1], 0.14, 2, ASPH, Mat.Asphalt, SOLID)
			local a, b = arc[k], arc[k + 1]
			local mid = (a + b) / 2
			local d = V3(b.X - a.X, 0, b.Z - a.Z)
			if d.Magnitude > 0.05 then
				M.part(par, V3(0.9, 0.35, d.Magnitude + 0.4), CFrame.lookAt(V3(mid.X, 0.15, mid.Z), V3(b.X, 0.15, b.Z)), CURB, Mat.Concrete, DECO)
			end
		end
	end
end

-- crosswalk flags (central districts, or any junction touching a major)
function Ci.markCrosswalks()
	for _, n in ipairs(Ci.nodes) do
		if n.arms and #n.arms >= 3 and not n.round and not n.scramble then
			local touchMajor = false
			for _, a in ipairs(n.arms) do if a.e.cls == "major" then touchMajor = true end end
			local cen = centralAt(n.p)
			for _, a in ipairs(n.arms) do
				if a.e.cls ~= "lane" and cen and a.e.len > a.mt * 2 + 40 then a.crosswalk = true end
			end
		end
	end
end

function Ci.buildRoads(root, i0, i1)
	local f = M.folder(root, "Streets")
	local ef = M.folder(f, "Edges")
	for k = i0 or 1, math.min(i1 or #Ci.edges, #Ci.edges) do
		Ci.buildEdge(ef, Ci.edges[k])
		if k % 40 == 0 then task.wait() end
	end
end
function Ci.buildNodes(root)
	local f = M.folder(root, "Streets")
	local nf = M.folder(f, "Junctions")
	for k, n in ipairs(Ci.nodes) do
		Ci.buildNode(nf, n)
		if k % 60 == 0 then task.wait() end
	end
end

------------------------------------------------------------------ buildings on the plots
-- all special builders work in a local frame: footprint [-w/2,w/2] x [-d/2,d/2], front faces -Z
-- parked cars: low-poly mesh cars (ServerStorage.ParkedCarMeshes, front = -Z; one MeshPart each, so the
-- renderer instances them), parked either way round. Without the meshes: the old two-part box car.
local CARMESH = game:GetService("ServerStorage"):FindFirstChild("ParkedCarMeshes")
Ci.CARSCALE = {Sedan = 1.16, Hatch = 1.2, KeiVan = 1.2}
local function meshCar(par, src, cf)
	local p = src:Clone()
	p.Size = src.Size * (Ci.CARSCALE[src.Name] or 1.15)
	p.CFrame = cf * CF(0, p.Size.Y / 2, 0)
	p.Parent = par
	return p
end
Ci.meshCar = meshCar
local function car(par, r, x, z, yaw, y)
	local list = CARMESH and CARMESH:GetChildren()
	if list and #list > 0 then
		table.sort(list, function(a, b) return a.Name < b.Name end)
		local src = list[r:NextInteger(1, #list)]
		local flip = r:NextNumber() < 0.5 and math.pi or 0
		return meshCar(par, src, CF(x, (y or 0), z) * CFrame.Angles(0, yaw + flip, 0))
	end
	local col = M.pick(r, {C(240, 240, 240), C(25, 25, 30), C(200, 40, 40), C(70, 120, 200), C(220, 200, 120), C(150, 150, 155)})
	local cf = CF(x, (y or 0) + 1.9, z) * CFrame.Angles(0, yaw, 0)
	M.part(par, V3(6.4, 2.6, 13), cf, col, Mat.SmoothPlastic, SOLID)
	M.part(par, V3(5.8, 2.1, 6.5), cf * CF(0, 2.3, 0.8), C(35, 40, 50), Mat.Glass, DECO)
end
Ci.car = car

local function konbini(par, r, w, d)
	local H = 13
	local band = M.pick(r, {C(30, 110, 200), C(30, 150, 80), C(240, 120, 30), C(200, 40, 60)})
	M.box(par, -w / 2, 0.6, -d / 2, w / 2, H, d / 2, C(238, 238, 232), Mat.SmoothPlastic, SOLID)
	M.box(par, -w / 2 + 1.5, 1, -d / 2 - 0.3, w / 2 - 1.5, 9.4, -d / 2 + 0.1, C(235, 245, 255), Mat.Neon, DECO)
	M.box(par, -w / 2, 9.6, -d / 2 - 0.45, w / 2, 11, -d / 2, band, Mat.Neon, DECO)
	M.box(par, -w / 2, 11, -d / 2 - 0.45, w / 2, 12, -d / 2, C(250, 250, 250), Mat.SmoothPlastic, DECO)
	local y = H + 3
	M.sign(par, CFrame.lookAt(V3(0, y, -d / 2 + 1), V3(0, y, -d / 2 - 5)), math.min(w * 0.6, 22), 4, M.pick(r, {"コンビニ", "24H マート", "ストア", "デイリー"}), "lightbox", C(250, 250, 250), band, false, 0.6)
	local lt = Instance.new("PointLight"); lt.Range = 30; lt.Brightness = 1.5; lt.Color = C(230, 240, 255)
	lt.Parent = par:GetChildren()[2]
end

local function gas(par, r, w, d)
	local band = M.pick(r, {C(220, 40, 40), C(240, 160, 20), C(30, 140, 70), C(30, 80, 200)})
	local cy = 16
	-- canopy over the front half
	local z0, z1 = -d / 2 + 1, d * 0.15
	M.box(par, -w / 2 + 2, cy, z0, w / 2 - 2, cy + 2, z1, C(245, 245, 245), Mat.SmoothPlastic, SOLID)
	M.box(par, -w / 2 + 1.8, cy + 0.2, z0 - 0.3, w / 2 - 1.8, cy + 1.8, z0, band, Mat.Neon, DECO)
	M.box(par, -w / 2 + 3, cy - 0.3, z0 + 2, w / 2 - 3, cy, z1 - 2, C(240, 245, 255), Mat.Neon, DECO)
	for _, x in ipairs({-w / 4, w / 4}) do
		M.box(par, x - 0.8, 0.6, (z0 + z1) / 2 - 0.8, x + 0.8, cy, (z0 + z1) / 2 + 0.8, C(200, 200, 200), Mat.Metal, SOLID)
		M.box(par, x - 1.4, 0.6, (z0 + z1) / 2 - 5, x + 1.4, 6, (z0 + z1) / 2 - 2, C(230, 230, 230), Mat.SmoothPlastic, SOLID)
		M.box(par, x - 1.4, 0.6, (z0 + z1) / 2 + 2, x + 1.4, 6, (z0 + z1) / 2 + 5, band, Mat.SmoothPlastic, SOLID)
	end
	-- kiosk at the back
	M.box(par, -w / 2 + 4, 0.6, z1 + 4, w / 2 - 4, 12, d / 2 - 1, C(230, 228, 222), Mat.SmoothPlastic, SOLID)
	M.box(par, -w / 2 + 6, 1, z1 + 3.7, w / 2 - 6, 8, z1 + 4, C(220, 235, 250), Mat.Neon, DECO)
	-- price sign pillar
	M.box(par, w / 2 - 4, 0.6, -d / 2 + 1, w / 2 - 2, 22, -d / 2 + 3, C(60, 60, 65), Mat.Metal, SOLID)
	M.sign(par, CFrame.lookAt(V3(w / 2 - 3, 20, -d / 2 + 0.6), V3(w / 2 - 3, 20, -d / 2 - 5)), 6, 8, "ガソリン", "lightbox", band, C(255, 255, 255), true, 0.6)
end

local function pachinko(par, r, w, d)
	local H = r:NextNumber(26, 38)
	local col = M.pick(r, {C(255, 60, 160), C(255, 200, 40), C(80, 220, 255), C(255, 80, 60)})
	M.box(par, -w / 2, 0.6, -d / 2, w / 2, H, d / 2, C(240, 236, 226), Mat.SmoothPlastic, SOLID)
	M.box(par, -w / 2 + 2, 1, -d / 2 - 0.3, w / 2 - 2, 8, -d / 2 + 0.1, C(255, 235, 200), Mat.Neon, DECO)
	for _, y in ipairs({10, H - 3}) do
		M.box(par, -w / 2, y, -d / 2 - 0.6, w / 2, y + 1.2, -d / 2, col, Mat.Neon, DECO)
	end
	M.sign(par, CFrame.lookAt(V3(0, (10 + H) / 2 + 0.5, -d / 2 - 0.2), V3(0, (10 + H) / 2 + 0.5, -d / 2 - 5)), w * 0.8, H - 15, M.pick(r, {"パチンコ", "スロット", "ゲーム"}), "neon", col, col, false, 0.4)
	M.sign(par, CFrame.lookAt(V3(-w / 2 + 3, H + 10, -d / 2 + 3), V3(-w / 2 + 3, H + 10, -d / 2 - 2)), 5, 18, "パチンコ", "neon", col, col, true, 0.8)
end

local function parking(par, r, w, d)
	M.box(par, -w / 2, 0, -d / 2, w / 2, 0.12, d / 2, C(70, 70, 76), Mat.Asphalt, SOLID)
	local n = math.floor(w / 9)
	for k = 0, n - 1 do
		if r:NextNumber() < 0.55 then
			car(par, r, -w / 2 + 4.5 + k * 9, 0, 0, 0.12)
		end
	end
end

local function garden(par, r, w, d)
	M.box(par, -w / 2, 0, -d / 2, w / 2, 0.3, d / 2, C(80, 115, 60), Mat.Grass, DECO)
	for k = 1, r:NextInteger(1, 2) do
		local x, z = r:NextNumber(-w / 3, w / 3), r:NextNumber(-d / 3, d / 3)
		local h = r:NextNumber(14, 22)
		M.cylPart(par, x, 0.3, z, h * 0.5, 1.2, C(85, 66, 48), Mat.Wood, DECO)
		M.ball(par, V3(x, h * 0.72, z), h * 0.6, M.pick(r, {C(60, 100, 45), C(75, 110, 50), C(245, 180, 205)}), Mat.Grass, DECO)
	end
end

local SHINJUKU_C = V3(-2200, 0, -700)
local function buildPad(par, p)
	local r = Random.new(p.seed)
	local w, d = p.w, p.d
	local hw, hd = w / 2, d / 2
	local dist = p.dist
	local roll = r:NextNumber()
	local y0 = 0.6
	local kind = "plinth"
	local f = {0, -1}
	local function plinth() M.box(par, -hw - 1, 0, -hd - 1, hw + 1, y0, hd + 1, C(168, 165, 158), Mat.Concrete, SOLID) end
	if dist == "shibuya" then
		plinth()
		if p.row == 0 then
			if roll < 0.04 and w >= 34 then pachinko(par, r, w, d)
			elseif roll < 0.08 then konbini(par, r, w, d)
			elseif roll < 0.25 and w < 36 then B.izakaya(par, r, -hw, -hd, hw, hd, r:NextInteger(16, 26), y0, f)
			elseif roll < 0.9 then
				local t = r:NextNumber()
				local H = t < 0.5 and r:NextInteger(4, 9) * 12 + 13 or (t < 0.85 and r:NextInteger(9, 15) * 12 + 13 or r:NextInteger(15, 21) * 12 + 13)
				B.midrise(par, r, -hw, -hd, hw, hd, H, y0, f, {billboard = 0.4, signP = 0.85, bladeP = 0.7})
			else
				B.glassTower(par, r, -hw, -hd, hw, hd, r:NextInteger(9, 18) * 12 + 60, y0, f, {bigSign = r:NextNumber() < 0.4})
			end
		else
			if roll < 0.2 and w < 36 then B.izakaya(par, r, -hw, -hd, hw, hd, r:NextInteger(16, 24), y0, f)
			else B.midrise(par, r, -hw, -hd, hw, hd, r:NextInteger(2, 6) * 12 + 13, y0, f, {cheap = true, signs = false, bladeP = 0.4}) end
		end
	elseif dist == "shinjuku" then
		plinth()
		local k = ss(2300, 300, (V3(p.c.X, 0, p.c.Z) - SHINJUKU_C).Magnitude)
		if w > 60 and r:NextNumber() < 0.75 then
			B.glassTower(par, r, -hw, -hd, hw, hd, r:NextInteger(14, math.floor(26 + 52 * k)) * 12, y0, f, {bigSign = r:NextNumber() < 0.3})
		elseif p.row == 0 then
			B.midrise(par, r, -hw, -hd, hw, hd, r:NextInteger(6, 16) * 12 + 13, y0, f, {billboard = 0.3, signP = 0.6})
		else
			B.midrise(par, r, -hw, -hd, hw, hd, r:NextInteger(4, 10) * 12 + 13, y0, f, {cheap = true, signs = false})
		end
	elseif dist == "ginza" then
		plinth()
		local H = r:NextInteger(9, 15) * 12 + 13
		if p.row > 0 then B.midrise(par, r, -hw, -hd, hw, hd, r:NextInteger(5, 10) * 12 + 13, y0, f, {cheap = true, signs = false})
		elseif roll < 0.55 then B.midrise(par, r, -hw, -hd, hw, hd, H, y0, f, {billboard = 0.15, signP = 0.3, bladeP = 0.35})
		else B.glassTower(par, r, -hw, -hd, hw, hd, H, y0, f, {bigSign = r:NextNumber() < 0.5, lit = 0.6}) end
	elseif dist == "industrial" then
		if roll < 0.06 and w >= 34 then gas(par, r, w, d)
		elseif roll < 0.13 then parking(par, r, w, d)
		else plinth(); B.warehouse(par, r, -hw, -hd, hw, hd, r:NextNumber(28, 50), y0, f) end
	else -- residential
		if p.row == 0 and p.big then
			if roll < 0.33 then plinth(); B.apartment(par, r, -hw, -hd, hw, hd, r:NextInteger(3, 6) * 11 + 6, y0, f)
			elseif roll < 0.52 then plinth(); B.midrise(par, r, -hw, -hd, hw, hd, r:NextInteger(2, 5) * 12 + 13, y0, f, {cheap = true, signs = false, bladeP = 0.45})
			elseif roll < 0.66 then plinth(); konbini(par, r, w, d)
			elseif roll < 0.75 and w >= 34 then gas(par, r, w, d)
			elseif roll < 0.81 and w >= 34 then plinth(); pachinko(par, r, w, d)
			elseif roll < 0.92 then parking(par, r, w, d)
			else garden(par, r, w, d) end
		elseif p.row == 0 then
			if roll < 0.06 then plinth(); B.izakaya(par, r, -hw, -hd, hw, hd, r:NextInteger(16, 24), y0, f)
			elseif roll < 0.1 then parking(par, r, w, d)
			elseif roll < 0.14 then garden(par, r, w, d)
			elseif roll < 0.2 then plinth(); B.apartment(par, r, -hw, -hd, hw, hd, r:NextInteger(2, 4) * 11 + 6, y0, f)
			else B.house(par, r, -hw + 1, -hd + 1, hw - 1, hd - 1, r:NextNumber(14, 22), 0, f) end
		else
			if roll < 0.12 then garden(par, r, w, d)
			elseif roll < 0.2 then parking(par, r, w, d)
			elseif roll < 0.26 then plinth(); B.apartment(par, r, -hw, -hd, hw, hd, r:NextInteger(2, 4) * 11 + 6, y0, f)
			else B.house(par, r, -hw + 1, -hd + 1, hw - 1, hd - 1, r:NextNumber(14, 22), 0, f) end
		end
	end
end

local cellModels = {}
function Ci.buildBuildings(root, i0, i1)
	local bf = M.folder(root, "Buildings")
	for k = i0, math.min(i1, #Ci.pads) do
		local p = Ci.pads[k]
		local tmp = Instance.new("Model")
		buildPad(tmp, p)
		tmp.WorldPivot = CF()
		tmp:PivotTo(CFrame.lookAt(p.c, p.c - p.n))
		local key = math.floor(p.c.X / 480) .. "_" .. math.floor(p.c.Z / 480)
		local cm = bf:FindFirstChild("C" .. key)
		if not cm then
			cm = Instance.new("Model"); cm.Name = "C" .. key
			cm.LevelOfDetail = Enum.ModelLevelOfDetail.StreamingMesh
			cm.Parent = bf
		end
		for _, ch in ipairs(tmp:GetChildren()) do ch.Parent = cm end
		tmp:Destroy()
		if k % 150 == 0 then task.wait() end
	end
end

------------------------------------------------------------------ street furniture
local POLE = C(110, 112, 116)
-- spatial hash of road samples (for "is this spot on another road?")
local SH = 64
local function buildSampleHash()
	local h = {}
	for _, e in ipairs(Ci.edges) do
		for k, p in ipairs(e.pts) do
			local key = math.floor(p.X / SH) .. "," .. math.floor(p.Z / SH)
			h[key] = h[key] or {}
			table.insert(h[key], {p.X, p.Z, e.hw, e})
		end
	end
	for _, n in ipairs(Ci.nodes) do
		if n.round then
			local key = math.floor(n.p.X / SH) .. "," .. math.floor(n.p.Z / SH)
			h[key] = h[key] or {}
			table.insert(h[key], {n.p.X, n.p.Z, n.round + 13, false})
		end
	end
	Ci.shash = h
end
local function onRoad(p, own, margin)
	local cx, cz = math.floor(p.X / SH), math.floor(p.Z / SH)
	for a = -1, 1 do for b = -1, 1 do
		local l = Ci.shash[(cx + a) .. "," .. (cz + b)]
		if l then for _, q in ipairs(l) do
			if q[4] ~= own then
				local dx, dz = q[1] - p.X, q[2] - p.Z
				local r = q[3] + (margin or 1.5)
				if dx * dx + dz * dz < r * r then return true end
			end
		end end
	end end
	return false
end
Ci.onRoad = onRoad

local function tree(par, pos, r, big)
	local h = r:NextNumber(17, 24) * (big or 1)
	M.cylPart(par, pos.X, 0, pos.Z, h * 0.5, 1.3, C(80, 62, 45), Mat.Wood, DECO)
	M.ball(par, V3(pos.X, h * 0.72, pos.Z), h * 0.6, M.pick(r, {C(50, 88, 40), C(62, 98, 46), C(72, 104, 42)}), Mat.Grass, DECO)
end
local function utilityPole(par, pos)
	M.cylPart(par, pos.X, 0, pos.Z, 28, 1.1, C(150, 148, 142), Mat.Concrete, DECO)
	M.part(par, V3(5, 0.4, 0.4), CF(pos.X, 26.5, pos.Z), C(120, 120, 118), Mat.Metal, DECO)
	return V3(pos.X, 26, pos.Z)
end
local function trafficLight(par, pos, out, face, r)
	M.part(par, V3(0.9, 20, 0.9), CF(pos + V3(0, 10, 0)), POLE, Mat.Metal, DECO)
	local armEnd = pos + out * 12 + V3(0, 19, 0)
	M.part(par, V3(0.5, 0.5, 12), CFrame.lookAt(pos + out * 6 + V3(0, 19, 0), armEnd), POLE, Mat.Metal, DECO)
	local cf = CFrame.lookAt(armEnd - V3(0, 1.5, 0), armEnd - V3(0, 1.5, 0) + face)
	M.part(par, V3(7, 2.4, 1.2), cf, C(40, 42, 45), Mat.Metal, DECO)
	local state = r:NextInteger(1, 3)
	local cols = {C(40, 255, 160), C(255, 190, 30), C(255, 40, 30)}
	M.part(par, V3(1.6, 1.6, 0.3), cf * CF(-2.3 + (state - 1) * 2.3, 0, -0.7), cols[state], Mat.Neon, DECO)
end
local function vending(par, r, pos, face)
	local col = M.pick(r, {C(220, 30, 30), C(30, 80, 200), C(240, 240, 240), C(30, 150, 70), C(250, 200, 30)})
	local cf = CFrame.lookAt(pos + V3(0, 3.6, 0), pos + V3(0, 3.6, 0) + face)
	M.part(par, V3(4, 7.2, 3), cf, col, Mat.SmoothPlastic, SOLID)
	M.part(par, V3(3, 4.6, 0.2), cf * CF(0, 0.8, -1.55), C(210, 215, 225), Mat.Neon, DECO)
end

function Ci.buildProps(root)
	buildSampleHash()
	local pf = M.folder(root, "Props")
	local lampF, treeF, poleF, sigF, vendF = M.folder(pf, "Lamps"), M.folder(pf, "Trees"), M.folder(pf, "Poles"), M.folder(pf, "Signals"), M.folder(pf, "Vending")
	local lampN, lit = 0, 0
	for idx, e in ipairs(Ci.edges) do
		local r = M.rng(e.id, 91, 3)
		local ma = (e.trimA and e.trimA.mt or 0) + 10
		local mb = e.len - (e.trimB and e.trimB.mt or 0) - 10
		local mid = Ci.pointAt(e, e.len / 2)
		local cen = centralAt(mid)
		local res = M.district(mid.X, mid.Z) == "residential"
		if e.cls ~= "lane" then
			-- street lamps, alternating sides
			local sp = cen and 65 or 110
			local s, side, k = ma + r:NextNumber(0, sp / 2), 1, 0
			while s < mb do
				local p, t = Ci.pointAt(e, s)
				local nrm = V3(-t.Z, 0, t.X) * side
				local pos = p + nrm * (e.hw + 2.2)
				if not onRoad(pos, e) and not underDeck(pos) then
					k += 1
					local on = cen or (k % 2 == 0)
					PR.lamp(lampF, V3(pos.X, 0, pos.Z), -nrm, on, not cen)
					lampN += 1
					if on then lit += 1 end
				end
				s += sp; side = -side
			end
		end
		if e.cls == "major" and not underDeck(mid) then
			local s = ma + 15
			while s < mb do
				local p, t = Ci.pointAt(e, s)
				local nrm = V3(-t.Z, 0, t.X)
				for _, side in ipairs({1, -1}) do
					local pos = p + nrm * side * (e.hw + 5)
					if not onRoad(pos, e, 3) then tree(treeF, pos, r) end
				end
				if not underDeck(p) then tree(treeF, p, r, 0.8) end
				s += 45
			end
		end
		if res and e.cls ~= "major" then
			-- utility poles and wires down one side
			local side = (e.id % 2 == 0) and 1 or -1
			local s = ma
			local last
			while s < mb do
				local p, t = Ci.pointAt(e, s)
				local nrm = V3(-t.Z, 0, t.X) * side
				local pos = p + nrm * (e.hw + 2.5)
				if not onRoad(pos, e) then
					local top = utilityPole(poleF, pos)
					if last and (last - top).Magnitude < 120 then
						M.part(poleF, V3(0.18, 0.18, (top - last).Magnitude), CFrame.lookAt((last + top) / 2, top), C(25, 25, 28), Mat.SmoothPlastic, DECO)
					end
					last = top
				else
					last = nil
				end
				s += 85
			end
		end
		if idx % 60 == 0 then task.wait() end
	end
	-- traffic signals at bigger junctions
	for _, n in ipairs(Ci.nodes) do
		if n.arms and #n.arms >= 3 and not n.round and not n.scramble then
			local cen = centralAt(n.p)
			local major = false
			for _, a in ipairs(n.arms) do if a.e.cls == "major" then major = true end end
			if cen or major then
				local r = M.rng(n.id, 17, 2)
				for _, a in ipairs(n.arms) do
					if a.e.cls ~= "lane" then
						local nA = V3(-a.d.Z, 0, a.d.X)
						local pos = n.p + a.d * (a.mt + 2) - nA * (a.hw + 2.5)
						if not onRoad(pos, a.e) then trafficLight(sigF, pos, nA, a.d, r) end
					end
				end
			end
		end
	end
	-- vending machines in front of some plots
	for k, p in ipairs(Ci.pads) do
		if p.row == 0 and (p.dist == "residential" or CENTRAL[p.dist]) then
			local r = Random.new(p.seed + 7)
			if r:NextNumber() < 0.07 then
				local pos = p.c - p.n * (p.d / 2 + 2.5) + p.t * (p.w / 2 - 2.5)
				if not onRoad(pos, nil, 0.5) then
					for q = 0, r:NextInteger(0, 2) do vending(vendF, r, pos - p.t * q * 4.3, -p.n) end
				end
			end
		end
	end
	return lampN, lit
end

------------------------------------------------------------------ infill for empty block interiors
local function freeSq(cx, cz, S)
	for x = cx - S / 2, cx + S / 2, 4 do
		for z = cz - S / 2, cz + S / 2, 4 do
			local i = rIdx(x, z)
			if not i or buffer.readu8(Ci.buf, i) ~= 0 then return false end
		end
	end
	return true
end
local function markSq(cx, cz, S)
	for x = cx - S / 2, cx + S / 2, 3 do for z = cz - S / 2, cz + S / 2, 3 do Ci.mark(x, z, 4) end end
end
local function fill(par, r, kind, cx, cz, S)
	local h = S / 2
	if kind == "field" then
		M.box(par, cx - h, 0, cz - h, cx + h, 0.3, cz + h, C(105, 80, 55), Mat.Ground, DECO)
		local n = math.max(2, math.floor(S / 22))
		for k = 0, n - 1 do
			local z = cz - h + (k + 0.5) * S / n
			M.box(par, cx - h + 3, 0.3, z - 2.5, cx + h - 3, 1.6, z + 2.5, M.pick(r, {C(70, 120, 50), C(90, 140, 60), C(110, 150, 60)}), Mat.Grass, DECO)
		end
	elseif kind == "park" then
		M.box(par, cx - h, 0, cz - h, cx + h, 0.3, cz + h, C(80, 118, 60), Mat.Grass, DECO)
		for k = 1, math.floor(S / 30) + 1 do
			local x, z = cx + r:NextNumber(-h + 8, h - 8), cz + r:NextNumber(-h + 8, h - 8)
			local th = r:NextNumber(16, 26)
			M.cylPart(par, x, 0.3, z, th * 0.5, 1.3, C(85, 66, 48), Mat.Wood, DECO)
			M.ball(par, V3(x, th * 0.72, z), th * 0.62, M.pick(r, {C(60, 100, 45), C(75, 110, 50), C(250, 185, 210)}), Mat.Grass, DECO)
		end
	elseif kind == "parking" then
		M.box(par, cx - h, 0, cz - h, cx + h, 0.12, cz + h, C(70, 70, 76), Mat.Asphalt, DECO)
		for x = cx - h + 6, cx + h - 6, 9 do
			if r:NextNumber() < 0.45 then Ci.car(par, r, x, cz - h / 2, 0, 0.12) end
			if S > 80 and r:NextNumber() < 0.45 then Ci.car(par, r, x, cz + h / 2, math.pi, 0.12) end
		end
	elseif kind == "plaza" then
		M.box(par, cx - h, 0, cz - h, cx + h, 0.25, cz + h, C(175, 165, 150), Mat.Slate, DECO)
		for _, q in ipairs({{-1, -1}, {1, -1}, {-1, 1}, {1, 1}}) do
			local x, z = cx + q[1] * h * 0.55, cz + q[2] * h * 0.55
			M.cylPart(par, x, 0.25, z, 10, 1.2, C(85, 66, 48), Mat.Wood, DECO)
			M.ball(par, V3(x, 14, z), 14, C(62, 98, 46), Mat.Grass, DECO)
		end
	elseif kind == "danchi" then
		M.box(par, cx - h, 0, cz - h, cx + h, 0.6, cz + h, C(168, 165, 158), Mat.Concrete, SOLID)
		B.apartment(par, r, cx - h + 4, cz - h * 0.35, cx + h - 4, cz + h * 0.35, r:NextInteger(4, 9) * 11 + 6, 0.6, {0, r:NextNumber() < 0.5 and -1 or 1})
	elseif kind == "containers" then
		M.box(par, cx - h, 0, cz - h, cx + h, 0.12, cz + h, C(95, 95, 98), Mat.Concrete, DECO)
		for k = 0, math.floor(S / 16) - 1 do
			local z = cz - h + 6 + k * 16
			local stack = r:NextInteger(1, 3)
			for q = 0, stack - 1 do
				M.box(par, cx - h + 6, q * 9, z, cx - h + 46, q * 9 + 8.6, z + 9, M.pick(r, {C(180, 50, 40), C(40, 90, 160), C(220, 160, 40), C(60, 130, 80), C(200, 200, 200)}), Mat.CorrodedMetal, SOLID)
			end
		end
	end
end
-- dry = only mark the squares in the plot raster (what the finished map has), build nothing
function Ci.buildInfill(root, dry)
	local f = not dry and M.folder(root, "Infill")
	local n = 0
	for _, pass in ipairs({{S = 116, prob = 1}, {S = 56, prob = 0.5}}) do
		local S = pass.S
		for x = -5700, 5700, S + 8 do
			for z = -5700, 5700, S + 8 do
				if not Ci.blocked(x, z) then
					local d = M.district(x, z)
					if (d == "residential" or d == "shibuya" or d == "ginza" or d == "shinjuku" or d == "industrial") and freeSq(x, z, S) then
						local r = M.rng(math.floor(x), math.floor(z), S)
						if r:NextNumber() < pass.prob then
							local roll = r:NextNumber()
							local kind
							if d == "residential" then
								if S > 100 then kind = roll < 0.3 and "field" or (roll < 0.55 and "park" or (roll < 0.75 and "danchi" or "parking"))
								else kind = roll < 0.45 and "park" or (roll < 0.7 and "field" or "parking") end
							elseif d == "industrial" then kind = roll < 0.6 and "containers" or "parking"
							elseif d == "shinjuku" then kind = roll < 0.7 and "plaza" or "parking"
							else kind = roll < 0.5 and "plaza" or "parking" end
							if not dry then fill(f, r, kind, x, z, S) end
							markSq(x, z, S)
							n += 1
						end
					end
				end
				if n % 200 == 0 then task.wait() end
			end
		end
	end
	return n
end

------------------------------------------------------------------ corner lots
-- The plots along each street stop short of every junction (the junction plate is kept clear), so most
-- corners, and the far side of every T, were left as bare concrete: easy to slide into at speed and then
-- stuck against the backs of the buildings around it. This pass finds each of those pockets and builds on
-- it, fronting the street with the same setback as the neighbours.
-- It looks at what's actually standing in the map (so it can run on a finished city, and never builds
-- over anything), plus the plot raster for the plots and infill squares that are open on purpose
-- (gardens, parks, plazas). Run it after plan / junctions / rasterize / makePads / buildInfill(root, true).
local CORNER_MAX = { -- biggest corner building (along the street, deep)
	shibuya = {60, 48}, shinjuku = {110, 100}, ginza = {80, 64}, residential = {46, 38}, industrial = {120, 80},
}
local CORNER_MIN_W, CORNER_MIN_D = 12, 10 -- smaller pockets are too small to get a car into

-- a building for a corner plot: something that reads as a corner shop / corner block, never open ground
local function buildCornerPad(par, p)
	local r = Random.new(p.seed)
	local w, d = p.w, p.d
	local hw, hd = w / 2, d / 2
	local y0 = 0.6
	local f = {0, -1}
	local roll = r:NextNumber()
	local function plinth() M.box(par, -hw - 1, 0, -hd - 1, hw + 1, y0, hd + 1, C(168, 165, 158), Mat.Concrete, SOLID) end
	-- keep thin plots from turning into needles
	local function cap(H) return math.min(H, math.max(25, math.min(w, d) * 2.5)) end
	if p.dist == "industrial" then
		plinth(); B.warehouse(par, r, -hw, -hd, hw, hd, r:NextNumber(24, 40), y0, f)
	elseif p.dist == "residential" then
		if w >= 26 and d >= 18 and roll < 0.3 then plinth(); konbini(par, r, w, d)
		elseif w < 36 and roll < 0.45 then plinth(); B.izakaya(par, r, -hw, -hd, hw, hd, r:NextInteger(16, 24), y0, f)
		elseif w >= 24 and d >= 16 and roll < 0.7 then plinth(); B.apartment(par, r, -hw, -hd, hw, hd, cap(r:NextInteger(2, 4) * 11 + 6), y0, f)
		else B.house(par, r, -hw + 1, -hd + 1, hw - 1, hd - 1, r:NextNumber(14, 22), 0, f) end
	else -- shibuya / shinjuku / ginza
		plinth()
		if w < 30 and roll < 0.3 then B.izakaya(par, r, -hw, -hd, hw, hd, r:NextInteger(16, 26), y0, f)
		elseif w >= 20 and roll < 0.42 then konbini(par, r, w, d)
		else
			local H = (p.dist == "shinjuku") and r:NextInteger(5, 12) * 12 + 13 or r:NextInteger(3, 8) * 12 + 13
			B.midrise(par, r, -hw, -hd, hw, hd, cap(H), y0, f, {billboard = 0.3, signP = 0.7, bladeP = 0.6})
		end
	end
end
Ci.buildCornerPad = buildCornerPad

function Ci.buildCornerLots(root, dry)
	local map = M.root()
	local folder = not dry and M.folder(root, "CornerFill")
	-- anything standing on a spot (ground and streets aside); decorative parts don't count, they can't
	-- block a car anyway
	local solidP = RaycastParams.new()
	solidP.FilterType = Enum.RaycastFilterType.Exclude
	solidP.FilterDescendantsInstances = {workspace.Terrain, map:FindFirstChild("Ground"), map:FindFirstChild("Streets"),
		workspace:FindFirstChild("Cars")}
	local roadP = RaycastParams.new()
	roadP.FilterType = Enum.RaycastFilterType.Include
	roadP.FilterDescendantsInstances = {map:FindFirstChild("Streets")}
	local buf = Ci.buf
	local function lotFree(x, z)
		local i = rIdx(x, z)
		if not i or buffer.readu8(buf, i) >= 2 then return false end -- plots, reserved, infill, corner lots
		if padBlocked(x, z) then return false end
		return workspace:Raycast(V3(x, 400, z), V3(0, -399.7, 0), solidP) == nil
	end
	local function roadFree(x, z)
		return workspace:Raycast(V3(x, 3, z), V3(0, -6, 0), roadP) == nil
	end
	-- every sample (3-stud grid, edges included) of the rect [u0,u1] x [v0,v1] in frame fr passes test
	local function all(fr, u0, u1, v0, v1, test)
		local u = u0
		while true do
			local v = v0
			while true do
				local x = fr.o.X + fr.a.X * u + fr.b.X * v
				local z = fr.o.Z + fr.a.Z * u + fr.b.Z * v
				if not test(x, z) then return false end
				if v >= v1 then break end
				v = math.min(v + 3, v1)
			end
			if u >= u1 then break end
			u = math.min(u + 3, u1)
		end
		return true
	end
	-- the lot part [lu0,lu1] x [lv0,lv1] is free and no street comes into [ru0,ru1] x [rv0,rv1] (the same
	-- area grown by the setback)
	local function ok(fr, lu0, lu1, lv0, lv1, ru0, ru1, rv0, rv1)
		return all(fr, lu0, lu1, lv0, lv1, lotFree) and all(fr, ru0, ru1, rv0, rv1, roadFree)
	end
	-- find the free spot nearest the corner along the street, then grow it into the biggest plot that fits
	-- (each growth step only tests the strip it adds)
	local function pocket(fr, hw, uMin, uMax)
		local probe = fr.o + fr.a * ((uMin + uMax) / 2) + fr.b * (hw + 20)
		local dist = M.district(probe.X, probe.Z)
		local prm = DP[dist]
		local mx = CORNER_MAX[dist]
		if not prm or not mx then return nil end
		local m = prm.set + 4
		local su, sv
		for v0 = hw + m - 2, hw + m + 12, 2 do
			for u = uMin, uMax, 3 do
				local cx = fr.o.X + fr.a.X * (u + 4) + fr.b.X * (v0 + 4)
				local cz = fr.o.Z + fr.a.Z * (u + 4) + fr.b.Z * (v0 + 4)
				if lotFree(cx, cz) and ok(fr, u, u + 8, v0, v0 + 8, u - m, u + 8 + m, v0 - m, v0 + 8 + m) then
					su, sv = u, v0
					break
				end
			end
			if su then break end
		end
		if not su then return nil end
		local u0, u1, v0, v1 = su, su + 8, sv, sv + 8
		local st = 3
		local gU1, gU0, gV1 = true, true, true
		while gU1 or gU0 or gV1 do
			if gU1 then
				if u1 - u0 + st <= mx[1] and ok(fr, u1, u1 + st, v0, v1, u1, u1 + st + m, v0 - m, v1 + m) then
					u1 += st
				else gU1 = false end
			end
			if gU0 then
				if u1 - u0 + st <= mx[1] and ok(fr, u0 - st, u0, v0, v1, u0 - st - m, u0, v0 - m, v1 + m) then
					u0 -= st
				else gU0 = false end
			end
			if gV1 then
				if v1 - v0 + st <= mx[2] and ok(fr, u0, u1, v1, v1 + st, u0 - m, u1 + m, v1, v1 + st + m) then
					v1 += st
				else gV1 = false end
			end
		end
		if u1 - u0 < CORNER_MIN_W or v1 - v0 < CORNER_MIN_D then return nil end
		return {fr = fr, u0 = u0, u1 = u1, v0 = v0, v1 = v1, dist = dist, area = (u1 - u0) * (v1 - v0)}
	end
	local built, area, list = 0, 0, {}
	for idx, n in ipairs(Ci.nodes) do
		if n.arms and #n.arms >= 3 and not n.scramble then
			local o = V3(n.p.X, 0, n.p.Z)
			for k = 1, #n.arms do
				local A, Bm = n.arms[k], n.arms[k % #n.arms + 1]
				local g = (Bm.ang - A.ang) % (2 * math.pi)
				-- frames: u along an arm (away from the junction), v away from that street into the corner
				local frames = {{fr = {o = o, a = A.d, b = V3(-A.d.Z, 0, A.d.X)}, hw = A.hw, mt = A.mt}}
				if g < math.rad(165) then
					table.insert(frames, {fr = {o = o, a = Bm.d, b = V3(Bm.d.Z, 0, -Bm.d.X)}, hw = Bm.hw, mt = Bm.mt})
				end
				for attempt = 1, 2 do
					local best
					for _, F in ipairs(frames) do
						-- a corner: from the junction out to where the street's plots start; the far side of
						-- a T (nearly straight through): either side of the junction
						local uMin = (g < math.rad(165)) and 0 or -(F.mt + 8)
						local q = pocket(F.fr, F.hw, uMin, F.mt + 8)
						if q and (not best or q.area > best.area) then best = q end
					end
					if not best then break end
					local fr = best.fr
					local w, d = best.u1 - best.u0, best.v1 - best.v0
					local c = fr.o + fr.a * ((best.u0 + best.u1) / 2) + fr.b * ((best.v0 + best.v1) / 2)
					rectMark(c, fr.a, fr.b, w + 2, d + 2, 5)
					local pad = {c = c, t = fr.a, n = fr.b, w = w, d = d, dist = best.dist, seed = n.id * 100 + k * 10 + attempt}
					if not dry then
						local tmp = Instance.new("Model")
						buildCornerPad(tmp, pad)
						tmp.WorldPivot = CF()
						tmp:PivotTo(CFrame.lookAt(c, c - fr.b))
						local key = math.floor(c.X / 480) .. "_" .. math.floor(c.Z / 480)
						local cm = folder:FindFirstChild("C" .. key)
						if not cm then
							cm = Instance.new("Model"); cm.Name = "C" .. key
							cm.LevelOfDetail = Enum.ModelLevelOfDetail.StreamingMesh
							cm.Parent = folder
						end
						for _, ch in ipairs(tmp:GetChildren()) do ch.Parent = cm end
						tmp:Destroy()
					end
					built += 1
					area += w * d
					table.insert(list, pad)
				end
			end
		end
		if idx % 10 == 0 then task.wait() end
	end
	Ci.cornerLots = list
	return built, area
end

return Ci
