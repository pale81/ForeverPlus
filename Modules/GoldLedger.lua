-- GoldLedger: account-wide character gold (per realm/faction, class-colored) and
-- session gold ledger by category (loot, quests, auction/mail, merchant/repair,
-- flights, trainer, other) with gold per hour and /fp gold.
local _, ns = ...
local L = ns.L

local GoldLedger = ns:NewModule("GoldLedger", {
	title = L.GOLD_TITLE,
	order = 5.65,
	defaults = {
		bagTooltip = true,
		minimapDisplay = true,
		shiftDetails = true,
		showAllRealms = true,
		showSession = true,
		characters = {}, -- ["Name-Realm"] = { name, realm, faction, class, level, copper, updated }
	},
})

local P = {}
ns.GoldLedgerPrivate = P

local RATE_WARMUP = 60
local HINT_TTL = 2.5
local FLIGHT_TTL = 5
local GRACE_WINDOW = 2.5
local RECLASSIFY_WINDOW = 1.5
local MAX_RECENT = 8

GoldLedger.RATE_WARMUP = RATE_WARMUP

local CATEGORIES = {
	{ key = "loot", labelKey = "GOLD_CAT_LOOT" },
	{ key = "quest", labelKey = "GOLD_CAT_QUEST" },
	{ key = "auctionMail", labelKey = "GOLD_CAT_AUCTION_MAIL" },
	{ key = "merchantRepair", labelKey = "GOLD_CAT_MERCHANT_REPAIR" },
	{ key = "flight", labelKey = "GOLD_CAT_FLIGHT" },
	{ key = "trainer", labelKey = "GOLD_CAT_TRAINER" },
	{ key = "other", labelKey = "GOLD_CAT_OTHER" },
}
GoldLedger.CATEGORIES = CATEGORIES

local CATEGORY_SET = {}
for _, cat in ipairs(CATEGORIES) do
	CATEGORY_SET[cat.key] = true
end

-- Priority order when multiple NPC interaction frames overlap.
local CONTEXT_PRIORITY = {
	"auctionMail",
	"merchantRepair",
	"trainer",
	"flight",
	"quest",
	"loot",
}

---------------------------------------------------------------------------
-- Safe helpers
---------------------------------------------------------------------------
local function PlainString(value)
	return type(value) == "string" and not ns.Secret(value) and value ~= "" and value or nil
end

local function NowServer()
	return ns.Number(type(GetServerTime) == "function" and GetServerTime() or time(), 0)
end

local function NowMono()
	return ns.Number(type(GetTime) == "function" and GetTime(), 0)
end

local function SafeBool(value)
	return not ns.Secret(value) and value == true
end

local function NormalizeFaction(faction)
	faction = PlainString(faction)
	if faction == "Alliance" or faction == "Horde" or faction == "Neutral" then
		return faction
	end
	return "Neutral"
end

local function FactionLabel(faction)
	if faction == "Alliance" then
		return L.GOLD_FACTION_ALLIANCE
	elseif faction == "Horde" then
		return L.GOLD_FACTION_HORDE
	end
	return L.GOLD_FACTION_NEUTRAL
end

local function ClassColorRGB(classFile)
	classFile = PlainString(classFile)
	local color = classFile and C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(classFile)
	if color and color.GetRGB then
		local r, g, b = color:GetRGB()
		r, g, b = ns.Number(r), ns.Number(g), ns.Number(b)
		if r and g and b then
			return r, g, b
		end
	elseif type(color) == "table" and ns.Number(color.r) and ns.Number(color.g) and ns.Number(color.b) then
		return color.r, color.g, color.b
	end
	return 1, 1, 1
end

local function WrapClassColor(text, classFile)
	classFile = PlainString(classFile)
	local color = classFile and C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(classFile)
	if color and color.WrapTextInColorCode then
		return color:WrapTextInColorCode(text)
	end
	return text
end

local function PlayerInfo()
	local name = PlainString(type(UnitName) == "function" and UnitName("player"))
	local realm = PlainString(type(GetRealmName) == "function" and GetRealmName())
	if not (name and realm) then
		return nil
	end
	local classFile
	if type(UnitClass) == "function" then
		local _, token = UnitClass("player")
		classFile = PlainString(token)
	end
	local rawFaction = PlainString(type(UnitFactionGroup) == "function" and UnitFactionGroup("player"))
	local faction = (rawFaction == "Alliance" or rawFaction == "Horde" or rawFaction == "Neutral") and rawFaction or nil
	local level = ns.Number(type(UnitLevel) == "function" and UnitLevel("player"), 0)
	return {
		key = name .. "-" .. realm,
		name = name,
		realm = realm,
		faction = faction,
		class = classFile,
		level = level,
	}
