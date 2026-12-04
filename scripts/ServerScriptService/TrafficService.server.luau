-- TrafficService: NPC cars. Sparse on city streets, denser on the expressway.
-- Cars drive kinematically-ish (AlignPosition/AlignOrientation along lane paths, left-hand traffic).
-- A hard hit knocks a car off its line -> it becomes a physics wreck and takes visual damage.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local SS = game:GetService("ServerStorage")
local Debris = game:GetService("Debris")

local TD = SS:WaitForChild("TrafficData")
local TEMPLATES = SS:WaitForChild("TrafficCars")

local CFG = {
	cityPerPlayer = 9,       -- city traffic is sparse
	hwPerPlayer = 16,        -- expressway is busier
	spawnMin = 220, spawnMax = 650, despawn = 950,
	hwSpawnMin = 200, hwSpawnMax = 900,
	copChance = 0.12, maxCops = 2,
	speed = {l = 32, a = 46, m = 58, hw = 95},
	lane = {l = 5.5, a = 11},
	majorLanes = {16, 40},
	hwLanes = {8, 24},
	top = {l = 0.06, a = 0.08, m = 0.10},
	wreckDist = 4.5,         -- pushed this far off the line = wreck
	wreckLife = 30,
	boomLife = 14,           -- exploded wrecks burn this long, then fade away
	stuckGhost = 4,          -- stopped this long -> drive through other NPCs for a moment
	stuckRemove = 14,        -- stopped this long and nobody near -> remove (respawns elsewhere)
}

-- collision groups
--   NPCDrive: a driving NPC. It follows its lane exactly, so it ignores the static world (ramp feet, fallen
--             trees/lamps, kerbs) and can never be snagged by scenery; it still hits players and wrecks.
--   NPCGhost: a stuck NPC for a moment: passes through other NPCs too (never through players).
--   NPCCars : a wreck: real physics against everything.
local PhysicsService = game:GetService("PhysicsService")
pcall(function()
	for _, g in ipairs({"NPCDrive", "NPCGhost"}) do
		if not PhysicsService:IsCollisionGroupRegistered(g) then PhysicsService:RegisterCollisionGroup(g) end
		PhysicsService:CollisionGroupSetCollidable(g, "Default", false)
		PhysicsService:CollisionGroupSetCollidable(g, "Debris", false)
		PhysicsService:CollisionGroupSetCollidable(g, "PlayerCars", true)
	end
	-- driving NPCs keep their distance by logic; where lanes cross (merges, junctions) they must never knock
	-- each other off the line, so they don't collide with each other. Wrecks still hit them.
	PhysicsService:CollisionGroupSetCollidable("NPCDrive", "NPCDrive", false)
	PhysicsService:CollisionGroupSetCollidable("NPCDrive", "NPCCars", true)
	PhysicsService:CollisionGroupSetCollidable("NPCGhost", "NPCDrive", false)
	PhysicsService:CollisionGroupSetCollidable("NPCGhost", "NPCCars", false)
	PhysicsService:CollisionGroupSetCollidable("NPCGhost", "NPCGhost", false)
end)
local function setGroup(m, g)
	for _, d in ipairs(m:GetDescendants()) do if d:IsA("BasePart") then d.CollisionGroup = g end end
end

local V3 = Vector3.new
local folder = Instance.new("Folder")
folder.Name = "Traffic"
folder.Parent = workspace

