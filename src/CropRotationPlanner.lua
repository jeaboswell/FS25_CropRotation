local CropRotationPlanner = {}
local CropRotationPlanner_mt = Class(CropRotationPlanner, AbstractManager)

source(g_currentModDirectory.."src/events/SyncCropRotationPlannerEvent.lua")

function CropRotationPlanner.new(customMt)
	local self = CropRotationPlanner:superClass().new(customMt or CropRotationPlanner_mt)

    -- Always a gap free array, so #self.cropRotations stays valid for the network stream.
    self.cropRotations = {}
    self.nextCropRotationIndex = 1

	return self
end

function CropRotationPlanner:getIsServer()
    return g_currentMission == nil or g_currentMission:getIsServer()
end

function CropRotationPlanner:createDefaultRotation()
    return {
        state = g_cropRotation.FALLOW_STATE,
        yieldValue = 100,
        catchCropState = g_cropRotation.NO_CATCH_CROP_STATE
    }
end

------------------------------------------------------------------------------------
-- state access
------------------------------------------------------------------------------------

function CropRotationPlanner:getCropRotationsAsList()
    local cropRotations = {}

    for _, cropRotation in pairs(self.cropRotations) do
        table.insert(cropRotations, cropRotation)
    end

    return cropRotations
end

function CropRotationPlanner:getCropRotationWithIndex(index)
    for _, cropRotation in pairs(self.cropRotations) do
        if cropRotation.index == index then
            return cropRotation
        end
    end

    return nil
end

function CropRotationPlanner:getIndexForCropRotation(cropRotation)
    return self:getListIndexForIndex(cropRotation.index)
end

function CropRotationPlanner:getListIndexForIndex(index)
    for listIndex, currentCropRotation in pairs(self.cropRotations) do
        if currentCropRotation.index == index then
            return listIndex
        end
    end

    return nil
end

------------------------------------------------------------------------------------
-- applying state (runs on the server for its own actions and on every client for
-- the events broadcast by the server). Each of these notifies the planner GUI.
------------------------------------------------------------------------------------

local function normalizeRotations(rotations)
    for _, rotation in pairs(rotations or {}) do
        rotation.yieldValue = rotation.yieldValue or 100
    end

    return rotations
end

function CropRotationPlanner:notifyChanged()
    g_messageCenter:publish(MessageType.CROP_ROTATIONS_CHANGED)
end

