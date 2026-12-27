-- Learns from your own disenchants what items really give: notes the item and what
-- was looted, for Outcomes.lua to correct the table with. Works anywhere, not
-- only at the auction house. /amde lists what was learned.
--
-- The game doesn't say which item a Disenchant was cast on. The loot usually names
-- it as its source; if not, it is the one item gone from the bags since the cast.

local _, ns = ...

local DISENCHANT = AuctionMagic_DISENCHANT_SPELL   -- from Cast.lua
local LOOT_WAIT = 5       -- seconds from the cast to its loot
local BAG_WAIT = 30       -- seconds from the loot to the item leaving the bags

local before = {}         -- green to epic items in the bags at the cast: link, by GUID
local cast = nil          -- the disenchant under way: { time, loot = { [itemID] = count } }

-- some values are hidden from addons, and can't even be compared
local function Hidden(value)
    return issecretvalue ~= nil and issecretvalue(value)
end

local function BagItems()
    local items = {}
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local place = ItemLocation:CreateFromBagAndSlot(bag, slot)
            if info and info.hyperlink and (info.quality or 0) >= 2 and C_Item.DoesItemExist(place) then
                local guid = C_Item.GetItemGUID(place)
                if guid then items[guid] = info.hyperlink end
            end
        end
    end
    return items
end

local function Finish(link)
    local loot = cast.loot
    cast = nil
    ns.Disenchant.Learn(link, loot)
end

-- the item disenchanted is the one that is gone; not sure if several are
local function FindGone()
    if not (cast and cast.loot) then return end
    if GetTime() - cast.time > BAG_WAIT then cast = nil return end
    local now, gone, count = BagItems(), nil, 0
    for guid, link in pairs(before) do
        if not now[guid] then gone, count = link, count + 1 end
    end
    if count == 1 then Finish(gone) elseif count > 1 then cast = nil end
end

local function ReadLoot()
    if not cast or cast.loot then return end
    if GetTime() - cast.time > LOOT_WAIT then cast = nil return end
    local loot, link = {}, nil
    for slot = 1, GetNumLootItems() do
        local itemID = ns.ToItemID(GetLootSlotLink(slot))
        local count = select(3, GetLootSlotInfo(slot))
        local source = GetLootSourceInfo and GetLootSourceInfo(slot)
        if Hidden(source) then source = nil end
        if Hidden(count) or Hidden(itemID) then cast = nil return end
        if type(source) == "string" then
            if before[source] then
                link = before[source]
            elseif source:find("^Creature") or source:find("^Vehicle") or source:find("^GameObject") then
                return                       -- a corpse or a chest, not the disenchant
            end
        end
        if itemID and count and count > 0 then loot[itemID] = (loot[itemID] or 0) + count end
    end
    if not next(loot) then return end        -- not there yet: the next event has it
    cast.loot = loot
    if link then Finish(link) else FindGone() end
end

local events = CreateFrame("Frame")
for _, event in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED" }) do
    events:RegisterUnitEvent(event, "player")
end
for _, event in ipairs({ "LOOT_READY", "LOOT_OPENED", "BAG_UPDATE_DELAYED" }) do
    events:RegisterEvent(event)
end
events:SetScript("OnEvent", function(_, event, _, arg2, arg3, arg4)
    if event == "BAG_UPDATE_DELAYED" then return FindGone() end
    if event == "LOOT_READY" or event == "LOOT_OPENED" then return ReadLoot() end
    local spellID = arg3                     -- unit, castGUID, spellID
    if event == "UNIT_SPELLCAST_SENT" then spellID = arg4 end   -- unit, target, castGUID, spellID
    if Hidden(spellID) then return end
    if spellID ~= DISENCHANT then return end
    if event == "UNIT_SPELLCAST_SENT" then
        FindGone()                           -- the one before, if still open
        cast, before = nil, BagItems()
    else
        cast = { time = GetTime() }
    end
end)

SLASH_AUCTIONMAGICDE1 = "/amde"
SlashCmdList.AUCTIONMAGICDE = function() ns.Disenchant.PrintLearned() end
