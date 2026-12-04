local P = require(game.ServerStorage.MapGen.Plan:Clone())
local M = P.M
local C, Mat = M.C, M.Mat
local V3, CF = Vector3.new, CFrame.new
local PR = {}
local y0 = M.SIDEWALK
local CENTRAL = {shibuya = true, shinjuku = true, ginza = true}
local POLE = C(110, 112, 116)

function PR.lamp(par, pos, out, lit, warm)
	-- pos on sidewalk near curb, out = unit vector pointing to the road
	M.part(par, V3(0.8, 22, 0.8), CF(pos + V3(0, 11, 0)), POLE, Mat.Metal, M.DECO)
	local armEnd = pos + out * 7 + V3(0, 22, 0)
	M.part(par, V3(0.45, 0.45, 7.5), CFrame.lookAt(pos + out * 3.5 + V3(0, 22, 0), armEnd), POLE, Mat.Metal, M.DECO)
	local head = M.part(par, V3(1.6, 0.6, 3.2), CFrame.lookAt(armEnd - V3(0, 0.4, 0), armEnd - V3(0, 0.4, 0) + out), warm and C(255, 170, 90) or C(225, 232, 245), Mat.Neon, M.DECO)
	if lit then
		local sl = Instance.new("SpotLight")
		sl.Face = Enum.NormalId.Bottom; sl.Angle = 120; sl.Range = 48; sl.Brightness = 2.4; sl.Shadows = false
		sl.Color = warm and C(255, 180, 110) or C(220, 230, 255)
		sl.Parent = head
	end
end

function PR.utilityPole(par, pos)
	M.cylPart(par, pos.X, y0, pos.Z, y0 + 28, 1.1, C(150, 148, 142), Mat.Concrete, M.DECO)
	return pos + V3(0, y0 + 26, 0)
end

function PR.wire(par, a, b, off)
	for _, o in ipairs(off) do
		local p, q = a + o, b + o
		M.part(par, V3(0.15, 0.15, (q - p).Magnitude), CFrame.lookAt((p + q) / 2, q), C(25, 25, 28), Mat.SmoothPlastic, M.DECO)
	end
end

function PR.vending(par, r, pos, face)
	local col = M.pick(r, {C(220, 30, 30), C(30, 80, 200), C(240, 240, 240), C(30, 150, 70), C(250, 200, 30)})
	local cf = CFrame.lookAt(pos + V3(0, y0 + 3.6, 0), pos + V3(0, y0 + 3.6, 0) + face)
	M.part(par, V3(4, 7.2, 3), cf, col, Mat.SmoothPlastic, {CanTouch = false})
	M.part(par, V3(3, 4.6, 0.2), cf * CF(0, 0.8, -1.55), C(210, 215, 225), Mat.Neon, M.DECO)
end

function PR.tree(par, pos, r)
	local h = r:NextNumber(18, 26)
	M.cylPart(par, pos.X, y0, pos.Z, y0 + h * 0.5, 1.4, C(80, 62, 45), Mat.Wood, M.DECO)
	M.ball(par, pos + V3(0, y0 + h * 0.72, 0), h * 0.6, M.pick(r, {C(50, 85, 40), C(60, 95, 45), C(70, 100, 40)}), Mat.Grass, M.DECO)
end

function PR.trafficLight(par, pos, out, along, r)
	M.part(par, V3(0.9, 20, 0.9), CF(pos + V3(0, y0 + 10, 0)), POLE, Mat.Metal, M.DECO)
	local armEnd = pos + out * 12 + V3(0, y0 + 19, 0)
	M.part(par, V3(0.5, 0.5, 12), CFrame.lookAt(pos + out * 6 + V3(0, y0 + 19, 0), armEnd), POLE, Mat.Metal, M.DECO)
	-- signal head (horizontal, Japanese style) facing oncoming traffic (along)
	local cf = CFrame.lookAt(armEnd - V3(0, 1.5, 0), armEnd - V3(0, 1.5, 0) + along)
	M.part(par, V3(7, 2.4, 1.2), cf, C(40, 42, 45), Mat.Metal, M.DECO)
	local state = r:NextInteger(1, 3)
	local cols = {C(40, 255, 160), C(255, 190, 30), C(255, 40, 30)}
	for k = 1, 3 do
		local lit = (k == state)
		M.part(par, V3(1.6, 1.6, 0.3), cf * CF(-2.3 + (k - 1) * 2.3, 0, -0.7), lit and cols[k] or C(30, 30, 30), lit and Mat.Neon or Mat.SmoothPlastic, M.DECO)
	end
end

