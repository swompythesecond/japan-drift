-- Client-side city animation: Shibuya video screens and the elevated train.
local CS = game:GetService("CollectionService")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local ADS = {
	{"渋谷", Color3.fromRGB(255, 40, 140), Color3.fromRGB(60, 120, 255)},
	{"ドリフト選手権", Color3.fromRGB(255, 120, 0), Color3.fromRGB(255, 20, 60)},
	{"東京ナイト", Color3.fromRGB(80, 0, 200), Color3.fromRGB(0, 220, 255)},
	{"新発売", Color3.fromRGB(255, 230, 0), Color3.fromRGB(255, 80, 0)},
	{"夏祭り", Color3.fromRGB(255, 60, 60), Color3.fromRGB(255, 200, 80)},
	{"走り屋", Color3.fromRGB(10, 10, 10), Color3.fromRGB(200, 0, 40)},
	{"NEON CITY", Color3.fromRGB(0, 255, 170), Color3.fromRGB(0, 90, 255)},
	{"湾岸", Color3.fromRGB(20, 40, 120), Color3.fromRGB(0, 200, 255)},
	{"桜", Color3.fromRGB(255, 170, 200), Color3.fromRGB(255, 90, 150)},
	{"夜の街", Color3.fromRGB(120, 0, 160), Color3.fromRGB(255, 0, 120)},
}

local screens = {}
local function add(p)
	local g = p:FindFirstChildOfClass("SurfaceGui")
	local bg = g and g:FindFirstChild("BG")
	if bg then
		table.insert(screens, {bg = bg, grad = bg:FindFirstChildOfClass("UIGradient"), text = bg:FindFirstChild("Text"), idx = math.random(1, #ADS), t = math.random() * 4})
	end
end
for _, p in ipairs(CS:GetTagged("BigScreen")) do add(p) end
CS:GetInstanceAddedSignal("BigScreen"):Connect(add)

-- train
local train
local template = RS:WaitForChild("Train", 10)
if template then
	train = template:Clone()
	train.Parent = workspace
end
local X, Y = -233, 42.2
local Z0, Z1 = -5780, 2900
local STATION = -660
local SPEED = 70
local tz, dir, wait = Z0, 1, 0
local stopped = {}

local time = 0
RunService.Heartbeat:Connect(function(dt)
	time += dt
	for i = #screens, 1, -1 do
		local s = screens[i]
		if not s.bg.Parent then
			table.remove(screens, i)
		else
			s.t += dt
			if s.grad then s.grad.Rotation = (time * 20 + i * 40) % 360 end
			if s.t > 4 then
				s.t = 0
				s.idx = s.idx % #ADS + 1
				local ad = ADS[s.idx]
				s.text.Text = ad[1]
				s.grad.Color = ColorSequence.new(ad[2], ad[3])
			end
		end
	end
	if train then
		if wait > 0 then
			wait -= dt
		else
			local before = tz
			tz += dir * SPEED * dt
			if (before - STATION) * (tz - STATION) <= 0 and not stopped[dir] then
				tz = STATION; wait = 8; stopped[dir] = true
			end
			if tz > Z1 then tz = Z1; dir = -1; wait = 6; stopped = {} end
			if tz < Z0 then tz = Z0; dir = 1; wait = 6; stopped = {} end
		end
		train:PivotTo(CFrame.new(X, Y, tz))
	end
end)