end

local function FormatMoney(copper)
	copper = math.max(0, math.floor(ns.Number(copper, 0) + 0.5))
	if type(GetMoneyString) == "function" then
		local ok, text = pcall(GetMoneyString, copper, true)
		if ok and type(text) == "string" and text ~= "" then
			return text
		end
	end
	local gold = math.floor(copper / 10000)
	local silver = math.floor((copper % 10000) / 100)
	local rem = copper % 100
	if gold > 0 then
		return ("%dg %ds %dc"):format(gold, silver, rem)
	elseif silver > 0 then
		return ("%ds %dc"):format(silver, rem)
	end
	return ("%dc"):format(rem)
end
GoldLedger.FormatMoney = FormatMoney

local function FormatSignedMoney(copper)
	copper = math.floor(ns.Number(copper, 0) + (ns.Number(copper, 0) >= 0 and 0.5 or -0.5))
	if copper > 0 then
		return "+" .. FormatMoney(copper)
	elseif copper < 0 then
		return "−" .. FormatMoney(-copper)
	end
	return FormatMoney(0)
end
GoldLedger.FormatSignedMoney = FormatSignedMoney

local function DeltaColorRGB(copper)
	copper = ns.Number(copper, 0)
	if copper > 0 then
		return 0.25, 0.95, 0.25
	elseif copper < 0 then
		return 1, 0.35, 0.35
	end
	return 0.85, 0.85, 0.85
end

local function WrapDeltaColor(text, copper)
	copper = ns.Number(copper, 0)
	if copper > 0 then
		return "|cff40f240" .. text .. "|r"
	elseif copper < 0 then
		return "|cffff5959" .. text .. "|r"
	end
	return "|cffd9d9d9" .. text .. "|r"
end

local function FormatRate(copperPerHour)
	if copperPerHour == nil then
		return L.GOLD_RATE_WARMUP
	end
	return L.GOLD_PER_HOUR_FMT:format(FormatSignedMoney(copperPerHour))
end
GoldLedger.FormatRate = FormatRate

local function FormatDuration(seconds)
	seconds = math.max(0, math.floor(ns.Number(seconds, 0) + 0.5))
	if seconds < 60 then
		return ("%d s"):format(seconds)
	end
	local hours = math.floor(seconds / 3600)
	local minutes = math.floor((seconds % 3600) / 60)
	if hours > 0 then
		return L.GOLD_DURATION_HM:format(hours, minutes)
	end
	return L.GOLD_DURATION_M:format(minutes)
end

---------------------------------------------------------------------------
-- Pure character store & aggregation (unit tested)
---------------------------------------------------------------------------
function GoldLedger.NormalizeCharacters(chars)
	if type(chars) ~= "table" then
		return {}
	end
	for key, entry in pairs(chars) do
		if type(key) ~= "string" or type(entry) ~= "table" or type(entry.name) ~= "string" or entry.name == "" then
			chars[key] = nil
		else
			entry.realm = type(entry.realm) == "string" and entry.realm ~= "" and entry.realm or (key:match("^[^-]+%-(.+)$") or "")
			entry.faction = NormalizeFaction(entry.faction)
			entry.class = PlainString(entry.class)
			entry.copper = math.max(0, math.floor(ns.Number(entry.copper, 0)))
			entry.level = math.max(0, math.floor(ns.Number(entry.level, 0)))
			entry.updated = math.max(0, math.floor(ns.Number(entry.updated, 0)))
		end
	end
	return chars
end

function GoldLedger.RecordCharacter(chars, info, copper, now)
	copper = ns.Number(copper)
	if type(chars) ~= "table" or type(info) ~= "table" or not info.key or not copper or copper < 0 then
		return nil
	end
	local entry = chars[info.key]
	if type(entry) ~= "table" then
		entry = {}
		chars[info.key] = entry
	end
	entry.name = info.name
	entry.realm = info.realm
	if info.faction then
		entry.faction = NormalizeFaction(info.faction)
	else
		entry.faction = NormalizeFaction(entry.faction)
	end
	entry.class = PlainString(info.class) or PlainString(entry.class)
	if info.level and info.level > 0 then
		entry.level = info.level
	else
		entry.level = entry.level or 0
	end
	entry.copper = math.floor(copper)
	entry.updated = ns.Number(now, 0)
	return entry
