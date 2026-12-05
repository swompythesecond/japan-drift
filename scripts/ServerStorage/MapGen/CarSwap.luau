-- CarSwap: post-pass that replaces the old parked cars with the low-poly mesh cars in
-- ServerStorage.ParkedCarMeshes (Sedan, KeiVan, Hatch; made with Studio's mesh generator):
--   * "ParkedCar" models: copies of the NPC traffic car models, whose meshes are private assets of another
--     creator and never load for this account, so they were invisible (but still solid) and cost ~17
--     instances each;
--   * the generator's old two-part box cars.
-- Each becomes one MeshPart (same place and heading, standing on the same ground), which the renderer
-- instances. Run after any MapGen rebuild:  require(MapGen.CarSwap).run(workspace.Map)
local CS = {}

local SCALE = {Sedan = 1.16, Hatch = 1.2, KeiVan = 1.2} -- (same as City.CARSCALE)
local function scaleOf(name)
	return SCALE[name] or 1.15
end

function CS.run(root)
	local SS = game:GetService("ServerStorage")
	local list = SS.ParkedCarMeshes:GetChildren()
	table.sort(list, function(a, b) return a.Name < b.Name end)
	local function place(par, pos, look, groundY)
		local h = math.abs(math.floor(pos.X * 7.31 + pos.Z * 3.17)) -- deterministic pick
		local src = list[h % #list + 1]
		local flat = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude < 0.1 then flat = Vector3.new(0, 0, -1) end
		if h % 2 == 1 then flat = -flat end -- parked either way round
		local p = src:Clone()
		p.Size = src.Size * scaleOf(src.Name)
		p.CFrame = CFrame.lookAt(Vector3.new(pos.X, groundY + p.Size.Y / 2, pos.Z), Vector3.new(pos.X, groundY + p.Size.Y / 2, pos.Z) + flat)
		p.Parent = par
	end
	local models, boxes = {}, {}
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("Model") and d.Name == "ParkedCar" then
			table.insert(models, d)
		elseif d:IsA("Part") and d.Material == Enum.Material.SmoothPlastic and d.CanCollide
			and math.abs(d.Size.X - 6.4) < 0.01 and math.abs(d.Size.Y - 2.6) < 0.01 and math.abs(d.Size.Z - 13) < 0.01 then
			table.insert(boxes, d)
		end
	end
	local n = 0
	for _, m in ipairs(models) do
		if m.Parent then
			local cf, size = m:GetBoundingBox()
			local look = (size.X > size.Z) and cf.RightVector or cf.LookVector
			place(m.Parent, cf.Position, look, cf.Position.Y - size.Y / 2)
			m:Destroy()
			n += 1
		end
	end
	for _, b in ipairs(boxes) do
		if b.Parent then
			local par = b.Parent
			-- its glass cabin sits right on top
			for _, s in ipairs(par:GetChildren()) do
				if s:IsA("Part") and s.Material == Enum.Material.Glass and (s.Position - (b.CFrame * CFrame.new(0, 2.3, 0.8)).Position).Magnitude < 0.05 then
					s:Destroy()
				end
			end
			place(par, b.Position, b.CFrame.LookVector, b.Position.Y - b.Size.Y / 2 - 0.6)
			b:Destroy()
			n += 1
		end
	end
	return n, #models, #boxes
end

return CS
