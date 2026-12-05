-- Traffic cars are built from meshes that can fail to load for the current account (private assets of
-- another creator: "User is not authorized to access Asset"); the cars then drive around invisible.
-- When a car's body mesh fails, this builds a simple stand-in car out of parts onto it (client side, it
-- just follows the car's Root), so traffic is always visible. If the real mesh loads, nothing happens.
local ContentProvider = game:GetService("ContentProvider")

local meshOk = {} -- MeshId -> true / false once known
local asking = {} -- MeshId -> true while a load check runs

local function bodyLoads(meshId)
	if meshOk[meshId] ~= nil then return meshOk[meshId] end
	if not asking[meshId] then
		asking[meshId] = true
		task.spawn(function()
			pcall(function() ContentProvider:PreloadAsync({meshId}) end)
		end)
	end
	-- a failing fetch can take a long time to report: give it 3 s, then show the stand-in
	local t0 = os.clock()
	while os.clock() - t0 < 3 do
		local st = ContentProvider:GetAssetFetchStatus(meshId)
		if st == Enum.AssetFetchStatus.Success then meshOk[meshId] = true return true end
		if st == Enum.AssetFetchStatus.Failure or st == Enum.AssetFetchStatus.TimedOut then meshOk[meshId] = false return false end
		task.wait(0.25)
	end
	return false
end

local function part(parent, root, size, cf, color, material, shape)
	local p = Instance.new("Part")
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	if shape then p.Shape = shape end
	p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	p.CanCollide, p.CanQuery, p.CanTouch = false, false, false
	p.Massless, p.CastShadow = true, false
	p.Parent = parent
	local w = Instance.new("WeldConstraint")
	w.Part0, w.Part1 = root, p
	w.Parent = p
	return p
end

local GLASS = Color3.fromRGB(22, 26, 34)
local TYRE = Color3.fromRGB(20, 20, 22)

-- ordinary cars get one of the low-poly mesh cars (ReplicatedStorage.CarMeshes, front = -Z), stretched to
-- the body's footprint (the traffic models are long 80s/90s cars, so only the long meshes: not the kei van)
-- and welded to the Root: one textured MeshPart, so it looks like a car and costs one part
local CAR_MESHES = game:GetService("ReplicatedStorage"):WaitForChild("CarMeshes", 10)
local function meshStandIn(m, root, body)
	local list = {}
	for _, c in ipairs(CAR_MESHES and CAR_MESHES:GetChildren() or {}) do
		if c:IsA("MeshPart") and c.Size.Z / c.Size.X > 1.6 then table.insert(list, c) end
	end
	if #list == 0 then return false end
	local src = list[math.random(1, #list)]
	local p = src:Clone()
	local b = body.Size
	p.Size = Vector3.new(b.X, src.Size.Y * (b.X / src.Size.X + b.Z / src.Size.Z) / 2, b.Z)
	local rootY = m:GetAttribute("RootY") or root.Size.Y / 2
	local zOff = root.CFrame:ToObjectSpace(body.CFrame).Position.Z
	p.CFrame = root.CFrame * CFrame.new(0, -rootY + p.Size.Y / 2, zOff)
	p.Anchored = false
	p.CanCollide, p.CanQuery, p.CanTouch = false, false, false
	p.Massless, p.CastShadow = true, false
	local w = Instance.new("WeldConstraint")
	w.Part0, w.Part1 = root, p
	w.Parent = p
	local f = Instance.new("Model")
	f.Name = "StandIn"
	p.Parent = f
	f.Parent = m
	return true
end

local function standIn(m)
	if not m:IsA("Model") then return end
	local root = m.PrimaryPart or m:WaitForChild("Root", 5)
	local body = m:WaitForChild("COLOR", 5)
	if not (root and body and body:IsA("MeshPart")) or m:FindFirstChild("StandIn") then return end
	if bodyLoads(body.MeshId) or not m.Parent then return end
	-- (police cars and flatbeds keep the part-built stand-in: their look matters)
	if not m.Name:find("POLICE") and not m:FindFirstChild("FLATBED") and meshStandIn(m, root, body) then return end

	local f = Instance.new("Model")
	f.Name = "StandIn"
	local paint = body.Color:Lerp(Color3.new(1, 1, 1), 0.15) -- a touch lighter so it reads at night
	local bed = m:FindFirstChild("FLATBED")
	-- body (the model's front is -Z): a lower shell, a glass cabin and a roof, sized from the body mesh's box
	local s, cf = body.Size, body.CFrame
	local cabinLen, cabinZ = s.Z * (bed and 0.55 or 0.42), s.Z * (bed and 0.15 or 0.06)
	local shell = part(f, root, Vector3.new(s.X, s.Y * 0.5, s.Z), cf * CFrame.new(0, -s.Y * 0.25, 0), paint)
	part(f, root, Vector3.new(s.X * 0.84, s.Y * 0.36, cabinLen), cf * CFrame.new(0, s.Y * 0.18, cabinZ), GLASS, Enum.Material.Glass)
	local roof = part(f, root, Vector3.new(s.X * 0.86, s.Y * 0.08, cabinLen * 0.92), cf * CFrame.new(0, s.Y * 0.4, cabinZ), paint)
	local rearPart, rearZ = body, s.Z / 2
	if bed then
		local bs = bed.Size
		part(f, root, Vector3.new(bs.X * 0.95, bs.Y * 0.3, bs.Z), bed.CFrame * CFrame.new(0, -bs.Y * 0.32, 0), paint:Lerp(Color3.new(), 0.3))
		rearPart, rearZ = bed, bs.Z / 2
	end
	-- lights
	for _, side in ipairs({-1, 1}) do
		part(f, root, Vector3.new(s.X * 0.22, 0.45, 0.2), cf * CFrame.new(side * s.X * 0.3, -s.Y * 0.12, -s.Z / 2 - 0.05),
			Color3.fromRGB(255, 244, 220), Enum.Material.Neon)
		part(f, root, Vector3.new(s.X * 0.2, 0.4, 0.2), rearPart.CFrame * CFrame.new(side * s.X * 0.3, -s.Y * 0.1, rearZ + 0.05),
			Color3.fromRGB(255, 30, 40), Enum.Material.Neon)
	end
	-- wheels, sitting on the ground under the root (RootY = root centre height above the road)
	local rs = root.Size
	local rootY = m:GetAttribute("RootY") or rs.Y / 2
	local r = math.clamp(rs.Z / 15, 1.1, 1.5)
	for _, x in ipairs({-1, 1}) do
		for _, z in ipairs({-1, 1}) do
			part(f, root, Vector3.new(0.9, r * 2, r * 2),
				root.CFrame * CFrame.new(x * (rs.X / 2 - 0.45), -rootY + r, z * rs.Z * (bed and 0.34 or 0.31)),
				TYRE, Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
		end
	end
	-- wrecks turn the body dark: follow its colour
	body:GetPropertyChangedSignal("Color"):Connect(function()
		local c = body.Color:Lerp(Color3.new(1, 1, 1), 0.15)
		shell.Color, roof.Color = c, c
	end)
	f.Parent = m
end

local traffic = workspace:WaitForChild("Traffic")
for _, m in ipairs(traffic:GetChildren()) do task.spawn(standIn, m) end
traffic.ChildAdded:Connect(function(m) task.spawn(standIn, m) end)
