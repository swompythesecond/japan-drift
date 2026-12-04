local T = {}
-- control points {x, z, y}
T.CTRL = {
	{-3330, -3360, 0}, {-3388, -3360, 0}, {-3600, -3360, 2}, {-3800, -3480, 18}, {-3760, -3780, 55},
	{-3520, -3960, 90}, {-3560, -4280, 130}, {-3900, -4360, 170}, {-4300, -4200, 210},
	{-4620, -4380, 250}, {-4520, -4740, 295}, {-4200, -4860, 330}, {-4280, -5160, 370},
	{-4700, -5220, 410}, {-5080, -5080, 445}, {-5420, -5280, 480}, {-5380, -5620, 515},
	{-5000, -5700, 535}, {-4700, -5640, 540},
}
T.CTRL2 = { -- descent from the summit parking back to the city
	{-5420, -5280, 480}, {-5700, -4980, 460}, {-5780, -4560, 425}, {-5480, -4260, 385}, {-5760, -3940, 345},
	{-5520, -3620, 300}, {-5140, -3720, 260}, {-4860, -3480, 215}, {-5020, -3180, 165},
	{-4620, -3080, 115}, {-4240, -3240, 70}, {-3960, -3060, 30}, {-3840, -2908, 0}, {-3840, -2850, 0},
}
local function cr(p0, p1, p2, p3, t)
	local t2, t3 = t * t, t * t * t
	return 0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)
end
function T.sample(ctrl, step)
	local pts = {}
	for k, c in ipairs(ctrl) do pts[k] = Vector3.new(c[1], c[3], c[2]) end
	local out = {}
	for k = 1, #pts - 1 do
		local p0 = pts[math.max(1, k - 1)]
		local p1, p2 = pts[k], pts[k + 1]
		local p3 = pts[math.min(#pts, k + 2)]
		local len = (p2 - p1).Magnitude
		local n = math.max(2, math.ceil(len / step))
		for s = 0, n - 1 do
			table.insert(out, cr(p0, p1, p2, p3, s / n))
		end
	end
	table.insert(out, pts[#pts])
	return out
end
return T
