-- Full state sync, sent by the server to a client while it is joining.
SyncCropRotationPlannerEvent = {}

local SyncCropRotationPlannerEvent_mt = Class(SyncCropRotationPlannerEvent, Event)
InitEventClass(SyncCropRotationPlannerEvent, "SyncCropRotationPlannerEvent")

function SyncCropRotationPlannerEvent.emptyNew()
    return Event.new(SyncCropRotationPlannerEvent_mt)
end

function SyncCropRotationPlannerEvent.new()
    return SyncCropRotationPlannerEvent.emptyNew()
end

function SyncCropRotationPlannerEvent:readStream(streamId, connection)
    local nextCropRotationIndex = streamReadInt32(streamId)
    local numCropRotations = streamReadInt32(streamId)
    local cropRotations = {}

    for _ = 1, numCropRotations do
        local cropRotation = {
            farmId = streamReadInt32(streamId),
            name = streamReadString(streamId),
            index = streamReadInt32(streamId),
            rotations = {}
        }

        local numRotations = streamReadInt32(streamId)

        for _ = 1, numRotations do
            table.insert(cropRotation.rotations, {
                state = streamReadInt32(streamId),
                catchCropState = streamReadInt32(streamId),
                yieldValue = 100
            })
        end

        table.insert(cropRotations, cropRotation)
    end

    -- This event only ever travels server -> client.
    if connection:getIsServer() then
        g_cropRotationPlanner:setCropRotations(cropRotations, nextCropRotationIndex)
    end
end

function SyncCropRotationPlannerEvent:writeStream(streamId, connection)
    local cropRotations = g_cropRotationPlanner:getCropRotationsAsList()

    streamWriteInt32(streamId, g_cropRotationPlanner.nextCropRotationIndex)
    streamWriteInt32(streamId, #cropRotations)

    for _, cropRotation in ipairs(cropRotations) do
        streamWriteInt32(streamId, cropRotation.farmId)
        streamWriteString(streamId, cropRotation.name or "")
        streamWriteInt32(streamId, cropRotation.index)

        local rotations = cropRotation.rotations or {}
        streamWriteInt32(streamId, #rotations)

        for _, rotation in ipairs(rotations) do
            streamWriteInt32(streamId, rotation.state)
            streamWriteInt32(streamId, rotation.catchCropState)
        end
    end
end
