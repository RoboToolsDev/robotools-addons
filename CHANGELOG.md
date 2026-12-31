# Changelog

## Unreleased

**Suite**
- Play on more than one WoW account? You can link them now! Your TSM groups, mail lines, Equipment marks, levers and tooltip settings stay the same on all of them. Look for Linked Accounts in the settings.
- The Profiles page is gone. RoboTools goes by the realm and faction of the character you're on, and your mail lines come along as they were. If a few realms or factions shared one RoboTools profile, each has its own copy now. Your TSM profiles aren't touched.
- Turning off help tooltips now also hides the ones that say why something is grayed out.
- "Already applied" now tells you when an item in your bags is still waiting to go into one of RoboTools' groups.
- When Apply would only change how a custom source shows its number, the preview now says so. It used to be blank.
- Soulbound gear you can disenchant no longer says No Suggestion when the auction house would've paid the most. It says Disenchant or Vendor now, whichever pays more.
- If TSM has none of RoboTools' custom sources, changing a lever now changes the Suggest right away.
- The error report (`/rts errors`) now also lists errors from other addons and the game, unless you use BugSack, which keeps those itself. It never did on WoW Forever.

**RT Bags**
- Opening your bank for the first time in a fight no longer leaves you with items you can't use until you reload. They work again once the fight is over.

**RT Group Picker**
- When closing your bags cancels changes, chat now says what was cancelled and what's still waiting.
- Taking an item off Equipment only says it worked when it did.
- An item you just moved no longer ends up in no group at all. It could happen after renaming or moving its Do Not Sell group, after switching your TSM profile and back, or when you renamed or deleted its old or new group in TSM before the Sync.
- An item you put in a new Do Not Sell group stays there when you rename that group before the Sync.
- Moving an item into a group and then deleting that group no longer says TSM didn't keep it after the Sync.
- Put an item in a group that isn't inside another one and then delete that group, and the item shows in no group right away. It used to show in its old group until the Sync.
- An item that's already Do Not Sell isn't told to go into a Do Not Sell group anymore.
- Fixed two words running into each other in an item's Properties.

**RT Mail**
- A new mail line no longer gets the items you'd added with + to a line you removed.
- An item whose mail line has no character yet now says that, instead of saying no line picks its group.
- Chat only says "Sent" once the mail really went. If the game asks whether you know the person and you press Cancel, the items go back to your bags and Send works again.
- Send with TSM's own Send page open no longer mails an empty letter for 30 copper. Chat tells you to click Inbox in TSM's window first.
- The "not an alt" question only ever mails the name it shows. If that line's character changes while the question is up, nothing is sent. If the new name isn't an alt either, it asks again. It also closes with the mailbox now.

**RT Tooltip**
- If your show key is set to both a keyboard key and a mouse button, holding the mouse button works now too.
- Vendor Sell is now right on an item with used charges, like a mana oil you've already used.
- Fixed an error that could pop up in a fight when you pressed Shift with your mouse over a player or mob.

## 2026-12-26

**RoboTools TSM Suite 2.4.2**

Renamed TSM profiles keep their groups, simpler TSM backups, and crafting info on more items.

**Suite**
- Rename or duplicate a profile in TSM and RoboTools still knows your groups in it.
- If you rename your RoboTools profile in TSM, updates go to it instead of a new copy.
- Backups now sit under TSM Sync. They hold your TSM setup and your Do Not Sell groups, never your RoboTools settings.
- Resetting RoboTools settings can't be undone anymore. It asks first, and never touches your TSM.
- Removed Export and Import a setup. TSM can already share your groups.

**RT Bags**
- New loot keeps its glow until you open your bags, even if you press Esc first.

**RT Mail**
- Other, Junk and Full Inventory are no longer in the list of groups to mail. Picking them never sent anything.

**RT Tooltip**
- Crafting info now shows on anything that can be crafted, even if none of your characters can make it.

**Bug Fixes**
- Various bug fixes.

## 2026-12-22

**RoboTools TSM Suite 2.4.1**

Various logic changes that prevent certain items from populating in the TSM Destroying window (Disenchanting), and essences will now automatically be picked up by the default auctioning operation.

