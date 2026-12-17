-- RoboToolsCore: shared values. Anything two or more modules use with the same meaning lives here, once, so
-- one edit changes it everywhere. (A value only one module uses stays a named constant at the top of that
-- module's file.) Look values (colors, fonts, sizes) live in Theme.lua; TSM's saved-data keys in TSM.lua.

local _, ns = ...
local Core = ns.Core

local Config = {}
Core.Config = Config

-- The addon's name as players see it (the TOC's Title): page titles, the error report, the minimap button
Config.TITLE = "RoboTools: TSM Enhancement Suite"

-- The RoboTools flags: the default logic's formulas (Logic/Formulas.lua) that each give 1 for an item to post on
-- the AH, mail to the disenchanter, or vendor. The Suite works them out itself (Core.Prices); only rtauction is also
-- written into TSM, as its post gate. Nothing reads a flag by these names from TSM: what to do with an item is
-- Core.Suggest's answer (TSM.FlagKey says which flag a name is).
Config.SOURCES = {
  ah = "rtauction",
  de = "rtdisenchant",
  vendor = "rtvendor",
}
-- What the flags were called before they were renamed. A tooltip line saved then still names a flag by these
-- (TSM.FlagKey reads them as the flag).
Config.OLD_SOURCES = {
  ah = "zpostaucnow",
  de = "zdenow",
  vendor = "zvendornow",
}

-- The names the three flags are worked out from: the net from selling on the AH, from disenchanting and from
-- vendoring, the bar the AH has to clear over the vendor price (the default logic's formulas, worked out by the
-- Suite), and the vendor price (TSM's own source). Core.Suggest reads them through Core.Prices, and RT Tooltip
-- offers them as lines.
Config.NET_SOURCES = {
  ahNet = "ahnet",
  deNet = "denet",
  vendorNet = "vendornet",
  vendorFloor = "vendorfloor",
  vendorSell = "vendorsell",
}

-- What each of the flags suggests, in words (RT Tooltip's "Suggest: ..." lines, RT Group Picker's box), in
-- the order they're listed; NO_SUGGESTION when none of them says 1
Config.SUGGESTION_ORDER = { "ah", "de", "vendor" }
Config.SUGGESTIONS = {
  ah = "Post Auction",
  de = "Disenchant",
  vendor = "Vendor Item",
}
Config.SUGGEST_PREFIX = "Suggest: "
Config.NO_SUGGESTION = "No Suggestion"

-- The DNS flag (Do Not Sell): the keep that beats every other flag. An item is DNS by the game's own limits (no
-- vendor price and soulbound) or by its group (Core.FileSystem.DNSFrom); it's never a TSM source and never set on an
-- item by hand. "DNS" is only its label: no group is special for that name.
Config.DNS_FLAG = "rtdns"
Config.DNS_NAME = "DNS"
Config.DNS_TIP = "Do Not Sell"

-- An item in one of the character's equipment sets is kept too (shown in RT Tooltip, RT Bags and RT Mail)
Config.EQUIPMENT_NAME = "Equipment"

