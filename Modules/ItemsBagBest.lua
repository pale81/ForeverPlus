-- Items: best-upgrade-per-slot ranking across player bags.
local _, ns = ...
local P = ns.ItemsPrivate
local BagComparisonState, EquippedScore, HasEquippedTwoHand, Score =
	P.BagComparisonState, P.EquippedScore, P.HasEquippedTwoHand, P.Score

local function BetterRank(aScore, aArmor, aDPS, bScore, bArmor, bDPS)
	local diff = aScore - bScore
	if diff > 0.01 then
		return true
	elseif diff < -0.01 then
		return false
	end
	if aArmor ~= bArmor then
		return aArmor > bArmor
	end
	return aDPS > bDPS
end

local function BetterEntry(a, b)
	if not b then
		return true
	end
	return BetterRank(a.score, a.armor, a.dps, b.score, b.armor, b.dps)
end

local function SameUniqueItem(a, b)
	if not a or not b or not C_Item.GetItemUniquenessByID then
		return false
	end
	local uniqueA, _, limitA, catA = C_Item.GetItemUniquenessByID(a.link)
	if a.itemID == b.itemID and uniqueA then
		return true
	end
	if catA and limitA == 1 then
		local _, _, _, catB = C_Item.GetItemUniquenessByID(b.link)
		return catB == catA
	end
	return false
end

local function EquippedEntry(invSlot)
	local score, _, armor, dps = EquippedScore(invSlot)
	if score == false then
		return nil
	end
	return { score = score, armor = armor or 0, dps = dps or 0 }
end

