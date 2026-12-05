-- RoboToolsCore, back end: the DNS flag (Do Not Sell). The list of items the player keeps: a DNS item is kept,
-- whatever any flag or group says. The Verdict applies it first (DNS -> Keep), RT Bags shows the items in the DNS
-- box, RT Mail never mails them, RT Tooltip says "DNS". The list is the truth; the TSM group DNS only mirrors it so
-- TSM skips these items too (RT Group Picker writes that mirror as a waiting move, and reads the group back into
-- the list at login). DNS is the one name an RT flag shares with a TSM group.
-- The list is a Core.FlagList, saved account-wide in the Suite's settings (not per TSM profile, so it survives a
-- profile switch and a Quick Setup restore): the Suite offers it here with DoNotSell.UseStore, and nothing in the
-- core reads a module.

local _, ns = ...
local Core = ns.Core

local DoNotSell = Core.FlagList.New("DNS list")
Core.DoNotSell = DoNotSell

-- (the flag's own name for "is this item on it")
DoNotSell.IsDNS = DoNotSell.Has