**Suite**
- TSM's post scan no longer skips your essences, so you don't have to post them by hand.
- If your group is marked Do Not Sell, those items will not show up in the TSM Destroying window to disenchant.
- Go to /rts opt and click Apply on the Suite page for this fix to take effect.

**Bug Fixes**
- Various bug fixes.

## 2026-12-22

**RoboTools TSM Suite 2.4.0**

Easier bags and groups, crafting and disenchant info in your item tooltips, and help tooltips you can turn off in settings.

**Suite**
- Help tooltips can now be turned off in settings.

**RT Bags**
- Mouse over your free slots to see how much room is left in each bag.

**RT Group Picker**
- Mouse over an item in your bags and its group lights up.

**RT Mail**
- Mail tabs now show the mail character's name.
- "Ask before mailing" is gone. You still get a popup before mailing a character that isn't yours.

**RT Tooltip**
- You can now add crafting info to your tooltip: mat costs and your profit.
- You can now add disenchant info too: the possible mats, the odds and what they're worth.
- If you're seeing TSM's crafting and DE info too, hit Apply on the Suite page to turn it off.
- Vendor, DE and AH suggestions are one line now. Gear you're wearing says DNS (Do Not Sell).
- You can add your own headers and dividers.

**Bug Fixes**
- Various bug fixes.

## 2026-12-20

**RoboTools TSM Suite 2.3.2**

Under-the-hood work for the next game patch, better default prices and shorter TSM Sync wording.

**Suite**
- TSM Sync and Backups have shorter wording, and Backups moved down next to Help.
- Improved default prices: Item Value and post prices follow the current min buyout, a troll-low listing can no longer pull prices down during a crash, and cooldown mats like Mooncloth use their AH price. Click Update TSM on the Levers page to apply them.

**RT Bags**
- Ready for WoW Forever's next patch (1.60.2): your bank's bag slots keep showing after it goes live.

**Bug Fixes**
- **RT Bags:** Loading your bag slots no longer stops with a "script ran too long" error.
- **Suite:** Apply, Restore and Update TSM now reload first, so waiting group changes can't block them.

## 2026-12-17

**RoboTools TSM Suite 2.3.1**

**Action required:** restart the game after updating.

/rts setup is a guided tour now, RoboTools gets a TSM profile of its own with one simple pick, and every page has its own Reset.

**Suite**
- /rts setup is a tour of the settings window now, instead of a welcome page. The first time, the settings open with a welcome over them: Yes starts the tour, Cancel leaves you in the settings with no tour. After that, /rts setup starts the tour right away.
- The backup taken before a setup is named Before setup now, not Backup 01, and Before import for a setup someone shared.
- Preferred TSM Settings list all ten TSM price sources in the gathering order. Keep my TSM groups brings that order too, but only while your profile still has TSM's own, and it says so before you click.
- Every module's page has its own Reset button within its module settings panel.

**RT Tooltip**
- The settings panel should be easier to use.
- A custom price source now gives you a description of where it is from in the hover tooltip.

**RT Mail**
- RT Mail setup should be more user friendly.

**Bug Fixes**
- **Suite:** Sync no longer offers RoboTools' groups before you've finished /rts setup.

## 2026-12-16

**RoboTools TSM Suite 2.2.1**

**Action required:** restart the game after updating.

A one-page setup that can add RoboTools to your own TSM profile, a Levers page for every number behind the Suggest, and cleaner settings pages with hover tips that work the same everywhere.