-- A kept item says DNS and its subtype (Core.Suggest's `sub`): "Suggest: DNS > Equipment" ...
Config.DNS_SUBTYPES = { equipment = Config.EQUIPMENT_NAME, key = "Keys", quest = "Quest" }
-- The tag a default RT group wears where it shows (UI.RTTag), and the end of a default group's name in TSM when a
-- group of the player's already has its plain name there ("Other (RT)": Core.DNSGroup)
Config.RT_TAG = "(RT)"
-- Each kept kind's icon: RT Bags' mark on an equipment set item, and the same icon in the RT Group Picker's kind
-- column
Config.KIND_ICONS = { equipment = "Interface\\Icons\\INV_Shield_04", quest = "Interface\\Icons\\INV_Misc_Note_01",
  key = "Interface\\Icons\\INV_Misc_Key_03" }
-- Every group's type: the icon in the RT Group Picker's Group Type column and on an RT Bags box's heading, and the
-- name its hover gives. Gold coin = Suggest and its parts (moved to make gold); a ? = RoboTools has no job for it
-- (Other, the player's own groups, and No Suggestion: a part of Suggest that is never a group, so only its row in a
-- group tree wears it: nobody knows what to do with it); an X = a group of theirs set to Do Not Sell. atlas: used
-- when the game has it (the bags' junk coin), else icon.
local COIN, QUESTION = "Interface\\Icons\\INV_Misc_Coin_01", "Interface\\Icons\\INV_Misc_QuestionMark"
Config.GROUP_TYPES = {
  equipment = { name = Config.EQUIPMENT_NAME, icon = Config.KIND_ICONS.equipment },
  quest = { name = "Quest", icon = Config.KIND_ICONS.quest },
  key = { name = "Keys", icon = Config.KIND_ICONS.key },
  suggest = { name = "Suggest", icon = COIN },
  vendor = { name = "Vendor", icon = COIN },
  de = { name = "Disenchant", icon = COIN },
  ah = { name = "AH", icon = COIN },
  nosuggestion = { name = Config.NO_SUGGESTION, icon = QUESTION },
  junk = { name = "Junk", atlas = "bags-junkcoin", icon = "Interface\\Icons\\INV_Misc_Bone_01" },
  inventory = { name = "Full Inventory", icon = "Interface\\Icons\\INV_Misc_Bag_08" },
  other = { name = "Other", icon = QUESTION },
  own = { name = "No group type", icon = QUESTION },
  dns = { name = "Do Not Sell", icon = "Interface\\RaidFrame\\ReadyCheck-NotReady" },
}
-- The type icons are gray, like RT Bags' marks (its equipment set shield): no color, a little see-through
Config.GROUP_TYPE_ALPHA = 0.65

-- The two settings buttons (UI.SettingsButton): RoboTools' own settings and TSM's. label = the short word beside
-- the gear, title = the tooltip's title.
Config.SETTINGS_BUTTONS = {
  roboTools = { label = "RT", title = "RoboTools settings" },
  tsm = { label = "TSM", title = "TSM settings" },
}

-- Side panel background opacity until the player changes it (the Suite's Window background setting)
Config.PANEL_OPACITY = 1
-- The Background Opacity slider: its floor and step, and the curve from its number to the fill's alpha
-- (UI.OpacityAlpha). The eye reads a dark see-through fill as much fainter than its alpha (50% looked like
-- 20%), so the alpha is the number ^ this: 50% draws at 0.71, 100% stays solid. A change here needs a Suite
-- migration, like schema 9, so saved numbers keep their look.
Config.OPACITY_MIN = 0.2
Config.OPACITY_STEP = 0.05
Config.OPACITY_CURVE = 0.5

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
  vendorBuy = { 0.957, 0.871, 0 },     -- yellow
  vendorSell = { 0.31, 0.969, 0.129 }, -- green
  ah = { 0.969, 0.388, 0 },            -- orange (Suggest: Post Auction)
  de = { 0.459, 0.016, 0.494 },        -- purple (Suggest: Disenchant)
  vendor = { 0.31, 0.969, 0.129 },     -- green, like Vendor Sell (Suggest: Vendor Item)
}

-- Where bug reports go (the error report and the Suite page point here)
Config.BUG_URL = "github.com/RoboToolsDev/robotools-addons/issues"

-- Why a change to the groups couldn't be made, for the reasons core files outside the TSM folder return too (the
-- module that asked says it in chat). The reasons only the TSM files return are TSM.WHY_... (Core/TSM.lua).
Config.WHY_NOT_LOADED = "The Suite's settings aren't loaded. Nothing was changed."
Config.WHY_GROUP_GONE = "That group isn't there any more."
Config.WHY_PARENT_GONE = "The group it was going into isn't there any more."

-- What the footer's Cancel says on hover, wherever the footer shows (RT Group Picker's foot, RT Bags' bottom row)
Config.CANCEL_TIP = "Throws your waiting changes away. TSM stays as it is; no reload."
-- ...and what a split handle's right-click does (the line between two boxes that share a panel, like RT Mail's)
Config.SPLIT_TIP = "Right-click: back to half and half."
-- ...and what its Sync says, wherever it shows
Config.SYNC_TIP = "Writes your changes into TSM (backed up first), then reloads your UI. The only time RoboTools "
  .. "changes TSM."

-- What RT Setup's built-in setup is called everywhere (its page, its backups, the Suite page's heading)
Config.PREFERRED_SETUP = "RoboTools Preferred TSM Settings"
-- ...and the TSM profile it goes into, whichever way the player sets up (their own profile is never written)
Config.PREFERRED_PROFILE = "RoboTools"
-- The backup Reset RoboTools Settings takes first (its name in Saved backups, and in Reset's ask)
Config.BEFORE_RESET = "Before reset"
-- The backup the levers page's Update TSM takes first (its name in Saved backups, and in Update TSM's ask)
Config.BEFORE_UPDATE = "Before Update TSM"
