return function(mode)
	local L = game.Lighting
	local a = L:FindFirstChildOfClass("Atmosphere")
	local c = workspace.Terrain:FindFirstChildOfClass("Clouds")
	if mode == "debug" then
		L.ClockTime = 14; a.Density = 0; c.Enabled = false
	else
		L.ClockTime = 23.2; a.Density = 0.26; c.Enabled = true
	end
end
