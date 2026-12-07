-- Taxi-node discovery is character-specific. Callers supply a cache for the lifetime of their view.
local _, ns = ...
local Flights = { atlas = { A = "taxinode_alliance", H = "taxinode_horde", N = "taxinode_neutral" } }
ns.MapFlightPoints = Flights

local colors = { [false] = { 0.3, 1, 0.3 }, [true] = { 1, 0.27, 0.27 } }

local function TaxiMapStatus(mapID, byMap)
	local status = byMap[mapID]
	if status then return status end
	local info = C_Map.GetMapInfo(mapID)
	local parent = type(info) == "table" and not ns.Secret(info) and ns.Number(info.parentMapID) or 0
	status = { parent = parent, nodes = {} }
	byMap[mapID] = status
	local list = C_TaxiMap.GetTaxiNodesForMap(mapID)
	if type(list) == "table" and not ns.Secret(list) then
		for _, node in ipairs(list) do
			if type(node) == "table" and not ns.Secret(node) then
				local id, undiscovered = ns.Number(node.nodeID), node.isUndiscovered
				if id and type(undiscovered) == "boolean" and not ns.Secret(undiscovered) then
					status.nodes[id] = undiscovered
				end
			end
		end
	end
	return status
end

function Flights.Color(nodeID, mapID, sourceMapID, byMap)
	if not (nodeID and byMap and C_TaxiMap and type(C_TaxiMap.GetTaxiNodesForMap) == "function") then return end
	local undiscovered = TaxiMapStatus(mapID, byMap).nodes[nodeID]
	-- City and zone maps can omit nodes that are listed on their parent map.
	while undiscovered == nil and sourceMapID > 0 do
		local status = TaxiMapStatus(sourceMapID, byMap)
		undiscovered = status.nodes[nodeID]
		sourceMapID = status.parent
	end
	return colors[undiscovered]
end
