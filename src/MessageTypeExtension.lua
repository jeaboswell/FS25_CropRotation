-- Allocates a message type id that cannot collide with a base game message type.
-- The previous implementation counted the leaf entries of MessageType and used that count
-- directly, which produces an id that is already in use as soon as the base game ids are
-- numbered contiguously. Publishing on a colliding id runs foreign subscribers, and an error
-- raised in one of them aborts the whole publish, so the planner GUI never got its callback.
-- Only the client side ever publishes/subscribes this, the id is never serialized, so it does
-- not have to match between client and server.
local function getMaxValue(currentTable, currentMax, depth)
    if depth > 4 then
        return currentMax
    end

    for _, value in pairs(currentTable) do
        if type(value) == "table" then
            currentMax = getMaxValue(value, currentMax, depth + 1)
        elseif type(value) == "number" and value > currentMax then
            currentMax = value
        end
    end

    return currentMax
end

if MessageType.CROP_ROTATIONS_CHANGED == nil then
    MessageType.CROP_ROTATIONS_CHANGED = getMaxValue(MessageType, 0, 0) + 1
end
