-- Spawns a drift car for every player and seats them in it.
local Players = game:GetService("Players")
local SS = game:GetService("ServerStorage")
local RS = game:GetService("ReplicatedStorage")
local CS = game:GetService("CollectionService")

local template = SS:WaitForChild("DriftCar")
local carAction = RS:WaitForChild("CarAction")
local carsFolder = workspace:WaitForChild("Cars")
local spawnFolder = workspace:WaitForChild("CarSpawns")

local PAINTS = {
	Color3.fromRGB(235, 235, 240), Color3.fromRGB(20, 20, 24), Color3.fromRGB(200, 20, 30),
	Color3.fromRGB(20, 70, 200), Color3.fromRGB(250, 180, 20), Color3.fromRGB(120, 40, 200),
	Color3.fromRGB(0, 160, 140), Color3.fromRGB(255, 120, 180), Color3.fromRGB(150, 150, 155),
}
local PAINTED = {Body = true, Hood = true, Nose = true, Trunk = true, Roof = true}

local cars = {}
local nextSpawn = 0

local function spawnCar(player, cframe)
	if cars[player] then cars[player]:Destroy() end
	local car = template:Clone()
	car.Name = player.Name .. "Car"
	local paint = PAINTS[math.random(1, #PAINTS)]
	for _, p in ipairs(car:GetDescendants()) do
		if p:IsA("BasePart") and (PAINTED[p.Name] and p.Parent == car or p:GetAttribute("Paint")) then p.Color = paint end
	end
	car:PivotTo(cframe)
	car:SetAttribute("OwnerId", player.UserId)
	car.Parent = carsFolder
	for _, p in ipairs(car:GetDescendants()) do
		if p:IsA("BasePart") then
			p.Anchored = false
			p.CollisionGroup = "PlayerCars"
		end
	end
	car.Chassis:SetNetworkOwner(player)
	CS:AddTag(car, "DriftCar")
	cars[player] = car
	return car
end

local function seat(player, car)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum and car and car.Parent then
		car.DriveSeat:Sit(hum)
	end
end

local function defaultSpawn()
	local list = spawnFolder:GetChildren()
	nextSpawn = nextSpawn % #list + 1
	return list[nextSpawn].CFrame
end

Players.PlayerAdded:Connect(function(player)
	player.CharacterAdded:Connect(function(char)
		local hum = char:WaitForChild("Humanoid")
		-- hide the driver inside the low car body (head would poke through the roof)
		hum.Seated:Connect(function(active, seatPart)
			local inCar = active and seatPart and seatPart.Name == "DriveSeat"
			for _, d in ipairs(char:GetDescendants()) do
				if (d:IsA("BasePart") and d.Name ~= "HumanoidRootPart") or d:IsA("Decal") then
					if inCar then
						if d:GetAttribute("T0") == nil then d:SetAttribute("T0", d.Transparency) end
						d.Transparency = 1
					elseif d:GetAttribute("T0") ~= nil then
						d.Transparency = d:GetAttribute("T0")
						d:SetAttribute("T0", nil)
					end
				end
			end
		end)
		task.wait(0.5)
		local car = cars[player]
		if not car or not car.Parent then
			car = spawnCar(player, defaultSpawn())
		end
		task.wait(0.2)
		seat(player, car)
	end)
end)

Players.PlayerRemoving:Connect(function(player)
	if cars[player] then cars[player]:Destroy(); cars[player] = nil end
end)

carAction.OnServerEvent:Connect(function(player, action, cf)
	if action == "respawn" then
		local car = spawnCar(player, defaultSpawn())
		task.wait(0.1)
		seat(player, car)
	elseif action == "enter" then
		seat(player, cars[player])
	elseif action == "spawnAt" and typeof(cf) == "CFrame" then
		local car = spawnCar(player, cf)
		task.wait(0.1)
		seat(player, car)
	end
end)
