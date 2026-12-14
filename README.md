# RoboTools Addons

Small World of Warcraft addons and fixes for **WoW Forever**. The current ones work alongside [TradeSkillMaster](https://tradeskillmaster.com/) (TSM 4.15+) and need TSM installed.

**What you need:** [TradeSkillMaster](https://www.curseforge.com/wow/addons/tradeskill-master) and the **TSM Desktop App** from [tradeskillmaster.com](https://tradeskillmaster.com/), with your realm added in it. The app installs TSM's App Helper, which brings in the auction house prices. Without it, TSM has no AH prices, so RoboTools can't suggest Post Auction or Disenchant (it tells you at login and on the Suite page).

| Addon | Version | What it does |
| --- | --- | --- |
| **RoboTools: TSM Enhancement Suite** | 2.1.3 | QOL fixes for TSM in one addon, each one a module you can turn on or off. Replaces TSM Group Mail Fix 2.2.0 and TSM Craft Links 2.1.0. |

**Modules**

- **RT Mail** (was Group Mail Fix): adds a window to the mailbox (Blizzard's or TSM's) with a tab for each character you set up, each named for the character and what it gets. On RT Mail's page (or in `/rts setup`) each line reads "these groups of items get mailed to this character": pick groups or RT flags (Auction, Disenchant, Vendor), then the character. It starts blank, and nothing makes you set it. Each Send click mails up to 12 of those bag items to that tab's character. Hit - on anything you want to keep, or + to send something that's held back. Your lines alone decide what goes: anything in a group a line picks gets mailed, even if its Suggest says Vendor or DNS. Soulbound items never go. Do Not Send lists everything else you could mail. Grey items stay out of RT Mail unless you tick Show junk items. Asks first if that character isn't one of yours (TSM's list, including accounts linked with its Account Syncing).
- **RT Mat Link** (was Craft Links): shift-click a line in TSM's crafting queue and `Mats for [Item]x3: [Mat]x2, ...` goes in your chat box, on whatever channel it's set to. Shift-click a recipe in TSM's Crafting window for one craft's mats. Nothing is sent until you press Enter.
- **RT Tooltip** (was Price Tooltip): adds a block to item tooltips with whichever TSM sources you pick, in your order, with your own names, formats (gold, %, count, flag) and colors. Shows always, or only while Ctrl, Alt, Shift or a key you pick in Keybindings is held. Hold Shift on a stack (or the stack key you pick) to see gold values for the whole stack. Gold lines can show TSM's market trend arrow (`[▲3%]`). /rts setup, with Use RoboTools' TSM settings ticked, makes RoboTools' groups in TSM, the same ones your bags show (Equipment, Suggest, Other, Quest, Junk, Full Inventory, Keys), and move the items it keeps into Equipment, Quest and Keys, which TSM can't post. Suggest, Other, Junk and Full Inventory stay empty: their boxes fill on their own. Already set up? The Sync footer offers to add the ones you're missing. A group of yours with no TSM operations counts as Do Not Sell (it's kept, never mailed or suggested), until you give it one. Every item gets one Suggest line; an item you keep says `Suggest: DNS`, with `> Equipment`, `> Keys` or `> Quest` when that's why.
- **RT Bags** (was RoboTools Bags): your bags and bank in boxes like your groups: Equipment, Suggest (Vendor, Disenchant, AH, No Suggestion: a view, no TSM group), Other (kept items in no group), your groups, Quest, Junk (grey items; untick Junk to hide them from the bags), Full Inventory and Keys. Add your own sections from any TSM group, put sections side by side in containers, and turn off the ones you don't use. Fold sections, search, sort; nothing moves while the bags are open. Sort also tidies your real bags and bank: stacks combine, special bags fill first, then one bag at a time. Stays out of the way if another bag addon (like Baganator) is on.
- **RT Group Picker** (was Group Picker): your TSM groups beside your bags, like a file browser. It's a part of RT Bags: turn RT Bags off and it goes off too. Columns show Name, an icon for Equipment, Quest or Keys (the same shield your bags put on equipment set items), DNS, Items (the group's and its subgroups') and a sync mark that's gray while a change waits in the group or any of its subgroups. The item you're working on shows under the search box; right-click it to let go. An item shows under its group while its move waits for Sync. Drag an item from your bags onto a group to move it there, and drag a group or an item's row onto another group to move it. Right-click a group for New subgroup, Rename, Delete, Do Not Sell, Show / Hide in bags and Properties, an item for Equipment, Take out of group and Properties, or the empty room under the groups for a new one at the top. Every change shows right away and waits: the footer says "RT and TSM are out of sync!" with **Sync** (writes it into TSM, backed up first, and reloads) and **Cancel** (throws it away, no reload). A plain /reload is the same as Cancel. A change you make in TSM itself just shows up, no questions asked. Do Not Sell works on any group: everything in it (and in the groups inside it) is kept, and TSM's operations come off that group at the next Sync so TSM leaves those items alone too. Remove it and they come back. It works the other way too: any group with no operations in TSM is a Do Not Sell group, whatever it's called. Clicks on items in your bags are left alone: a right-click only uses the item. **DNS** (Do Not Sell) works the way the game does: an item you can't sell or move (soulbound with no vendor price, like your hearthstone or quest items) is always DNS. Anything else is DNS when its group is, so to keep an item, put it in a Do Not Sell group like TSM's `DNS` group. A DNS item is never mailed or suggested for the AH, vendor or disenchanting, and shows in the DNS box in your bags. The DNS column and Properties tell you which it is. The same goes for **Equipment** on an item's menu: it keeps the item like gear from your equipment sets, and it stays in its TSM group. Quest items and keys are kept too, so they are never mailed or suggested for the AH, the vendor or disenchanting. Grey (junk) items always say Vendor, unless you keep them.
- **RT Setup** (was Quick Setup, on the Suite page): apply the RoboTools Preferred TSM Settings in one click, share your setup as a string, and keep backups. Every character on your account then uses the same TSM profile, so they all see the same groups.

## Install

Get it on **[CurseForge](https://www.curseforge.com/wow/addons/robotools-tsm-enhancement-suite)**. The CurseForge app installs it and keeps it up to date. To install it by hand:

1. Close WoW.
2. Download the latest file from the **[CurseForge page](https://www.curseforge.com/wow/addons/robotools-tsm-enhancement-suite)** and extract the zip.
3. Copy the `RoboTools_TSMSuite` folder into
   `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\`.
   Delete an older `RoboTools_TSMSuite` folder first.
4. Launch WoW and make sure RoboTools: TSM Enhancement Suite is checked under AddOns.

## Setup

Everything is in the RoboTools settings window: type `/robotools opt`, click the **RT** gear on a RoboTools window (like RT Bags), or press **Open RoboTools settings** under **Options > AddOns > RoboTools: TSM Enhancement Suite**. Each part of the Suite has its own page in the list on the left. Settings save as you change them. The Suite tab, top to bottom: **Getting started** (anything still to set up, which glows), **Your TSM setup** (the Preferred TSM Settings), **Look** (window background and the minimap button, which is off until you turn it on), **Your TSM profile and backups** (Share and Backups), **Modules** (each one on or off), then **Help** (**Report it on GitHub** gives you the address to copy). It always follows your TSM theme. A new install gets a welcome page with everything already picked: one **Set up** click, one reload at most, then the full settings open. `/rts setup` brings it back with your current picks, and clears nothing.

**RT Mail:** open its page (the gear on its mailbox window takes you there) and add a line for each character that gets mail: pick one of your characters from the arrow, or type a name, full name with surname, then tick what they get (RT flags and your groups). The most specific pick wins, so an item goes to one character only. Any character works, even your main. Grey items stay out of RT Mail until you tick Show junk items.

**RT Mat Link:** no setup. Open a profession and shift-click a queue line or a recipe, then press Enter. Long lists come in parts: shift-click again for the next one. Want the plain recipe link back? Untick "Shift-click links mats instead of the recipe" on its settings page.

**RT Tooltip:** works out of the box with the custom sources from the Preferred TSM Settings. To change it, open its page: + adds a source, - takes it off, drag the grip on the right to reorder. Turn off the Custom Sources lines in TSM's tooltip settings (`/tsm` > Settings > Tooltip Settings) so they don't show twice.

**RT Bags:** press B. If Baganator or another bag addon is on, `/rts setup` turns it off in the same reload as the rest of the setup (untick RT Bags there to keep it, and RT Bags stays out of the way). After the setup, one chat line at login says it's on, and `/rts bags` opens the page with a button to turn it off. Its page has the sort options and one list for your layout: drag rows by the grip to reorder, **Add a section** for a TSM group, **New container** for a box, minus to remove.

Type `/rts` (or `/robotools`) for all commands. Each module's name opens its settings: `/rts bags`, `/rts mail`, `/rts matlink`, `/rts tooltip`, `/rts grouppicker`. `/rts status` prints who gets your mail, and `/rts setup` runs the setup again. For a bug report, `/rts debug on` then `/rts dtt on` turns on a dev tooltip: hold Ctrl+Alt over any RoboTools element and it lists what that element is using, so a screenshot shows it. `/rts dev on` does both in one go, empties the error log and reloads, so the log only holds what happens next. `/rts debug off` (or `/rts dev off`) turns it all off.

## Notes

- One hardware click per mail and per chat post; nothing is sent automatically, per Blizzard's addon rules.
- The flag sources come with the RoboTools Preferred TSM Settings; any TSM source that returns 1 works.

## Found a bug?

[Report it here](https://github.com/RoboToolsDev/robotools-addons/issues/new/choose) (free GitHub account needed). Type `/rts errors` in game and paste what it shows; a screenshot helps a lot too.

Made by RoboToolsDev. MIT licensed (see LICENSE). The theme's color math is ported from TradeSkillMaster's LibTSMUtil (MIT), so the Suite's colors match TSM's exactly.
