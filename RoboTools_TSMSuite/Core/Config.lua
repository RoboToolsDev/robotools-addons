-- RoboToolsCore: shared values. Anything two or more modules use with the same meaning lives here, once, so
-- one edit changes it everywhere. (A value only one module uses stays a named constant at the top of that
-- module's file.) Look values (colors, fonts, sizes) live in Theme.lua; TSM's saved-data keys in TSM.lua.

local _, ns = ...
local Core = ns.Core

local Config = {}
Core.Config = Config

-- The addon's name as players see it (the TOC's Title): page titles, the error report, the minimap button
Config.TITLE = "RoboTools: TSM Enhancement Suite"

-- The RoboTools flags: TSM custom sources (RT Setup adds them) that each give a value above 0 for an item to
-- post on the AH, mail to the disenchanter, or vendor. Nothing reads a flag by these names directly: every
-- module asks Core.TSM (TSM.Flags, TSM.FlagSource), which also knows the names below.
Config.SOURCES = {
  ah = "rtauction",
  de = "rtdisenchant",
  vendor = "rtvendor",
}
-- What the flags were called before they were renamed. A TSM setup from then only has these, so Core.TSM reads
-- a flag by its old name while TSM doesn't have the new one.
Config.OLD_SOURCES = {
  ah = "zpostaucnow",
  de = "zdenow",
  vendor = "zvendornow",
}

-- What each of those sources suggests, in words (RT Tooltip's "Suggest: ..." lines, RT Group Picker's box), in
-- the order they're listed; NO_SUGGESTION when none of them says 1
Config.SUGGESTION_ORDER = { "ah", "de", "vendor" }
Config.SUGGESTIONS = {
  ah = "Post Auction",
  de = "Disenchant",
  vendor = "Vendor Item",
}
Config.SUGGEST_PREFIX = "Suggest: "
Config.NO_SUGGESTION = "No Suggestion"

-- The guide's "do not sell" TSM group: kept out of mail (RT Mail) and shown on its own (RT Bags)
Config.DNS_GROUP = "DNS"

-- The DNS flag (Do Not Sell): an RT Item Flag that beats every other one. It's a per-item list the Suite keeps
-- (Core.DoNotSell), never a TSM source. The TSM group DNS (Config.DNS_GROUP) mirrors it so TSM skips these items
-- too. DNS is the one name an RT flag and a TSM group share.
Config.DNS_FLAG = "rtdns"
Config.DNS_NAME = "DNS"
Config.DNS_TIP = "Do Not Sell"

-- An item in one of the character's equipment sets is kept too (shown in RT Tooltip, RT Bags and RT Mail)
Config.EQUIPMENT_NAME = "Equipment"
Config.EQUIPMENT_TIP = "In an equipment set, or marked Equipment"

-- What the tooltip says for each reason an item is kept (Core.Verdict's `why`): the line's name and its text
Config.KEEP_REASON_TEXT = {
  dns = { name = Config.DNS_NAME, text = Config.DNS_TIP },
  equipment = { name = Config.EQUIPMENT_NAME, text = Config.EQUIPMENT_TIP },
  quest = { name = "Quest item", text = "Kept: never sold or mailed" },
  key = { name = "Key", text = "Kept: never sold or mailed" },
}

-- RT Group Picker's click, named once here for every text that mentions it: the click that opens its menu on a
-- bag or bank item (Alt held; right mouse button). The hover key is a setting (Core.Keybinds key choices).
Config.PICKER_CLICK_KEYS = "Alt+right-click"
-- ...and the heavier click that takes the item out again: back to its catalog group, else out of its group
Config.PICKER_REMOVE_KEYS = "Ctrl+Alt+right-click"

-- The two settings buttons (UI.SettingsButton): RoboTools' own settings and TSM's. label = the short word beside
-- the gear, title = the tooltip's title.
Config.SETTINGS_BUTTONS = {
  roboTools = { label = "RT", title = "RoboTools settings" },
  tsm = { label = "TSM", title = "TSM settings" },
}

-- Side panel background opacity until the player changes it (the Suite's Window background setting)
Config.PANEL_OPACITY = 0.9

-- Chat line colors (close each with "|r"): the addon / module name in front of a line, an error, a command
-- to type, and less important details
Config.CHAT = {
  name = "|cff33ff99",
  error = "|cffff5555",
  command = "|cffffd100",
  dim = "|cff888888",
}

-- RT Tooltip's default line colors (r, g, b from 0 to 1). They're saved-settings defaults its logic reads,
-- not part of a TSM theme: the player can change any line's color on its page.
Config.LINE_COLORS = {
  vendorBuy = { 0, 0.957, 0.827 },     -- teal
  vendorSell = { 0.31, 0.969, 0.129 }, -- green
  ah = { 0.969, 0.388, 0 },            -- orange (Suggest: Post Auction)
  de = { 0.886, 0, 0.969 },            -- magenta (Suggest: Disenchant)
  vendor = { 0.969, 0.89, 0 },         -- yellow (Suggest: Vendor Item)
}

-- Where bug reports go (the error report and the Suite page point here)
Config.BUG_URL = "github.com/RoboToolsDev/robotools-addons/issues"
