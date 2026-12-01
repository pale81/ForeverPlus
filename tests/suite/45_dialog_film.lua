-- Dialog: a talk as in a film (option "profile"): bars, the camera close to the NPC, a plain list of words.
(function()
	local film = ns.DialogPrivate.Film
	assert(film.BarHeight(768) == 77 and film.ListBottom(768) > 77, "a tenth of the screen per bar, the list above it")
	assert(film.BarStep(80, 0) == 0 and film.BarStep(80, 0.5) == 80 and film.BarStep(80, 9) == 80,
		"the bars close in from nothing to their height")
	local half = film.BarStep(80, 0.25)
	assert(half > 30 and half < 50, "halfway in time the bars are about halfway in")
	local savedQuality = C_Item.GetItemQualityColor
	C_Item.GetItemQualityColor = function() return 0, 1, 0, "ff1eff00" end
	local chosen
	local items = film.ItemRows({
		{ name = "Stiefel", icon = 1, quality = 2, choice = 1, link = "[Stiefel]" },
		{ link = "|cff|Hitem:2|h[Gürtel]|h|r", icon = 2, count = 3, choice = 2 },
	}, true, 2, function(choice) chosen = choice end, function(link) return link == "[Stiefel]" end)
	assert(items[1].text:find("|cff1eff00Stiefel|r", 1, true) and items[1].text:find("greenarrow", 1, true)
		and items[1].text:find("|T1:16:16:0:0:64:64:5:59:5:59|t", 1, true),
		"an item is a line: icon without its painted border, name in its quality colour, an arrow for an upgrade")
	assert(items[2].text:find("Gürtel", 1, true) and items[2].text:find("3", 1, true) and items[2].picked
		and not items[1].picked, "the name from the link, the count, the chosen reward ticked")
	items[1].action()
	assert(chosen == 1, "a reward to choose is a row that chooses it")
	items = film.ItemRows({ { name = "Stiefel", choice = 1 } }, false, nil, print)
	assert(items[1].action == nil and not items[1].picked, "a reward that is only received is a plain line")
	C_Item.GetItemQualityColor = savedQuality
	assert(film.RowAlpha(1, 0) == 0 and film.RowAlpha(1, 0.3) == 1 and film.RowAlpha(3, 0.14) == 0
		and film.RowAlpha(3, 0.29) > 0, "the rows come in one after another")
	assert(#film.SoundValues() >= 3, "at least three sounds to choose from")
	local savedKit, savedPlay = SOUNDKIT, PlaySound
	local played = {}
	SOUNDKIT = { IG_QUEST_LOG_OPEN = 844 }
	PlaySound = function(kit) played[#played + 1] = kit end
	assert(film.PlaySound("questlog") and played[1] == 844, "the chosen sound plays")
	assert(not film.PlaySound("table") and #played == 1, "a sound the game lacks stays silent")
	local rows = film.ButtonRows({ { text = "Annehmen", action = print, enabled = false }, { text = "Lebt wohl", action = print } })
	assert(rows[1].dim and rows[1].action == nil and rows[2].action == print and not rows[2].dim,
		"a button that cannot be used is a dim row without action")

	local camera = ns:GetModule("Camera")
	assert(camera.Pick({ dialogFilm = true, dialogBubble = true }, { bubble = true }).key == "dialogFilm",
		"the film's camera outranks the bubble's")
	assert(camera.Pick({ dialogFilm = true }, { bubble = false }).key ~= "dialogFilm", "the bubble camera option governs it")
	local filmShot = camera.Pick({ dialogFilm = true }, { bubble = true })
	local savedFilmZoom = camera.db.filmZoom
	camera.db.filmZoom = false
	assert(camera.ZoomFor(filmShot) == 4.5, "the film's own distance until the player zooms in a film")
	camera.RememberFilmZoom(camera.db, camera.Pick({ dialogBubble = true }, { bubble = true }), 12)
	assert(camera.db.filmZoom == false, "zooming in another shot is not remembered")
	camera.RememberFilmZoom(camera.db, filmShot, 9)
	assert(camera.db.filmZoom == 9 and camera.ZoomFor(filmShot) == 9, "the distance zoomed to in a film is the film's")
	camera.db.filmZoom = savedFilmZoom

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
	rawset(ForeverPlusDialogBubble, "FilmRows", false)
	rawset(ForeverPlusDialogBubble, "filmRowsKey", false)
	Minimap:Show()
	dialog.db.filmSound, dialog.db.filmSoundChoice = true, "questlog"
	dialog.db.enabled, dialog.db.cinematic, dialog.db.profile = true, false, true
	dialog:Apply()
	dialog:OnConversation("GOSSIP_SHOW")
	local frame = ForeverPlusDialogBubble
	local bars = frame.FilmBars
	assert(style == "none", "the film switches the reader to voice only")
	assert(UIParent:GetAlpha() == 0, "the interface fades out for the film")
	assert(not Minimap:IsShown(), "the minimap goes too: the game draws its arrow and dots past any alpha")
	assert(#played == 2 and played[2] == 844, "the bars close in with the chosen sound")
	local firstRow = frame.pools.row[1]
	assert(firstRow:GetAlpha() == 0, "the rows of a new step start invisible")
	frame.FilmRows:GetScript("OnUpdate")(frame.FilmRows, 1)
	assert(firstRow:GetAlpha() == 1 and frame.pools.row[2]:GetAlpha() == 1, "and come in")
	dialog.Rerender()
	assert(firstRow:GetAlpha() == 1, "the same step drawn again does not come in again")
	ns.DialogPrivate.Film.ShowUI()
	assert(UIParent:GetAlpha() == 1 and Minimap:IsShown(), "and comes back at once (combat)")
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
	SOUNDKIT, PlaySound = savedKit, savedPlay
	print("dialog film OK")
end)()
