(function()
	local MailSend = ns:GetModule("MailSend")
	local P = ns.MailSendPrivate
	assert(MailSend and P, "MailSend module loaded")

	-- Save globals we override during the test
	local saved = {
		MailFrame = MailFrame,
		SendMailFrame = SendMailFrame,
		OpenMailFrame = OpenMailFrame,
		SendMailNameEditBox = SendMailNameEditBox,
		SendMailFrameLockSendMail = SendMailFrameLockSendMail,
		SendMail = SendMail,
		HasSendMailItem = HasSendMailItem,
		ClickSendMailItemButton = ClickSendMailItemButton,
		ATTACHMENTS_MAX_SEND = ATTACHMENTS_MAX_SEND,
		CursorHasItem = CursorHasItem,
		ClearCursor = ClearCursor,
		GetCursorInfo = GetCursorInfo,
		InCombatLockdown = InCombatLockdown,
		IsShiftKeyDown = IsShiftKeyDown,
		GetProfessions = GetProfessions,
		GetProfessionInfo = GetProfessionInfo,
		GetContainerNumSlots = C_Container.GetContainerNumSlots,
		GetContainerItemInfo = C_Container.GetContainerItemInfo,
		GetContainerItemQuestInfo = C_Container.GetContainerItemQuestInfo,
		GetContainerItemPurchaseInfo = C_Container.GetContainerItemPurchaseInfo,
		PickupContainerItem = C_Container.PickupContainerItem,
		GetItemInfoInstant = C_Item.GetItemInfoInstant,
		GetItemInfo = C_Item.GetItemInfo,
		GameTooltip = GameTooltip,
		issecretvalue = issecretvalue,
		UnitName = UnitName,
		UnitClass = UnitClass,
		UnitLevel = UnitLevel,
		UnitFactionGroup = UnitFactionGroup,
		GetRealmName = GetRealmName,
		GetScreenWidth = GetScreenWidth,
		MenuUtil = MenuUtil,
		dbChars = MailSend.db.characters,
		dbRecent = MailSend.db.recent,
		dbEnabled = MailSend.db.enabled,
		dbShowCategories = MailSend.db.showCategories,
		dbShowRecent = MailSend.db.showRecent,
		dbShowProfessions = MailSend.db.showProfessions,
		dbChatSummary = MailSend.db.chatSummary,
	}

	-- 1. Character & profession normalization (Forever child skill lines)
	MailSend.db.characters = {}
	MailSend.db.recent = {}
	UnitName = function() return "Mainchar" end
	UnitClass = function() return "Paladin", "PALADIN", 2 end
	UnitLevel = function() return 60 end
	UnitFactionGroup = function() return "Alliance" end
	GetRealmName = function() return "Forever" end
	GetProfessions = function() return 1, 2 end
	GetProfessionInfo = function(idx)
		if idx == 1 then return "Alchemy", 1, 300, 300, 0, 0, 2937 end -- child skillLine -> 171
		return "Herbalism", 1, 300, 300, 0, 0, 2944 -- child skillLine -> 182
	end
	assert(MailSend.RecordPlayer(false) == true, "RecordPlayer succeeds out of combat")
	local own = MailSend.db.characters["Mainchar-Forever"]
	assert(own and own.class == "PALADIN" and own.faction == "Alliance" and own.level == 60, "records own char metadata")
	assert(own.professions[171] == 300 and own.professions[182] == 300, "normalizes Forever child skill lines")

	-- 2. CollectRecipients: same realm/faction, merges fallback sources, excludes self, sorts alphabetically
	local testDB = {
		showRecent = true,
		characters = {
			["Mainchar-Forever"] = { name = "Mainchar", realm = "Forever", faction = "Alliance", class = "PALADIN", level = 60, professions = { [171] = 300 } },
			["Zoe-Forever"] = { name = "Zoe", realm = "Forever", faction = "Alliance", class = "MAGE", level = 45, professions = { [197] = 225, [333] = 200 } },
			["Hordealt-Forever"] = { name = "Hordealt", realm = "Forever", faction = "Horde", class = "SHAMAN", level = 60, professions = { [186] = 300 } },
			["OtherRealm-Other"] = { name = "OtherRealm", realm = "Other", faction = "Alliance", class = "WARRIOR", level = 60, professions = {} },
		},
		recent = {
			["Forever:Alliance"] = { "Zoe", "Friendone-Forever", "Mainchar", "Banker", "friendone" },
		},
	}
	local extraAccountTimers = {
		["Alchemist-Forever"] = { name = "Alchemist", realm = "Forever", class = "PRIEST", level = 35, professions = { [171] = 250 } },
	}
	local me = { key = "Mainchar-Forever", name = "Mainchar", realm = "Forever", faction = "Alliance" }
	local alts, recent = MailSend.CollectRecipients(testDB, me, { extraAccountTimers })
	assert(#alts == 2, "collects 2 same-realm/faction alts (merged + own)")
	assert(alts[1].name == "Alchemist" and alts[2].name == "Zoe", "sorts alts alphabetically")
	assert(#alts[1].primaryProfessions == 1 and alts[1].primaryProfessions[1].id == 171, "carries merged profession")
	assert(#recent == 2 and recent[1].name == "Friendone" and recent[2].name == "Banker", "dedups recent, excludes self and alts, strips own realm")

	-- Recent add/remove & cap at 6
	for i = 1, 8 do
		assert(MailSend.AddRecentRecipient(testDB, me, "Buddy" .. i .. "-Forever"), "adds recent " .. i)
	end
	assert(#testDB.recent["Forever:Alliance"] == 6, "caps recent recipients at 6")
	assert(testDB.recent["Forever:Alliance"][1] == "Buddy8", "most recent recipient is first")
	assert(not MailSend.AddRecentRecipient(testDB, me, "Mainchar"), "ignores self as recent recipient")
	assert(MailSend.RemoveRecentRecipient("buddy8", testDB, me) == true, "removes recent recipient case-insensitively")
	assert(testDB.recent["Forever:Alliance"][1] == "Buddy7", "next recent recipient moves up")

	-- 3. Item classification & tradeability (real Forever 1.60.1.71139 IDs)
	local CATALOG = {
		[2447]  = { name = "Peacebloom", classID = 7, subClassID = 9, quality = 1, bindType = 0 },
		[2770]  = { name = "Copper Ore", classID = 7, subClassID = 7, quality = 1, bindType = 0 },
		[2589]  = { name = "Linen Cloth", classID = 7, subClassID = 5, quality = 1, bindType = 0 },
		[2318]  = { name = "Light Leather", classID = 7, subClassID = 6, quality = 1, bindType = 0 },
		[10940] = { name = "Strange Dust", classID = 7, subClassID = 12, quality = 1, bindType = 0 },
		[4345]  = { name = "Pattern: Linen Bag", classID = 9, subClassID = 2, quality = 1, bindType = 0 },
		[1554]  = { name = "Tome of Frostbolt III", classID = 9, subClassID = 0, quality = 1, bindType = 0 },
		[90001] = { name = "Green BoE Chest", classID = 4, subClassID = 2, quality = 2, bindType = 2, equipLoc = "INVTYPE_CHEST" },
		[90002] = { name = "Green BoP Chest", classID = 4, subClassID = 2, quality = 2, bindType = 1, equipLoc = "INVTYPE_CHEST" },
		[90003] = { name = "Blue BoE Chest", classID = 4, subClassID = 2, quality = 3, bindType = 2, equipLoc = "INVTYPE_CHEST" },
		[90004] = { name = "Green BoE Shirt", classID = 4, subClassID = 0, quality = 2, bindType = 2, equipLoc = "INVTYPE_BODY" },
	}
	C_Item.GetItemInfoInstant = function(ref)
		local id = type(ref) == "number" and ref or tonumber(tostring(ref):match("item:(%d+)"))
		local d = id and CATALOG[id]
		if not d then return nil end
		return id, nil, nil, d.equipLoc or "", nil, d.classID, d.subClassID
	end
	C_Item.GetItemInfo = function(ref)
		local id = type(ref) == "number" and ref or tonumber(tostring(ref):match("item:(%d+)"))
		local d = id and CATALOG[id]
		if not d then return nil end
		return d.name, "|Hitem:" .. id .. "|h[" .. d.name .. "]|h", d.quality, 1, 1, "", "", 20, d.equipLoc or "", 1, 10, d.classID, d.subClassID, d.bindType
	end
	local questSlots, refundSlots = {}, {}
	C_Container.GetContainerItemQuestInfo = function(bag, slot)
		return questSlots[bag .. ":" .. slot] or { isQuestItem = false }
	end
	C_Container.GetContainerItemPurchaseInfo = function(bag, slot)
		return refundSlots[bag .. ":" .. slot] or { refundSeconds = 0 }
	end

	local function BagInfo(id, extra)
		local d = CATALOG[id]
		local t = { itemID = id, stackCount = 5, isLocked = false, isBound = false, quality = d and d.quality or 1, hyperlink = "|Hitem:" .. id .. "|h[" .. (d and d.name or id) .. "]|h" }
		for k, v in pairs(extra or {}) do t[k] = v end
		return t
	end

	assert(MailSend.ClassifyBagItem(0, 1, BagInfo(2447)) == "herbs", "classifies Peacebloom as herbs")
	assert(MailSend.ClassifyBagItem(0, 2, BagInfo(2770)) == "ores", "classifies Copper Ore as ores")
	assert(MailSend.ClassifyBagItem(0, 3, BagInfo(2589)) == "cloth", "classifies Linen Cloth as cloth")
	assert(MailSend.ClassifyBagItem(0, 4, BagInfo(2318)) == "leather", "classifies Light Leather as leather")
	assert(MailSend.ClassifyBagItem(0, 5, BagInfo(10940)) == "enchanting", "classifies Strange Dust as enchanting")
	assert(MailSend.ClassifyBagItem(0, 6, BagInfo(4345)) == "recipes", "classifies Pattern as recipes")
	assert(MailSend.ClassifyBagItem(0, 7, BagInfo(1554)) == nil, "excludes class spell tomes (subclass 0) from recipes")
	assert(MailSend.ClassifyBagItem(0, 8, BagInfo(90001)) == "greenBoe", "classifies unbound green BoE armor")
	assert(MailSend.ClassifyBagItem(0, 9, BagInfo(90001, { isBound = true })) == nil, "rejects soulbound green BoE")
	assert(MailSend.ClassifyBagItem(0, 10, BagInfo(90002)) == nil, "rejects green BoP armor")
	assert(MailSend.ClassifyBagItem(0, 11, BagInfo(90003)) == nil, "rejects rare blue BoE")
	assert(MailSend.ClassifyBagItem(0, 12, BagInfo(90004)) == nil, "rejects shirts")
	assert(MailSend.ClassifyBagItem(0, 13, BagInfo(2447, { isLocked = true })) == nil, "rejects locked items")
	questSlots["0:14"] = { isQuestItem = true }
	assert(MailSend.ClassifyBagItem(0, 14, BagInfo(2447)) == nil, "rejects quest items")
	refundSlots["0:15"] = { refundSeconds = 3600 }
	assert(MailSend.ClassifyBagItem(0, 15, BagInfo(90001)) == nil, "rejects refundable items")
	issecretvalue = function(v) return v == 2447 end
	assert(MailSend.ClassifyBagItem(0, 16, BagInfo(2447)) == nil, "rejects secret itemID")
	local secretPurchase = { refundSeconds = 0 }
	refundSlots["0:17"] = secretPurchase
	issecretvalue = function(v) return v == secretPurchase end
	assert(MailSend.ClassifyBagItem(0, 17, BagInfo(2589)) == nil, "fails closed on secret purchase info")
	issecretvalue = saved.issecretvalue

	-- 4. Taint-safe attachment engine: max 12 slots, preserves occupied slots, handles rejected item & guards, NEVER calls SendMail
	local sendMailCalls = 0
	SendMail = function() sendMailCalls = sendMailCalls + 1 end
	ATTACHMENTS_MAX_SEND = 12

	MailFrame = NewFrame("Frame", "MailFrame")
	MailFrame.CloseButton = NewFrame("Button")
	SendMailFrame = NewFrame("Frame", "SendMailFrame")
	OpenMailFrame = NewFrame("Frame", "OpenMailFrame")
	OpenMailFrame:Hide()
	SendMailFrameLockSendMail = NewFrame("Frame", "SendMailFrameLockSendMail")
	SendMailFrameLockSendMail:Hide()
	SendMailNameEditBox = NewFrame("EditBox", "SendMailNameEditBox")
	SendMailNameEditBox.text = ""
	SendMailNameEditBox.SetText = function(self, value)
		self.text = value
		if self.scripts.OnTextChanged then self.scripts.OnTextChanged(self, false) end
	end
	SendMailNameEditBox.GetText = function(self) return self.text end
	SendMailNameEditBox.HighlightText = function(self, a, b) self.highlight = { a, b } end
	GetScreenWidth = function() return 1920 end

	-- Bag 0 has 5 herbs:
	-- slot 2 stays on cursor when rejected; slot 3 clears cursor without placing; slots 1, 4, 5 succeed.
	local bags = {
		[0] = {
			[1] = BagInfo(2447, { stackCount = 20 }),
			[2] = BagInfo(2447, { stackCount = 10, rejectMail = true }),
			[3] = BagInfo(2447, { stackCount = 7, silentReject = true }),
			[4] = BagInfo(2447, { stackCount = 5 }),
			[5] = BagInfo(2447, { stackCount = 3 }),
			[6] = BagInfo(2589, { stackCount = 12 }),
		},
	}
	C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 6 or 0 end
	C_Container.GetContainerItemInfo = function(bag, slot) return bags[bag] and bags[bag][slot] end

	local attachedSlots = {}
	for i = 1, 10 do attachedSlots[i] = { existing = true } end -- 10 slots occupied, only 11 & 12 free
	local cursorItem = nil
	local clearCursorCalls = 0

	HasSendMailItem = function(slot) return attachedSlots[slot] ~= nil end
	CursorHasItem = function() return cursorItem ~= nil end
	GetCursorInfo = function() return cursorItem and "item" or nil end
	ClearCursor = function() cursorItem = nil; clearCursorCalls = clearCursorCalls + 1 end
	C_Container.PickupContainerItem = function(bag, slot)
		local item = bags[bag] and bags[bag][slot]
		if item and not item.isLocked then
			cursorItem = item
		end
	end
	ClickSendMailItemButton = function(slot, isRight)
		if isRight then
			if attachedSlots[slot] then
				if attachedSlots[slot].bagItem then
					attachedSlots[slot].bagItem.isLocked = false
				end
				attachedSlots[slot] = nil
			end
			return
		end
		if cursorItem then
			if cursorItem.rejectMail then
				-- Item stays on cursor; MailSend must ClearCursor and not consume the free slot
				return
			end
			if cursorItem.silentReject then
				-- Client clears cursor on error without occupying the slot
				cursorItem = nil
				return
			end
			cursorItem.isLocked = true
			attachedSlots[slot] = { bagItem = cursorItem }
			cursorItem = nil
		end
	end

	-- Secret HasSendMailItem fails closed (never treated as free slot)
	local secretMarker = {}
	local realHasSend = HasSendMailItem
	HasSendMailItem = function(slot)
		if slot == 11 then return secretMarker end
		return realHasSend(slot)
	end
	issecretvalue = function(v) return v == secretMarker end
	local freeWithSecret, occWithSecret = MailSend.FreeAttachmentSlots()
	assert(#freeWithSecret == 1 and freeWithSecret[1] == 12 and occWithSecret == 11, "secret attachment slot is not treated as free")
	issecretvalue = saved.issecretvalue
	HasSendMailItem = realHasSend

	local attached, reason, remaining = MailSend.AttachCategory("herbs")
	assert(attached == 2 and reason == "ok" and remaining == 1, "fills only the 2 free slots, skips both cursor-stuck and silent rejections")
	assert(clearCursorCalls == 1 and cursorItem == nil, "clears cursor when an item stays on cursor")
	assert(attachedSlots[11] and attachedSlots[12], "placed into free slots 11 and 12 without overwriting 1..10")
	assert(sendMailCalls == 0, "never calls SendMail")

	-- Full mailbox guard
	local aFull, rFull = MailSend.AttachCategory("cloth")
	assert(aFull == 0 and rFull == "full", "reports full when all 12 slots are occupied")

	-- Combat guard
	InCombatLockdown = function() return true end
	local aCombat, rCombat = MailSend.AttachCategory("cloth")
	assert(aCombat == 0 and rCombat == "combat", "refuses attaching in combat")
	InCombatLockdown = function() return false end

	-- Cursor guard
	cursorItem = bags[0][6]
	local aCur, rCur = MailSend.AttachCategory("cloth")
	assert(aCur == 0 and rCur == "cursor", "refuses attaching while cursor holds an item")
	cursorItem = nil

	-- Lock guard
	SendMailFrameLockSendMail:Show()
	local aLock, rLock = MailSend.AttachCategory("cloth")
	assert(aLock == 0 and rLock == "locked", "refuses attaching while SendMailFrameLockSendMail is shown")
	SendMailFrameLockSendMail:Hide()

	-- ClearAttachments returns occupied slots via right-click
	local cleared, clearReason = MailSend.ClearAttachments()
	assert(cleared == 12 and clearReason == "ok", "ClearAttachments removes all 12 occupied slots")
	local freeAfter, occAfter = MailSend.FreeAttachmentSlots()
	assert(#freeAfter == 12 and occAfter == 0, "all 12 slots free after ClearAttachments")

	-- 5. UI, Recipient Click, Direct Menu Button & Shift-only Tooltip Preview
	MailSend.db.characters = testDB.characters
	MailSend.db.recent = testDB.recent
	MailSend.db.enabled = true
	MailSend.db.showCategories = true
	MailSend.db.showRecent = true
	MailSend.db.showProfessions = true
	MailSend.ResetUIForTests()

	local menuBuilt = false
	MenuUtil = {
		CreateContextMenu = function(_, fn)
			menuBuilt = true
			local root = {
				CreateTitle = function() end,
				CreateCheckbox = function() return { SetTooltip = function() end, SetEnabled = function() end } end,
				CreateDivider = function() end,
				CreateButton = function() return {} end,
			}
			fn(nil, root)
		end,
	}

	MailSend.InitUI()
	local panel = MailSend.GetPanel()
	local mbtn = MailSend.GetMenuButton()
	assert(panel and panel:IsShown(), "panel created and shown on SendMailFrame")
	assert(mbtn and mbtn.scripts.OnClick, "direct options menu button created on MailFrame")
	mbtn.scripts.OnClick(mbtn)
	assert(menuBuilt, "clicking direct mailbox menu button builds context menu")

	-- Click Zoe alt button -> fills SendMailNameEditBox without calling SendMail
	local zoeBtn
	for _, btn in ipairs(panel.altButtons) do
		if btn:IsShown() and btn.entry and btn.entry.name == "Zoe" then
			zoeBtn = btn
			break
		end
	end
	assert(zoeBtn, "alt button for Zoe populated and visible")
	zoeBtn.scripts.OnClick(zoeBtn, "LeftButton")
	assert(SendMailNameEditBox:GetText() == "Zoe", "clicking alt button fills SendMailNameEditBox")
	assert(sendMailCalls == 0, "clicking recipient never calls SendMail")

	-- OpenMailFrame anchoring: shifts panel to OpenMailFrame when open
	local lastAnchorTarget
	panel.SetPoint = function(_, _, target) lastAnchorTarget = target end
	OpenMailFrame:Show()
	MailSend.RefreshUI()
	assert(lastAnchorTarget == OpenMailFrame, "panel anchors to OpenMailFrame when reply window is open")
	OpenMailFrame:Hide()
	MailSend.RefreshUI()
	assert(lastAnchorTarget == SendMailFrame, "panel anchors back to SendMailFrame when OpenMailFrame hides")

	-- Category tooltip: Shift-only item list + live MODIFIER_STATE_CHANGED refresh
	local tipLines = {}
	local tipOwner = nil
	local testTip = NewFrame("GameTooltip")
	testTip.SetOwner = function(_, owner) tipOwner = owner; tipLines = {} end
	testTip.IsOwned = function(_, owner) return tipOwner == owner end
	testTip.AddLine = function(_, text) tipLines[#tipLines + 1] = tostring(text) end
	testTip.AddDoubleLine = function(_, left, right) tipLines[#tipLines + 1] = tostring(left) .. " " .. tostring(right) end
	testTip.Hide = function() tipOwner = nil end
	GameTooltip = testTip

	local shiftHeld = false
	IsShiftKeyDown = function() return shiftHeld end
	local herbBtn = panel.catButtons[1]
	assert(herbBtn and herbBtn.category.key == "herbs", "first category button is herbs")
	herbBtn.scripts.OnEnter(herbBtn)
	local noShiftText = table.concat(tipLines, "\n")
	assert(noShiftText:find(ns.L.MAILSEND_SHIFT_PREVIEW_HINT, 1, true), "without Shift shows Shift hint")
	assert(not noShiftText:find(ns.L.MAILSEND_SHIFT_PREVIEW_HEADER, 1, true)
		and not noShiftText:find("Peacebloom", 1, true), "without Shift omits item preview list")

	shiftHeld = true
	P.RefreshHoveredTooltip()
	local shiftText = table.concat(tipLines, "\n")
	assert(shiftText:find(ns.L.MAILSEND_SHIFT_PREVIEW_HEADER, 1, true)
		and shiftText:find("Peacebloom", 1, true), "holding Shift live-expands item preview list")

	shiftHeld = false
	P.RefreshHoveredTooltip()
	local releasedText = table.concat(tipLines, "\n")
	assert(not releasedText:find("Peacebloom", 1, true), "releasing Shift hides item preview list again")

	-- Disabling option hides panel
	ns.SetOption("MailSend", "enabled", false)
	assert(not panel:IsShown(), "disabling MailSend hides panel")
	ns.SetOption("MailSend", "enabled", true)
	assert(panel:IsShown(), "re-enabling MailSend shows panel")

	-- Pending recipient lifecycle: committed on MAIL_SEND_SUCCESS, discarded on MAIL_FAILED
	local onSend = uv(MailSend.OnLogin, "OnSendMailCalled")
	local onSuccess = uv(MailSend.OnLogin, "OnMailSendSuccess")
	local onFail = uv(MailSend.OnLogin, "OnMailSendFailedOrClosed")
	assert(onSend and onSuccess and onFail, "mail send lifecycle handlers present")
	onSend("Typoplayer")
	assert(P.pendingRecipient == "Typoplayer", "records pending recipient on SendMail")
	onFail()
	assert(P.pendingRecipient == nil, "clears pending recipient on MAIL_FAILED")
	local recentList = MailSend.db.recent["Forever:Alliance"] or {}
	assert(recentList[1] ~= "Typoplayer", "failed send does not pollute recent list")
	onSend("Goodfriend-Forever")
	onSuccess()
	assert(P.pendingRecipient == nil, "clears pending recipient after MAIL_SEND_SUCCESS")
	assert(MailSend.db.recent["Forever:Alliance"][1] == "Goodfriend", "commits recipient on MAIL_SEND_SUCCESS")

	-- Verify all MailSend options carry new = true
	for _, opt in ipairs(MailSend.options) do
		assert(opt.new == true, "MailSend option " .. tostring(opt.key) .. " has new = true")
	end

	-- Restore globals & module state
	MailSend.ResetUIForTests()
	MailSend.db.characters = saved.dbChars
	MailSend.db.recent = saved.dbRecent
	MailSend.db.enabled = saved.dbEnabled
	MailSend.db.showCategories = saved.dbShowCategories
	MailSend.db.showRecent = saved.dbShowRecent
	MailSend.db.showProfessions = saved.dbShowProfessions
	MailSend.db.chatSummary = saved.dbChatSummary
	MailFrame = saved.MailFrame
	SendMailFrame = saved.SendMailFrame
	OpenMailFrame = saved.OpenMailFrame
	SendMailNameEditBox = saved.SendMailNameEditBox
	SendMailFrameLockSendMail = saved.SendMailFrameLockSendMail
	SendMail = saved.SendMail
	HasSendMailItem = saved.HasSendMailItem
	ClickSendMailItemButton = saved.ClickSendMailItemButton
	ATTACHMENTS_MAX_SEND = saved.ATTACHMENTS_MAX_SEND
	CursorHasItem = saved.CursorHasItem
	ClearCursor = saved.ClearCursor
	GetCursorInfo = saved.GetCursorInfo
	InCombatLockdown = saved.InCombatLockdown
	IsShiftKeyDown = saved.IsShiftKeyDown
	GetProfessions = saved.GetProfessions
	GetProfessionInfo = saved.GetProfessionInfo
	C_Container.GetContainerNumSlots = saved.GetContainerNumSlots
	C_Container.GetContainerItemInfo = saved.GetContainerItemInfo
	C_Container.GetContainerItemQuestInfo = saved.GetContainerItemQuestInfo
	C_Container.GetContainerItemPurchaseInfo = saved.GetContainerItemPurchaseInfo
	C_Container.PickupContainerItem = saved.PickupContainerItem
	C_Item.GetItemInfoInstant = saved.GetItemInfoInstant
	C_Item.GetItemInfo = saved.GetItemInfo
	GameTooltip = saved.GameTooltip
	issecretvalue = saved.issecretvalue
	UnitName = saved.UnitName
	UnitClass = saved.UnitClass
	UnitLevel = saved.UnitLevel
	UnitFactionGroup = saved.UnitFactionGroup
	GetRealmName = saved.GetRealmName
	GetScreenWidth = saved.GetScreenWidth
	MenuUtil = saved.MenuUtil
	print("MailSend OK")
end)()
