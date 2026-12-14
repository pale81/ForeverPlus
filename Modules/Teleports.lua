-- Teleport menu: a click on the small north triangle of the minimap opens a
-- list of all teleports the character has (hearthstone, class spells, items).
-- The rows are secure buttons, so the menu cannot be opened in combat.
local _, ns = ...
local L = ns.L

local Teleports = ns:NewModule("Teleports", {
	title = L.TELEPORTS_TITLE,
	order = 3.5,
	defaults = {
		menu = true,
		portals = true,
		cooldowns = true,
		-- Position of the triangle in the frame of the minimap (see /fp nord).
		northWidth = 40,
		northHeight = 30,
		northOffset = 0,
		northFixed = false,
	},
})

local HEARTHSTONE = 6948

-- kind: item (in the bags or worn) or spell (known). Missing ones are skipped.
local ENTRIES = {
	{ "item", HEARTHSTONE, hearth = true },
	{ "item", 21711 }, -- Lunar Festival Invitation (Moonglade)
	{ "item", 18984 }, -- Dimensional Ripper - Everlook
	{ "item", 18986 }, -- Ultrasafe Transporter: Gadgetzan
	{ "spell", 18960 }, -- Teleport: Moonglade
	{ "spell", 556 }, -- Astral Recall
	{ "spell", 3561 }, { "spell", 3562 }, { "spell", 3565 }, -- Teleport: Stormwind, Ironforge, Darnassus
	{ "spell", 3567 }, { "spell", 3563 }, { "spell", 3566 }, -- Teleport: Orgrimmar, Undercity, Thunder Bluff
	{ "spell", 10059, portal = true }, { "spell", 11416, portal = true }, { "spell", 11419, portal = true },
	{ "spell", 11417, portal = true }, { "spell", 11418, portal = true }, { "spell", 11420, portal = true },
}

-- The spell cast by the hearthstone, plus personal travel spells from the menu.
local travelSpells, travelItems = { [8690] = true }, {}
for _, entry in ipairs(ENTRIES) do
	local kind, id = entry[1], entry[2]
	if kind == "spell" and not entry.portal then
		travelSpells[id] = true
	elseif kind == "item" and not entry.hearth then
		travelItems[id] = true
	end
end

function Teleports.IsTravelSpell(spellID)
	if not spellID then return false end
	if travelSpells[spellID] then return true end
	for itemID in pairs(travelItems) do
		local itemSpell = ns.Number(select(2, C_Item.GetItemSpell(itemID)))
		if itemSpell then
			travelSpells[itemSpell] = true
			-- Item data can be missing until the game loads it, so only cache resolved entries.
			travelItems[itemID] = nil
		end
	end
	return travelSpells[spellID] == true
end

-- Seconds left, 0 when ready or only on the global cooldown, nil when the game keeps it secret (in combat).
function Teleports.Remaining(start, duration, now)
	if ns.Secret(start) or ns.Secret(duration) then
		return nil
	end
	if start and duration and start > 0 and duration > 1.5 then
		return math.max(0, start + duration - now)
	end
	return 0
end

-- "23 min", "1 h 5 min", "40 s"; nil when ready or unknown. Minutes round up, so "1 min" lasts until ready.
function Teleports.CooldownText(seconds)
	if type(seconds) ~= "number" or seconds <= 0 then
		return nil
	elseif math.ceil(seconds) < 60 then
		return L.TELEPORTS_CD_SECONDS:format(math.ceil(seconds))
	end
	local minutes = math.ceil(seconds / 60)
	if minutes < 60 then
		return L.TELEPORTS_CD_MINUTES:format(minutes)
	elseif minutes % 60 == 0 then
		return L.TELEPORTS_CD_HOURS:format(minutes / 60)
	end
	return L.TELEPORTS_CD_HOURS_MINUTES:format(math.floor(minutes / 60), minutes % 60)
end

local function Cooldown(kind, id)
	if kind == "item" then
		local start, duration = C_Container.GetItemCooldown(id)
		return Teleports.Remaining(start, duration, GetTime())
	end
	local cooldown = C_Spell.GetSpellCooldown(id)
	if not cooldown then
		return 0
	end
	return Teleports.Remaining(cooldown.startTime, cooldown.duration, GetTime())
end

