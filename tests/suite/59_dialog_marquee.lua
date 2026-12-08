-- Trainer columns without price wrapping and native BOUNCE marquee for overflowing labels.
(function()
	local dialog, private = ns:GetModule("Dialog"), ns.DialogPrivate

	-- Pure marquee calculation
	local s0, d0 = dialog.MarqueeSpec(180, 220)
	assert(s0 == 0 and d0 == 0, "short label does not scroll")
	local sEq, dEq = dialog.MarqueeSpec(220, 220)
	assert(sEq == 0 and dEq == 0, "exact fit does not scroll")
	local sNil, dNil = dialog.MarqueeSpec(nil, 220)
	assert(sNil == 0 and dNil == 0, "missing width does not scroll")
	local sSmall, dSmall = dialog.MarqueeSpec(236, 220)
	assert(sSmall == 20 and dSmall == 1.0, "small overflow uses minimum duration: " .. tostring(sSmall) .. "," .. tostring(dSmall))
	local sLong, dLong = dialog.MarqueeSpec(360, 200)
	assert(sLong == 164 and math.abs(dLong - 164 / 28) < 0.001, "long overflow scales duration linearly")

	local globals = { "GetNumTrainerServices", "GetTrainerServiceInfo", "GetTrainerServiceCost",
		"GetTrainerServiceItemLink", "GetTrainerGreetingText", "GetMoney", "GetMoneyString",
		"UnitLevel", "InCombatLockdown", "C_GossipInfo", "issecretvalue" }
	local saved = {}
	for _, name in ipairs(globals) do saved[name] = rawget(_G, name) end
	local savedDb = { dialog.db.enabled, dialog.db.trainer, dialog.showLocked, ns.RecipeUpgradeState }

	dialog.db.enabled, dialog.db.trainer, dialog.showLocked = true, true, true
	ns.RecipeUpgradeState = nil
	InCombatLockdown = function() return false end
	UnitLevel = function() return 10 end
	GetMoney = function() return 5000 end
	GetMoneyString = function(copper)
		if copper == 3060 then return "30 |TSilver:14:14|t 60 |TCopper:14:14|t" end
		return tostring(copper) .. "c"
	end
	GetTrainerGreetingText = function() return "" end
	GetTrainerServiceItemLink = function() return nil end
	local services = {
		{ "Totem des Frostwiderstands", "available", 135866, 10, "Rang 1", 3060 },
		{ "Welle der Heilung", "available", 136052, 10, "Rang 5", 3060 },
		{ "Teurer Zauber", "available", 136052, 10, "", 9000 },
		{ "Kettenheilung", "unavailable", 136042, 20, "Rang 1", 8000 },
	}
	GetNumTrainerServices = function() return #services end
	GetTrainerServiceInfo = function(i)
		local s = services[i]
		return s[1], s[2], s[3], s[4], s[5]
	end
	GetTrainerServiceCost = function(i) return services[i][6] end

	-- TrainerView separates label and price into columns so money never wraps.
	local view = dialog.TrainerView()
	local block
	for _, entry in ipairs(view.blocks) do
		if entry.rows then block = entry end
	end
	assert(block and block.columns, "trainer list renders in columns")
	assert(block.rows[1].text == "Totem des Frostwiderstands (Rang 1)", "label holds spell name and rank only")
	assert(block.rows[1].price == "30 |TSilver:14:14|t 60 |TCopper:14:14|t", "price stands in its own column")
	assert(block.rows[3].price == "|cffff40409000c|r", "unaffordable available spell price is red")
	assert(block.rows[4].text:find("Kettenheilung (Rang 1)", 1, true) and block.rows[4].text:find("20", 1, true),
		"locked spell keeps level requirement in label")
	assert(block.rows[4].price == "8000c", "locked spell price stays plain for dim colouring")

	-- Instrument FontString width, clipping and AnimationGroup on pooled rows.
	dialog:OnConversation("TRAINER_SHOW")
	local bubble = private.bubble
	local rows = bubble.pools.row
	assert(rows[1] and rows[2], "trainer rows created")
	local widths = {
		["Totem des Frostwiderstands (Rang 1)"] = 260,
		["Welle der Heilung (Rang 5)"] = 140,
		["Teurer Zauber"] = 100,
		["Kettenheilung (Rang 1)   " .. ns.L.DIALOG_TRAIN_LEVEL:format(20)] = 250,
		["30 |TSilver:14:14|t 60 |TCopper:14:14|t"] = 70,
		["|cffff40409000c|r"] = 50,
		["8000c"] = 45,
	}
	local animLog = {}
	local function InstrumentRow(row)
		local function HookFS(fs)
			fs.SetText = function(self, txt) self._text = txt end
			fs.SetWidth = function(self, w) self._w = w end
			fs.SetParent = function(self, p) self._parent = p end
			fs.GetUnboundedStringWidth = function(self) return widths[self._text] or 60 end
			fs.GetStringWidth = function(self) return widths[self._text] or 60 end
		end
		HookFS(row.Text)
		HookFS(row.Price)
		row.TextClip.SetClipsChildren = function(self, on) self._clips = on end
		row.TextClip._clips = true
		row.Text.CreateAnimationGroup = function()
			local group = { plays = 0, stops = 0, playing = false }
			function group:SetLooping(mode) self.loop = mode end
			function group:CreateAnimation(kind)
				local anim = { kind = kind }
				function anim:SetOffset(x, y) self.ox, self.oy = x, y end
				function anim:SetDuration(d) self.duration = d end
				function anim:SetStartDelay(d) self.startDelay = d end
				function anim:SetEndDelay(d) self.endDelay = d end
				function anim:SetSmoothing(s) self.smoothing = s end
				self.anim = anim
				return anim
			end
			function group:Play() self.plays = self.plays + 1 self.playing = true end
			function group:Stop() self.stops = self.stops + 1 self.playing = false end
			function group:IsPlaying() return self.playing end
			animLog[row] = group
			return group
		end
		-- Reset any pre-existing marquee from the initial uninstrumented render.
		row.Marquee, row.MarqueeMove, row.marqueeShift, row.marqueeText = false, false, false, false
	end
	for i = 1, 4 do InstrumentRow(rows[i]) end

	dialog.Rerender()
	-- Available width: 340 - (18 + 4 + 16 + 4) - (70 + 8) = 220
	assert(rows[1].TextClip:IsShown() and rows[1].TextClip._clips, "overflowing row renders inside clipped viewport")
	assert(rows[1].Text._parent == rows[1].TextClip and rows[1].Text._w == 0, "overflowing label is unbounded inside clip")
	local g1 = animLog[rows[1]]
	assert(g1 and g1.loop == "BOUNCE" and g1.playing and g1.plays == 1, "overflowing row plays BOUNCE marquee")
	assert(g1.anim.kind == "Translation" and g1.anim.ox == -44 and g1.anim.oy == 0,
		"marquee translates left by overflow + tail: " .. tostring(g1.anim.ox))
	assert(g1.anim.startDelay == 0.8 and g1.anim.endDelay == 0.8 and g1.anim.smoothing == "IN_OUT",
		"marquee pauses cleanly at both ends")
	assert(rows[2].Marquee == false and animLog[rows[2]] == nil, "fitting row allocates no animation group")
	assert(rows[2].Text._w == 220, "fitting row keeps bounded width")
	assert(rows[1]:GetHeight() == rows[2]:GetHeight(), "all trainer rows share one single-line height")

	-- Rerendering with unchanged text/shift keeps the marquee running without restart.
	dialog.Rerender()
	assert(g1.plays == 1 and g1.playing, "unchanged rerender does not restart playing marquee")

	-- Temporary hide (e.g. nameplate lost) pauses marquee; showing resumes it.
	if bubble.scripts and bubble.scripts.OnHide then
		bubble.scripts.OnHide(bubble)
		assert(not g1.playing, "hiding bubble pauses marquee")
		bubble.scripts.OnShow(bubble)
		assert(g1.playing and g1.plays == 2, "showing bubble resumes marquee")
	end

	-- Switching to a plain gossip list stops the marquee and restores row.Text parent to row.
	C_GossipInfo = {
		GetText = function() return "" end,
		GetActiveQuests = function() return {} end,
		GetAvailableQuests = function() return {} end,
		GetOptions = function() return { { name = "Hallo", icon = 1, orderIndex = 0 } } end,
	}
	dialog:OnConversation("GOSSIP_SHOW")
	assert(not g1.playing and not rows[1].marqueeShift, "plain list stops column marquee")
	assert(not rows[1].TextClip:IsShown() and rows[1].Text._parent == rows[1], "plain row re-parents text back to row")

	-- Closing the bubble stops active marquees cleanly.
	dialog:OnConversation("TRAINER_SHOW")
	assert(g1.playing, "trainer marquee restarts when reopened")
	private.Hide()
	assert(not g1.playing and not rows[1].marqueeShift, "hiding dialog clears and stops marquees")

	-- Secret width values never error and degrade safely without marquee.
	local secret = {}
	issecretvalue = function(v) return v == secret end
	rows[1].Text.GetUnboundedStringWidth = function() return secret end
	rows[1].Text.GetStringWidth = function() return secret end
	dialog:OnConversation("TRAINER_SHOW")
	assert(not g1.playing and rows[1].Text._w == 220, "secret text width falls back safely without scrolling")
	private.Hide()

	-- Restore instrumented methods and globals.
	for i = 1, 4 do
		rows[i].Text.SetText, rows[i].Text.SetWidth, rows[i].Text.SetParent = nil, nil, nil
		rows[i].Text.GetUnboundedStringWidth, rows[i].Text.GetStringWidth, rows[i].Text.CreateAnimationGroup = nil, nil, nil
		rows[i].Price.SetText, rows[i].Price.SetWidth, rows[i].Price.SetParent = nil, nil, nil
		rows[i].Price.GetUnboundedStringWidth, rows[i].Price.GetStringWidth = nil, nil
		rows[i].TextClip.SetClipsChildren = nil
		rows[i].Marquee, rows[i].MarqueeMove = false, nil
	end
	dialog.db.enabled, dialog.db.trainer, dialog.showLocked, ns.RecipeUpgradeState = unpack(savedDb, 1, 4)
	for _, name in ipairs(globals) do _G[name] = saved[name] end
	print("dialog marquee OK")
end)()