-- props for one sub-block
function PR.block(par, b)
	local d = b.district
	local r = M.rng(b.i, b.j, 500 + b.k)
	local cx0, cz0, cx1, cz1 = P.cellBounds(b.i, b.j)
	local edges = {
		{a = V3(b.x0, 0, b.z0), b = V3(b.x1, 0, b.z0), out = V3(0, 0, -1), art = math.abs(b.z0 - cz0) < 1, line = b.j},
		{a = V3(b.x0, 0, b.z1), b = V3(b.x1, 0, b.z1), out = V3(0, 0, 1), art = math.abs(b.z1 - cz1) < 1, line = b.j + 1},
		{a = V3(b.x0, 0, b.z0), b = V3(b.x0, 0, b.z1), out = V3(-1, 0, 0), art = math.abs(b.x0 - cx0) < 1, line = b.i},
		{a = V3(b.x1, 0, b.z0), b = V3(b.x1, 0, b.z1), out = V3(1, 0, 0), art = math.abs(b.x1 - cx1) < 1, line = b.i + 1},
	}
	local central = CENTRAL[d]
	for ei, e in ipairs(edges) do
		local L = (e.b - e.a).Magnitude
		local dir = (e.b - e.a).Unit
		local major = e.art and math.abs(e.line) <= 12 and M.isMajor(e.line)
		local function at(t, inset) return e.a + dir * t + (-e.out) * inset end
		if e.art then
			local spacing = central and 75 or 180
			local t = 20 + r:NextNumber(0, 20)
			local k = 0
			while t < L - 20 do
				local p = at(t, 1.5)
				if M.rectFree(p.X - 1, p.Z - 1, p.X + 1, p.Z + 1) then
					PR.lamp(par, p + V3(0, y0, 0), e.out, central and (k % 2 == 0), not central)
				end
				t += spacing; k += 1
			end
			if major then
				local tt = 35
				while tt < L - 30 do
					local p = at(tt, 5)
					if M.rectFree(p.X - 3, p.Z - 3, p.X + 3, p.Z + 3) then PR.tree(par, p, r) end
					tt += 65
				end
			end
		elseif d == "residential" and (ei == 2 or ei == 4) then
			-- utility poles with wires along local streets
			local prev
			local t = 10
			while t < L - 5 do
				local p = at(t, 1.2)
				local top = PR.utilityPole(par, p)
				if r:NextNumber() < 0.15 then
					M.cylPart(par, p.X + e.out.X * 1.5, top.Y - 7, p.Z + e.out.Z * 1.5, top.Y - 3, 2.2, C(140, 140, 135), Mat.Metal, M.DECO)
				end
				if prev then
					PR.wire(par, prev, top, {V3(0, 0.5, 0), V3(0, -2.5, 0)})
				end
				prev = top
				t += 120
			end
		end
		-- vending machines
		if (d == "residential" or central) and r:NextNumber() < (central and 0.25 or 0.12) then
			local t = r:NextNumber(10, math.max(11, L - 10))
			local p = at(t, b.sw > 4 and (b.sw - 2) or 3)
			for k = 0, r:NextInteger(0, 2) do
				PR.vending(par, r, p + dir * k * 4.3, e.out)
			end
		end
	end
end

function PR.trafficLights(par)
	for i = -12, 12 do
		for k = -12, 12 do
			local x, z = i * 480, k * 480
			local d = M.district(x + 1, z + 1)
			local d2 = M.district(x - 1, z - 1)
			local cen = CENTRAL[d] or CENTRAL[d2] or M.isMajor(i) or M.isMajor(k)
			if cen and d ~= "water" and d ~= "mountain" and d ~= "park" and d2 ~= "park" and d ~= "out" then
				local r = M.rng(i, k, 999)
				local hx, hz = M.lineW(i) / 2 + 3, M.lineW(k) / 2 + 3
				-- four corners: each signal faces the traffic approaching along one road
				PR.trafficLight(par, V3(x + hx, 0, z + hz), V3(-1, 0, 0), V3(0, 0, 1), r)
				PR.trafficLight(par, V3(x - hx, 0, z - hz), V3(1, 0, 0), V3(0, 0, -1), r)
				PR.trafficLight(par, V3(x - hx, 0, z + hz), V3(0, 0, -1), V3(-1, 0, 0), r)
				PR.trafficLight(par, V3(x + hx, 0, z - hz), V3(0, 0, 1), V3(1, 0, 0), r)
			end
		end
	end
end

function PR.run()
	local root = M.root()
	local old = root:FindFirstChild("Props"); if old then old:Destroy() end
	local pf = Instance.new("Folder"); pf.Name = "Props"; pf.Parent = root
	for j = -13, 12 do
		local row = Instance.new("Model"); row.Name = "Row" .. j
		for i = -13, 12 do
			for _, b in ipairs((P.subBlocks(i, j))) do PR.block(row, b) end
		end
		row.Parent = pf
		task.wait()
	end
	local tl = Instance.new("Model"); tl.Name = "TrafficLights"
	PR.trafficLights(tl)
	tl.Parent = pf
end
return PR