**Suite**
- Setup is one welcome page now, with only what you need. Type /rts setup: everything is already picked, one Set up click, one reload, then the full settings open. No more welcome popup or step-by-step screens.
- The welcome page says what Use RoboTools' TSM settings will change before you click, and backs up your setup first. Untick it and nothing is written to TSM. When you run it again, that box is only ticked if there's a newer version of the settings.
- Two ways to use RoboTools' TSM settings, on the welcome page and the Suite page: Add to my profile (the default) puts RoboTools' groups, operations and price sources into the TSM profile you're on and keeps everything of yours; Start fresh in a new profile gives RoboTools a TSM profile of its own, like before. Neither deletes anything, and both back up first. Already have a group named like one of ours? Yours stays, and ours is called "Name (RT)". Groups of yours with no operations stay Do Not Sell, so nothing you keep starts selling.
- Another bag addon (like Baganator) goes off in the same reload. Untick RT Bags to keep it.
- Cancel closes it and changes nothing. Running /rts setup again starts from your current picks, and your RT Mail lines stay.
- The Suite's settings page has a new order: TSM Sync and Backups first (the Preferred TSM Settings with your TSM profile pick on top, Share a setup with Export and Import, and your saved backups), then Look and Feel, Modules and Help. In Help, Report it on GitHub opens the address so you can copy it.
- New Levers page under the Suite: every number RoboTools' default logic uses, each with its default and a Reset. Change one and click Update TSM to write it into your TSM custom sources.
- Applying RoboTools' TSM settings adds only the 11 custom sources TSM actually reads, built from your Levers, and takes out old RoboTools sources nothing uses anymore (after the backup). A source of yours with the same name stays, and numbers you'd tuned in our old sources carry over into the Levers.
- RoboTools only numbers its own groups now. Your groups keep their names at Sync, and it no longer asks to number them.
- Hover tips work the same everywhere: cut-off text shows in full right where it sits after a short pause, and tips sit beside what you hover.
- Backups read Backup 01, Backup 02 and so on, with the date and time, and each keeps its number. The one that matches your TSM and RoboTools settings right now says (Active). The backup Restore makes first is named Before restore. The Profiles page marks your active profile the same way.
- A backup made with another TSM version says what Restore would skip, like "operations skipped", and only when something won't fit. Hover it for the full list.
- Show minimap button replaces Hide minimap button. Your old choice carries over.
- Every backup now holds your RoboTools settings too, and Restore puts them back along with your TSM setup. Backups from before this update restore your TSM setup only. Export strings still share only your TSM setup.
- Reset RoboTools Settings in Help puts every RoboTools setting back to its default, like a fresh install. It never touches your TSM and backs up first: restore Before reset in Saved backups to get your settings back.
- On a new PC, after restoring an older backup, or with your RoboTools settings file gone, RoboTools picks its own groups in TSM back up at login. No more "RT and TSM are out of sync!" for groups that are already there, and nothing gets written to TSM.
- With more than one TSM profile, RoboTools' groups in one profile no longer make a group of yours with the same name in another profile look like RoboTools'. No more false "out of sync", and your items stay in your group.
- The settings sidebar and the Modules list follow one order: RT Bags, RT Group Picker, RT Tooltip, RT Mail, RT Mat Link.
- Login is quieter: all of RoboTools' chat lines come together a few seconds in. Until you set up, it's just one line pointing to /rts setup, and after Set up, one line saying what it did.

**RT Mail**
- RT Mail starts blank, and nothing makes you pick who gets mail. Each line reads "these groups of items get mailed to this character", on RT Mail's page and in /rts setup.
- The character list never offers the character you're on.
- Tabs and the Send button are named for the character (Send Bankalt (5)), and mail subjects for the first pick (TSM AH).
- Mail lines pick groups only. The Auction, Disenchant and Vendor picks became the Suggest > AH, Disenchant and Vendor groups, which mail the same items, so nothing you set up changes.
- Your mail lines alone decide what gets mailed. Anything in a group a line picks gets mailed, even if its Suggest says Vendor or Do Not Sell. Do Not Mail groups, Skip ungrouped and the vendor hold are gone.
- Each line reads Send [Item Groups] > To [Character]. It turns green when it's good to go, and a red side tells you why when you hover it. The minus at the end removes the line, and a group can sit on one line only.
- Do Not Send lists everything else you could mail: Grouped items ignored, Not on any line and Ungrouped.
- Grey items stay out of RT Mail unless you tick Show junk items on its page.

**RT Bags**
- The page has one Look and Feel section (Sort, Also tidy your real WoW bags, Highlight newly looted items), and Sections is now Item Groups. Each checkbox says Show in bags or Hide in bags.
- No Suggestion gets its own checkbox, under Suggest in Item Groups and in the Group Picker. It starts off on a new install. It shows (RT) like RoboTools' other groups, and a question mark as its Group Type.
- RoboTools' own boxes in your bags show (RT) after their name.
- Look and Feel has a checkbox for each mark RT Bags puts on your items: Highlight items you can't use, Dim items whose group is open and Mark Equipment items. All start on, so your bags look the same until you change them.

