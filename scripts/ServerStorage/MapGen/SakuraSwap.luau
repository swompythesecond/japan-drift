-- SakuraSwap: post-pass that replaces every procedural tree (vertical Wood cylinder trunk + Grass
-- ball/cylinder canopy above it) with the store sakura models in ServerStorage.ImportedAssets
-- (SakuraA = "Sakura Park Tree" 15343255788, SakuraB = "pink tree" 14356150948).
-- Run after any MapGen rebuild:  require(MapGen.SakuraSwap).run(workspace.Map)
local SW = {}
local IA = game:GetService("ServerStorage"):WaitForChild("ImportedAssets")
local PETALS_OK = {Props = true, Park = true, Streets = true, Shibuya = true, Buildings = true, Infill = true}

function SW.scan(root)
	local G, grid, trunks = 6, {}, {}
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("Part") and d.Material == Enum.Material.Wood and d.Shape == Enum.PartType.Cylinder
			and math.abs(d.CFrame.RightVector.Y) > 0.95 then
			local t = {p = d, canopies = {}}
			table.insert(trunks, t)
			local k = math.floor(d.Position.X / G) .. "," .. math.floor(d.Position.Z / G)
			grid[k] = grid[k] or {}
			table.insert(grid[k], t)
		end
	end
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("Part") and (d.Material == Enum.Material.Grass or d.Material == Enum.Material.LeafyGrass)
			and (d.Shape == Enum.PartType.Ball or d.Shape == Enum.PartType.Cylinder) then
			local p = d.Position
			local cx, cz = math.floor(p.X / G), math.floor(p.Z / G)
			local best, bd = nil, 4
			for i = -1, 1 do for j = -1, 1 do
				local l = grid[(cx + i) .. "," .. (cz + j)]
				if l then for _, t in ipairs(l) do
					local tp = t.p.Position
					local dd = math.sqrt((tp.X - p.X) ^ 2 + (tp.Z - p.Z) ^ 2)
					if dd < bd and p.Y > tp.Y then best, bd = t, dd end
				end end
			end end
			if best then table.insert(best.canopies, d) end
		end
	end
	return trunks
end

function SW.replace(t)
	local TA, TB = IA.SakuraA, IA.SakuraB
	local tr = t.p
	if not tr.Parent then return false end
	local base = tr.Position.Y - tr.Size.X / 2
	local top = base + tr.Size.X
	for _, c in ipairs(t.canopies) do top = math.max(top, c.Position.Y + c.Size.Y / 2) end
	local x, z = tr.Position.X, tr.Position.Z
	local h = math.abs(math.sin(x * 12.9898 + z * 78.233) * 43758.5453) % 1
	local tpl = (h < 0.5) and TA or TB
	local m = tpl:Clone()
	m:ScaleTo(math.clamp((top - base) * 1.15 / tpl:GetAttribute("H"), 0.3, 2.5))
	m:PivotTo(CFrame.new(x, base, z) * CFrame.Angles(0, h * math.pi * 14, 0))
	local top1 = tr:GetFullName():match("^Workspace%.Map%.([^%.]+)")
	if not (PETALS_OK[top1] and (h * 13) % 1 < 0.15) then m.Petals:Destroy() end
	m.Name = "Sakura"
	m.Parent = tr.Parent
	for _, c in ipairs(t.canopies) do c:Destroy() end
	tr:Destroy()
	return true
end

function SW.run(root)
	local n, k = 0, 0
	for _, t in ipairs(SW.scan(root)) do
		if #t.canopies > 0 and SW.replace(t) then
			n += 1; k += 1
			if k >= 400 then k = 0; task.wait() end
		end
	end
	return n
end

return SW
