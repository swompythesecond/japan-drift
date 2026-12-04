-- BreakService: trees and street lamps (CollectionService tag "Breakable") tip over when a car drives through them.
-- The client detects the hit and asks; the server makes the object physical, then quietly restores it later.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local CS = game:GetService("CollectionService")
local remote = RS:WaitForChild("Knock")
local V3 = Vector3.new
local fallen = {}

local function mainPart(m)
	if m.PrimaryPart then return m.PrimaryPart end
	return m:FindFirstChild("Trunk") or m:FindFirstChild("Stump") or m:FindFirstChildWhichIsA("BasePart")
end

local function playerNear(pos, r)
	for _, pl in ipairs(Players:GetPlayers()) do
		local h = pl.Character and pl.Character:FindFirstChild("HumanoidRootPart")
		if h and (h.Position - pos).Magnitude < r then return true end
	end
	return false
end

remote.OnServerEvent:Connect(function(pl, model, vel)
	if typeof(model) ~= "Instance" or typeof(vel) ~= "Vector3" or not model:IsA("Model") then return end
	if not CS:HasTag(model, "Breakable") or fallen[model] then return end
	if not mainPart(model) then return end
	local base = model:GetPivot().Position
	if not playerNear(base, 60) then return end
	local rec = {t = os.clock(), parts = {}}
	fallen[model] = rec
	local kind = model:GetAttribute("Kind")
	-- a thin invisible pole is the physics body (mesh colliders are huge boxes); everything is welded to it
	local _, size = model:GetBoundingBox()
	local h = kind == "tree" and math.max(6, size.Y * 0.5) or math.max(6, size.Y * 0.9)
	local main = Instance.new("Part")
	main.Name = "FallPole"
	main.Transparency = 1
	main.Size = V3(1.6, h, 1.6)
	main.CFrame = CFrame.new(base + V3(0, h / 2 + 0.3, 0))
	main.CanCollide = true
	main.CanQuery = false
	main.CanTouch = false
	main.CollisionGroup = "Debris"
	main.CustomPhysicalProperties = PhysicalProperties.new(2, 0.7, 0.1)
	main.Anchored = false
	rec.pole = main
	for _, p in ipairs(model:GetDescendants()) do
		if p:IsA("BasePart") then
			table.insert(rec.parts, {p = p, cf = p.CFrame, cc = p.CanCollide, cq = p.CanQuery, ml = p.Massless, cg = p.CollisionGroup})
			if p.Name == "Petals" then
				for _, e in ipairs(p:GetChildren()) do if e:IsA("ParticleEmitter") then e:Emit(40) end end
			end
			local w = Instance.new("WeldConstraint")
			w.Name = "FallWeld"
			w.Part0 = main
			w.Part1 = p
			w.Parent = p
			p.CanCollide = false
			p.Massless = true
			p.CanQuery = false
			p.CollisionGroup = "Debris"
			p.Anchored = false
		end
	end
	main.Parent = model
	pcall(function() main:SetNetworkOwner(pl) end)
	local flat = V3(vel.X, 0, vel.Z)
	local speed = flat.Magnitude
	local dir = speed > 1 and flat.Unit or V3(1, 0, 0)
	local axis = V3(0, 1, 0):Cross(dir)
	main.AssemblyAngularVelocity = -axis * (kind == "tree" and 1.4 or 2.6) * math.clamp(speed / 60, 0.6, 1.6)
	main.AssemblyLinearVelocity = dir * math.min(speed * (kind == "tree" and 0.25 or 0.55), 45) + V3(0, kind == "tree" and 2 or 8, 0)
end)

-- put things back once nobody is around to see it
task.spawn(function()
	while true do
		task.wait(5)
		for model, rec in pairs(fallen) do
			if not model.Parent then
				fallen[model] = nil
			elseif os.clock() - rec.t > 40 and not playerNear(model:GetPivot().Position, 260) then
				if rec.pole then rec.pole:Destroy() end
				for _, r in ipairs(rec.parts) do
					local p = r.p
					local w = p:FindFirstChild("FallWeld")
					if w then w:Destroy() end
					p.Anchored = true
					p.CFrame = r.cf
					p.CanCollide, p.CanQuery, p.Massless, p.CollisionGroup = r.cc, r.cq, r.ml, r.cg
					p.AssemblyLinearVelocity = V3()
					p.AssemblyAngularVelocity = V3()
				end
				fallen[model] = nil
			end
		end
	end
end)
