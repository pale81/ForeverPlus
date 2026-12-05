-- Services at trainers and the bank: "Train all" with the total cost in the
-- trainer window, "Deposit reagents" in the bank (crafting reagents from the
-- bags onto the bank's stacks or free slots, as in later expansions).
local _, ns = ...
local L = ns.L

local Services = ns:NewModule("Services", {
	title = L.SERVICES_TITLE,
	order = 4.7,
	defaults = {
		trainAll = true,
		depositReagents = true,
	},
})

local STEP_INTERVAL = 0.2
local MAX_STEPS = 300
local LAST_BAG = 5 -- backpack, four bags and the reagent bag

---------------------------------------------------------------------------
-- Trainer: train all
---------------------------------------------------------------------------
local trainButton

-- Services the player can learn now (no new professions, they need a
-- confirmation) and their total cost.
local function Learnable()
	local list, total = {}, 0
	for index = 1, GetNumTrainerServices() do
		local _, serviceType = GetTrainerServiceInfo(index)
		if serviceType == "available" then
			local cost, isProfession = GetTrainerServiceCost(index)
			if not isProfession then
				list[#list + 1] = index
				total = total + ns.Number(cost, 0)
			end
		end
	end
	return list, total
end

-- Pet trainers charge training points, not money.
local function IsPetTrainer()
	return C_Trainer and C_Trainer.GetTrainerType and Enum.TrainerType
		and C_Trainer.GetTrainerType() == Enum.TrainerType.Pet
end

local function UpdateTrainButton()
	if not trainButton then
		return
	end
	if not Services.db.trainAll or IsPetTrainer() then
		trainButton:Hide()
		return
	end
	if not ClassTrainerFrame:IsVisible() then
		return
	end
	local list, total = Learnable()
	trainButton:Show()
	trainButton:SetEnabled(#list > 0)
	trainButton.Cost:SetText(#list > 0 and L.SERVICES_TRAIN_COST:format(GetMoneyString(total, true)) or "")
	trainButton.Cost:SetTextColor((total > GetMoney() and RED_FONT_COLOR or HIGHLIGHT_FONT_COLOR):GetRGB())
end

-- From the last entry to the first, so learning one does not move the
-- ones still to come; stops where the money runs out.
local function TrainAll()
	if IsPetTrainer() then
		return
	end
	local money = GetMoney()
	local list = Learnable()
	for i = #list, 1, -1 do
		local index = list[i]
		local cost = ns.Number(GetTrainerServiceCost(index), 0)
		if cost <= money then
			BuyTrainerService(index)
			money = money - cost
		end
	end
end

local function CreateTrainButton()
	local frame = ClassTrainerFrame
	local anchor = frame and frame.TrainButton
	if trainButton or not anchor then
		return
	end
	trainButton = CreateFrame("Button", nil, frame, "MagicButtonTemplate")
	trainButton:SetText(L.SERVICES_TRAIN_ALL)
	trainButton:SetWidth(ns.Number(trainButton:GetTextWidth(), 80) + 30)
	trainButton:SetPoint("RIGHT", anchor, "LEFT", 0, 0)
	trainButton:SetScript("OnClick", TrainAll)
	trainButton.Cost = trainButton:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	trainButton.Cost:SetPoint("BOTTOMRIGHT", trainButton, "TOPRIGHT", 0, 3)
	local updateButton = ns.Measured("Services: train button", UpdateTrainButton)
	if ClassTrainerFrame_Update then
		hooksecurefunc("ClassTrainerFrame_Update", updateButton)
	end
	frame:HookScript("OnShow", updateButton)
	UpdateTrainButton()
end

---------------------------------------------------------------------------
-- Bank: deposit reagents
---------------------------------------------------------------------------
local depositButton
local run -- { ticker, steps, wait = { bag, slot }, skip = { [itemID] = true }, moved = 0 }

-- Reagents that lack the game's crafting-reagent flag in Forever.
local EXTRA_REAGENTS = {
	[17057] = true, -- Shiny Fish Scales
}

local function IsReagent(info)
	local restock = ns:GetModule("Restock")
	-- Items on the restock list belong in the bags.
	if restock and restock.db and restock.db.enabled and restock.cdb.items[info.itemID] == true then
		return false
	end
	return EXTRA_REAGENTS[info.itemID] == true
		or select(17, C_Item.GetItemInfo(info.hyperlink or info.itemID)) == true
end

local function BankBags()
	local bags = {}
	if C_Bank.CanUseBank(Enum.BankType.Character) then
		for _, bag in ipairs(C_Bank.FetchPurchasedBankTabIDs(Enum.BankType.Character) or {}) do
			bags[#bags + 1] = bag
		end
	end
	return bags
end

local SCAN_BUDGET = 2 -- ms per step for reading bank and bag slots

-- The bank as an index for one deposit run, read in slices: items[itemID] = { { bag, slot }, ... } and the empty
-- slots in order. Returns true once all of it is read.
local function ReadBankIndex(bank, deadline)
	while bank.bags[bank.bagIndex] do
		local bag = bank.bags[bank.bagIndex]
		local slots = C_Container.GetContainerNumSlots(bag)
		while bank.slot <= slots do
			local slot = bank.slot
			bank.slot = slot + 1
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID then
				local list = bank.items[info.itemID]
				if not list then
					list = {}
					bank.items[info.itemID] = list
				end
				list[#list + 1] = { bag, slot }
			elseif not info then
				bank.free[#bank.free + 1] = { bag, slot }
			end
			if debugprofilestop() >= deadline then
				return false
			end
		end
		bank.bagIndex, bank.slot = bank.bagIndex + 1, 1
	end
	return true
end

local function NewBankIndex()
	return { bags = BankBags(), bagIndex = 1, slot = 1, items = {}, free = {}, freeNext = 1 }
end

-- Bank slot for the item: a stack with room (and how much fits), else an empty slot (then also the index entry).
-- Every slot from the index is read again, since the bank may have changed since.
-- False means the search will continue in the next step.
local function FindBankSlot(bank, search, deadline)
	local itemID, maxStack = search.itemID, search.maxStack
	local stacks = bank.items[itemID]
	while stacks and stacks[search.nextStack] do
		if debugprofilestop() >= deadline then return false end
		local pos = stacks[search.nextStack]
		local info = C_Container.GetContainerItemInfo(pos[1], pos[2])
		if info and info.itemID == itemID and not info.isLocked and info.stackCount < maxStack then
			return pos[1], pos[2], maxStack - info.stackCount
		end
		search.nextStack = search.nextStack + 1
	end
	while bank.free[bank.freeNext] do
		if debugprofilestop() >= deadline then return false end
		local pos = bank.free[bank.freeNext]
		if not C_Container.GetContainerItemInfo(pos[1], pos[2]) then
			return pos[1], pos[2], maxStack, pos
		end
		bank.freeNext = bank.freeNext + 1
	end
end

local function Finish()
	if run then
		run.ticker:Cancel()
		if run.moved > 0 then
			ns.Print(L.SERVICES_DEPOSITED, run.moved)
		end
		if run.full then
			ns.Print(L.SERVICES_BANK_FULL)
		end
		run = nil
	end
end

-- Whether the bag item is a reagent, remembered per item for the run once its data is there.
local function RunIsReagent(info)
	run.reagent = run.reagent or {}
	local known = run.reagent[info.itemID]
	if known == nil then
		known = IsReagent(info)
		if known or C_Item.IsItemDataCachedByID(info.itemID) then
			run.reagent[info.itemID] = known
		end
	end
	return known
end

-- One move per call. False means the search yielded, nil means nothing is left to do.
local function DepositOne(deadline)
	local bank = run.bank
	local firstBag, firstSlot = run.bag or BACKPACK_CONTAINER, run.slot or 1
	for bag = firstBag, LAST_BAG do
		for slot = bag == firstBag and firstSlot or 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID and not info.isLocked and not run.skip[info.itemID] and RunIsReagent(info) then
				run.bag, run.slot = bag, slot
				if debugprofilestop() >= deadline then return false end
				local search = run.search
				if not search or search.bag ~= bag or search.slot ~= slot or search.itemID ~= info.itemID then
					search = { bag = bag, slot = slot, itemID = info.itemID, nextStack = 1,
						maxStack = ns.Number(C_Item.GetItemMaxStackSizeByID(info.itemID), 1) }
					run.search = search
				end
				local targetBag, targetSlot, room, freePos = FindBankSlot(bank, search, deadline)
				if targetBag == false then return false end
				run.search = nil
				if not targetBag then
					-- No room for this one; others may still stack onto partial stacks.
					run.skip[info.itemID] = true
					run.full = true
					return true
				end
				if room < info.stackCount then
					C_Container.SplitContainerItem(bag, slot, room)
				else
					C_Container.PickupContainerItem(bag, slot)
				end
				C_Container.PickupContainerItem(targetBag, targetSlot)
				if GetCursorInfo() then
					ClearCursor() -- not taken: back to where it came from
					run.skip[info.itemID] = true
				else
					run.moved = run.moved + 1
					run.wait = { targetBag, targetSlot }
					if freePos then
						bank.freeNext = bank.freeNext + 1
						local list = bank.items[info.itemID] or {}
						bank.items[info.itemID] = list
						list[#list + 1] = freePos
					end
				end
				return true
			end
			run.search = nil
			if debugprofilestop() >= deadline then
				run.bag, run.slot = bag, slot + 1
				return false
			end
		end
	end
end

local function Step()
	if not run then
		return
	end
	if InCombatLockdown() or not (BankFrame and BankFrame:IsShown()) or run.steps >= MAX_STEPS then
		Finish()
		return
	end
	if GetCursorInfo() then
		run.steps = run.steps + 1
		return -- the player is holding something
	end
	local deadline = debugprofilestop() + SCAN_BUDGET
	run.bank = run.bank or NewBankIndex()
	if not ReadBankIndex(run.bank, deadline) or debugprofilestop() >= deadline then
		return -- the rest of the bank in the next steps
	end
	if run.wait then
		local info = C_Container.GetContainerItemInfo(run.wait[1], run.wait[2])
		if info and info.isLocked then
			run.steps = run.steps + 1
			return
		end
		run.wait = nil
	end
	local advanced = DepositOne(deadline)
	if advanced == nil then
		Finish()
	elseif advanced then
		run.steps = run.steps + 1
	end
end

local function DepositReagents()
	if run or InCombatLockdown() then
		return
	end
	run = { steps = 0, moved = 0, skip = {} }
	run.ticker = ns.NewTicker("Services: Step", STEP_INTERVAL, Step)
end

local DEPOSIT_WIDTH, DEPOSIT_HEIGHT = 28, 26 -- BankAutoSortButtonTemplate
local DEPOSIT_INSET = 6

local function CreateDepositRim(button)
	local atlas = C_Texture.GetAtlasInfo("bags-button-autosort-up")
	local file = atlas and (atlas.file or atlas.filename)
	if not file then
		local rim = button:CreateTexture(nil, "OVERLAY")
		rim:SetAllPoints()
		rim:SetAtlas("bank-frame-bag-slotframe")
		return
	end

	-- Keep the four edges of the sort art and leave its bag emblem out of the center.
	local left, top = atlas.leftTexCoord, atlas.topTexCoord
	local u = (atlas.rightTexCoord - left) / DEPOSIT_WIDTH
	local v = (atlas.bottomTexCoord - top) / DEPOSIT_HEIGHT
	local function Edge(x0, y0, x1, y1)
		local edge = button:CreateTexture(nil, "OVERLAY")
		edge:SetPoint("TOPLEFT", button, "TOPLEFT", x0, -y0)
		edge:SetSize(x1 - x0, y1 - y0)
		edge:SetTexture(file)
		edge:SetTexCoord(left + x0 * u, left + x1 * u, top + y0 * v, top + y1 * v)
		edge:SetDesaturated(true)
	end

	local inset = DEPOSIT_INSET
	Edge(0, 0, DEPOSIT_WIDTH, inset)
	Edge(0, DEPOSIT_HEIGHT - inset, DEPOSIT_WIDTH, DEPOSIT_HEIGHT)
	Edge(0, inset, inset, DEPOSIT_HEIGHT - inset)
	Edge(DEPOSIT_WIDTH - inset, inset, DEPOSIT_WIDTH, DEPOSIT_HEIGHT - inset)
end

local function CreateDepositButton()
	local frame = BankFrame
	local search = frame and frame.BankItemSearchBox
	if depositButton or not search then
		return
	end
	depositButton = CreateFrame("Button", nil, frame)
	depositButton:SetSize(DEPOSIT_WIDTH, DEPOSIT_HEIGHT)
	depositButton:SetPoint("RIGHT", search, "LEFT", -8, -1)
	local center = depositButton:CreateTexture(nil, "BACKGROUND")
	center:SetPoint("CENTER")
	center:SetSize(DEPOSIT_WIDTH - 2 * DEPOSIT_INSET, DEPOSIT_HEIGHT - 2 * DEPOSIT_INSET)
	center:SetColorTexture(0.12, 0.09, 0.06)
	local icon = depositButton:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("CENTER")
	icon:SetSize(12, 12)
	icon:SetTexture([[Interface\Icons\INV_Misc_Herb_01]])
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	CreateDepositRim(depositButton)
	local pressed = depositButton:CreateTexture(nil, "OVERLAY", nil, 1)
	pressed:SetAllPoints(center)
	pressed:SetColorTexture(0, 0, 0, 0.3)
	depositButton:SetPushedTexture(pressed)
	depositButton:SetHighlightTexture([[Interface\Buttons\ButtonHilight-Square]], "ADD")
	local highlight = depositButton:GetHighlightTexture()
	highlight:ClearAllPoints()
	highlight:SetPoint("CENTER")
	highlight:SetSize(24, 23)
	depositButton:SetScript("OnClick", ns.Measured("Services: Deposit reagents", DepositReagents))
	depositButton:SetScript("OnEnter", ns.Measured("Services: Deposit tooltip", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip_SetTitle(GameTooltip, L.SERVICES_DEPOSIT)
		GameTooltip_AddNormalLine(GameTooltip, L.SERVICES_DEPOSIT_TOOLTIP)
		GameTooltip:Show()
	end))
	depositButton:SetScript("OnLeave", GameTooltip_Hide)
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
function Services:Apply()
	if self.db.trainAll then
		ns.OnAddOnLoaded("Blizzard_TrainerUI", CreateTrainButton)
	end
	UpdateTrainButton()
	if self.db.depositReagents then
		CreateDepositButton()
	end
	if depositButton then
		depositButton:SetShown(self.db.depositReagents)
	end
end

function Services:OnLogin()
	self:Apply()
	self:RegisterEvent("TRAINER_UPDATE", UpdateTrainButton)
	self:RegisterEvent("PLAYER_MONEY", UpdateTrainButton)
	self:RegisterEvent("BANKFRAME_CLOSED", Finish)
end

function Services:OnOptionChanged()
	self:Apply()
end

Services.options = {
	{ key = "trainAll", type = "toggle", name = L.SERVICES_TRAIN_ALL_OPT, desc = L.SERVICES_TRAIN_ALL_DESC },
	{ key = "depositReagents", type = "toggle", name = L.SERVICES_DEPOSIT_OPT, desc = L.SERVICES_DEPOSIT_DESC },
}
