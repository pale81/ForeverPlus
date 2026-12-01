-- Dialog: a talk as in a film (option "profile"): bars, the camera close to the NPC, a plain list of words.
(function()
	local film = ns.DialogPrivate.Film
	assert(film.BarHeight(768) == 77 and film.ListBottom(768) > 77, "a tenth of the screen per bar, the list above it")
	assert(film.BarStep(80, 0) == 0 and film.BarStep(80, 0.5) == 80 and film.BarStep(80, 9) == 80,
		"the bars close in from nothing to their height")
	local half = film.BarStep(80, 0.25)
	assert(half > 30 and half < 50, "halfway in time the bars are about halfway in")
	local starts, perLine = film.ItemLineStarts(3, 34, 6, 340)
	assert(perLine == 8 and #starts == 1 and starts[1] == 113, "a short line of items stands in the middle")
	starts = film.ItemLineStarts(10, 34, 6, 340)
	assert(#starts == 2 and starts[1] == 13 and starts[2] == 133, "each line of items is centred on its own")
	local rows = film.ButtonRows({ { text = "Annehmen", action = print, enabled = false }, { text = "Lebt wohl", action = print } })
	assert(rows[1].dim and rows[1].action == nil and rows[2].action == print and not rows[2].dim,
		"a button that cannot be used is a dim row without action")

	local camera = ns:GetModule("Camera")
	assert(camera.Pick({ dialogFilm = true, dialogBubble = true }, { bubble = true }).key == "dialogFilm",
		"the film's camera outranks the bubble's")
	assert(camera.Pick({ dialogFilm = true }, { bubble = false }).key ~= "dialogFilm", "the bubble camera option governs it")

	local dialog = ns:GetModule("Dialog")
	local savedSpoken, savedCommand, savedCreate = _G.Spoken, SlashCmdList.SPOKEN, CreateFrame
	local savedGUID, savedExists, savedGossip, savedGoodbye = UnitGUID, UnitExists, C_GossipInfo, rawget(_G, "GOODBYE")
	GOODBYE = "Lebt wohl" -- a made-up value in the test frames, a text in the game
	local saved = { dialog.db.enabled, dialog.db.cinematic, dialog.db.profile }
	local wanderlust = ns:GetModule("Wanderlust")
	local wanderlustOn = wanderlust.db.enabled
	wanderlust.db.enabled = false
	UIParent:SetAlpha(1)
	local guid = "Creature-0-1-1-1-1-1"
	local style = "subtitle"
	local modelCreated
	_G.Spoken = {
		GetPlayerStyle = function() return style end,
		GetNowPlaying = function() return nil end,
		IsPlaying = function() return false end,
		RegisterCallback = function() end,
	}
	SlashCmdList.SPOKEN = function(command)
		style = command == "style voice" and "none" or "subtitle"
	end
	CreateFrame = function(kind, ...)
		if kind == "PlayerModel" or kind == "DressUpModel" or kind == "ModelScene" then
			modelCreated = true
		end
		return savedCreate(kind, ...)
	end
	UnitExists = function(unit) return unit == "npc" or unit == "target" end
	UnitGUID = function(unit) return UnitExists(unit) and guid or nil end
	C_GossipInfo = {
		GetText = function() return "Ein Text." end,
		GetOptions = function() return { { name = "Sichert den Pass", gossipOptionID = 17 } } end,
		GetActiveQuests = function() return {} end,
		GetAvailableQuests = function() return {} end,
		SelectOption = function() end,
	}
	-- The test frames make up any field read before it is set: no bars yet.
	rawset(ForeverPlusDialogBubble, "FilmBars", false)
	dialog.db.enabled, dialog.db.cinematic, dialog.db.profile = true, false, true
	dialog:Apply()
	dialog:OnConversation("GOSSIP_SHOW")
	local frame = ForeverPlusDialogBubble
	local bars = frame.FilmBars
	assert(style == "none", "the film switches the reader to voice only")
	assert(UIParent:GetAlpha() == 0, "the interface fades out for the film")
	ns.DialogPrivate.Film.ShowUI()
	assert(UIParent:GetAlpha() == 1, "and comes back at once (combat)")
	assert(dialog.FilmKind() == "GOSSIP_SHOW" and camera.State().dialogFilm, "the camera is told about the film")
	assert(bars and bars:IsShown() and not bars.Top:IsShown(), "the bars start closed")
	bars:GetScript("OnUpdate")(bars, 0.6)
	assert(bars.Top:IsShown() and bars.Bottom:IsShown(), "and close in")
	assert(not frame.Dark:IsShown() and not frame.Portrait:IsShown() and not modelCreated, "no bubble, no portrait, no model")
	local option, goodbye = frame.pools.row[1], frame.pools.row[2]
	assert(option:IsShown() and not option.ButtonBack:IsShown(), "the options are plain words")
	local buttons = ns.DialogPrivate.current.view.buttons
	assert(goodbye and goodbye:IsShown() and goodbye.action == buttons[#buttons].action and #frame.rowActions == 2,
		"goodbye is the last row of the list, with its own number")
	local subtitles = frame.Subtitles
	assert(subtitles:IsShown() and not subtitles.Back:IsShown() and frame.SubtitleShade:IsShown(),
		"words without a recording stand on a soft shadow, not in a box")
	local name = ns.DialogPrivate.current.view.name
	assert(not name or name == "" or not subtitles.text:find(name, 1, true), "the name stands only above the list")
	assert(frame.FilmShade:IsShown(), "the list stands on a soft shadow too")
	for _, button in pairs(frame.pools.button or {}) do
		assert(not button:IsShown(), "no buttons below the list")
	end

	dialog.db.profile = false
	dialog:Apply()
	assert(not frame.FilmShade:IsShown(), "switched off: no shadow under the list")
	assert(not bars:IsShown() and dialog.FilmKind() == nil and style == "subtitle", "switched off: no bars, the reader as before")
	assert(UIParent:GetAlpha() == 1, "the interface is back")

	-- Wanderlust hiding the interface itself (or without the bubble): the film leaves the interface to it.
	wanderlust.db.enabled = true
	local savedHiding, savedBubbles = wanderlust.IsHidingUI, wanderlust.db.showBubbles
	wanderlust.IsHidingUI = function() return true end
	film.HideUI(frame)
	assert(UIParent:GetAlpha() == 1, "Wanderlust's hidden interface is not touched")
	wanderlust.IsHidingUI, wanderlust.db.showBubbles = function() return false end, false
	film.HideUI(frame)
	assert(UIParent:GetAlpha() == 1, "Wanderlust that would hide the bubble keeps the interface")
	wanderlust.db.showBubbles = true
	film.HideUI(frame)
	assert(UIParent:GetAlpha() == 0, "Wanderlust waiting with the interface shown: the film hides it")
	film.ShowUI()
	wanderlust.IsHidingUI, wanderlust.db.showBubbles, wanderlust.db.enabled = savedHiding, savedBubbles, wanderlustOn

	dialog.db.enabled, dialog.db.cinematic, dialog.db.profile = unpack(saved)
	dialog:Apply()
	_G.Spoken, SlashCmdList.SPOKEN, CreateFrame = savedSpoken, savedCommand, savedCreate
	UnitGUID, UnitExists, C_GossipInfo, GOODBYE = savedGUID, savedExists, savedGossip, savedGoodbye
	print("dialog film OK")
end)()
