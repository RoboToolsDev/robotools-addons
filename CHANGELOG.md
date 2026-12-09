# Changelog

## Unreleased

- RT Bags and your bank now open taller than wide, about 3:4, instead of the wide shape (thanks to everyone on the alpha). Very full bags still go wider so nothing has to scroll, and a size you dragged them to is left alone. Right-click the corner grip to go back to the new shape.
- RT Mail: the "What they get" list showed only part of your groups, with no way to scroll to the rest. Dropdown lists now always show in full on the settings pages (and scroll when there's no room under them). The gray hint under the character list isn't cut off anymore either.
- RT Mail: the character list always has the character you're on, and says under it that only characters you've logged into first show there (or type the name). Brand-new players no longer get an empty list.
- Window background (Suite page) now changes your open bags and every other RoboTools window right away, no more closing and opening them.
- Sync and Cancel stay with your bags: they show in the Group Picker's footer, or your bags' bottom row with the Picker shut. Closing the bags no longer leaves a Sync box in the middle of your screen. What's waiting shows again the next time you open them.
- No TSM Desktop App? Without its App Helper, TSM has no auction house prices, so RoboTools can't suggest Post Auction or Disenchant. RoboTools now says so in chat when you log in, and Getting started on the Suite page has a "Get the TSM Desktop App" step until it's there.
- The Flag Editor (RT Item Flags) is hidden for now, it isn't ready for players yet. Nothing you made with it is touched: your custom sources stay in TSM.
- Fixed: if you set RoboTools up on 2.0 (or your TSM profile is missing RoboTools' groups, like Equipment), your bags showed every box grayed out with no Sync button, so the groups could never be made. Now the Group Picker's footer (or the bags' bottom row) says they're out of sync, and Sync builds the missing groups, backup first. New: type `/rts sync` to do the same Sync from chat.
- RT Mat Link: shift-click a line in TSM's crafting queue and the mats for the queued amount go in your chat box, on whatever channel it's set to. Shift-click a recipe, in TSM's Crafting window or the game's, for one craft's mats. The side window is gone. Want the plain recipe link back? Untick "Shift-click links mats instead of the recipe" on the RT Mat Link page.
- RT Bags' settings page: Sections now works like the Group Picker. It's the same tree in the same order, with your subgroups (and Suggest's Vendor, Disenchant and AH) folded under their box, and a checkbox where the Picker has its eye. Drag a row onto the edge of the one next to it to move it. If you delete one of RoboTools' default groups in TSM, its box stays in the list, grayed out, so you can always turn it back on.
- /rts setup is one screen and one reload: the Preferred step also has your bag choice (RT Bags, with RT Group Picker under it) and turns Baganator or another bag addon off in the same reload. Use preferred settings or Skip, either way it's one reload. The Group Picker is a part of RT Bags now: turn RT Bags off and it goes off too.
- Full Inventory can be hidden like any other box: it has an eye in the Group Picker and a checkbox on the RT Bags page.
- A group you make (in TSM or the Group Picker) shows in your bags right away, ticked and with its eye on. A new group's name starts as "New group", then "New group 2" and so on.
- Group Picker: the search box is on top and the item you're working on sits right under it (right-click it to let go). A new icon column marks Equipment, Quest and Keys. Dropping an item from one of your equipment sets on Equipment just says it's already there.
- Fixed: the Group Picker footer's sync button could get blocked by the game, and the reload after it then cancelled changes you never made. The RT Bags page now follows a group you move in the Group Picker right away. The Preferred settings no longer mention a guide.
- A new install's bags start with every box folded except Suggest.
- The Group Picker opens with every group folded, so you see just the top-level groups (the one holding the item you're on stays open).
- If Baganator or another bag addon is on, RoboTools now asks whether to turn it off for you (in the first-time setup, or at login), or keep it. A reload started from the settings opens them again on the page you were on.
- Enchanting essences, herbs and ore no longer get a Disenchant suggestion they can't use: the Suggest works out Post Auction or Vendor Item from the real AH and vendor prices. (TSM's own Auctioning can still say "Posting disabled" for them until the posting gate moves out of TSM.)
- RT Bags boxes now follow your groups: Equipment, Suggest (Vendor, Disenchant, AH, No Suggestion), Other (kept items no group claims), Quest, your groups, Junk (off to start with: tick it to show grey items), Full Inventory and Keys. The settings list follows the same order. Turning a part off hides its box, and its items stay in Full Inventory, and a group's eye and its checkbox on the RT Bags page are one setting, updated live. Grey items never show in RT Mail or the Group Picker.
- A group of yours with no TSM operations now counts as Do Not Sell until you give it one (nothing is changed in TSM). The Preferred settings no longer make a DNS group.
- /rts setup's Preferred settings now make RoboTools' groups in TSM, the same ones your bags show: Equipment, Suggest (Vendor, Disenchant, AH), Other, Quest, Junk, Full Inventory and Keys, and move the items it keeps into Equipment, Quest and Keys (TSM can't post those three). Suggest, Other, Junk and Full Inventory stay empty: their boxes fill on their own, and the Group Picker won't take an item into one. Already set up? The Group Picker's footer offers to add them: click Sync. Your own groups stay where they are. Marking an item Equipment then moves it into the Equipment group, and only items you can wear can be marked.
- The tooltip's Suggest line now covers every item you keep: `Suggest: DNS`, or `Suggest: DNS > Equipment`, `> Keys` or `> Quest` when that's the reason. The old `DNS = Do Not Sell`, `Equipment = ...`, `Quest item = ...` and `Key = ...` lines are gone, and so is Keep in an item's Properties.
- Do Not Sell now goes by the deepest group: inside a Do Not Sell group you can set a subgroup back to not Do Not Sell, and its items sell again. After Sync it gets TSM operations of its own (the ones it had before, or the ones from the nearest group above that isn't Do Not Sell); turn it back and they come off again. Properties says where a group's answer comes from.
- The item catalog is gone: no RT Group tooltip line (debug mode) and no "Add item groups to TSM". Taking an item out of its group in the Group Picker now always leaves it ungrouped. Groups you already added stay yours.
- No more sync popups. TSM is the boss: a change you make in TSM just shows up in your RoboTools windows, and a group you rename there keeps its place in your bags. A change you make in RoboTools (a move, a new group, Do Not Sell) waits, and the Group Picker's footer (your bags' bottom row with the Picker shut) says "RT and TSM are out of sync!" with how many changes ("2 group changes", "1 item change"), plus two buttons. **Sync** writes them into TSM (backed up first) and reloads. **Cancel** throws them away, no reload. A plain /reload is the same as Cancel. If one of RoboTools' groups goes missing in TSM, the same footer offers it back.
- The Group Picker won't put an item you can't wear into Equipment, or a non-key into Keys: it says to use a Do Not Sell group instead. The item you picked stays visible in its group, so right-click it to take it out. "Undo last group moves" is gone (your backups are under the Suite page, Saved backups).
- /rts setup's Preferred step asks once, not twice. Groups you haven't made yet show as gray rows in the Group Picker. RT Bags redraws its boxes in the new order as soon as you move a group.
- Junk is off to start with, once for everyone with this update: turn it on in RT Bags' settings or with Junk's eye in the Group Picker.
- The Group Picker shows an item under a group only while its move waits for Sync, so you can check your moves first; after the reload the rows go.
- A group you drag to a new place in the Group Picker or on the RT Bags page stays there: a later resync no longer puts it back in the default order.
- The RT Bags page ticks Equipment's checkbox (the first row) correctly when it opens, and a row with no subgroups shows no list.
- The Group Picker's Do Not Sell chat line is one short sentence, and every hint names the "Sync" button.
- The Group Picker now lists Suggest, Other, Junk and Full Inventory among your groups too (dim, tagged "view"), in the same order as your bags and the RT Bags page. Their eye is the same as the page's checkbox, and you can drag them to a new spot. They stay out of TSM, and nothing can be dropped in them. "Show Junk" is now just "Junk" everywhere.
- Grey (junk) items now always say Vendor in the tooltip, your bags and RT Mail, even without price data. Do Not Sell and Equipment still keep them.

## 2026-12-07

**RoboTools TSM Suite 2.0**

**Suite**
- A **Debug** page in the settings list, only while debug mode is on (`/rts dev on`): the dev tooltip switch, the error log (show, clear), the debug tools and a button to turn debug mode off.
- The settings page now goes in the order you set things up: the Preferred settings, Getting started, Look, then your TSM profile and sharing, then the modules on and off, then Help. Backups are part of Share now, the Item groups button is gone, Reset Profile is the last thing on the Profiles page, and dragging the window's corner keeps the opposite corner in place, like RT Bags.

**RT Mail**
- Mail more than one character: the "Who gets the mail" box is a list of lines, a character and a list of what they get (RT flags and your groups). A new blank line appears when you fill one in, and each line is a tab at the mailbox, named for the character and its first pick. An item goes to one character only: the most specific pick wins (a subgroup over a group over a flag). Your Banker and Disenchanter are the first two lines.
- The page is just who gets the mail now: the Never mail and RoboTools flags sections are gone (your saved settings keep working).

**Setup**
- The first-run setup starts with "Which parts do you want on?": a checkbox for each part, then the Preferred settings, then who gets your mail.

**RT Tooltip**
- The item tooltip no longer shows the TSM Group and RT Group lines (the dev tooltip still has them), and the "Show the item's RT group" checkbox is gone. With debug mode on (`/rts dev on`), Add sources lists "Debug - TSM Group" and "Debug - RT Group": add them as lines and rename, color or reorder them like any other. They're off until you add them.

**RT Bags**
- Equipment is a box of its own right after DNS, not part of it.
- Folding or opening a section resizes the bag window to fit what's showing, about 4:3, instead of leaving empty space. A size you dragged it to is left alone.
- A new Sections box on the RT Bags page turns each RoboTools section (DNS, Vendor, Disenchant, AH, Equipment, Quest, Keys) on or off, saved right away. The Group Picker's old list for this is gone, so this is where they live now.

**RT Group Picker**
- Its page now explains what the picker does today.
- The panel works like a file browser for your TSM groups: right-click a group for New subgroup, Rename, Delete, Do Not Sell, Show / Hide in bags and Properties, or the empty space below for a new top-level group. Drag items and groups around. Every change waits for Confirm & Reload. Alt+right-click and Ctrl+Alt+right-click on bag items no longer do anything, so a right-click always just uses the item.
- The items you own show inside their groups, one row each, right under the group and above its subgroups. Right-click one for Equipment, Take out of group and Properties, or drag it to another group.
- New columns: DNS, Items (that group's own) and a sync mark that turns gray while a change is waiting.
- The buttons under the groups (+ New group, Ungroup, Add to DNS) and the RT Flags list are gone; the menus do all of that now.
- Do Not Sell works on any group, at any level. Everything inside is kept, and Confirm & Reload takes TSM's operations off that group so TSM won't post, craft or mail those items either. Turn it off and they come back.
- DNS now follows the game: an item you can't sell or move (soulbound with no vendor price) is always DNS, and anything else is DNS when its group is. Do Not Sell is set on groups now, not on single items: the item menu's Do Not Sell, the picker's Add to DNS button and `/rts dns` are gone. Items you'd marked DNS by hand move into TSM's `DNS` group on their own, so nothing loses its DNS.

## 2026-12-03

**RoboTools TSM Suite 1.6.8**

**Suite**
- Popups like "Reload UI now?" open right under your mouse instead of at the top of the screen.
- In the game's settings window, RoboTools TSM Suite starts open with every page listed under it, and you can drag the window by its title.

**Group Mail Fix**
- Banker and Disenchanter are both optional. The mailbox only shows a tab for the ones you set. With neither set, the panel has a **Set a Banker** button.

**Bug Fixes**
- **Suite:** a TSM profile you pick in TSM now sticks after a reload. Picking one under **TSM profile** on the Suite page moves every character over once.
- **Bags:** a soul bag or mining bag that won't take an item from Sort no longer throws an error every time you open your bags.
- **Suite:** a gear icon in the AddOns list.

## 2026-12-02

**RoboTools TSM Suite 1.6.7**

**Suite**
- New installs get a quick setup the first time you open the settings: use the RoboTools Preferred TSM Settings (it shows what changes and backs up your setup first), then who gets your mail, then a short tour. Say No and nothing changes. `/robotools runsetup` runs it again.
- A settings gear on every window: Group Mail Fix and Craft Links under their arrow tab, Group Picker beside its X.
- Drag a window's corner to resize it, like TSM's. Right-click the corner for the default size.
- Every character on your account can share one TSM profile, so your groups match on every alt. Pick it under **TSM profile** on the Suite page.
- Shorter, clearer tooltips on the settings pages.

**RoboTools Bags**
- Rename any section, the built-in ones too. The settings list shows what each one is tied to.
- Running another bag addon? Bags tells you, and its page can turn that addon off for all your characters.
- A group inside DNS (like DNS > Restock > Food and Water) can have its own section, and it lands in the same container as DNS.
- Settings: **New container** comes first, and **Reset to default** puts your sections back how they started (it asks first).

**Group Picker**
- Stays open after you pick a group and shows the new one, so a misclick is one click to fix.
- An eye on each group shows that group as a section in your bags.
- A **TSM Groups** button opens TSM's own Groups page.
- Shows Ungrouped items, and what TSM suggests for the item.
- Drag it anywhere.

**Group Mail Fix**
- It's **Banker** and **Disenchanter** now, not AH alt and DE alt. Pick one of your characters from the arrow in the box, or type a name.
- If TSM's mail window gets stuck (a TSM bug), a popup offers a reload to fix it.

**Price Tooltip**
- Says **No Suggestion** when nothing applies.
- Enchanting mats and anything else that can't be disenchanted say Post Auction instead of Disenchant. Soulbound gear says Vendor Item on a character without Enchanting. Bags and Group Mail Fix follow the same rule.
- Show no longer has "While Shift is held": Shift already prices the whole stack. If you had it, it's Ctrl now.

**Bug Fixes**
- **Bags:** potions, scrolls and food can be used from your bags in combat again.
- **Bags:** soul bags, quivers and other special bags no longer spam "I can't put that there" when you sort.
- **Bags:** your bags open with the bank on the first visit after logging in.
- **Group Mail Fix:** the panel no longer goes missing at the mailbox.
- **Group Picker:** moves show up on your alts too.
- **Group Picker:** no more error with the "currently equipped" tooltips while holding Ctrl+Alt over gear.
- /reload is enough this time, no full restart needed.

## 2026-12-01 (night)

**RoboTools TSM Suite 1.5.0**
- RoboTools Bags: make your own sections. On its page, hit **Add a section** and pick any TSM group: its items (subgroups too) get their own section in your bags.
- Containers: a box that shows several sections side by side with one fold arrow, like AH / Disenchant / Vendor. Make your own with **New container**.
- One list on the Bags page is your whole layout, top to bottom. Drag a row by its grip to move it, drag a section onto a container to put it in.
- Don't want a built-in section? Hit its minus. It waits under **Turned off** with a + to bring it back.
- **Sort now tidies your real bags:** stacks of the same item combine, the reagent bag and other special bags fill first, then one bag at a time. Same for the bank. If your bags sort when they open, that tidies too, but only when something changed. Rather not have items moved? Untick **Sorting also tidies your real bags**.
- Equipment is now just two things: items in a TSM group named Equipment, and anything in an equipment set (those get a small shield mark). Soulbound gear follows its flags like everything else.
- New installs start with Equipment, DNS, Quest and Keys folded and Vendor first in the flag box. If you already had Bags, yours stays how it was.
- Fixed: Reload UI popups (Group Picker's Confirm & Reload, Quick Setup's Apply and Restore) didn't always reload.
- Fixed: a handful of Quick Setup preview and backup details, and a source made in TSM after login now shows in Price Tooltip without a reload.
- `/robotools errors` also logs actions the game blocks now.
- New file this time: **fully restart WoW** after updating, don't just /reload.

## 2026-12-01 (evening)

**RoboTools TSM Suite 1.4.0**
- Group Picker moved to **Ctrl+Alt**: hold it over a bag item to see its TSM group, Ctrl+Alt+right-click to change it. Alt+right-click clashed with other addons and Shift-click splits stacks. The picker shows the item's current group, Esc closes it before your bags, and the group box and gear comparisons stay put instead of jumping around.
- Group Mail Fix: asks before mailing a character that isn't one of yours, so a typo in an alt name can't send your stuff to a stranger. Your characters are the ones TSM knows (Account Syncing counts). An alt name it doesn't know shows in red on its page, and you can turn the question off there.
- Quick Setup now sets every TSM setting from its pages, so tooltips and the rest come out right after Apply or an import. Your own look (theme, sounds, chat tab, minimap spot) is never touched. The Preferred settings are refreshed too: RESTOCK CONSUMES lives under DNS now.
- Setup strings have a checksum, so a cut-off or mangled paste says it's damaged instead of half working. Import opens its own window and shows what it'll change before you hit Apply.
- Settings pages are laid out in boxes. The Suite page splits into Your TSM setup and RoboTools TSM Suite, anything still to set up glows, and backups sit in one dropdown named by when they were made (UTC).
- Price Tooltip has new defaults: Vendor Buy and Sell up top, colored Suggest lines, and the heading reads Pricing Info. If you already changed your list, yours stays.
- RoboTools Bags: B always opens or closes in one press, sold junk doesn't leave its coin behind, and greyed-out items in All items lose their glow and red marks.
- Fixed: the error log, Export and Import windows were blank in 1.3.1.
- /reload is enough this time, no full restart needed.

## 2026-12-01 (later)

**RoboTools TSM Suite 1.3.1**
- RoboTools Bank: your bank bag slots now sit in a little strip on the bank window's top left corner. Drag a bag onto an open slot to add its space, drag an empty one off to take it out. The **+** at the end buys the next slot (it asks first).
- Group Mail Fix: Items to Send gets 60% of the panel and Do Not Send 40%, so the two are closer in size.
- One look everywhere: the error log and the Quick Setup import box are TSM-style windows now, every window has the same close X, and every search box is the same (the Group Picker's got an x to clear it). Icons and highlights follow your TSM theme right when you switch it.
- Fixed: editing the middle of a bag search no longer jumps your cursor to the end.
- Lots of cleanup under the hood, nothing you need to do.
- New files this time: **fully restart WoW** after updating, don't just /reload.

## 2026-12-01

**RoboTools TSM Suite 1.3.0**
- New: **RoboTools Bags**. Your bags (and your bank) sorted by what TSM says to do with each item: Equipment, DNS, AH / Disenchant / Vendor, Other, Quest, then All items with every slot, and Keys. Click a header to fold it. Nothing moves while the bags are open; Sort tidies up. Search, a glow on new loot, red on anything you can't use, and hover your gold to see every character's. The bank has a Buy tab button. If you use Baganator or another bag addon, turn it off to use this one.
- New: **Group Picker**. Hold Alt over a bag item to see its TSM group, Alt+right-click to move it to another one. Confirm & Reload when you're done so TSM picks it up.
- New: **Quick Setup**, right on the Suite page. Apply the RoboTools Preferred TSM Settings in one click (your current setup is backed up first), share your setup with a friend, and keep backups to restore.
- New installs get a short welcome and a Getting started list. Group Mail Fix doesn't pop its page open at login anymore; the mailbox shows Set up alts instead.
- Settings pages cleaned up: everything saves as you go (no more Save buttons), help is in the tooltips, and turning a module on or off shows a Reload UI button. Each module page has its own Enable box. Profiles has its own page.
- The theme always follows your TSM theme now; the Match TSM's theme box is gone.
- New files this time: **fully restart WoW** after updating, don't just /reload.

## 2026-11-30 (later)

**RoboTools TSM Suite 1.2.0**
- The Suite matches TSM's look now. The mailbox and crafting windows use your TSM theme's colors and fonts, with rounded corners and TSM-style scrollbars. Switch themes in TSM and it follows next time the window opens, no /reload. Don't want it? Untick Match TSM's theme on the Suite page.
- Price Tooltip: TSM's market trend is back. The default Market Value line shows the green up / red down arrow and % just like TSM's tooltip (`[▲3%] 1g 3s`), and it replaces the old Crashing and Rising lines. Any gold line can use the Gold + trend format; it compares against dbhistorical.
- Group Mail Fix: anything your vendor flag (zvendornow) marks stays in your bags under Do Not Send > Vendor. Hit + if you want to mail it anyway. Change or blank out the flag under TSM flag sources in its options.
- Group Mail Fix: the DE tab's Do Not Send only lists BoE items now, since that's all you'd mail to a DE alt anyway.
- Fixed: turning a module back on from the Suite page didn't stick.

## 2026-11-30

**RoboTools TSM Suite 1.1.1**
- Price Tooltip: hold Shift on a stack and the gold lines show the whole stack's worth (Min Buyout x20 and so on), same as TSM's own tooltip. Works in your bags, bank, reagent bag and the mailbox. Let go of Shift and it's back to per item.
- %, counts and the Suggest lines don't change with Shift.

## 2026-11-29 (latest)

**RoboTools TSM Suite 1.1.0**
- New module: Price Tooltip. Puts whatever TSM sources you want on item tooltips, in your order, with your own names. Gold shows with coin icons, percents use TSM's colors, and flags like zpostaucnow just show a green "Suggest: Post Auction" line when they're on.
- Set it up under Options > AddOns > RoboTools TSM Suite > Price Tooltip. + adds a source, - takes it off, and drag the grip on the right to reorder. Each line gets its own format and color, and you can rename the heading. Hit Save when you're done.
- Show it all the time, or only while Shift, Ctrl or Alt is held.
- Turn off the Custom Sources lines in TSM's tooltip settings (/tsm > Settings > Tooltip Settings) so they don't show twice.
- Fixed: options pages opened blank the first time you clicked on them.
- The error log cleans up after itself now. Errors older than 7 days drop off at login, and /robotools errors shows this session's errors first.

## 2026-11-29 (later yet)

**RoboTools TSM Suite 1.0.2**
- Removed the one-time settings import from the old TSM Group Mail Fix and TSM Craft Links addons. If you still have those folders, delete them; the Suite ignores them now.

## 2026-11-29 (later still)

**RoboTools TSM Suite 1.0.1**
- Group Mail Fix: Do Not Send rows are one line now. The gray line under each item is gone; hover an item to see why it's held back.
- Group Mail Fix: rows just show the total (x40), no more "(2 stacks)", so the counts line up.
- Group Mail Fix: Do Not Send gets a bit more of the window.

## 2026-11-29 (even later)

**RoboTools TSM Suite 1.0.0** (replaces TSM Group Mail Fix 2.2.0 and TSM Craft Links 2.1.0)
- Both addons are now one addon, RoboTools TSM Suite, with Group Mail Fix and Craft Links inside it as modules. More fixes will join it the same way.
- All the settings live under Options > AddOns > RoboTools TSM Suite. Click the + for each module's page. You can turn a module on or off there too.
- Profiles are on the Suite page now and cover every module, so switching profiles switches everything at once. Your existing profiles come along.
- The panel background slider and the minimap button are on the Suite page now and apply to both modules. Craft Links follows the background setting too.
- One command for everything: /robotools (or /rts). /robotools opt opens the options. /gmf and /tcl are gone, and so are the typed setting commands like /gmf ah; use the options page instead.
- If something breaks, chat tells you once and saves the details. Type /robotools errors to copy them into a bug report.
- Your settings come over on their own: keep the old TSMGroupMailFix and TSMCraftLinks folders for your first login with the Suite, then turn them off or delete them and /reload.

## 2026-11-29 (later)

**TSM Group Mail Fix 2.2.0**
- The mailbox panel is now one window with tabs: Mail to AH alt and Mail to DE alt.
- Items to Send is on top, Do Not Send (Ignored items) is underneath, and each one scrolls on its own.
- Every row has a - or a +. Hit - to hold something back, + to send it anyway. A + on something from Ungrouped or Do Not Mail adds it to the tab you have open. Every stack of the item moves.
- Tick boxes and Select all are gone. Send mails everything in the open tab.
- Moves last until you log out or /reload. It remembers which tab you used last.
- One collapse button for the whole window now. If you had every column collapsed it starts collapsed, otherwise open.

## 2026-11-29

**TSM Group Mail Fix 2.1.0** and **TSM Craft Links 2.1.0**
- Behind-the-scenes cleanup, nothing looks different. Both addons now share the same core code, which sets up the bigger RoboTools addon down the road.
- Lighter on your game: Mail Fix doesn't rescan your bags every time you hover, tick, or drag the opacity slider, and Craft Links only redraws when your queue actually changes.
- Your settings carry over on their own.
- The addon folders have a few more files now (including a Libs folder). Delete your old TSMGroupMailFix and TSMCraftLinks folders before copying the new ones in.

## 2026-11-28 (even later)

**TSM Group Mail Fix 2.0.2**
- Collapsed columns now show AH >, DE > and DNS > so you can tell which is which.
- Collapse tooltips are short: "Collapse Mail to AH alt Panel", "Expand Ignored Items Panel" and so on.
- The Send AH / Send DE tooltips no longer show the flag source and profile line.
- Select all is hidden when a column is empty, and the "Nothing flagged" lines line up across all three columns.
- The note under Ignored Items now sits right under the list: "Type /gmf opt to change Ignored Item rules".

**TSM Craft Links 2.0.2**
- Cleaner help text at the top: Left-click links mats for the queued amount, Shift-Left-click for a single craft.
- Hover tooltip says "Preview of message (Guild):" (or whatever chat you're in). Holding Shift switches the preview and the item count to a single craft.
- Collapse tooltip is just "Collapse Craft Links Panel" / "Expand Craft Links Panel".

## 2026-11-28 (later)

**TSM Group Mail Fix 2.0.1** and **TSM Craft Links 2.0.1**
- Tooltips now show up at your mouse instead of over the top of the panel.
- The scrollbar only shows when the list is actually too long to fit.
- The collapse button is now a clear < (collapse) / > (expand).
- Craft Links: the help text at the top wraps instead of getting cut off. Same for the note under Ignored Items in Mail Fix.

## 2026-11-28

**TSM Group Mail Fix 2.0.0**
- New side panel next to the mailbox (Blizzard's or TSM's) with three columns: Mail to AH alt, Mail to DE alt, and Ignored Items.
- Each column has its own Send button, Select all, and tick boxes.
- Unticked items now stay unticked until you log out or /reload, so you don't have to untick them every mailbox visit.
- Ignored Items lists flagged items that aren't being mailed and why: in a Do Not Mail group, or ungrouped with "Skip ungrouped items" on. It starts collapsed.
- Collapse any column with the < button, expand it with >. Remembered between logins.
- New "Mailbox panel background" slider in /gmf opt to make the panel more or less see-through.

**TSM Craft Links 2.0.0**
- The Link Mats button and popup are replaced by a side window on TSM's Crafting window, listing every queued craft. It collapses with < / >, also remembered between logins.
- Click a craft: its mats for the queued amount go in your chat box. Shift-click: the mats for 1x.
- Nothing posts on its own anymore. You check it and press Enter.
- Hover a craft to see exactly what goes in the chat box and which chat it's headed to. Hold Shift to see the 1x version.
- The "All queued items" option is gone; one craft at a time.

## 2026-11-27

**TSM Group Mail Fix 1.9.0**
- New tick-box list under the Send buttons: one row per item, split by AH / DE, all ticked to start. Untick anything you want to keep and it's left out of the mail. Everything ticks again next time you open the mailbox.
- With "Skip ungrouped items" on, a blue Ungrouped (N) box shows how many items are being held back. Hover it to see which ones and how to fix it.

## 2026-11-24

**TSM Group Mail Fix 1.8.3**
- Lighter at the mailbox: one bag scan for both buttons, and less work keeping the buttons in place.

**TSM Craft Links 1.2.2**
- Small cleanup, no changes you'll notice.

**TSM Group Mail Fix 1.8.2**
- Scans the reagent bag too, so reagents like Raw Rockscale Cod get mailed.
- Profiles follow realm and faction, with a setup window the first time you log in on a new one.
- Profile section reworked to match the standard Ace3 layout (Reset, New, Set active profile, Copy From, Delete).
- Save button pinned to the bottom of the options page.

**TSM Craft Links 1.2.1**
- Posts as `Mats for [Item]x3: [Mat]x2, ...`, with every mat's count shown.

## 2026-11-23

- First releases: TSM Group Mail Fix and TSM Craft Links.
