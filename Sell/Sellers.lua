-- Names the sellers in the prices of a material on the game's Sell tab, where the game only
-- says "2 Sellers": their first names, as many as fit, and how many more there are
-- ("Diana, Lessthe +2"). The game's own tooltip on them has the full names.

local _, ns = ...

-- nil if the name is hidden from addons, or not known yet
local function FirstName(owner)
    if ns.IsHidden(owner) or not owner or owner == "" then return nil end
    if owner == "player" then return AUCTION_HOUSE_SELLER_YOU or "You" end      -- the game's word for you
    return owner:match("^%S+")
end

-- `cell`: the game's, already filled with its own text, which stays if there is one seller
-- or a name is missing
local function ShowNames(cell, result, width)
    local owners = result and result.owners
    if not owners or #owners < 2 then return end
    local names = {}
    for i, owner in ipairs(owners) do
        names[i] = FirstName(owner)
        if not names[i] then return end
    end
    local total = math.max(result.totalNumberOfOwners or 0, #names)
    cell:SetWidth(width)                 -- the game sets it later, but the text's place for the mouse goes by it
    for shown = #names, 1, -1 do         -- fewer until they fit
        local text = table.concat(names, ", ", 1, shown)
        if shown < total then text = text .. " +" .. (total - shown) end
        cell:UpdateText(text)
        if cell.Text:GetUnboundedStringWidth() <= width then return end
    end
end

ns.OnAuctionHouseLoaded(function()
    local list = AuctionHouseFrame and AuctionHouseFrame.CommoditiesSellList
    local layout = list and list.tableBuilderLayoutFunction
    if not layout then return end        -- Step.lua warns
    list:SetTableBuilderLayout(function(tableBuilder)
        layout(tableBuilder)
        -- the sellers are the last column; it is made anew each time
        local columns = tableBuilder:GetColumns()
        local column = columns[#columns]
        local construct = column.ConstructCell
        function column:ConstructCell(row, result, ...)
            local cell = construct(self, row, result, ...)
            if cell.UpdateText then ShowNames(cell, result, self:GetCellWidth()) end
            return cell
        end
    end)
end)
