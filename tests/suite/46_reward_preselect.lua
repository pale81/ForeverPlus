-- Quest rewards: the best upgrade by the rating is chosen already, without one the most valuable reward.
(function()
	local items = ns:GetModule("Items")
	local preferred = ns.PreferredQuestChoice
	local savedState, savedScores = upvalue(preferred, "LinkComparisonState"), upvalue(preferred, "CompareScores")
	local savedChoices, savedLink, savedItemInfo, savedInfo, savedItem =
		GetNumQuestChoices, GetQuestItemLink, C_Item.GetItemInfo, GetQuestItemInfo, Item
	local savedOption = items.db.rewardPreselect
	local states, gains, prices = {}, {}, {}
	local waited = 0
	GetNumQuestChoices = function() return #states end
	GetQuestItemLink = function(_, index) return "item:" .. index end
	GetQuestItemInfo = function() return "x", nil, 1 end
	C_Item.GetItemInfo = function(link)
		local price = prices[tonumber(link:match("%d+"))]
		return "x", link, 1, 1, 1, "x", "x", 1, "x", 1, price
	end
	Item = { CreateFromItemLink = function() return { ContinueOnItemLoad = function() waited = waited + 1 end } end }
	setuv(preferred, "LinkComparisonState", function(link) return states[tonumber(link:match("%d+"))] end)
	setuv(preferred, "CompareScores", function(link) return gains[tonumber(link:match("%d+"))], 0 end)
	items.db.rewardPreselect = true

	states, gains, prices = { "worse", true, true }, { 0, 5, 9 }, { 900, 100, 50 }
	assert(preferred() == 3, "the upgrade with the largest gain, not the most valuable item")
	states, prices = { "worse", false, "worse" }, { 100, 300, 200 }
	assert(preferred() == 2, "without an upgrade the most valuable reward")
	states = { true, nil, false }
	assert(preferred(print) == nil and waited == 1, "an item still loading: nothing yet, the data is waited for")
	states = { true }
	assert(preferred() == nil, "a single reward needs no choice")
	states, gains = { true, true }, { 1, 2 }
	items.db.rewardPreselect = false
	assert(preferred() == nil, "option off: nothing is chosen")

	items.db.rewardPreselect = savedOption
	setuv(preferred, "LinkComparisonState", savedState)
	setuv(preferred, "CompareScores", savedScores)
	GetNumQuestChoices, GetQuestItemLink, C_Item.GetItemInfo, GetQuestItemInfo, Item =
		savedChoices, savedLink, savedItemInfo, savedInfo, savedItem
	print("reward preselect OK")
end)()