end

function GoldLedger.RemoveCharacter(chars, query, currentKey)
	if type(chars) ~= "table" or type(query) ~= "string" then
		return false, "not_found"
	end
	local needle = ns.LowerCommand(strtrim(query))
	if needle == "" then
		return false, "not_found"
	end
	local matches = {}
	for key, entry in pairs(chars) do
		if type(entry) == "table" then
			local lkey = ns.LowerCommand(key)
			local lname = type(entry.name) == "string" and ns.LowerCommand(entry.name) or ""
			if lkey == needle then
				matches = { { key = key, entry = entry } }
				break
			elseif lname == needle then
				matches[#matches + 1] = { key = key, entry = entry }
			end
		end
	end
	if #matches == 0 then
		return false, "not_found"
	elseif #matches > 1 then
		local keys = {}
		for _, item in ipairs(matches) do
			keys[#keys + 1] = item.key
		end
		table.sort(keys)
		return false, "ambiguous", keys
	end
	local target = matches[1]
	if currentKey and target.key == currentKey then
		return false, "current", target.key
	end
	chars[target.key] = nil
	return true, target.key, target.entry
end

function GoldLedger.CollectAccountData(chars, currentKey, currentRealm, currentFaction, includeAllRealms)
	local groupsByKey, groupList = {}, {}
	local realms, factions = {}, {}
	local total, charCount = 0, 0
	currentFaction = currentFaction and NormalizeFaction(currentFaction) or nil

	for key, entry in pairs(chars or {}) do
		if type(entry) == "table" and type(entry.name) == "string" and entry.name ~= "" then
			local realm = type(entry.realm) == "string" and entry.realm ~= "" and entry.realm or (key:match("^[^-]+%-(.+)$") or "")
			local faction = NormalizeFaction(entry.faction)
			local allowed = includeAllRealms ~= false
				or ((not currentRealm or realm == currentRealm) and (not currentFaction or faction == currentFaction))
			if allowed then
				local copper = math.max(0, math.floor(ns.Number(entry.copper, 0)))
				local gkey = realm .. "\0" .. faction
				local group = groupsByKey[gkey]
				if not group then
					group = { realm = realm, faction = faction, subtotal = 0, chars = {} }
					groupsByKey[gkey] = group
					groupList[#groupList + 1] = group
				end
				group.chars[#group.chars + 1] = {
					key = key,
					name = entry.name,
					realm = realm,
					faction = faction,
					class = entry.class,
					level = ns.Number(entry.level, 0),
					copper = copper,
					isCurrent = currentKey ~= nil and key == currentKey,
				}
				group.subtotal = group.subtotal + copper
				total = total + copper
				charCount = charCount + 1
				if realm ~= "" then
					realms[realm] = true
				end
				factions[faction] = true
			end
		end
	end

	for _, group in ipairs(groupList) do
		table.sort(group.chars, function(a, b)
			if a.copper ~= b.copper then
				return a.copper > b.copper
			end
			return a.name < b.name
		end)
	end

	table.sort(groupList, function(a, b)
		local aCurRealm = currentRealm and a.realm == currentRealm or false
		local bCurRealm = currentRealm and b.realm == currentRealm or false
		if aCurRealm ~= bCurRealm then
			return aCurRealm
		end
		if a.realm ~= b.realm then
			return a.realm < b.realm
		end
		local aCurFac = currentFaction and a.faction == currentFaction or false
		local bCurFac = currentFaction and b.faction == currentFaction or false
		if aCurFac ~= bCurFac then
			return aCurFac
		end
		return a.faction < b.faction
	end)

	local realmCount, factionCount = 0, 0
	for _ in pairs(realms) do realmCount = realmCount + 1 end
	for _ in pairs(factions) do factionCount = factionCount + 1 end

	return {
		total = total,
		charCount = charCount,
		groups = groupList,
		multiRealm = realmCount > 1,
		multiFaction = factionCount > 1,
	}
end

---------------------------------------------------------------------------
-- Pure session ledger & category attribution (unit tested)
---------------------------------------------------------------------------
function GoldLedger.NewSession(now, startMoney)
	local categories = {}
	for _, cat in ipairs(CATEGORIES) do
		categories[cat.key] = { earned = 0, spent = 0 }
	end
	return {
		startedAt = ns.Number(now, 0),
		lastMoney = ns.Number(startMoney),
		earned = 0,
		spent = 0,
		categories = categories,
		active = {},
		grace = {},
		pending = {},
		recentOther = {},
		recentMatched = {},
	}
end

local function PruneList(list, now)
	for i = #list, 1, -1 do
		if list[i].expires <= now then
			table.remove(list, i)
		end
	end
end

local function AddToCategory(session, category, delta)
	local bucket = session.categories[category] or session.categories.other
	if delta > 0 then
		bucket.earned = bucket.earned + delta
	elseif delta < 0 then
		bucket.spent = bucket.spent + (-delta)
	end
end

local function ReclassifyRecentOther(session, category, delta, now)
	PruneList(session.recentOther, now)
	for i = #session.recentOther, 1, -1 do
		local rec = session.recentOther[i]
		if (delta > 0 and rec.delta > 0 and rec.delta >= delta)
			or (delta < 0 and rec.delta < 0 and rec.delta <= delta) then
			local move = delta
			local other = session.categories.other
			if move > 0 then
				other.earned = math.max(0, other.earned - move)
			else
				other.spent = math.max(0, other.spent - (-move))
			end
			AddToCategory(session, category, move)
			rec.delta = rec.delta - move
			if rec.delta == 0 then
				table.remove(session.recentOther, i)
			end
			return true
		end
	end
	return false
end

local function ConsumeRecentMatched(session, category, delta, now)
	PruneList(session.recentMatched, now)
	for i = #session.recentMatched, 1, -1 do
		local rec = session.recentMatched[i]
		if rec.category == category and rec.delta == delta then
			table.remove(session.recentMatched, i)
			return true
		end
	end
	return false
end

function GoldLedger.MarkContext(session, category, isOpen, now, graceSeconds)
	if not (session and CATEGORY_SET[category]) then
		return
	end
	now = ns.Number(now, 0)
	if isOpen then
		session.active[category] = true
		session.grace[category] = nil
	else
		session.active[category] = nil
		session.grace[category] = now + (graceSeconds or GRACE_WINDOW)
	end
end

function GoldLedger.PushHint(session, category, delta, now, ttl)
	if not (session and CATEGORY_SET[category]) then
		return false
	end
	now = ns.Number(now, 0)
	delta = ns.Number(delta)
	-- Grace window even when exact amount is unknown (e.g. RepairAllItems, SendMail).
	session.grace[category] = math.max(session.grace[category] or 0, now + (ttl or HINT_TTL))
	if not delta or delta == 0 then
		return false
	end
	if ConsumeRecentMatched(session, category, delta, now) then
		return false
	end
	if ReclassifyRecentOther(session, category, delta, now) then
		return true
	end
	PruneList(session.pending, now)
	session.pending[#session.pending + 1] = {
		category = category,
		delta = delta,
		expires = now + (ttl or HINT_TTL),
	}
	return false
end

local function PopMatchingHint(session, delta, now)
	PruneList(session.pending, now)
	-- Exact amount match first.
	for i = 1, #session.pending do
		if session.pending[i].delta == delta then
			local cat = session.pending[i].category
			table.remove(session.pending, i)
			return cat
		end
	end
	-- Partial consumption when several loot/quest amounts merge into one PLAYER_MONEY event.
	for i = 1, #session.pending do
		local hint = session.pending[i]
		if (delta > 0 and hint.delta > 0) or (delta < 0 and hint.delta < 0) then
			local cat = hint.category
			table.remove(session.pending, i)
			return cat
		end
	end
	return nil
end

local function AllowsDirection(cat, delta)
	if cat == "loot" and delta < 0 then
		return false
	end
	if (cat == "flight" or cat == "trainer") and delta > 0 then
		return false
	end
	return true
end

local function PickCategory(session, delta, now, isOnTaxi)
	local hinted = PopMatchingHint(session, delta, now)
	if hinted then
		return hinted
	end
	for _, cat in ipairs(CONTEXT_PRIORITY) do
		if session.active[cat] and AllowsDirection(cat, delta) then
			return cat
		end
	end
	local bestCat, bestExpiry
	for cat, expiry in pairs(session.grace) do
		if expiry <= now then
			session.grace[cat] = nil
		elseif AllowsDirection(cat, delta) and (not bestExpiry or expiry > bestExpiry) then
			bestCat, bestExpiry = cat, expiry
		end
	end
	if bestCat then
		return bestCat
	end
	if isOnTaxi and delta < 0 then
		return "flight"
	end
	return "other"
end

function GoldLedger.ApplyMoneyChange(session, currentMoney, now, isOnTaxi)
	currentMoney = ns.Number(currentMoney)
	if not (session and currentMoney) or currentMoney < 0 then
		return 0, nil
	end
	now = ns.Number(now, 0)
	if session.lastMoney == nil then
		session.lastMoney = math.floor(currentMoney)
		return 0, nil
	end
	local current = math.floor(currentMoney)
	local delta = current - session.lastMoney
	session.lastMoney = current
	if delta == 0 then
		return 0, nil
	end
	local category = PickCategory(session, delta, now, isOnTaxi == true)
	if delta > 0 then
		session.earned = session.earned + delta
	else
		session.spent = session.spent + (-delta)
	end
	AddToCategory(session, category, delta)
	if category == "other" then
		PruneList(session.recentOther, now)
		session.recentOther[#session.recentOther + 1] = { delta = delta, expires = now + RECLASSIFY_WINDOW }
		while #session.recentOther > MAX_RECENT do
			table.remove(session.recentOther, 1)
		end
	elseif category == "loot" or category == "quest" then
		PruneList(session.recentMatched, now)
		session.recentMatched[#session.recentMatched + 1] = { category = category, delta = delta, expires = now + RECLASSIFY_WINDOW }
		while #session.recentMatched > MAX_RECENT do
			table.remove(session.recentMatched, 1)
		end
	end
	return delta, category
end

function GoldLedger.SessionSummary(session, now)
	now = ns.Number(now, 0)
	local elapsed = math.max(0, now - ns.Number(session and session.startedAt, now))
	local earned = ns.Number(session and session.earned, 0)
	local spent = ns.Number(session and session.spent, 0)
	local net = earned - spent
	local rate
	if elapsed >= RATE_WARMUP then
		rate = net * 3600 / elapsed
	end
	local rows = {}
	for _, cat in ipairs(CATEGORIES) do
		local bucket = session and session.categories and session.categories[cat.key]
		if bucket and (bucket.earned > 0 or bucket.spent > 0) then
			rows[#rows + 1] = {
				key = cat.key,
				label = L[cat.labelKey],
				earned = bucket.earned,
				spent = bucket.spent,
				net = bucket.earned - bucket.spent,
			}
		end
	end
	return {
		elapsed = elapsed,
		earned = earned,
		spent = spent,
		net = net,
		rate = rate,
		rows = rows,
	}
end

---------------------------------------------------------------------------
-- Live session state & game hooks
---------------------------------------------------------------------------
P.session = GoldLedger.NewSession(0, nil)
local hooksInstalled = false

local function CharactersStore()
	GoldLedger.db.characters = GoldLedger.NormalizeCharacters(GoldLedger.db.characters)
	return GoldLedger.db.characters
end

local function SyncCurrentCharacter(allowSessionDelta)
	local info = PlayerInfo()
	local copper = ns.Number(type(GetMoney) == "function" and GetMoney())
	if copper and allowSessionDelta then
		local onTaxi = type(UnitOnTaxi) == "function" and SafeBool(UnitOnTaxi("player")) or false
		GoldLedger.ApplyMoneyChange(P.session, copper, NowMono(), onTaxi)
	elseif copper and P.session.lastMoney == nil then
		P.session.lastMoney = math.floor(copper)
	end
	if info and copper then
		GoldLedger.RecordCharacter(CharactersStore(), info, copper, NowServer())
	end
	if P.OnStateChanged then
		P.OnStateChanged()
	end
end

function GoldLedger.ResetSession()
	local copper = ns.Number(type(GetMoney) == "function" and GetMoney())
	P.session = GoldLedger.NewSession(NowMono(), copper)
	if P.OnStateChanged then
		P.OnStateChanged()
	end
end

local function OnInteraction(_, event, interactionType)
	local types = Enum and Enum.PlayerInteractionType
	interactionType = ns.Number(interactionType)
	if not (types and interactionType) then
		return
	end
	local isOpen = event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW"
	local now = NowMono()
	if interactionType == types.Merchant or interactionType == types.Vendor then
		GoldLedger.MarkContext(P.session, "merchantRepair", isOpen, now)
	elseif interactionType == types.TaxiNode then
		GoldLedger.MarkContext(P.session, "flight", isOpen, now, FLIGHT_TTL)
	elseif interactionType == types.Trainer or interactionType == types.TalentMaster
		or interactionType == types.SpecializationMaster or interactionType == types.ProfessionRespec then
		GoldLedger.MarkContext(P.session, "trainer", isOpen, now)
	elseif interactionType == types.Auctioneer or interactionType == types.BlackMarketAuctioneer
		or interactionType == types.MailInfo then
		GoldLedger.MarkContext(P.session, "auctionMail", isOpen, now, 3)
	elseif interactionType == types.QuestGiver then
		GoldLedger.MarkContext(P.session, "quest", isOpen, now)
	end
end

local function OnChatMoney(_, _, text)
	local amount = ns.ParseLootMoney and ns.ParseLootMoney(text)
	amount = ns.Number(amount)
	if amount and amount > 0 then
		if GoldLedger.PushHint(P.session, "loot", amount, NowMono(), HINT_TTL) and P.OnStateChanged then
			P.OnStateChanged()
		end
	end
end

local function OnQuestTurnedIn(_, _, _, _, moneyReward)
	moneyReward = ns.Number(moneyReward)
	if moneyReward and moneyReward ~= 0 then
		if GoldLedger.PushHint(P.session, "quest", moneyReward, NowMono(), HINT_TTL) and P.OnStateChanged then
			P.OnStateChanged()
		end
	else
		GoldLedger.MarkContext(P.session, "quest", false, NowMono(), GRACE_WINDOW)
	end
end

local function InstallTrackingHooks()
	if hooksInstalled then
		return
	end
	hooksInstalled = true
	if type(rawget(_G, "TakeTaxiNode")) == "function" then
		hooksecurefunc("TakeTaxiNode", ns.Measured("GoldLedger: taxi", function(index)
			index = ns.Number(index)
			local cost = index and type(TaxiNodeCost) == "function" and ns.Number(TaxiNodeCost(index), 0) or 0
			GoldLedger.PushHint(P.session, "flight", cost > 0 and -cost or nil, NowMono(), FLIGHT_TTL)
		end))
	end
	if type(rawget(_G, "BuyTrainerService")) == "function" then
		hooksecurefunc("BuyTrainerService", ns.Measured("GoldLedger: trainer", function(index)
			index = ns.Number(index)
			local cost = index and type(GetTrainerServiceCost) == "function" and ns.Number(GetTrainerServiceCost(index), 0) or 0
			GoldLedger.PushHint(P.session, "trainer", cost > 0 and -cost or nil, NowMono(), 3)
		end))
	end
	if type(rawget(_G, "RepairAllItems")) == "function" then
		hooksecurefunc("RepairAllItems", ns.Measured("GoldLedger: repair", function(useGuild)
			if not SafeBool(useGuild) then
				GoldLedger.PushHint(P.session, "merchantRepair", nil, NowMono(), GRACE_WINDOW)
			end
		end))
	end
	for _, fnName in ipairs({ "TakeInboxMoney", "AutoLootMailItem", "SendMail" }) do
		if type(rawget(_G, fnName)) == "function" then
			hooksecurefunc(fnName, ns.Measured("GoldLedger: mail", function()
				GoldLedger.PushHint(P.session, "auctionMail", nil, NowMono(), 3)
			end))
		end
	end
	if C_AuctionHouse then
		for _, method in ipairs({ "PostItem", "PostCommodity", "PlaceBid", "ConfirmCommoditiesPurchase" }) do
			if type(C_AuctionHouse[method]) == "function" then
				hooksecurefunc(C_AuctionHouse, method, ns.Measured("GoldLedger: auction", function()
					GoldLedger.PushHint(P.session, "auctionMail", nil, NowMono(), 3)
				end))
			end
		end
	end
end

---------------------------------------------------------------------------
-- Slash command: /fp gold [reset | entfernen <Name> | hilfe]
---------------------------------------------------------------------------
function GoldLedger.PrintReport()
	SyncCurrentCharacter(false)
	local info = PlayerInfo()
	local data = GoldLedger.CollectAccountData(CharactersStore(), info and info.key, info and info.realm, info and info.faction,
		GoldLedger.db.showAllRealms)
	ns.PrintAlways(L.GOLD_CHAT_HEADER, FormatMoney(data.total), data.charCount)
	local showHeaders = #data.groups > 1 or data.multiRealm or data.multiFaction
	for _, group in ipairs(data.groups) do
		if showHeaders then
			local header = group.realm ~= ""
				and ("%s · %s"):format(group.realm, FactionLabel(group.faction))
				or FactionLabel(group.faction)
			ns.PrintAlways("  |cffffd100%s|r (%s)", header, FormatMoney(group.subtotal))
		end
		for _, char in ipairs(group.chars) do
			local label = WrapClassColor(char.name, char.class)
			if char.isCurrent then
				label = label .. " |cff999999(" .. L.GOLD_CURRENT_TAG .. ")|r"
			end
			ns.PrintAlways("    %s: %s", label, FormatMoney(char.copper))
		end
	end
	local summary = GoldLedger.SessionSummary(P.session, NowMono())
	ns.PrintAlways(L.GOLD_CHAT_SESSION,
		FormatDuration(summary.elapsed),
		WrapDeltaColor(FormatSignedMoney(summary.net), summary.net),
		WrapDeltaColor(FormatRate(summary.rate), summary.rate or 0))
	if summary.earned > 0 or summary.spent > 0 then
		ns.PrintAlways(L.GOLD_CHAT_IN_OUT, FormatMoney(summary.earned), FormatMoney(summary.spent))
		for _, row in ipairs(summary.rows) do
			ns.PrintAlways("    %s: %s", row.label, WrapDeltaColor(FormatSignedMoney(row.net), row.net))
		end
	end
end

function GoldLedger.Command(msg)
	local arg = strtrim((msg or ""):match("^%S+%s*(.*)") or "")
	local lower = ns.LowerCommand(arg)
	if lower == "" or lower == "status" or lower == "bilanz" or lower == "ledger" then
		GoldLedger.PrintReport()
	elseif lower == "reset" or lower == "zurücksetzen" or lower == "zuruecksetzen" or lower == "neu" then
		GoldLedger.ResetSession()
		ns.PrintAlways(L.GOLD_SESSION_RESET_DONE)
	elseif lower == "hilfe" or lower == "help" or lower == "?" then
		ns.PrintAlways(L.GOLD_SLASH_HELP)
	elseif lower:find("^entfernen%s+") or lower:find("^remove%s+") or lower:find("^löschen%s+")
		or lower:find("^loeschen%s+") or lower:find("^delete%s+") then
		local query = strtrim(arg:match("^%S+%s+(.+)$") or "")
		local info = PlayerInfo()
		local ok, reasonOrKey, extra = GoldLedger.RemoveCharacter(CharactersStore(), query, info and info.key)
		if ok then
			ns.PrintAlways(L.GOLD_REMOVE_DONE, reasonOrKey)
			if P.OnStateChanged then
				P.OnStateChanged()
			end
		elseif reasonOrKey == "current" then
			ns.PrintAlways(L.GOLD_REMOVE_CURRENT, extra or query)
		elseif reasonOrKey == "ambiguous" then
			ns.PrintAlways(L.GOLD_REMOVE_AMBIGUOUS, table.concat(extra or {}, ", "))
		else
			ns.PrintAlways(L.GOLD_REMOVE_NOT_FOUND, query)
		end
	else
		ns.PrintAlways(L.GOLD_SLASH_HELP)
	end
end

---------------------------------------------------------------------------
-- Shared exports for Modules/GoldLedgerUI.lua
---------------------------------------------------------------------------
P.CharactersStore = CharactersStore
P.ClassColorRGB = ClassColorRGB
P.DeltaColorRGB = DeltaColorRGB
P.FactionLabel = FactionLabel
P.FormatDuration = FormatDuration
P.FormatMoney = FormatMoney
P.FormatRate = FormatRate
P.FormatSignedMoney = FormatSignedMoney
P.InstallTrackingHooks = InstallTrackingHooks
P.NowMono = NowMono
P.NowServer = NowServer
P.OnChatMoney = OnChatMoney
P.OnInteraction = OnInteraction
P.OnQuestTurnedIn = OnQuestTurnedIn
P.PlainString = PlainString
P.PlayerInfo = PlayerInfo
P.SyncCurrentCharacter = SyncCurrentCharacter
P.WrapClassColor = WrapClassColor
P.WrapDeltaColor = WrapDeltaColor
