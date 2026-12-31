# RoboTools: TSM Enhancement Suite

A helper for [TradeSkillMaster](https://tradeskillmaster.com/) (TSM) on **WoW Forever**. It checks every item you pick up and tells you the best thing to do with it: post it, disenchant it, vendor it or keep it.

I made it to help some friends get started with TSM a bit quicker, so you don't have to be a TSM expert to use it.

**Version 2.4.2** · [Get it on CurseForge](https://www.curseforge.com/wow/addons/robotools-tsm-enhancement-suite)

## What you need

- [TradeSkillMaster](https://www.curseforge.com/wow/addons/tradeskill-master) (TSM 4.15+)
- The free TSM Desktop App from [tradeskillmaster.com](https://tradeskillmaster.com/), with your realm added in it. It installs TSM's App Helper, and that's where the auction house prices come from. Without it, RoboTools can't tell you when to post or disenchant something.

## Getting started

1. Install RoboTools from [CurseForge](https://www.curseforge.com/wow/addons/robotools-tsm-enhancement-suite). The CurseForge app keeps it up to date.
2. Log in and type `/rts setup`. A short tour walks you through the settings that matter, and everything's already picked for you.
3. Click **Finish**. It asks first, backs up your TSM setup, then reloads once.

Now press **B** and mouse over something in your bags.

## What's in it

You can turn each part on or off in the settings (`/rts opt`), except RT Setup, which is always there.

### RT Tooltip
Shows what an item's worth and what to do with it when you mouse over it.
- One **Suggest** line: Post Auction, Disenchant, Vendor Item or DNS (Do Not Sell). It says No Suggestion when nothing fits
- Any TSM price you want, in your own order, names and colors
- Crafting costs and your profit, and what an item can disenchant into
- Hold Shift on a stack to see what the whole stack's worth

### RT Bags
Your bags and bank, sorted into groups by the best way to sell each item.
- Your own TSM groups show up right next to ours
- Add, move, fold or turn off any section
- Nothing moves while your bags are open, so you don't sell something by accident
- **Sort** tidies your real bags and bank too

### RT Group Picker
Your TSM groups next to your bags, kind of like a file explorer.
- Drag an item onto a group to put it there
- Mouse over an item and its group lights up
- Mark a group Do Not Sell and TSM leaves everything in it alone
- Click **Sync** before you close your bags to save your changes to TSM. It backs up first, then reloads

### RT Mail
Mails groups of items to your other characters.
- Pick which groups go to which character once (in `/rts setup` or on its settings page), then it's a click per mail
- Works with Blizzard's mailbox or TSM's
- Hit **-** to keep something, or **+** to send something it held back
- Asks first if the character isn't one of yours (or on an account you linked)

### RT Mat Link
Shift-click a craft in TSM and all its mats go in your chat box, ready to send. Nothing's posted until you press Enter.

### RT Setup
Sets TSM up to work with RoboTools, and keeps backups of your TSM setup.
- **Keep my TSM groups** adds our groups next to yours
- **Start fresh** gives you a clean TSM profile with only ours
- Either way it uses its own profile, so the one you were on isn't changed

### Linked Accounts
Play on more than one WoW account? Link them once and RoboTools keeps them the same, so you only sort your stuff once!
- Your TSM groups cross over, with their items and operations
- So do your mail lines, Equipment marks, levers and RT Tooltip settings
- Change something on one and it shows up on the others while they're in the game together. If one was away, it catches up later
- To start, log in on both, open the settings (`/rts opt`) and look for **Linked Accounts** on the main page

## Commands

| Type this | To |
| --- | --- |
| `/rts` | see every command |
| `/rts opt` | open the settings |
| `/rts setup` | take the tour again (it doesn't clear anything) |
| `/rts bags`, `/rts grouppicker`, `/rts tooltip`, `/rts mail`, `/rts matlink` | open that part's settings |
| `/rts errors` | see errors to copy into a bug report |

## Good to know

- **One click per mail and per chat message.** That's Blizzard's rule for addons, so nothing gets sent on its own.
- **Already use Baganator or another bag addon?** RT Bags stays out of the way while it's on. The tour asks before it turns that one off, or you can do it later from `/rts bags`. Untick RT Bags in the tour if you'd rather keep yours.
- **Seeing prices twice in your tooltip?** Turn off the Custom Sources lines in TSM: `/tsm` > Settings > Tooltip Settings.
- **Used TSM Group Mail Fix or TSM Craft Links before?** Those are RT Mail and RT Mat Link now, so you don't need the old ones.

## Found a bug?

[Report it here](https://github.com/RoboToolsDev/robotools-addons/issues/new/choose) (you'll need a free GitHub account). Type `/rts errors` in game and paste in what it shows. Screenshots help a lot too!

## The details

Every setting and odd case, for when you want to know exactly how something works.

<details>
<summary><b>How it decides what to suggest</b></summary>

- Grey items always say Vendor, unless you keep them.
- Equipment, quest items and keys are always kept.
- So is anything you can't sell or move, like your hearthstone.
- To keep anything else, put it in a Do Not Sell group, like TSM's `DNS` group.
- A TSM group with no operations counts as Do Not Sell. Give it one and its items get suggestions again.
- **Levers** in the settings are the numbers behind it, like the sale rate and the post prices. Each one shows its default and has a Reset. Click **Update TSM** when you're done: it backs up first, then reloads.

</details>

<details>
<summary><b>RT Tooltip</b></summary>

- It can show all the time, or only while you hold Ctrl, Alt, Shift or a key you pick.
- On its settings page, **+** adds a line, **-** takes it off, and you drag a line to move it.
- **New Header** and **New Divider** split your lines up. Drag a header and its lines come along.
- Gold lines can show TSM's market trend, like `[▲3%]`.
- Crafting and Disenchant take the place of TSM's own. TSM's Mill, Prospect, Transform and Vendor Trade values go off with them, and you can turn those back on in TSM's tooltip settings.
- A disenchant chance says "about" when the guides don't agree on it.
- **Reset RT Tooltip Settings** puts our lines back.

</details>

<details>
<summary><b>RT Bags</b></summary>

- Mouse over your free slots to see how full each bag is. Click them to see and swap your bags, or to buy bank slots at the bank.
- On its settings page, drag the rows to change your layout, or add a section for any TSM group.
- You can turn off the glow on new loot, the red edge on items you can't use, and the other marks under **Look and Feel**.
- Sort combines stacks and fills special bags first.

</details>

<details>
<summary><b>RT Group Picker</b></summary>

- It's part of RT Bags, so turning RT Bags off turns it off too.
- Right-click a group to rename it, delete it, add a subgroup, mark it Do Not Sell, or show it in your bags.
- Right-click the empty space under your groups to make a new one.
- To take an item out of its group, drag its row in the list to that same empty space.
- **Cancel** throws your changes away. So does closing your bags or a plain /reload before you Sync, but anything you moved into a Do Not Sell group stays, so TSM can't post it by accident.
- Do Not Sell takes TSM's operations off a group at the next Sync. Turn it off and they come back.
- Mark an item as **Equipment** to keep it without moving it out of its TSM group.

</details>

<details>
<summary><b>RT Mail</b></summary>

- Each line on its settings page is "send these groups to this character". Any character works, even your main. If you type the name, use the full name with the surname.
- Each realm and faction has its own lines, and RoboTools uses the ones for the character you're on.
- A line turns green when it's good to go. A red side means a group is gone or TSM hasn't seen that character. Mouse over it to see why.
- Each click sends up to 12 items.
- If two lines could take the same item, the more specific group wins.
- Your lines decide what gets mailed, even if the item says Vendor or DNS.
- Soulbound items never go. Grey items only go if you tick **Show junk items**.

</details>

<details>
<summary><b>RT Mat Link</b></summary>

- In TSM's crafting queue you get the mats for the whole line. In the Crafting window you get the mats for one craft.
- Long lists come in parts, so shift-click again for the next one.
- Want the plain recipe link back? Untick "Shift-click links mats instead of the recipe" on its settings page.

</details>

<details>
<summary><b>Linked Accounts</b></summary>

- Type the other character's name, click **Link**, then do the same on the other account. Got a third one? Link it to either of them.
- Only link accounts that are yours. A linked account can change your TSM groups and who your mail goes to, so if someone asks you to type their name in there, don't.
- The first time, you pick which account to keep. The other one's settings are replaced for good. It asks again before it replaces that account's TSM groups, and those get a backup.
- The groups show in RoboTools right away. Click **Sync** to put them in TSM the first time, and after that any reload or logout does it too. It makes a backup before the first one each day, and before any that takes a lot out of TSM.
- The newest change wins, and that goes for deletes too.
- While accounts are linked, closing your bags or a /reload doesn't throw your group changes away. **Cancel** still takes back your own.
- If most of your groups are suddenly gone from TSM, like after resetting your TSM profile, nothing's sent to your other accounts until you say if you meant to delete them.
- Only the TSM profile you were on when you linked is shared.
- Window sizes, how your bags look and which parts are on stay separate.
- The trash can unlinks an account. It keeps its groups and settings.

</details>

<details>
<summary><b>RT Setup and your TSM</b></summary>

- It makes a TSM profile named "RoboTools" and moves every character on your account to it, so they all see the same groups.
- To go back, pick your old profile under "Every character uses".
- If one of your groups has the same name as one of ours, yours keeps it and ours gets "(RT)" on the end.
- It backs up first and deletes nothing. Your backups are under **TSM Sync** on the main settings page.
- Restoring a backup brings back your TSM setup. It never changes your RoboTools settings.
- **Reset RoboTools Settings** puts every setting back to its default and never touches TSM. It can't be undone, so it asks first.

</details>

<details>
<summary><b>Everything else in the settings</b></summary>

- **Show help tooltips** can turn our help tooltips off, or only show them while you hold a key. Prices and group info always show.
- **Show minimap button** is off until you tick it.
- RoboTools follows your TSM theme, so if you change it there, our windows change too.

</details>

<details>
<summary><b>Install it by hand</b></summary>

1. Close WoW.
2. Download the latest file from the [CurseForge page](https://www.curseforge.com/wow/addons/robotools-tsm-enhancement-suite) and unzip it.
3. Delete the old `RoboTools_TSMSuite` folder if you have one, then copy the new one into `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\`.
4. Start WoW and make sure RoboTools: TSM Enhancement Suite is checked under AddOns.

</details>

---

Made by RoboToolsDev. Free and open source (MIT, see LICENSE). Not affiliated with or endorsed by TradeSkillMaster. The theme's color math comes from TradeSkillMaster's LibTSMUtil (MIT), so our colors match TSM's.