**RT Tooltip**
- The page has Visibility Settings (Show Tooltip, Show Stack Prices) and one Tooltip Settings box, with Reset at the top and Use RT Default Tooltip Settings.
- Hover any source to see where it comes from: Blizzard, TSM, RoboTools or the addon that adds it.
- Drag a line by its row to reorder it. No more grip.
- Prices read like your bags now: gold with commas on big numbers. The Flag Editor shows them the same way.

**RT Group Picker**
- Every item you have now shows under its group, not only the ones waiting on Sync, so you can right-click or drag any of them. A group with items starts folded, and big profiles stay quick.
- Drag an item's row into the empty room under the groups to take it out of its group.
- New groups go at the bottom, in the order you made them, and stay that way in TSM after Sync.
- Do Not Sell now comes straight from TSM: any group with no operations in TSM is a Do Not Sell group, whatever it's called. Setting it from a group's right-click menu still waits for Sync, and Cancel leaves nothing behind.
- Remove Do Not Sell is grayed out when no group above has a TSM operation to give back. Hover it to see why.
- Hover a group name that's cut off with "..." and the full name shows right over it, where the dots are.

**Bug Fixes**
- **Suite:** RoboTools and TSM can no longer disagree about a Do Not Sell group (like after you delete a group in TSM and make it again). What your bags show is what TSM will do.
- **Suite:** After updating, a group you'd set to Do Not Sell that still has operations in TSM shows up as one waiting change, with a chat line. Sync keeps it Do Not Sell, Cancel lets it sell.
- **Suite:** A long pick list (like RT Mail's groups) keeps its place when you tick something, instead of jumping back to the top.
- **RT Mail:** Items to Send no longer flashes after you click Send.
- **RT Bags:** The button that turns off another bag addon fits its text now, Baganator included.
- **Suite:** Switch your theme in TSM and RoboTools follows the next time you open one of its windows or hover an item, the settings window and the setup text included.
- **Suite:** Dragging a long line on RT Tooltip's page cuts its name at the edge of the box instead of running past it.
- **Suite:** A broken setup string says it isn't valid instead of throwing an error.
- **RT Group Picker:** An item in one of your equipment sets reads Equipment in its Properties too, like the line above it.

## 2026-12-11

**RoboTools TSM Suite 2.1.3**

**Action required:** restart the game after updating.

Fewer popups, a /rts shortcut to each module's settings, and fixes for right-clicks over our windows and bag and Group Picker refreshes.

**Suite**
- Type /rts and a module's name to open its settings: /rts bags, /rts mail, /rts matlink, /rts tooltip, /rts grouppicker. The RT Mail readout that used to be /rts mail is now /rts status.

**RT Bags**
- No more popup at login when another bag addon (like Baganator) is on. You get one chat line instead, and /rts bags opens the page with a button to turn it off.

**RT Mail**
- When TSM's mail window gets stuck (a TSM bug), chat tells you to type /reload instead of a popup taking over your screen.

**Bug Fixes**
- **Suite:** Right-clicking an empty part of any RoboTools window (like your bags) cancels a spell waiting on your cursor, like Disenchant (out of combat), and puts a picked-up item back, same as right-clicking the world.
- **Suite:** Keybinds on your middle and side mouse buttons now work over our windows too.
- **RT Bags:** Adding, moving or removing an item from a group in TSM shows in your bags within a second, Suggest included.
- **RT Group Picker:** Opening your bags in combat no longer throws errors from the Groups sidebar the first time it shows.
- **RT Group Picker:** A group's sync mark goes gray when a change is waiting in any of its subgroups, so you can find it with the group folded. The Items column counts subgroups too.

## 2026-12-10 (evening)

**RoboTools TSM Suite 2.1.2**

**Action required:** restart the game after updating. A /reload isn't enough this time. 2.1.2 is a quick follow-up to 2.1.1: same fixes, plus new settings out of the box (our preferred TSM settings, the tooltip's default lines, and where your windows start).

**Suite**
- RoboTools Preferred TSM Settings are updated: a full set of RT Default operations, and the custom sources that only copied a TSM price are gone. The Apply button on the Suite page glows when there's something new for you (your setup is backed up first).
- New installs start with the window background at 100% and the minimap button off. Turn it on in /rts opt; the RT gear on our windows opens the settings too.

