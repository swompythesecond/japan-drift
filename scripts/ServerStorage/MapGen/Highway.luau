local M = require(game.ServerStorage.MapGen.Lib:Clone())
local C, Mat = M.C, M.Mat
local V3, CF = Vector3.new, CFrame.new
local H = {}
H.M = M

function H.line(a, b, step)
	local out = {}
	local n = math.max(1, math.ceil((b - a).Magnitude / (step or 240)))
	for i = 0, n do table.insert(out, a:Lerp(b, i / n)) end
	return out
end
-- arc around centre (cx,cz) radius r from angle t0 to t1 (radians), y from y0 to y1
function H.arc(cx, cz, r, t0, t1, y0, y1, stepDeg)
	local out = {}
	local n = math.max(2, math.ceil(math.abs(t1 - t0) / math.rad(stepDeg or 5)))
	for i = 0, n do
		local u = i / n
		local t = t0 + (t1 - t0) * u
		table.insert(out, V3(cx + r * math.cos(t), y0 + (y1 - y0) * u, cz + r * math.sin(t)))
	end
	return out
end
function H.join(...)
	local out = {}
	for _, l in ipairs({...}) do
		for i, p in ipairs(l) do
			if #out == 0 or (out[#out] - p).Magnitude > 0.5 then table.insert(out, p) end
		end
	end
	return out
end

local CONC = C(150, 148, 142)
local DECKC = C(42, 42, 46)
local LAMP = C(255, 150, 60)

-- opts: W, twoWay, piers(bool), pierOK(fn), soundwall(0..1), lamps(bool), name, rng
function H.deck(par, pts, opts)
	local W = opts.W or 64
	local r = opts.rng or Random.new(1)
	local model = Instance.new("Model")
	model.Name = opts.name or "Deck"
	local dist, nextPier, nextLamp, nextDash = 0, opts.pierStart or 60, 30, 0
	local wallOn = {}
	for i = 1, #pts - 1 do
		local a, b = pts[i], pts[i + 1]
		local seg = b - a
		local len = seg.Magnitude
		if len > 0.01 then
			local dir = seg.Unit
			local flat = V3(dir.X, 0, dir.Z)
			if flat.Magnitude < 1e-3 then flat = V3(1, 0, 0) end
			flat = flat.Unit
			local side = V3(-flat.Z, 0, flat.X)
			local ext = 2
			local a2, b2 = a - dir * ext, b + dir * ext
			M.strip(model, a2, b2, W, 6, DECKC, Mat.Asphalt, M.SOLID)
			-- girder underside for depth
			M.strip(model, a2 - V3(0, 6, 0), b2 - V3(0, 6, 0), W * 0.7, 3, CONC, Mat.Concrete, M.DECO)
			for _, s in ipairs({-1, 1}) do
				-- side barrier
				local o = side * s * (W / 2 - 0.8)
				local skip = opts.skipBarrier and opts.skipBarrier((a + b) / 2 + o, dist)
				if not skip then M.strip(model, a2 + o + V3(0, 3.4, 0), b2 + o + V3(0, 3.4, 0), 1.6, 3.4, CONC, Mat.Concrete, M.SOLID) end
				-- edge line
				local oe = side * s * (W / 2 - 3.5)
				M.strip(model, a2 + oe + V3(0, 0.05, 0), b2 + oe + V3(0, 0.05, 0), 0.6, 0.1, C(225, 225, 220), Mat.SmoothPlastic, M.DECO)
				-- sound wall (iconic grey panels with blue stripe)
				if not skip and opts.soundwall and opts.soundwall > 0 then
					local key = math.floor(dist / 600) * 2 + (s + 1) / 2
					if wallOn[key] == nil then wallOn[key] = r:NextNumber() < opts.soundwall end
					if wallOn[key] then
						local ow = side * s * (W / 2 - 0.5)
						local pnl = M.strip(model, a2 + ow + V3(0, 13, 0), b2 + ow + V3(0, 13, 0), 0.6, 9.6, C(205, 208, 210), Mat.Metal, M.DECO)
						pnl.Transparency = 0.1
						M.strip(model, a2 + ow * 1.01 + V3(0, 8.6, 0), b2 + ow * 1.01 + V3(0, 8.6, 0), 0.7, 1.6, C(30, 70, 160), Mat.SmoothPlastic, M.DECO)
					end
				end
			end
			if opts.twoWay then
				M.strip(model, a2 + V3(0, 2.6, 0), b2 + V3(0, 2.6, 0), 2, 2.6, CONC, Mat.Concrete, M.SOLID)
			end
			-- lane dashes + lamps + piers by distance
			local d0 = dist
			dist += len
			while nextDash < dist do
				local t = (nextDash - d0) / len
				if t >= 0 then
					local p = a:Lerp(b, t)
					local offs = opts.twoWay and {-W / 4, W / 4} or {0}
					for _, o in ipairs(offs) do
						local q = p + side * o + V3(0, 0.05, 0)
						M.part(model, V3(0.6, 0.1, 12), CFrame.lookAt(q, q + dir) * CF(0, -0.05, 0), C(225, 225, 220), Mat.SmoothPlastic, M.DECO)
					end
				end
				nextDash += 36
			end
			while opts.lamps ~= false and nextLamp < dist do
				local t = (nextLamp - d0) / len
				local p = a:Lerp(b, t)
				local base = opts.twoWay and p or (p + side * (W / 2 - 1))
				M.part(model, V3(0.8, 26, 0.8), CF(base + V3(0, 13 + (opts.twoWay and 2.6 or 3.4), 0)), C(120, 122, 126), Mat.Metal, M.DECO)
				local arms = opts.twoWay and {-1, 1} or {-1}
				for _, s in ipairs(arms) do
					local hp = base + side * s * 6 + V3(0, 29, 0)
					M.part(model, V3(0.5, 0.5, 12), CFrame.lookAt(base + side * s * 3 + V3(0, 29.5, 0), base + side * s * 9 + V3(0, 29.5, 0)), C(120, 122, 126), Mat.Metal, M.DECO)
					local head = M.part(model, V3(3, 0.8, 1.6), CFrame.lookAt(hp, hp + flat), LAMP, Mat.Neon, M.DECO)
					if math.floor(nextLamp / 70) % 2 == 0 then
						local sl = Instance.new("SpotLight")
						sl.Face = Enum.NormalId.Bottom
						sl.Angle = 120; sl.Range = 55; sl.Brightness = 3
						sl.Color = C(255, 170, 90)
						sl.Shadows = false
						sl.Parent = head
					end
				end
				nextLamp += 70
			end
			while nextPier < dist do
				local t = (nextPier - d0) / len
				local p = a:Lerp(b, t)
				if p.Y > 10 and (not opts.pierOK or opts.pierOK(p)) then
					local yb = opts.pierBase or 0
					local top = p.Y - 9
					M.part(model, V3(8, top - yb, 8), CF(p.X, (yb + top) / 2, p.Z), CONC, Mat.Concrete, M.SOLID)
					M.part(model, V3(W * 0.8, 4, 8), CFrame.lookAt(V3(p.X, top + 2, p.Z), V3(p.X, top + 2, p.Z) + flat) * CFrame.Angles(0, math.pi / 2, 0), CONC, Mat.Concrete, M.DECO)
				end
				nextPier += opts.pierEvery or 120
			end
		end
		if i % 40 == 0 then task.wait() end
	end
	model.Parent = par
	return model
end
return H