-- List of { kind, id, name, icon, remaining, hearth, portal } for this character; remaining is 0 when secret.
function Teleports:Collect()
	local list = {}
	for _, entry in ipairs(ENTRIES) do
		local kind, id = entry[1], entry[2]
		if not (entry.portal and not self.db.portals) then
			local name, icon, remaining
			if kind == "item" then
				if (C_Item.GetItemCount(id) or 0) > 0 then
					name = C_Item.GetItemNameByID(id) or (C_Item.GetItemInfo(id))
					icon = C_Item.GetItemIconByID(id)
					remaining = Cooldown(kind, id)
					if not name then
						C_Item.RequestLoadItemDataByID(id)
						name = "item:" .. id
					end
				end
			elseif IsPlayerSpell(id) then
				name = C_Spell.GetSpellName(id)
				icon = C_Spell.GetSpellTexture(id)
				remaining = Cooldown(kind, id)
			end
			if name then
				list[#list + 1] = {
					kind = kind, id = id, name = name, icon = icon, remaining = remaining or 0,
					hearth = entry.hearth, portal = entry.portal, order = #list + 1,
				}
			end
		end
	end
	return list
end

---------------------------------------------------------------------------
-- Menu
---------------------------------------------------------------------------
local ROW_HEIGHT, WIDTH = 26, 300
local menu, rows, ticker

-- Right column: where the hearthstone is bound, then the cooldown in red (nothing while it is secret).
local function RightText(entry, remaining)
	local bound = entry.hearth and L.TELEPORTS_BOUND:format(GetBindLocation() or "?")
	local cooldown = Teleports.db.cooldowns and Teleports.CooldownText(remaining)
	cooldown = cooldown and ("|cffff4040" .. cooldown .. "|r")
	if bound and cooldown then
		return bound .. "  " .. cooldown
	end
	return bound or cooldown or ""
end

-- Once a second while the menu is open, so a cooldown counts down and "ready" shows without reopening.
local function UpdateCooldowns()
	for _, row in ipairs(rows) do
		local entry = row.entry
		if entry and row:IsShown() then
			row.Right:SetText(RightText(entry, Cooldown(entry.kind, entry.id)))
		end
	end
end

local function CreateRow(index)
	local row = CreateFrame("Button", nil, menu, "SecureActionButtonTemplate")
	row:SetHeight(ROW_HEIGHT)
	row:RegisterForClicks("LeftButtonUp")
	local highlight = row:CreateTexture()
	highlight:SetAllPoints()
	highlight:SetColorTexture(1, 1, 1, 0.08)
	row:SetHighlightTexture(highlight)
	row.Icon = row:CreateTexture(nil, "ARTWORK")
	row.Icon:SetSize(20, 20)
	row.Icon:SetPoint("LEFT", 2, 0)
	row.Right = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	row.Right:SetPoint("RIGHT", -4, 0)
	row.Text = row:CreateFontString(nil, "OVERLAY", "GameTooltipText")
	row.Text:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
	row.Text:SetPoint("RIGHT", row.Right, "LEFT", -6, 0)
	row.Text:SetJustifyH("LEFT")
	row.Text:SetWordWrap(false)
	row:SetScript("PostClick", function()
		menu:Hide()
	end)
	rows[index] = row
	return row
end

local function CreateMenu()
	menu = ns.CreatePanel("ForeverPlusTeleportMenu", { strata = "FULLSCREEN_DIALOG", close = true })
	menu:SetWidth(WIDTH)
	menu.Title:SetText(L.TELEPORTS_MENU_TITLE)
	menu.Empty = menu:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	menu.Empty:SetPoint("TOPLEFT", menu.Title, "BOTTOMLEFT", 2, -8)
	menu.Empty:SetText(L.TELEPORTS_NONE)
	-- Section title with a line above the group portals.
	menu.PortalHeader = menu:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	menu.PortalHeader:SetText(L.TELEPORTS_PORTAL_HEADER)
	menu.PortalLine = menu:CreateTexture(nil, "ARTWORK")
	menu.PortalLine:SetColorTexture(1, 0.82, 0, 0.35)
	menu.PortalLine:SetHeight(1)
	rows = {}
	menu:SetScript("OnEvent", ns.Measured("Teleports: outside click", function(self)
		if not self:IsMouseOver() and not (Teleports.trigger and Teleports.trigger:IsMouseOver()) then
			self:Hide()
		end
	end))
	menu:HookScript("OnShow", ns.Measured("Teleports: menu show", function(self)
		self:RegisterEvent("GLOBAL_MOUSE_DOWN")
		if Teleports.db.cooldowns and not ticker then
			ticker = ns.NewTicker("Teleports: cooldowns", 1, UpdateCooldowns)
		end
	end))
	menu:HookScript("OnHide", ns.Measured("Teleports: menu hide", function(self)
		self:UnregisterEvent("GLOBAL_MOUSE_DOWN")
		if ticker then
			ticker:Cancel()
			ticker = nil
		end
	end))
