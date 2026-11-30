# RoboTools Addons

Small World of Warcraft addons and fixes for **WoW Forever**. The current ones work alongside [TradeSkillMaster](https://tradeskillmaster.com/) (TSM 4.15+) and need TSM installed.

| Addon | Version | What it does |
| --- | --- | --- |
| **RoboTools TSM Suite** | 1.2.0 | QOL fixes for TSM in one addon, each one a module you can turn on or off. Replaces TSM Group Mail Fix 2.2.0 and TSM Craft Links 2.1.0. |

**Modules**

- **Group Mail Fix:** adds a window to the mailbox (Blizzard's or TSM's) with Mail to AH alt and Mail to DE alt tabs. Each Send click mails up to 12 bag items that your TSM flag sources (`zpostaucnow`, `zdenow` by default) mark, to that tab's alt. Hit - on anything you want to keep, or + to send something that's held back. Skips soulbound items, anything in a Do Not Mail group and anything your vendor flag (`zvendornow`) says to vendor; Do Not Send shows what's held back and why.
- **Craft Links:** adds a side window to TSM's Crafting window listing your queued crafts. Click one and `Mats for [Item]x3: [Mat]x2, ...` goes in your chat box; shift-click for 1x. Nothing is sent until you press Enter.
- **Price Tooltip:** adds a block to item tooltips with whichever TSM sources you pick, in your order, with your own names, formats (gold, %, count, flag) and colors. Shows always, or only while Shift / Ctrl / Alt is held. Hold Shift on a stack to see gold values for the whole stack. Gold lines can show TSM's market trend arrow (`[▲3%]`).

## Install

1. Close WoW.
2. Download the **[RoboTools Addons folder](https://drive.google.com/drive/folders/1A6f2IFsPDtPOCGIdeDhAtpYZ0bZHTMAD)** from Google Drive (download arrow at the top) and extract the zip.
3. Copy the `RoboTools_TSMSuite` folder into
   `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\`.
   Delete an older `RoboTools_TSMSuite` folder first.
4. Launch WoW and make sure RoboTools TSM Suite is checked under AddOns.

## Setup

Everything is under **Options > AddOns > RoboTools TSM Suite** (click the + for each module's page), or type `/robotools opt`. The Suite page turns modules on or off and has the settings they share (panel background, minimap button, Match TSM's theme).

**Group Mail Fix:** its settings page opens on its own the first time you log in on a realm and faction. Enter your AH and DE alts, full name with surname, and click Save. `DNS` is set as a Do Not Mail group by default.

**Craft Links:** no setup. Open a profession in TSM and queue something; the Craft Links window sits on the right. Click a craft (or shift-click for 1x), then press Enter.

**Price Tooltip:** works out of the box with the guide's custom sources. To change it, open its page: + adds a source, - takes it off, drag the grip on the right to reorder, then Save. Turn off the Custom Sources lines in TSM's tooltip settings (`/tsm` > Settings > Tooltip Settings) so they don't show twice.

Type `/robotools` (or `/rts`) for all commands.

## Notes

- One hardware click per mail and per chat post; nothing is sent automatically, per Blizzard's addon rules.
- The flag sources come from the TSM custom sources in the full setup guide; any TSM source that returns 1 works.

## Found a bug?

[Report it here](https://github.com/RoboToolsDev/robotools-addons/issues/new/choose) (free GitHub account needed). Type `/robotools errors` in game and paste what it shows; a screenshot helps a lot too.

Made by MrSKRobot, with assistance by Tobor (Claude).
