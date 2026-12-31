-- Shared by every file of the addon: what a vendor pays for an item, and
-- small helpers. Each file gets the addon's private table as `ns`.
--
-- Some items carry a sell price in the client's data that the server refuses
-- ("Vendors don't buy this item."), and the client has no flag for them. Those
-- come from a built-in list plus any the addon learns when a sale is refused
-- (Learn.lua); for them no price is shown anywhere.

local addonName, ns = ...

-- known items whose client sell price vendors refuse
local KNOWN_UNSELLABLE = {
    [5530] = true, -- Blinding Powder (client lists 1s 25c)
}

-- saved per account; filled in when a vendor refuses an item. Always read it
-- through the global: the saved copy replaces this table when it loads.
AuctionMagicUnsellable = AuctionMagicUnsellable or {}

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, _, name)
    if name ~= addonName then return end
    AuctionMagicUnsellable = AuctionMagicUnsellable or {}
    self:UnregisterEvent("ADDON_LOADED")
end)

function ns.ToItemID(item)
    if type(item) == "number" then return item end
    if not item then return nil end
    return (C_Item.GetItemInfoInstant(item))
end

function ns.IsUnsellable(item)
    local itemID = ns.ToItemID(item)
    if not itemID then return false end
    return KNOWN_UNSELLABLE[itemID] or AuctionMagicUnsellable[itemID] or false
end

-- what a vendor pays: nil while the item isn't cached yet, 0 if vendors won't buy it
function ns.VendorPrice(item)
    local sellPrice = select(11, C_Item.GetItemInfo(item))
    if sellPrice == nil then return nil end
    if ns.IsUnsellable(item) then return 0 end
    return sellPrice
end

-- kept global for macros and other addons
AuctionMagic_IsUnsellable = ns.IsUnsellable
AuctionMagic_VendorPrice = ns.VendorPrice

---------------------------------------------------------------------------
-- helpers

-- Every price shown goes through here: the texts for its gold, silver and copper. From the
-- largest coin it has on all are there, even if 0 ("5s 0c"); nil for the larger ones.
-- `icon`: format of the coins' icons, if not the game's usual one.
local ICON = "|TInterface\\MoneyFrame\\UI-%sIcon:0:0:2:0|t"
local function CoinTexts(amount, icon)
    amount = math.floor(amount)
    local letters = GetCVarBool("colorblindMode")       -- as the game does
    local function Coin(number, name)
        return number .. (letters and name:sub(1, 1):lower() or (icon or ICON):format(name))
    end
    return amount >= 10000 and Coin(BreakUpLargeNumbers(math.floor(amount / 10000)), "Gold") or nil,
        amount >= 100 and Coin(math.floor(amount / 100) % 100, "Silver") or nil,
        Coin(amount % 100, "Copper")
end

-- A price as one text. `short`: for narrow places; from one gold on without the copper.
function ns.Money(amount, short)
    local gold, silver, copper = CoinTexts(amount)
    if gold then return gold .. " " .. silver .. (short and "" or " " .. copper) end
    return silver and silver .. " " .. copper or copper
end

-- A price in three texts, one per coin, so the coins line up from row to row.
-- `amount` nil: nothing. `sign`: before the first coin.
function ns.SetCoins(goldText, silverText, copperText, amount, sign, icon)
    local gold, silver, copper
    if amount then gold, silver, copper = CoinTexts(amount, icon) end
    sign = sign or ""
    goldText:SetText(gold and sign .. gold or "")
    silverText:SetText(silver and (gold and "" or sign) .. silver or "")
    copperText:SetText(copper and (silver and "" or sign) .. copper or "")
end

local unshown = { SetText = function() end }     -- takes the text of a coin there is no place for

-- How much cheaper a line of prices is than the one below it, in the texts ChangeLarge and
-- ChangeSmall of `frame`; nothing if they are the same or `step` is nil. In silver and
-- copper, or from one gold on in gold and silver.
function ns.PaintStep(frame, step)
    local large, small = frame.ChangeLarge, frame.ChangeSmall
    if step and step >= 10000 then
        ns.SetCoins(large, small, unshown, step, "-")
    else
        ns.SetCoins(unshown, large, small, step and step > 0 and step or nil, "-")
    end
end

function ns.Print(msg)
    print("|cff33ff99Auction Magic:|r " .. msg)
end

function ns.Warn(msg)
    print("|cffff8000Auction Magic:|r " .. msg)
end

-- to whole coppers
function ns.Round(copper)
    return math.floor(copper + 0.5)
end

function ns.RoundedMoney(copper)
    return ns.Money(ns.Round(copper))
end

function ns.Gray(text)
    return "|cff808080" .. text .. "|r"
end

-- Some values are hidden from addons, and can't even be compared. Is this one?
function ns.IsHidden(value)
    return issecretvalue ~= nil and issecretvalue(value)
end

-- The item's name in a message of the game such as "You won an auction for %s", given
-- that text as `template`; nil if the message is another one.
function ns.NameInMessage(text, template)
    if not template or ns.IsHidden(text) then return nil end
    local pattern = template:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%s", "(.+)")
    local name = text:match("^" .. pattern .. "$")
    return name and (name:match("%[(.-)%]") or name)
end

-- the item's name in a link
function ns.NameInLink(link)
    return link:match("%[(.-)%]")
end

-- runs fn once the game's auction house UI is loaded (now, if it already is)
function ns.OnAuctionHouseLoaded(fn)
    if C_AddOns.IsAddOnLoaded("Blizzard_AuctionHouseUI") then
        fn()
    else
        EventUtil.ContinueOnAddOnLoaded("Blizzard_AuctionHouseUI", fn)
    end
end

-- Has handlers[event](...) run for each event in that table, with what the game tells.
-- Returns the frame that listens: `frame`, or a new one.
function ns.OnEvents(handlers, frame)
    frame = frame or CreateFrame("Frame")
    frame:SetScript("OnEvent", function(_, event, ...) handlers[event](...) end)
    for event in pairs(handlers) do frame:RegisterEvent(event) end
    return frame
end

-- Has fn run every so many seconds, but only while `frame` is on the screen (one made for
-- events only always is).
function ns.Every(frame, seconds, fn)
    local elapsed = 0
    frame:SetScript("OnUpdate", function(_, passed)
        elapsed = elapsed + passed
        if elapsed < seconds then return end
        elapsed = 0
        fn()
    end)
end

-- a tooltip above a button or box, with a title and one text that never change
function ns.Tooltip(frame, title, text)
    frame:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(title)
        GameTooltip:AddLine(text, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", GameTooltip_Hide)
end

-- Returns a function that has `fn` run once, `seconds` from now (0: next frame),
-- however often it is called until then. `ready`, if given, is asked at each call: if
-- it says no, nothing is planned. What must hold when `fn` runs, `fn` checks itself.
function ns.Soon(seconds, fn, ready)
    local waiting = false
    return function()
        if waiting or (ready and not ready()) then return end
        waiting = true
        C_Timer.After(seconds, function()
            waiting = false
            fn()
        end)
    end
end

-- Returns a function (itemID, fn) that has the game load an item's data and then runs
-- fn, once per item: later calls for the same item do nothing. Each file makes its
-- own, so that one file's fn doesn't keep another's from running.
function ns.OncePerItem()
    local asked = {}
    return function(itemID, fn)
        if asked[itemID] then return end
        asked[itemID] = true
        Item:CreateFromItemID(itemID):ContinueOnItemLoad(fn)
    end
end
