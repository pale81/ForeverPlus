local _, ns = ...

-- Forever 1.60.1.71309. Item, use spell and temporary enchant IDs are distinct.
local data = { items = {}, spells = {}, enchants = {}, instantPoison = {} }
ns.WeaponBuffData = data
-- Summon spell and passive raid aura for each rank of Windfury Totem.
data.windfuryTotem = { [8512] = 95, [8515] = 95, [10613] = 179, [10609] = 179, [10614] = 246, [10612] = 246 }

local function Add(item, enchant, spell, kind, amount, second, recipe)
	local effect = { item = item, kind = kind, amount = amount, second = second }
	data.items[item], data.enchants[enchant], data.spells[spell] = effect, effect, effect
	if recipe then data.spells[recipe] = effect end
	if kind == "instant" then data.instantPoison[enchant] = amount end
end

data.instantChance, data.instantAP = 0.20, 0.0100 * 1.205
data.deadlyTickAP = 0.0089 * 4 / 3
Add(6947, 323, 8679, "instant", 18, nil, 8681)
Add(6949, 324, 8686, "instant", 28, nil, 8687)
Add(6950, 325, 8688, "instant", 40, nil, 8691)
Add(8926, 623, 11338, "instant", 61, nil, 11341)
Add(8927, 624, 11339, "instant", 85, nil, 11342)
Add(8928, 625, 11340, "instant", 106, nil, 11343)
Add(2892, 7, 2823, "deadly", 32, nil, 2835)
Add(2893, 8, 2824, "deadly", 48, nil, 2837)
Add(8984, 626, 11355, "deadly", 76, nil, 11357)
Add(8985, 627, 11356, "deadly", 96, nil, 11358)
Add(20844, 2630, 25351, "deadly", 124, nil, 25347)

Add(3829, 26, 3595, "frostOil", 41.5, 0.269, 3454)
Add(3824, 25, 3594, "shadowOil", 67.5, 0.56, 3449)

Add(1254, 1803, 758, "firestone", 10, 1, 6366)
Add(13699, 1823, 17945, "firestone", 14, 1, 17951)
Add(13700, 1824, 17947, "firestone", 17, 2, 17952)
Add(13701, 1825, 17949, "firestone", 21, 2, 17953)
Add(5522, 8059, 1237152, "spellstone", 14, 1, 2362)
Add(13602, 8060, 1237156, "spellstone", 17, 2, 17727)
Add(13603, 8061, 1237159, "spellstone", 21, 2, 17728)