**RT Tooltip**
- Default lines now include Current Listings and Avg Sold Per Day, with new colors for Vendor Buy, Suggest: Disenchant and Suggest: Vendor Item. If you never changed your lines you get them automatically, and Reset to defaults gets you there too.

**RT Bags**
- Equipment, Quest and Keys start folded; Suggest, Other, Full Inventory and your own groups start open (only where you haven't folded or opened one yourself).
- Your bags and bank open in a new spot until you drag them.

**RT Mail**
- The panel next to your mailbox starts closed on a new install. Click its tab to open it.

**Bug Fixes**
- **Suite:** Right-click menus and popups no longer throw "Interface action failed because of an AddOn" when you press keys in combat.
- **RT Bags:** The Cancel button at the bottom of your bags is now clickable all the way across. The gold tooltip was sitting on top of it.

## 2026-12-10

**RoboTools TSM Suite 2.1.1**

**Action required:** restart the game after updating. A /reload isn't enough this time. 2.1.1 is a small fix release for two things you may have run into in combat and in your bags.

**Bug Fixes**
- **Suite:** Right-click menus and popups no longer throw "Interface action failed because of an AddOn" when you press keys in combat.
- **RT Bags:** The Cancel button at the bottom of your bags is now clickable all the way across. The gold tooltip was sitting on top of it.

## 2026-12-09

**RoboTools TSM Suite 2.1**

2.1.0 includes logic changes that keep RT and TSM in sync much better, UX Improvements across all modules (straight from /rts setup), and players should find that items with our auction suggestion are no longer blocked when posting from TSM's auction house.

**Suite**
- Sync and Cancel buttons at the bottom of the Group Picker and your bags let you see when TSM and RT are out of sync, and prep a reload or a cancel instantly.
- Changes you make in TSM now show up in RoboTools right away, so you're never looking at an old list.
- /rts sync command is now available, if for some reason the buttons disappear in the RoboTools UI.
- /rts setup improvements: using our preferred settings is recommended! Feel free to cancel the setup any time and choose your own.
- RT now tells you at login if the TSM Desktop App is missing, since that's where your auction prices come from.
- Removed the flag editor from player's view. It wasn't supposed to be there yet :)

**RT Bags**
- Your bags and bank now open taller than wide.
- Your bags now list your groups in the same order as the Group Picker, so everything's where you expect it.
- The settings panel for RT Suite should now sync live with any open module. ex: opening the bags and adjusting the window opacity in /rts opt will now happen in real time, instead of the next time you open the module.
- Junk is now hidden by default, you can turn it back on in /rts opt or the Group Picker.

**RT Tooltip**
- The Suggest line now tells you why an item is kept: DNS > Equipment, DNS > Quest or DNS > Keys.
- Essences, herbs and ore now say Post Auction or Vendor instead of Disenchant.

**RT Group Picker**
- Search now sits on top and every group starts folded
- Items now only show under a group while their move is waiting on Sync. The item(s) will retain their dragged position until you press Sync to reconcile with TSM.
- You can now right-click a subgroup inside a Do Not Sell group and set it back to selling, so you can sell part of a kept group.
- The Group Picker now won't put gear you can't wear in Equipment, or non-keys in Keys, so those groups stay clean.

**RT Mat Link**
- This function now works directly in the TSM Crafting UI. Shift-click a line in TSM's crafting queue to post total mats for the queued item, or Shift-click a line in the recipe list to post only for a single craft.

**Bug Fixes**
- **Suite:** Sync now builds any missing RoboTools groups, so grayed-out groups after a 2.0 setup work again.
- **RT Mail:** The group selection dropdown in Settings (/rts opt) now shows synced RT and TSM Groups. You can now send mail to a character by selecting the group in /rts opt > RT Mail.
- **RT Mail:** The character list in Settings now always has the character you're on, and will populate with available alt characters as you log into them at least once (or you have an existing TSM profile).
- **RT Group Picker:** The Sync button doesn't get blocked by the game anymore and /rts sync can be run any time to go back to the last saved sync between RT and TSM.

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