------------------------------------------------------------------ graph
local NODES = require(TD.Nodes)
local nodes = {}
for i, n in ipairs(NODES) do nodes[i] = {p = V3(n[1], 0, n[2]), r = n[3], adj = {}} end
local edges = {}
local mods = {}
for _, m in ipairs(TD:GetChildren()) do if m.Name:match("^Edges") then table.insert(mods, m) end end
table.sort(mods, function(a, b) return a.Name < b.Name end)
for _, m in ipairs(mods) do
	for _, e in ipairs(require(m)) do
		local pts = {}
		local y = CFG.top[e[3]]
		local raw = e[4]
		for k = 1, #raw, 2 do table.insert(pts, V3(raw[k], y, raw[k + 1])) end
		local ed = {a = e[1], b = e[2], cls = e[3], pts = pts, id = #edges + 1}
		local mid = pts[math.max(1, #pts // 2)]
		ed.mid = mid
		table.insert(edges, ed)
		table.insert(nodes[e[1]].adj, {e = ed, fwd = true})
		table.insert(nodes[e[2]].adj, {e = ed, fwd = false})
	end
end
local hw = require(TD.Highway)
local hwByName = {}
for _, h in ipairs(hw) do
	local pts = {}
	local raw = h.pts
	for k = 1, #raw, 3 do table.insert(pts, V3(raw[k], raw[k + 1], raw[k + 2])) end
	if h.closed and (pts[1] - pts[#pts]).Magnitude < 5 then table.remove(pts) end
	h.P = pts
	hwByName[h.name] = h
end
-- spur starts that sit on a closed ring: cars can switch between them there
local ringLinks = {} -- [ring][index] = spur
for _, h in ipairs(hw) do
	if not h.closed and not h.prevName then
		for _, r in ipairs(hw) do
			if r.closed then
				for k, q in ipairs(r.P) do
					if (q - h.P[1]).Magnitude < 6 then
						h.startRing, h.startIdx = r, k
						ringLinks[r] = ringLinks[r] or {}
						ringLinks[r][k] = h
						break
					end
				end
			end
		end
	end
end

local function leftOf(d) return V3(d.Z, 0, -d.X) end -- left of travel (drive on the left)

------------------------------------------------------------------ monitoring (read by tools / debugging)
local logV = Instance.new("StringValue")
logV.Name = "TrafficLog"
logV.Parent = SS -- server only (clients iterate the Traffic folder)
local events = {}
local stats = {spawned = 0, stuck = 0, ghost = 0, unstuckRemoved = 0, wreckObstacle = 0, wreckPlayer = 0, uturn = 0}
local function logEvent(kind, pos, extra)
	stats[kind] = (stats[kind] or 0) + 1
	table.insert(events, string.format("%s %.0f,%.0f,%.0f %s", kind, pos.X, pos.Y, pos.Z, extra or ""))
	if #events > 120 then table.remove(events, 1) end
end
task.spawn(function()
	while true do
		task.wait(2)
		for k, v in pairs(stats) do folder:SetAttribute(k, v) end
		logV.Value = table.concat(events, "\n")
	end
end)

-- offset polyline to the left of travel by `off`
local function offsetLine(pts, off)
	local out = {}
	for i = 1, #pts do
		local a = pts[math.max(1, i - 1)]
		local b = pts[math.min(#pts, i + 1)]
		local d = V3(b.X - a.X, 0, b.Z - a.Z)
		if d.Magnitude < 1e-3 then d = V3(1, 0, 0) end
		out[i] = pts[i] + leftOf(d.Unit) * off
	end
	return out
end

local function laneOff(cls, laneIdx)
	if cls == "m" then return CFG.majorLanes[laneIdx] end
	return CFG.lane[cls]
end

-- lane points for travelling an edge in a direction
local function lanePts(ed, fwd, laneIdx)
	local src = ed.pts
	local pts = {}
	if fwd then for i = 1, #src do pts[i] = src[i] end
	else for i = #src, 1, -1 do table.insert(pts, src[i]) end end
	return offsetLine(pts, laneOff(ed.cls, laneIdx))
end

local function bezier(p0, p1, p2, p3, n, out)
	for i = 1, n do
		local t = i / n
		local u = 1 - t
		table.insert(out, p0 * (u * u * u) + p1 * (3 * u * u * t) + p2 * (3 * u * t * t) + p3 * (t * t * t))
	end
end

-- major-road lanes that an expressway ramp foot / pier stands in: cars keep to the other lane there
local function laneKey(fwd, li) return (fwd and 10 or 20) + li end
task.spawn(function()
	local hwFolder = workspace:WaitForChild("Map"):FindFirstChild("Highway")
	if not hwFolder then return end
	local op = OverlapParams.new()
	op.FilterType = Enum.RaycastFilterType.Include
	op.FilterDescendantsInstances = {hwFolder}
	op.RespectCanCollide = true
	local n, blocked = 0, 0
	for _, ed in ipairs(edges) do
		if ed.cls == "m" then
			local b = {}
			for _, fwd in ipairs({true, false}) do
				for li = 1, 2 do
					local lp = lanePts(ed, fwd, li)
					local bad = false
					for i = 1, #lp - 1 do
						local a, c = lp[i], lp[i + 1]
						local seg = c - a
						local steps = math.max(1, math.floor(seg.Magnitude / 8))
						for s = 0, steps - 1 do
							local p = a + seg * (s / steps)
							if #workspace:GetPartBoundsInBox(CFrame.lookAt(p, p + seg) * CFrame.new(0, 3.2, 0), V3(6, 3.6, 8), op) > 0 then bad = true break end
						end
						if bad then break end
					end
					b[laneKey(fwd, li)] = bad
					if bad then blocked += 1 end
					n += 1
					if n % 40 == 0 then task.wait() end
				end
			end
			ed.blocked = b
		end
	end
	folder:SetAttribute("blockedLanes", blocked)
end)
local function laneFor(ed, fwd, want)
	if ed.cls ~= "m" then return 1 end
	local b = ed.blocked
	if not b or not b[laneKey(fwd, want)] then return want end
	if not b[laneKey(fwd, 3 - want)] then return 3 - want end
	return want
end

------------------------------------------------------------------ cars
local cars = {}
local byModel = {}
local nCops = 0

local function pickTemplate(onHw)
	local list = {}
	for _, t in ipairs(TEMPLATES:GetChildren()) do
		local k = t:GetAttribute("Kind")
		if k == "civ" or (k == "truck" and onHw) then table.insert(list, t) end
	end
	if nCops < CFG.maxCops and math.random() < CFG.copChance then
		for _, t in ipairs(TEMPLATES:GetChildren()) do if t:GetAttribute("Kind") == "cop" then return t end end
	end
	return list[math.random(1, #list)]
end

local PAINT = {Color3.fromRGB(235, 235, 238), Color3.fromRGB(30, 30, 34), Color3.fromRGB(150, 152, 158), Color3.fromRGB(120, 20, 28),
	Color3.fromRGB(28, 52, 110), Color3.fromRGB(60, 90, 60), Color3.fromRGB(200, 190, 160), Color3.fromRGB(180, 60, 30), Color3.fromRGB(240, 200, 40)}

local function nearestPlayerDist(p)
	local best = math.huge
	for _, pl in ipairs(Players:GetPlayers()) do
		local ch = pl.Character
		local r = ch and ch:FindFirstChild("HumanoidRootPart")
		if r then best = math.min(best, (r.Position - p).Magnitude) end
	end
	return best
end

local function tooClose(p, d)
	for _, c in ipairs(cars) do
		if c.model.Parent and (c.root.Position - p).Magnitude < d then return true end
	end
	return false
end

-- extend a city car's path through the next junction and along the next edge
local function extendCity(c)
	local node = nodes[c.toNode]
	local opts = {}
	for _, a in ipairs(node.adj) do if a.e ~= c.edge then table.insert(opts, a) end end
	if #opts == 0 then opts = node.adj end -- dead end: turn around
	local nxt = opts[math.random(1, #opts)]
	local lane = laneFor(nxt.e, nxt.fwd, c.laneIdx)
	local lp = lanePts(nxt.e, nxt.fwd, lane)
	local p0 = c.path[#c.path]
	local p3 = lp[1]
	local d0 = (p0 - c.path[math.max(1, #c.path - 1)])
	d0 = d0.Magnitude > 0.01 and d0.Unit or V3(1, 0, 0)
	local d1 = (lp[math.min(#lp, 2)] - p3)
	d1 = d1.Magnitude > 0.01 and d1.Unit or d0
	if node.r then
		-- roundabout: drive clockwise (left-hand traffic) around the island
		local cen = node.p
		local rl = node.r * 0.72
		local a1 = math.atan2(p0.Z - cen.Z, p0.X - cen.X)
		local a2 = math.atan2(p3.Z - cen.Z, p3.X - cen.X)
		while a2 <= a1 + 0.4 do a2 += math.pi * 2 end
		local y = p0.Y
		local first = V3(cen.X + rl * math.cos(a1 + 0.25), y, cen.Z + rl * math.sin(a1 + 0.25))
		bezier(p0, p0 + d0 * 8, first + V3(-math.sin(a1 + 0.25), 0, math.cos(a1 + 0.25)) * -8, first, 4, c.path)
		local steps = math.max(3, math.ceil((a2 - a1 - 0.5) * rl / 8))
		for i = 1, steps do
			local a = a1 + 0.25 + (a2 - a1 - 0.5) * i / steps
			table.insert(c.path, V3(cen.X + rl * math.cos(a), y, cen.Z + rl * math.sin(a)))
		end
		local last = c.path[#c.path]
		bezier(last, last + V3(-math.sin(a2 - 0.25), 0, math.cos(a2 - 0.25)) * 8, p3 - d1 * 8, p3, 4, c.path)
	else
		local k = math.max(4, (p3 - p0).Magnitude * 0.45)
		bezier(p0, p0 + d0 * k, p3 - d1 * k, p3, math.max(3, math.ceil((p3 - p0).Magnitude / 6)), c.path)
	end
	for i = 2, #lp do table.insert(c.path, lp[i]) end
	c.edge = nxt.e
	c.toNode = nxt.fwd and nxt.e.b or nxt.e.a
	c.cls = nxt.e.cls
end

local function hwLanes(h) return h.lanes or CFG.hwLanes end

-- add point i of the car's current highway path (lane-offset to the left of travel)
local function hwPoint(c, i)
	local h = c.hw
	local P, n = h.P, #h.P
	c.hwIdx = i
	local a = P[i]
	local j = i + c.hwDir
	if h.closed then j = (j - 1) % n + 1 end
	local b = P[j]
	local d = b and V3(b.X - a.X, 0, b.Z - a.Z)
	if not d or d.Magnitude < 1e-3 then d = c.lastDir or V3(1, 0, 0) else d = d.Unit end
	c.lastDir = d
	table.insert(c.path, a + leftOf(d) * hwLanes(h)[c.laneIdx])
end

-- dead end (ground end of a spur): swing round in a U-turn onto the other side
local function hwUturn(c)
	local last = c.path[#c.path]
	if not last then c.endOfRoad = true return end
	local d = c.lastDir or V3(1, 0, 0)
	local off = hwLanes(c.hw)[c.laneIdx]
	local centre = last - leftOf(d) * off
	for k = 1, 7 do
		local t = k / 7 * math.pi
		table.insert(c.path, centre + leftOf(d) * (off * math.cos(t)) + d * (math.max(off, 6) * 0.8 * math.sin(t)))
	end
	c.hwDir = -c.hwDir
	c.lastDir = -d
	stats.uturn += 1
end

local function extendHw(c)
	for _ = 1, 12 do
		local h = c.hw
		local n = #h.P
		local i = c.hwIdx + c.hwDir
		if h.closed then
			i = (i - 1) % n + 1
			-- maybe leave the ring onto a spur that starts here
			local sp = ringLinks[h] and ringLinks[h][i]
			if sp and math.random() < 0.35 and c.lastDir then
				local d = sp.P[2] - sp.P[1]
				d = V3(d.X, 0, d.Z).Unit
				if c.lastDir:Dot(d) > 0.2 then
					c.hw, c.hwDir = sp, 1
					hwPoint(c, 1)
					continue
				end
			end
			hwPoint(c, i)
		elseif i > n then
			local nx = h.nextName and hwByName[h.nextName]
			if nx then c.hw, c.hwDir = nx, 1; hwPoint(c, 1) else hwUturn(c) end
		elseif i < 1 then
			local pv = h.prevName and hwByName[h.prevName]
			if pv then
				c.hw, c.hwDir = pv, -1
				hwPoint(c, #pv.P)
			elseif h.startRing then
				-- back onto the ring, in whichever direction continues our travel
				local r, k = h.startRing, h.startIdx
				local rn = #r.P
				local fwd = r.P[k % rn + 1] - r.P[k]
				local dir = (c.lastDir and V3(fwd.X, 0, fwd.Z).Unit:Dot(c.lastDir) >= 0) and 1 or -1
				c.hw, c.hwDir = r, dir
				hwPoint(c, k)
			else
				hwUturn(c)
			end
		else
			hwPoint(c, i)
		end
		if c.endOfRoad then return end
	end
end

local function makeCar(tpl, pos, dir)
	local m = tpl:Clone()
	local kind = m:GetAttribute("Kind")
	if kind ~= "cop" then
		local col = PAINT[math.random(1, #PAINT)]
		for _, d in ipairs(m:GetDescendants()) do if d.Name == "COLOR" then d.Color = col end end
	end
	local root = m.PrimaryPart
	local rootY = m:GetAttribute("RootY")
	m:PivotTo(CFrame.lookAt(pos + V3(0, rootY, 0), pos + V3(0, rootY, 0) + dir))
	m.Parent = folder
	root:SetNetworkOwner(nil)
	local ap0, ao0 = root:FindFirstChildOfClass("AlignPosition"), root:FindFirstChildOfClass("AlignOrientation")
	ap0.Responsiveness = 120
	ap0.MaxForce = root:GetMass() * 1400
	ao0.Responsiveness = 60
	local c = {model = m, root = root, kind = kind, rootY = rootY, ap = root:FindFirstChildOfClass("AlignPosition"),
		ao = root:FindFirstChildOfClass("AlignOrientation"), hp = 1, speed = 0, path = {}, born = os.clock()}
	if kind == "cop" then nCops += 1 end
	c.group = "NPCDrive"
	setGroup(m, "NPCDrive")
	c.stillT = 0
	stats.spawned += 1
	table.insert(cars, c)
	byModel[m] = c
	return c
end

local function spawnCity(pl, ppos)
	for _ = 1, 25 do
		local ed = edges[math.random(1, #edges)]
		local d = (ed.mid - V3(ppos.X, 0, ppos.Z)).Magnitude
		if d > CFG.spawnMin and d < CFG.spawnMax and #ed.pts >= 3 then
			local fwd = math.random() < 0.5
			local laneIdx = laneFor(ed, fwd, (ed.cls == "m") and math.random(1, 2) or 1)
			local lp = lanePts(ed, fwd, laneIdx)
			local k = math.random(1, math.max(1, #lp - 2))
			local pos = lp[k]
			if not tooClose(pos, 40) then
				local dir = (lp[k + 1] - pos)
				dir = V3(dir.X, 0, dir.Z).Unit
				local c = makeCar(pickTemplate(false), pos, dir)
				c.mode = "city"
				c.laneIdx = laneIdx
				c.edge = ed
				c.cls = ed.cls
				c.toNode = fwd and ed.b or ed.a
				for i = k, #lp do table.insert(c.path, lp[i]) end
				c.pos = pos
				c.dir = dir
				return c
			end
		end
	end
end

local function spawnHw(pl, ppos)
	for _ = 1, 25 do
		local h = hw[math.random(1, #hw)]
		local i = math.random(1, #h.P)
		local p = h.P[i]
		local d = (p - ppos).Magnitude
		if d > CFG.hwSpawnMin and d < CFG.hwSpawnMax then
			local c0 = {hw = h, hwIdx = i, hwDir = (math.random() < 0.5) and 1 or -1, laneIdx = math.random(1, 2), path = {}}
			extendHw(c0)
			if #c0.path >= 2 and not c0.endOfRoad and not tooClose(c0.path[1], 90) then
				local dir = (c0.path[2] - c0.path[1])
				dir = V3(dir.X, 0, dir.Z).Unit
				local c = makeCar(pickTemplate(true), c0.path[1], dir)
				c.mode = "hw"
				c.hw, c.hwIdx, c.hwDir, c.laneIdx, c.lastDir = c0.hw, c0.hwIdx, c0.hwDir, c0.laneIdx, c0.lastDir
				c.path = c0.path
				c.pos = c0.path[1]
				c.dir = dir
				c.cls = "hw"
				return c
			end
		end
	end
end

local function removeCar(i)
	local c = cars[i]
	if c.kind == "cop" then nCops -= 1 end
	if c.model then byModel[c.model] = nil; c.model:Destroy() end
	table.remove(cars, i)
end

------------------------------------------------------------------ damage
local glassFx
local function shards(at)
	local a = Instance.new("Attachment")
	a.WorldPosition = at
	a.Parent = workspace.Terrain
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	pe.Color = ColorSequence.new(Color3.fromRGB(200, 230, 255))
	pe.Size = NumberSequence.new(0.35, 0.1)
	pe.Lifetime = NumberRange.new(0.6, 1.2)
	pe.Speed = NumberRange.new(10, 26)
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.Acceleration = V3(0, -60, 0)
	pe.Rate = 0
	pe.Parent = a
	pe:Emit(30)
	Debris:AddItem(a, 2)
end

local function detach(part, push)
	for _, w in ipairs(part:GetChildren()) do if w:IsA("WeldConstraint") then w:Destroy() end end
	part.Massless = false
	part.CanCollide = true
	part.CanQuery = false
	part.CollisionGroup = "Debris"
	part.AssemblyLinearVelocity = push + V3(math.random(-8, 8), math.random(8, 20), math.random(-8, 8))
	part.AssemblyAngularVelocity = V3(math.random(-6, 6), math.random(-6, 6), math.random(-6, 6))
	part.Parent = workspace
	Debris:AddItem(part, 25)
end

local function damageCar(c, sev, hitPos, push)
	c.hp -= sev
	local m = c.model
	-- dirtier / dented paint
	for _, d in ipairs(m:GetDescendants()) do
		if d.Name == "COLOR" and d:IsA("BasePart") then d.Color = d.Color:Lerp(Color3.fromRGB(40, 36, 34), math.clamp(sev * 0.35, 0, 0.3)) end
	end
	-- windows near the impact shatter
	if sev > 0.2 then
		local wins = {}
		for _, d in ipairs(m:GetDescendants()) do
			if d:IsA("BasePart") and d.Parent and d.Parent.Name == "WINDOWS" and d.Transparency < 1 then table.insert(wins, d) end
		end
		table.sort(wins, function(a, b) return (a.Position - hitPos).Magnitude < (b.Position - hitPos).Magnitude end)
		for i = 1, math.min(#wins, 1 + math.floor(sev * 3)) do
			wins[i].Transparency = 1
			shards(wins[i].Position)
		end
	end
	-- loose bits fly off on big hits
	if sev > 0.45 then
		local bits = {}
		for _, d in ipairs(m:GetDescendants()) do
			if d:IsA("BasePart") and d.Name ~= "Root" and d.Name ~= "COLOR" and d.Size.Magnitude < 12 and d.Parent and d.Parent.Name ~= "INTERIOR" and d.Parent.Name ~= "WINDOWS" then
				table.insert(bits, d)
			end
		end
		table.sort(bits, function(a, b) return (a.Position - hitPos).Magnitude < (b.Position - hitPos).Magnitude end)
		for i = 1, math.min(#bits, math.floor(sev * 3)) do detach(bits[i], push * 0.6) end
	end
	-- smoke / fire
	if c.hp < 0.55 and not c.smoke then
		local a = Instance.new("Attachment")
		a.Position = V3(0, c.root.Size.Y / 2, -c.root.Size.Z * 0.35)
		a.Parent = c.root
		local s = Instance.new("ParticleEmitter")
		s.Texture = "rbxasset://textures/particles/smoke_main.dds"
		s.Color = ColorSequence.new(Color3.fromRGB(70, 70, 72), Color3.fromRGB(150, 150, 150))
		s.Size = NumberSequence.new({NumberSequenceKeypoint.new(0, 2), NumberSequenceKeypoint.new(1, 9)})
		s.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1)})
		s.Lifetime = NumberRange.new(1.5, 3)
		s.Speed = NumberRange.new(3, 7)
		s.Rate = 18
		s.Acceleration = V3(0, 6, 0)
		s.Parent = a
		c.smoke = a
	end
	if c.hp < 0.1 and not c.fire then
		local f = Instance.new("Fire")
		f.Size = 7; f.Heat = 12
		f.Parent = c.smoke or c.root
		c.fire = f
	end
end

-- a player smashed into this car: fireball, burnt shell, and it gets thrown into the air
local function explode(c, relVel)
	if c.exploded then return end
	c.exploded = true
	local m, root = c.model, c.root
	local pos = root.Position
	local ex = Instance.new("Explosion")
	ex.Position = pos
	ex.BlastRadius = 16
	ex.BlastPressure = 0              -- purely visual: never pushes or breaks the player's car
	ex.DestroyJointRadiusPercent = 0
	ex.ExplosionType = Enum.ExplosionType.NoCraters
	ex.Parent = workspace
	-- flash of light
	local fl = Instance.new("PointLight")
	fl.Color = Color3.fromRGB(255, 150, 60); fl.Range = 40; fl.Brightness = 8
	fl.Parent = root
	task.delay(0.35, function() if fl.Parent then fl.Brightness = 3 end end)
	Debris:AddItem(fl, 1.2)
	-- burnt shell
	for _, d in ipairs(m:GetDescendants()) do
		if d:IsA("BasePart") then
			if d.Parent and d.Parent.Name == "WINDOWS" then
				d.Transparency = 1
			elseif d.Transparency < 1 then
				d.Color = d.Color:Lerp(Color3.fromRGB(28, 24, 22), 0.85)
				if d.Material == Enum.Material.Neon or d.Material == Enum.Material.Glass then d.Material = Enum.Material.SmoothPlastic end
			end
		elseif d:IsA("Light") then
			d.Enabled = false
		end
	end
	-- fire + black smoke
	local a = Instance.new("Attachment")
	a.Position = V3(0, root.Size.Y / 2, 0)
	a.Parent = root
	local f = Instance.new("Fire")
	f.Size = 10; f.Heat = 16
	f.Parent = a
	local s = Instance.new("ParticleEmitter")
	s.Texture = "rbxasset://textures/particles/smoke_main.dds"
	s.Color = ColorSequence.new(Color3.fromRGB(30, 30, 30), Color3.fromRGB(80, 80, 80))
	s.Size = NumberSequence.new({NumberSequenceKeypoint.new(0, 3), NumberSequenceKeypoint.new(1, 14)})
	s.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1)})
	s.Lifetime = NumberRange.new(2, 4)
	s.Speed = NumberRange.new(4, 9)
	s.Rate = 25
	s.Acceleration = V3(0, 8, 0)
	s.Parent = a
	-- sparks / debris burst
	local sp = Instance.new("ParticleEmitter")
	sp.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	sp.Color = ColorSequence.new(Color3.fromRGB(255, 200, 80), Color3.fromRGB(255, 80, 20))
	sp.LightEmission = 1
	sp.Size = NumberSequence.new(0.6, 0.1)
	sp.Lifetime = NumberRange.new(0.5, 1.2)
	sp.Speed = NumberRange.new(30, 70)
	sp.SpreadAngle = Vector2.new(180, 180)
	sp.Acceleration = V3(0, -80, 0)
	sp.Rate = 0
	sp.Parent = a
	sp:Emit(60)
	-- thrown up and away from the hit
	local push = relVel.Magnitude > 0.1 and relVel.Unit * math.min(relVel.Magnitude, 120) * 0.4 or V3()
	root.AssemblyLinearVelocity = root.AssemblyLinearVelocity * 0.5 + push + V3(0, 60, 0)
	root.AssemblyAngularVelocity = V3(math.random(-5, 5), math.random(-4, 4), math.random(-5, 5))
end

local function wreck(c, relVel, hitter, boom)
	if c.wrecked then return end
	c.wrecked = true
	c.wreckT = os.clock()
	c.ap.Enabled = false
	c.ao.Enabled = false
	c.ghost = nil
	setGroup(c.model, "NPCCars") -- wrecks collide with the world again (land on the road, hit walls)
	c.root.AssemblyLinearVelocity = c.dir * c.speed -- keep its own momentum; the real contact does the rest
	if boom then explode(c, relVel) else logEvent("wreckObstacle", c.root.Position, c.mode .. " " .. tostring(c.hw and c.hw.name or c.cls)) end
	local sl = c.root:FindFirstChildOfClass("SpotLight")
	if sl then sl.Enabled = false end
	-- give the hitting (or closest) player the physics so the crash plays out instantly for them
	local best = hitter
	if not best then
		local bd = 120
		for _, pl in ipairs(Players:GetPlayers()) do
			local r = pl.Character and pl.Character:FindFirstChild("HumanoidRootPart")
			if r and (r.Position - c.root.Position).Magnitude < bd then best, bd = pl, (r.Position - c.root.Position).Magnitude end
		end
	end
	pcall(function() c.root:SetNetworkOwner(best) end)
	local sev = math.clamp(relVel.Magnitude / 70, 0.15, 1.2)
	-- (no visual damage: cars stay intact, they just get knocked around)
end

------------------------------------------------------------------ cop lightbar
task.spawn(function()
	local on = false
	while true do
		task.wait(0.3)
		on = not on
		for _, c in ipairs(cars) do
			if c.kind == "cop" and c.model.Parent and not c.wrecked then
				local bar = c.model:FindFirstChild("LIGHTBAR", true)
				if bar then
					local i = 0
					for _, p in ipairs(bar:GetDescendants()) do
						if p:IsA("BasePart") then
							i += 1
							p.Material = Enum.Material.Neon
							p.Color = ((i % 2 == 0) == on) and Color3.fromRGB(255, 30, 40) or Color3.fromRGB(30, 80, 255)
						end
					end
				end
			end
		end
	end
end)

------------------------------------------------------------------ player hits (client predicts the contact a few frames early)
local hitRE = game:GetService("ReplicatedStorage"):WaitForChild("TrafficHit")
hitRE.OnServerEvent:Connect(function(pl, model, vel)
	if typeof(model) ~= "Instance" or typeof(vel) ~= "Vector3" then return end
	local c = byModel[model]
	if not c or c.wrecked or not c.model.Parent then return end
	local r = pl.Character and pl.Character:FindFirstChild("HumanoidRootPart")
	if not r or (r.Position - c.root.Position).Magnitude > 50 then return end
	local rel = vel - c.dir * c.speed
	if rel.Magnitude > 250 then rel = rel.Unit * 250 end
	if rel.Magnitude < 12 then return end
	stats.wreckPlayer += 1
	wreck(c, rel, pl, true)
	hitRE:FireClient(pl, "boom", c.root.Position)
end)

------------------------------------------------------------------ main loop
local spawnTimer = 0
RunService.Heartbeat:Connect(function(dt)
	dt = math.min(dt, 0.1)
	-- spawning / despawning
	spawnTimer += dt
	if spawnTimer > 0.5 then
		spawnTimer = 0
		local plist = Players:GetPlayers()
		for i = #cars, 1, -1 do
			local c = cars[i]
			local far = not c.model.Parent or nearestPlayerDist(c.root.Position) > CFG.despawn
			local old = c.wrecked and os.clock() - c.wreckT > CFG.wreckLife and nearestPlayerDist(c.root.Position) > 150
			local burnt = c.exploded and os.clock() - c.wreckT > CFG.boomLife
			local stuckGone = not c.wrecked and c.stillT > CFG.stuckRemove and nearestPlayerDist(c.root.Position) > 110
			if stuckGone then stats.unstuckRemoved += 1; logEvent("stuckRemoved", c.root.Position, c.mode) end
			local fell = c.root.Position.Y < -200
			if far or old or burnt or stuckGone or c.endOfRoad or fell then
				local why = far and "rmFar" or old and "rmOld" or burnt and "rmBurnt" or stuckGone and "rmStuck" or c.endOfRoad and "rmEnd" or "rmFell"
				stats[why] = (stats[why] or 0) + 1
				if why == "rmFell" or why == "rmEnd" then logEvent(why, c.root.Position, c.mode) end
				removeCar(i)
			end
		end
		for _, pl in ipairs(plist) do
			local r = pl.Character and pl.Character:FindFirstChild("HumanoidRootPart")
			if r then
				local ppos = r.Position
				local nc, nh = 0, 0
				for _, c in ipairs(cars) do
					if (c.root.Position - ppos).Magnitude < CFG.despawn then
						if c.mode == "hw" then nh += 1 else nc += 1 end
					end
				end
				-- highway traffic only when the player is near/on the expressway
				local nearHw = false
				for _, h in ipairs(hw) do
					for k = 1, #h.P, 6 do if (h.P[k] - ppos).Magnitude < 700 then nearHw = true break end end
					if nearHw then break end
				end
				if nc < CFG.cityPerPlayer then spawnCity(pl, ppos) end
				if nearHw and nh < CFG.hwPerPlayer then spawnHw(pl, ppos) end
			end
		end
	end

	-- drive
	for _, c in ipairs(cars) do
		if not c.wrecked and c.model.Parent then
			-- keep enough path ahead
			while #c.path < 12 and not c.endOfRoad do
				local before = #c.path
				if c.mode == "city" then extendCity(c) else extendHw(c) end
				if #c.path == before then break end
			end
			local target = CFG.speed[c.cls] or 40
			-- slow down for anything ahead in our lane (NPCs and players)
			local ahead = math.huge
			local playerAhead = false
			local look = math.max(60, c.speed * 1.4 + 25) -- fast highway cars need to see further to stop in time
			if not c.ghost then
				for _, o in ipairs(cars) do
					if o ~= c and o.model.Parent then
						local v = o.root.Position - c.pos
						local dy = v.Y - (o.rootY or 0)
						if math.abs(dy) < 8 then -- same level (not a car on the expressway above / street below)
							v = V3(v.X, 0, v.Z)
							local along = v:Dot(c.dir)
							if along > 0 and along < look and (v - c.dir * along).Magnitude < 5 then
								-- queue behind cars going our way and wrecks; crossing traffic only when really close
								local same = o.wrecked or o.dir == nil or o.dir:Dot(c.dir) > 0.3 or o.speed < 3
								if same or along < 18 then ahead = math.min(ahead, along) end
							end
						end
					end
				end
			end
			for _, pl in ipairs(Players:GetPlayers()) do
				local r = pl.Character and pl.Character:FindFirstChild("HumanoidRootPart")
				if r then
					local v = r.Position - c.pos
					local along = v:Dot(c.dir)
					if along > 0 and along < 45 and (v - c.dir * along).Magnitude < 6 and math.abs(v.Y) < 8 then
						if along < ahead then playerAhead = true end
						ahead = math.min(ahead, along)
					end
				end
			end
			if ahead < look then target = math.min(target, math.max(0, (ahead - 14) * 1.1)) end
			-- stuck watchdog: waiting forever (gridlock, a wreck in the lane) -> ghost through other NPCs
			if c.speed < 2 and not playerAhead then c.stillT += dt else c.stillT = 0 end
			if c.stillT > CFG.stuckGhost and not c.ghost then
				c.ghost = os.clock()
				setGroup(c.model, "NPCGhost")
				stats.ghost += 1
				logEvent("stuck", c.pos, c.mode .. " " .. tostring(c.hw and c.hw.name or c.cls))
			end
			if c.ghost and os.clock() - c.ghost > 3.5 and c.speed > 5 then
				-- only leave ghost mode once nothing overlaps us anymore
				local clear = true
				for _, o in ipairs(cars) do
					if o ~= c and o.model.Parent and (o.root.Position - c.root.Position).Magnitude < 14 then clear = false break end
				end
				if clear then c.ghost = nil; setGroup(c.model, c.group) end
			end
			-- slow into tight corners
			if #c.path >= 4 then
				local d1 = (c.path[2] - c.path[1]); local d2 = (c.path[4] - c.path[3])
				if d1.Magnitude > 0.1 and d2.Magnitude > 0.1 then
					local turn = 1 - d1.Unit:Dot(d2.Unit)
					target = math.min(target, math.max(14, target * (1 - turn * 2.2)))
				end
			end
			c.speed += math.clamp(target - c.speed, -70 * dt, 18 * dt)
			-- advance along the path
			local move = c.speed * dt
			while move > 0 and #c.path >= 1 do
				local nxt = c.path[1]
				local v = nxt - c.pos
				local d = v.Magnitude
				if d <= move then
					c.pos = nxt
					move -= d
					table.remove(c.path, 1)
				else
					c.pos += v / d * move
					move = 0
				end
			end
			if #c.path >= 1 then
				local la = c.path[math.min(#c.path, 2)] - c.pos
				la = V3(la.X, 0, la.Z)
				if la.Magnitude > 0.5 then c.dir = c.dir:Lerp(la.Unit, math.clamp(dt * 8, 0, 1)).Unit end
			end
			local goal = c.pos + V3(0, c.rootY, 0)
			c.ap.Position = goal
			c.ao.CFrame = CFrame.lookAt(goal, goal + c.dir)
			-- knocked off the line? -> wreck
			local off = c.root.Position - goal
			local along = off:Dot(c.dir)
			local side = off - c.dir * along
			if os.clock() - c.born > 1.5 and (side.Magnitude > CFG.wreckDist or math.abs(along) > 14) then
				wreck(c, c.root.AssemblyLinearVelocity - c.dir * c.speed)
			end
		elseif c.wrecked and c.model.Parent then
			-- further hits on a wreck keep damaging it
			local v = c.root.AssemblyLinearVelocity
			-- (no secondary-impact damage)
			c.lastV = v
		end
	end
end)