function CropRotationPlanner:setCropRotations(cropRotations, nextCropRotationIndex)
    self.cropRotations = {}

    for _, cropRotation in pairs(cropRotations or {}) do
        normalizeRotations(cropRotation.rotations)
        table.insert(self.cropRotations, cropRotation)
    end

    self.nextCropRotationIndex = nextCropRotationIndex or (#self.cropRotations + 1)

    for _, cropRotation in ipairs(self.cropRotations) do
        if cropRotation.index >= self.nextCropRotationIndex then
            self.nextCropRotationIndex = cropRotation.index + 1
        end
    end

    self:notifyChanged()
end

function CropRotationPlanner:applyAddCropRotation(farmId, name, rotations, index)
    local entry = {
        farmId = farmId,
        name = name,
        rotations = normalizeRotations(rotations),
        index = index
    }

    local listIndex = self:getListIndexForIndex(index)
    if listIndex ~= nil then
        -- Should not happen, but never let a duplicate index into the list.
        self.cropRotations[listIndex] = entry
    else
        table.insert(self.cropRotations, entry)
    end

    if index >= self.nextCropRotationIndex then
        self.nextCropRotationIndex = index + 1
    end

    self:notifyChanged()

    return entry
end

function CropRotationPlanner:applyUpdateCropRotation(farmId, name, rotations, index)
    local entry = self:getCropRotationWithIndex(index)

    if entry == nil then
        -- Unknown entry: adopt it instead of dropping it, so nobody drifts out of sync.
        return self:applyAddCropRotation(farmId, name, rotations, index)
    end

    entry.farmId = farmId
    entry.name = name
    entry.rotations = normalizeRotations(rotations)

    self:notifyChanged()

    return entry
end

function CropRotationPlanner:applyRemoveCropRotation(index)
    local listIndex = self:getListIndexForIndex(index)

    if listIndex == nil then
        return
    end

    table.remove(self.cropRotations, listIndex)
    self:notifyChanged()
end

------------------------------------------------------------------------------------
-- actions triggered by the planner GUI
------------------------------------------------------------------------------------

function CropRotationPlanner:addCropRotation(name, farmId)
    local rotations = { self:createDefaultRotation() }

    if self:getIsServer() then
        local entry = self:applyAddCropRotation(farmId, name, rotations, self.nextCropRotationIndex)
        CropRotationEntryEvent.broadcastFromServer(CropRotationEntryEvent.ADD, entry)
    else
        -- The server owns nextCropRotationIndex and mirrors the created entry back to us.
        CropRotationEntryEvent.new(CropRotationEntryEvent.ADD, farmId, name, rotations, 0):sendToServer()
    end
end

function CropRotationPlanner:removeCropRotation(cropRotation)
    if self:getIsServer() then
        self:applyRemoveCropRotation(cropRotation.index)
        CropRotationEntryEvent.broadcastFromServer(CropRotationEntryEvent.DELETE, cropRotation)
    else
        CropRotationEntryEvent.newFromEntry(CropRotationEntryEvent.DELETE, cropRotation):sendToServer()
    end
end

-- The GUI edits the entry in place first, this only distributes the result.
function CropRotationPlanner:sendUpdatedCropRotation(cropRotation)
    if self:getIsServer() then
        CropRotationEntryEvent.broadcastFromServer(CropRotationEntryEvent.UPDATE, cropRotation)
    else
        CropRotationEntryEvent.newFromEntry(CropRotationEntryEvent.UPDATE, cropRotation):sendToServer()
    end
end

function CropRotationPlanner:addCropRotationSelection(cropRotation)
    table.insert(cropRotation.rotations, self:createDefaultRotation())
    self:sendUpdatedCropRotation(cropRotation)
end

function CropRotationPlanner:removeCropRotationSelection(cropRotation)
    table.remove(cropRotation.rotations, #cropRotation.rotations)
    self:sendUpdatedCropRotation(cropRotation)
end

function CropRotationPlanner:updateCropSelection(cropRotation, rotationIndex, cropIndex)
    cropRotation.rotations[rotationIndex].state = cropIndex
    self:sendUpdatedCropRotation(cropRotation)
end

function CropRotationPlanner:updateCatchCropSelection(cropRotation, rotationIndex, catchCropIndex)
    cropRotation.rotations[rotationIndex].catchCropState = catchCropIndex
    self:sendUpdatedCropRotation(cropRotation)
end

------------------------------------------------------------------------------------
-- networking
------------------------------------------------------------------------------------

-- Server side: a client asked for a change. Apply it, then mirror the authoritative
-- result to every client so all open planner GUIs refresh immediately.
function CropRotationPlanner:onEntryRequestReceived(event, connection)
    if event.action == CropRotationEntryEvent.ADD then
        local entry = self:applyAddCropRotation(event.farmId, event.name, event.rotations, self.nextCropRotationIndex)
        CropRotationEntryEvent.broadcastFromServer(CropRotationEntryEvent.ADD, entry)
    elseif event.action == CropRotationEntryEvent.UPDATE then
        local entry = self:applyUpdateCropRotation(event.farmId, event.name, event.rotations, event.index)
        -- The requesting client already applied the edit locally.
        CropRotationEntryEvent.broadcastFromServer(CropRotationEntryEvent.UPDATE, entry, connection)
    elseif event.action == CropRotationEntryEvent.DELETE then
        self:applyRemoveCropRotation(event.index)
        CropRotationEntryEvent.broadcastFromServer(CropRotationEntryEvent.DELETE, event)
    end
end

-- Client side: the server told us what the current state is.
function CropRotationPlanner:onEntryBroadcastReceived(event)
    if event.action == CropRotationEntryEvent.ADD then
        self:applyAddCropRotation(event.farmId, event.name, event.rotations, event.index)
    elseif event.action == CropRotationEntryEvent.UPDATE then
        self:applyUpdateCropRotation(event.farmId, event.name, event.rotations, event.index)
    elseif event.action == CropRotationEntryEvent.DELETE then
        self:applyRemoveCropRotation(event.index)
    end
end

function CropRotationPlanner:sendInitialClientState(connection)
    connection:sendEvent(SyncCropRotationPlannerEvent.new())
end

FSBaseMission.sendInitialClientState = Utils.appendedFunction(FSBaseMission.sendInitialClientState, function(_, connection, user, farm)
	g_cropRotationPlanner:sendInitialClientState(connection)
end)

------------------------------------------------------------------------------------
-- savegame (unchanged format)
------------------------------------------------------------------------------------

function CropRotationPlanner:saveToXMLFile(missionInfo)
    local savegameDirectory = g_currentMission.missionInfo.savegameDirectory

    if savegameDirectory ~= nil then
        local saveGamePath = savegameDirectory.."/cropRotationPlanner.xml"
        local key = "cropRotations"
        local xmlFile = XMLFile.create("cropRotations", saveGamePath, key)
        xmlFile:setInt(key.."#nextCropRotationIndex", self.nextCropRotationIndex)

        if xmlFile ~= nil then
            local cropRotationIndex = 0
            for _, cropRotation in pairs(self.cropRotations) do
                local cropRotationKey = string.format(key..".cropRotation(%d)", cropRotationIndex)
                xmlFile:setInt(cropRotationKey.."#farmId", cropRotation.farmId)
                xmlFile:setString(cropRotationKey.."#name", cropRotation.name)
                xmlFile:setInt(cropRotationKey.."#index", cropRotation.index)

                for rotationIndex, rotation in pairs(cropRotation.rotations) do
                    local rotationKey = string.format(cropRotationKey..".rotation(%d)", rotationIndex - 1)
                    xmlFile:setInt(rotationKey.."#state", rotation.state)
                    xmlFile:setInt(rotationKey.."#catchCropState", rotation.catchCropState)
                end
                cropRotationIndex = cropRotationIndex + 1
            end

            xmlFile:save()
            xmlFile:delete()
        end
    end
end

FSCareerMissionInfo.saveToXMLFile = Utils.appendedFunction(FSCareerMissionInfo.saveToXMLFile, function(missionInfo)
	g_cropRotationPlanner:saveToXMLFile(missionInfo)
end)

function CropRotationPlanner:loadFromXMLFile()
    local savegameDirectory = g_currentMission.missionInfo.savegameDirectory

    if savegameDirectory ~= nil then
        local filename = savegameDirectory.."/cropRotationPlanner.xml"
        local key = "cropRotations"
        local xmlFile = XMLFile.loadIfExists("cropRotations", filename, key)

        if xmlFile ~= nil then
            local nextCropRotationIndex = xmlFile:getInt(key.."#nextCropRotationIndex")
            local cropRotationIndex = 0
            while true do
                local cropRotationKey = string.format(key..".cropRotation(%d)", cropRotationIndex)

                if not xmlFile:hasProperty(cropRotationKey) then
                    break
                end

                local farmId = xmlFile:getInt(cropRotationKey.."#farmId")
                local name = xmlFile:getString(cropRotationKey.."#name")
                local index = xmlFile:getInt(cropRotationKey.."#index")

                local rotationIndex = 0
                local rotations = {}

                while true do
                    local rotationKey = string.format(cropRotationKey..".rotation(%d)", rotationIndex)

                    if not xmlFile:hasProperty(rotationKey) then
                        break
                    end

                    local rotation = {
                        state = xmlFile:getInt(rotationKey.."#state"),
                        catchCropState = xmlFile:getInt(rotationKey.."#catchCropState"),
                        yieldValue = 100
                    }
                    table.insert(rotations, rotation)

                    rotationIndex = rotationIndex + 1
                end

                local cropRotation = {
                    farmId = farmId,
                    name = name,
                    rotations = rotations,
                    index = index or #self.cropRotations + 1
                }
                table.insert(self.cropRotations, cropRotation)
                cropRotationIndex = cropRotationIndex + 1
            end

            self.nextCropRotationIndex = nextCropRotationIndex or #self.cropRotations + 1

            -- Savegames written before the index was stored, or hand edited files, must not
            -- hand out an index that is already taken.
            for _, cropRotation in ipairs(self.cropRotations) do
                if cropRotation.index >= self.nextCropRotationIndex then
                    self.nextCropRotationIndex = cropRotation.index + 1
                end
            end

            xmlFile:delete()
        end
    end
end

Mission00.loadItemsFinished = Utils.appendedFunction(Mission00.loadItemsFinished, function()
	g_cropRotationPlanner:loadFromXMLFile()
end)

g_cropRotationPlanner = CropRotationPlanner.new()