end

function Teleports:ShowMenu()
	if InCombatLockdown() then
		ns.Print(L.TELEPORTS_COMBAT)
		return
	end
	if not menu then
		CreateMenu()
	end
	if menu:IsShown() then
		menu:Hide()
		return
	end
	local list = self:Collect()
	-- Teleports first, group portals in a section of their own.
	table.sort(list, function(a, b)
		if (a.portal or false) ~= (b.portal or false) then
			return not a.portal
		end
		return a.order < b.order
	end)
	local y = -(ns.PANEL_PADDING + 26)
	local sectionShown = false
	menu.PortalHeader:Hide()
	menu.PortalLine:Hide()
	for i = 1, math.max(#list, #rows) do
		local entry, row = list[i], rows[i] or CreateRow(i)
		if entry and entry.portal and not sectionShown then
			sectionShown = true
			y = y - 8
			menu.PortalHeader:ClearAllPoints()
			menu.PortalHeader:SetPoint("TOPLEFT", menu, "TOPLEFT", ns.PANEL_PADDING + 2, y)
			menu.PortalHeader:Show()
			menu.PortalLine:ClearAllPoints()
			menu.PortalLine:SetPoint("TOPLEFT", menu, "TOPLEFT", ns.PANEL_PADDING, y - 16)
			menu.PortalLine:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -ns.PANEL_PADDING, y - 16)
			menu.PortalLine:Show()
			y = y - 22
		end
		if entry then
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", menu, "TOPLEFT", ns.PANEL_PADDING, y)
			row:SetPoint("RIGHT", menu, "RIGHT", -ns.PANEL_PADDING, 0)
			y = y - ROW_HEIGHT
			row.Icon:SetTexture(entry.icon)
			row.Text:SetText(entry.name)
			row.entry = entry
			row.Right:SetText(RightText(entry, entry.remaining))
			row:SetAttribute("type", entry.kind)
			row:SetAttribute(entry.kind, entry.kind == "item" and ("item:" .. entry.id) or entry.name)
			row:Show()
		else
			row.entry = nil
			row:Hide()
		end
	end
	menu.Empty:SetShown(#list == 0)
	menu:SetHeight(-y + ns.PANEL_PADDING + (#list == 0 and ROW_HEIGHT or 0))
	-- The menu holds secure buttons and counts as protected: protected frames may
	-- not anchor to other frames, so it sits at plain screen coordinates.
	menu:ClearAllPoints()
	local anchor = self.trigger or Minimap
	local centerX = anchor:GetCenter()
	local bottom = anchor:GetBottom()
	local scale = ns.Number(anchor:GetEffectiveScale(), 1) / ns.Number(menu:GetEffectiveScale(), 1)
	centerX, bottom = ns.Number(centerX), ns.Number(bottom)
	if centerX and bottom then
		menu:SetPoint("TOP", UIParent, "BOTTOMLEFT", centerX * scale, bottom * scale - 6)
	else
		menu:SetPoint("TOP", UIParent, "TOP", 0, -200)
	end
	menu:Show()
end

---------------------------------------------------------------------------
-- Trigger: invisible button over the north triangle, lights it up on mouse-over
---------------------------------------------------------------------------
local function LayoutTrigger()
	local trigger = Teleports.trigger
	if not trigger then
		return
	end
	local db = Teleports.db
	local rotated = GetCVar("rotateMinimap") == "1"
	trigger:SetShown(db.menu and not rotated)
	trigger:ClearAllPoints()
	trigger:SetSize(db.northWidth, db.northHeight)
	trigger:SetPoint("TOP", MinimapCompassTexture or Minimap, "TOP", 0, -db.northOffset)
	-- The same piece of the frame art, drawn once more additively.
	local atlas = MinimapCompassTexture and MinimapCompassTexture:GetAtlas()
	local info = atlas and C_Texture.GetAtlasInfo(atlas)
	local glow = trigger.Glow
	if info and info.file and info.width and info.width > 0 and info.height and info.height > 0 then
		-- The area is measured in minimap units (it grows and shrinks with the minimap and the UI scale);
		-- the share of the frame art follows from the size the art has on screen.
		local width, height = ns.Number(MinimapCompassTexture:GetWidth(), 0), ns.Number(MinimapCompassTexture:GetHeight(), 0)
		if width <= 0 or height <= 0 then
			width, height = info.width, info.height
		end
		local left, right = info.leftTexCoord, info.rightTexCoord
		local top, bottom = info.topTexCoord, info.bottomTexCoord
		local x0, x1 = (width - db.northWidth) / 2 / width, (width + db.northWidth) / 2 / width
		local y0, y1 = db.northOffset / height, (db.northOffset + db.northHeight) / height
		glow:SetTexture(info.file)
		glow:SetTexCoord(left + (right - left) * x0, left + (right - left) * x1,
			top + (bottom - top) * y0, top + (bottom - top) * y1)
		glow:SetVertexColor(1, 1, 1, 1)
		glow:SetAlpha(0.9)
	else
		glow:SetColorTexture(1, 1, 1, 0.3)
	end
end

function Teleports:CreateTrigger()
	local trigger = CreateFrame("Button", nil, Minimap)
	trigger:SetFrameLevel(Minimap:GetFrameLevel() + 10)
	trigger:RegisterForClicks("LeftButtonUp")
	trigger.Glow = trigger:CreateTexture(nil, "OVERLAY")
	trigger.Glow:SetAllPoints()
	trigger.Glow:SetBlendMode("ADD")
	trigger.Glow:Hide()
	trigger.Debug = trigger:CreateTexture(nil, "OVERLAY", nil, 7)
	trigger.Debug:SetAllPoints()
	trigger.Debug:SetColorTexture(1, 0, 0, 0.4)
	trigger.Debug:Hide()
	trigger:SetScript("OnEnter", ns.Measured("Teleports: trigger tooltip", function(button)
		button.Glow:Show()
		GameTooltip:SetOwner(button, "ANCHOR_BOTTOM")
		GameTooltip_SetTitle(GameTooltip, L.TELEPORTS_MENU_TITLE)
		GameTooltip_AddInstructionLine(GameTooltip, L.TELEPORTS_HINT)
		GameTooltip:Show()
	end))
	trigger:SetScript("OnLeave", function(button)
		button.Glow:Hide()
		GameTooltip_Hide()
	end)
	trigger:SetScript("OnClick", ns.Measured("Teleports: open menu", function()
		Teleports:ShowMenu()
	end))
	self.trigger = trigger
	if MinimapCompassTexture then
		-- Blizzard switches the frame art with "Rotate minimap".
		hooksecurefunc(MinimapCompassTexture, "SetAtlas", ns.Measured("Teleports: layout trigger", LayoutTrigger))
	end
	LayoutTrigger()
end

-- /fp nord [width height distance]: where the triangle lies, shown in red for 5 seconds.
function Teleports.Command(msg)
	local width, height, offset = msg:match("nord%s+(%d+)%s+(%d+)%s+(%-?%d+)")
	local db = Teleports.db
	if width then
		db.northWidth, db.northHeight, db.northOffset = tonumber(width), tonumber(height), tonumber(offset)
		LayoutTrigger()
	end
	ns.PrintAlways(L.TELEPORTS_NORTH_STATUS, db.northWidth, db.northHeight, db.northOffset)
	local trigger = Teleports.trigger
	if trigger then
		trigger.Debug:Show()
		ns.After("Teleports: Command (timer)", 5, function()
			trigger.Debug:Hide()
		end)
	end
end

function Teleports:OnLogin()
	-- Once: the measured size of the triangle (40 x 30), whatever earlier versions saved.
	if not self.db.northFixed then
		self.db.northFixed = true
		self.db.northWidth, self.db.northHeight, self.db.northOffset = 40, 30, 0
	end
	self:CreateTrigger()
end

function Teleports:OnOptionChanged()
	LayoutTrigger()
end

Teleports.options = {
	{ key = "menu", type = "toggle", name = L.TELEPORTS_MENU, desc = L.TELEPORTS_MENU_DESC, new = true },
	{ key = "portals", type = "toggle", name = L.TELEPORTS_PORTALS, desc = L.TELEPORTS_PORTALS_DESC, parent = "menu", new = true },
	{ key = "cooldowns", type = "toggle", name = L.TELEPORTS_COOLDOWNS, desc = L.TELEPORTS_COOLDOWNS_DESC, parent = "menu", new = true },
}
