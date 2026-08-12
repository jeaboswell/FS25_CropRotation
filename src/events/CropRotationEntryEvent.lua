CropRotationEntryEvent = {
    ADD = 1,
    UPDATE = 2,
    DELETE = 3
}

local CropRotationEntryEvent_mt = Class(CropRotationEntryEvent, Event)
InitEventClass(CropRotationEntryEvent, "CropRotationEntryEvent")

function CropRotationEntryEvent.emptyNew()
    local self = Event.new(CropRotationEntryEvent_mt)

    return self
end

-- index is only meaningful for UPDATE/DELETE and for the server -> client broadcast.
-- A client requesting an ADD sends 0, the server assigns the authoritative index.
function CropRotationEntryEvent.new(action, farmId, name, rotations, index)
    local self = CropRotationEntryEvent.emptyNew()

    self.action = action
    self.farmId = farmId or 0
    self.name = name or ""
    self.rotations = rotations or {}
    self.index = index or 0

    return self
end

function CropRotationEntryEvent.newFromEntry(action, cropRotation)
    return CropRotationEntryEvent.new(action, cropRotation.farmId, cropRotation.name, cropRotation.rotations, cropRotation.index)
end

function CropRotationEntryEvent:readStream(streamId, connection)
    self.action = streamReadUInt8(streamId)
    self.farmId = streamReadInt32(streamId)
    self.index = streamReadInt32(streamId)
    self.name = streamReadString(streamId)

    self.rotations = {}
    local numRotations = streamReadInt32(streamId)

    for _ = 1, numRotations do
        table.insert(self.rotations, {
            state = streamReadInt32(streamId),
            catchCropState = streamReadInt32(streamId),
            yieldValue = 100
        })
    end

    self:run(connection)
end

function CropRotationEntryEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.action)
    streamWriteInt32(streamId, self.farmId)
    streamWriteInt32(streamId, self.index)
    streamWriteString(streamId, self.name or "")

    local rotations = self.rotations or {}
    streamWriteInt32(streamId, #rotations)

    for _, rotation in ipairs(rotations) do
        streamWriteInt32(streamId, rotation.state)
        streamWriteInt32(streamId, rotation.catchCropState)
    end
end

function CropRotationEntryEvent:run(connection)
    if g_currentMission:getIsServer() then
        -- Request coming from a client. The server applies it and then mirrors the
        -- authoritative result back to every client (including the requester).
        g_cropRotationPlanner:onEntryRequestReceived(self, connection)
    else
        g_cropRotationPlanner:onEntryBroadcastReceived(self)
    end
end

function CropRotationEntryEvent:sendToServer()
    if not g_currentMission:getIsServer() then
        g_client:getServerConnection():sendEvent(self)
    end
end

-- Server -> all clients. ignoreConnection may be used to skip the client that already
-- applied the change locally (edits), so its open list does not get rebuilt under the cursor.
function CropRotationEntryEvent.broadcastFromServer(action, cropRotation, ignoreConnection)
    if g_server == nil then
        return
    end

    g_server:broadcastEvent(CropRotationEntryEvent.newFromEntry(action, cropRotation), false, ignoreConnection)
end