local function SplitByState(candidates)
	local usable, later = {}, {}
	for _, c in ipairs(candidates) do
		if c.state == true then
			usable[#usable + 1] = c
		else
			later[#later + 1] = c
		end
	end
	return usable, later
end

local function PickSingle(candidates, winners)
	local bestUsable, bestLater
	for _, c in ipairs(candidates) do
		if c.state == true then
			if BetterEntry(c, bestUsable) then
				bestUsable = c
			end
		elseif BetterEntry(c, bestLater) then
			bestLater = c
		end
	end
	if bestUsable then
		winners[bestUsable.key] = true
	end
	if bestLater and (not bestUsable or BetterEntry(bestLater, bestUsable)) then
		winners[bestLater.key] = "later"
	end
end

local function PickTwoAgainst(list, lowBase, highBase)
	local first
	for _, c in ipairs(list) do
		if BetterEntry(c, first) then
			first = c
		end
	end
	if not first or not BetterEntry(first, lowBase) then
		return nil, nil
	end
	local second
	for _, c in ipairs(list) do
		if c ~= first and not SameUniqueItem(c, first) and BetterEntry(c, second) then
			second = c
		end
	end
	if second and BetterEntry(second, highBase) then
		return first, second
	end
	return first, nil
end

local function PickPair(candidates, slotA, slotB, winners)
	local eA, eB = EquippedEntry(slotA), EquippedEntry(slotB)
	if not eA or not eB then
		return
	end
	local low, high = eA, eB
	if BetterEntry(eA, eB) then
		low, high = eB, eA
	end
	local usable, later = SplitByState(candidates)
	local u1, u2 = PickTwoAgainst(usable, low, high)
	if u1 then
		winners[u1.key] = true
		low = u1
	end
	if u2 then
		winners[u2.key] = true
		high = u2
	end
	if BetterEntry(low, high) then
		low, high = high, low
	end
	local l1, l2 = PickTwoAgainst(later, low, high)
	if l1 then
		winners[l1.key] = "later"
	end
	if l2 then
		winners[l2.key] = "later"
	end
end

local function HandRank(c, offhand)
	if offhand then
		return c.ohScore, c.ohArmor, c.ohDPS
	end
	return c.mhScore, c.mhArmor, c.mhDPS
end

local function TopHandCandidates(list, offhand, limit)
	local top = {}
	for _, c in ipairs(list) do
		if (offhand and c.fitsOH) or (not offhand and c.fitsMH) then
			local cS, cA, cD = HandRank(c, offhand)
			local pos
			for i = 1, #top do
				local tS, tA, tD = HandRank(top[i], offhand)
				if BetterRank(cS, cA, cD, tS, tA, tD) then
					pos = i
					break
				end
			end
			if pos then
				table.insert(top, pos, c)
				if #top > limit then
					top[#top] = nil
				end
			elseif #top < limit then
				top[#top + 1] = c
			end
		end
	end
	return top
end

local function PickDWAgainstHands(list, baseMH, baseOH)
	local topMH = TopHandCandidates(list, false, 3)
	local topOH = TopHandCandidates(list, true, 3)
	local winMH, winOH, bestS, bestA, bestD
	local function Try(mh, oh, gS, gA, gD)
		if not bestS or BetterRank(gS, gA, gD, bestS, bestA, bestD) then
			winMH, winOH, bestS, bestA, bestD = mh, oh, gS, gA, gD
		end
	end
	for _, a in ipairs(topMH) do
		if BetterRank(a.mhScore, a.mhArmor, a.mhDPS, baseMH.score, baseMH.armor, baseMH.dps) then
			Try(a, nil, a.mhScore - baseMH.score, a.mhArmor - baseMH.armor, a.mhDPS - baseMH.dps)
		end
	end
	for _, b in ipairs(topOH) do
		if BetterRank(b.ohScore, b.ohArmor, b.ohDPS, baseOH.score, baseOH.armor, baseOH.dps) then
			Try(nil, b, b.ohScore - baseOH.score, b.ohArmor - baseOH.armor, b.ohDPS - baseOH.dps)
		end
	end
	for _, a in ipairs(topMH) do
		if BetterRank(a.mhScore, a.mhArmor, a.mhDPS, baseMH.score, baseMH.armor, baseMH.dps) then
			for _, b in ipairs(topOH) do
				if a ~= b and not SameUniqueItem(a, b)
					and BetterRank(b.ohScore, b.ohArmor, b.ohDPS, baseOH.score, baseOH.armor, baseOH.dps) then
					Try(a, b,
						(a.mhScore - baseMH.score) + (b.ohScore - baseOH.score),
						(a.mhArmor - baseMH.armor) + (b.ohArmor - baseOH.armor),
						(a.mhDPS - baseMH.dps) + (b.ohDPS - baseOH.dps))
				end
			end
		end
	end
	return winMH, winOH
end

local function PickDWAgainstTwoHand(list, base2H, priorMH, priorOH)
	local topMH = TopHandCandidates(list, false, 3)
	local topOH = TopHandCandidates(list, true, 3)
	local mhPool = priorMH and { priorMH, unpack(topMH) } or topMH
	local ohPool = priorOH and { priorOH, unpack(topOH) } or topOH
	local pairMH, pairOH, pS, pA, pD
	for _, a in ipairs(mhPool) do
		for _, b in ipairs(ohPool) do
			if a ~= b and not SameUniqueItem(a, b) then
				local s = a.mhScore + b.ohScore
				local ar = a.mhArmor + b.ohArmor
				local d = a.mhDPS + b.ohDPS
				if BetterRank(s, ar, d, base2H.score, base2H.armor, base2H.dps)
					and (not pS or BetterRank(s, ar, d, pS, pA, pD)) then
					pairMH, pairOH, pS, pA, pD = a, b, s, ar, d
				end
			end
		end
	end
	if pairMH then
		return pairMH ~= priorMH and pairMH or nil, pairOH ~= priorOH and pairOH or nil
	end
	local bestMH = topMH[1]
	if bestMH and (not priorMH or BetterRank(bestMH.mhScore, bestMH.mhArmor, bestMH.mhDPS,
		priorMH.mhScore, priorMH.mhArmor, priorMH.mhDPS)) then
		return bestMH, nil
	end
	local bestOH = not topMH[1] and topOH[1] or nil
	if bestOH and (not priorOH or BetterRank(bestOH.ohScore, bestOH.ohArmor, bestOH.ohDPS,
		priorOH.ohScore, priorOH.ohArmor, priorOH.ohDPS)) then
		return nil, bestOH
	end
	return nil, nil
end

local function PickDualWield(candidates, winners)
	local usable, later = SplitByState(candidates)
	if HasEquippedTwoHand() then
		local base2H = EquippedEntry(INVSLOT_MAINHAND)
		if not base2H then
			return
		end
		local uMH, uOH = PickDWAgainstTwoHand(usable, base2H)
		if uMH then winners[uMH.key] = true end
		if uOH then winners[uOH.key] = true end
		if not later[1] then
			return
		end
		local lMH, lOH
		if uMH and uOH then
			lMH, lOH = PickDWAgainstHands(later,
				{ score = uMH.mhScore, armor = uMH.mhArmor, dps = uMH.mhDPS },
				{ score = uOH.ohScore, armor = uOH.ohArmor, dps = uOH.ohDPS })
		else
			lMH, lOH = PickDWAgainstTwoHand(later, base2H, uMH, uOH)
		end
		if lMH then winners[lMH.key] = "later" end
		if lOH then winners[lOH.key] = "later" end
		return
	end
	local baseMH, baseOH = EquippedEntry(INVSLOT_MAINHAND), EquippedEntry(INVSLOT_OFFHAND)
	if not baseMH or not baseOH then
		return
	end
	local uMH, uOH = PickDWAgainstHands(usable, baseMH, baseOH)
	if uMH then
		winners[uMH.key] = true
		baseMH = { score = uMH.mhScore, armor = uMH.mhArmor, dps = uMH.mhDPS }
	end
	if uOH then
		winners[uOH.key] = true
		baseOH = { score = uOH.ohScore, armor = uOH.ohArmor, dps = uOH.ohDPS }
	end
	if not later[1] then
		return
	end
	local lMH, lOH = PickDWAgainstHands(later, baseMH, baseOH)
	if lMH then winners[lMH.key] = "later" end
	if lOH then winners[lOH.key] = "later" end
end

local function AddSingleCandidate(buckets, bucketKey, entry)
	local list = buckets[bucketKey]
	if not list then
		list = {}
		buckets[bucketKey] = list
	end
	list[#list + 1] = entry
end

-- Returns a map [bag * 1000 + slot] -> true | "later" of the strongest bag upgrades per slot.
-- Rings, trinkets and dual wield keep up to two; 2H, shields and off-hand holdables rank separately.
local function ComputeBestBagUpgrades(reusePartnerCache)
	if not reusePartnerCache then
		wipe(P.partnerCache)
	end
	P.partnerCacheActive = true
	local singleBuckets, pairBuckets, dwCandidates = {}, {}, nil
	local dualWield = CanDualWield() and true or false
	for bag = BACKPACK_CONTAINER, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
		local numSlots = ns.Number(C_Container.GetContainerNumSlots(bag), 0)
		for slot = 1, numSlots do
			local link = C_Container.GetContainerItemLink(bag, slot)
			if type(link) == "string" and not ns.Secret(link) then
				local itemID, _, _, equipLoc = C_Item.GetItemInfoInstant(link)
				local slots = equipLoc and ns.EquipSlots(equipLoc)
				if slots then
					local state
					if reusePartnerCache then
						state = P.partnerCache[link]
					end
					if state == nil then
						state = BagComparisonState(bag, slot, link)
					end
					if state == true or state == "later" then
						local key = bag * 1000 + slot
						if equipLoc == "INVTYPE_2HWEAPON" or equipLoc == "INVTYPE_SHIELD" or equipLoc == "INVTYPE_HOLDABLE" then
							local score, _, _, _, _, armor, dps = Score(link, false, equipLoc ~= "INVTYPE_2HWEAPON")
							AddSingleCandidate(singleBuckets, equipLoc, {
								key = key, state = state, score = score, armor = armor or 0, dps = dps or 0,
							})
						elseif dualWield and (equipLoc == "INVTYPE_WEAPON" or equipLoc == "INVTYPE_WEAPONMAINHAND"
							or equipLoc == "INVTYPE_WEAPONOFFHAND") then
							local fitsMH = equipLoc == "INVTYPE_WEAPON" or equipLoc == "INVTYPE_WEAPONMAINHAND"
							local fitsOH = equipLoc == "INVTYPE_WEAPON" or equipLoc == "INVTYPE_WEAPONOFFHAND"
							local mhS, mhA, mhD, ohS, ohA, ohD
							if fitsMH then
								mhS, _, _, _, _, mhA, mhD = Score(link, false, false)
							end
							if fitsOH then
								ohS, _, _, _, _, ohA, ohD = Score(link, false, true)
							end
							dwCandidates = dwCandidates or {}
							dwCandidates[#dwCandidates + 1] = {
								key = key, state = state, itemID = itemID, link = link,
								fitsMH = fitsMH, fitsOH = fitsOH,
								mhScore = mhS, mhArmor = mhA or 0, mhDPS = mhD or 0,
								ohScore = ohS, ohArmor = ohA or 0, ohDPS = ohD or 0,
							}
						elseif equipLoc == "INVTYPE_FINGER" or equipLoc == "INVTYPE_TRINKET" then
							local score, _, _, _, _, armor, dps = Score(link, false, false)
							local bucket = pairBuckets[slots[1]]
							if not bucket then
								bucket = { slotA = slots[1], slotB = slots[2], list = {} }
								pairBuckets[slots[1]] = bucket
							end
							bucket.list[#bucket.list + 1] = {
								key = key, state = state, itemID = itemID, link = link,
								score = score, armor = armor or 0, dps = dps or 0,
							}
						else
							local ranged = slots[1] == INVSLOT_RANGED
							local score, _, _, _, _, armor, dps = Score(link, ranged, false)
							local bucketKey = (equipLoc == "INVTYPE_WEAPON" or equipLoc == "INVTYPE_WEAPONMAINHAND")
								and "MH" or slots[1]
							AddSingleCandidate(singleBuckets, bucketKey, {
								key = key, state = state, score = score, armor = armor or 0, dps = dps or 0,
							})
						end
					end
				end
			end
		end
	end
	local winners = {}
	for _, list in pairs(singleBuckets) do
		PickSingle(list, winners)
	end
	for _, bucket in pairs(pairBuckets) do
		PickPair(bucket.list, bucket.slotA, bucket.slotB, winners)
	end
	if dwCandidates then
		PickDualWield(dwCandidates, winners)
	end
	P.partnerCacheActive = false
	return winners
end

local function BagEquippablesSignature()
	local links = {}
	for bag = BACKPACK_CONTAINER, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
		local numSlots = ns.Number(C_Container.GetContainerNumSlots(bag), 0)
		for slot = 1, numSlots do
			local link = C_Container.GetContainerItemLink(bag, slot)
			if type(link) == "string" and not ns.Secret(link) then
				local equipLoc = select(4, C_Item.GetItemInfoInstant(link))
				if equipLoc and ns.EquipSlots(equipLoc) then
					links[#links + 1] = ("%d:%d:%s%s"):format(bag, slot, link, C_Item.IsItemDataCachedByID(link) and "" or "?")
				end
			end
		end
	end
	return table.concat(links, "\n")
end

P.BagEquippablesSignature = BagEquippablesSignature
P.ComputeBestBagUpgrades = ComputeBestBagUpgrades
