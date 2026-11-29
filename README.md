# Silvermyst Ledger

A guild addon for **Silvermyst Smugglers** on World of Warcraft: Forever. It keeps a record of:

- every guild member's **level, class, race, rank** and when they were last online
- each member's **primary spec** (plus off spec with dual spec) and **professions** with skill levels
- the **guild bank** contents and gold, or the bags and bank of any **bank alts**

Everything is saved per character in `WTF/.../SavedVariables/SilvermystLedger.lua`, so the record persists between sessions, and can be exported as CSV.

## Install

1. Copy the `SilvermystLedger` folder into the Forever client's `Interface/AddOns/` folder. In the `World of Warcraft` install folder, Forever has its own subfolder beside `_classic_era_` and `_retail_` (probably `_forever_`).
2. Restart the game, or `/reload`, and make sure "Silvermyst Ledger" is enabled in the AddOns list on the character screen.

## Use

| Command | What it does |
| --- | --- |
| `/sml` (or `/ledger`) | Open or close the ledger window |
| `/sml roster`, `/sml bank` | Open on the roster or guild bank tab |
| `/sml lottery` | This week's lottery entries and prize, and past winners |
| `/sml banker [name\|clear]` | Officers: choose the Guild Banker who pays lottery winners (no name: this character) |
| `/sml who <name>` | Print one member's record in chat |
| `/sml sync` | Ask online members for their data and share yours |
| `/sml bankalt` | Mark the current character as a guild bank alt (toggle) |
| `/sml export`, `/sml exportbank` | Copyable CSV of the roster or the bank (the Export button on the lottery tab exports past draws) |
| `/sml prune` | Forget members who have left the guild |
| `/sml debug` | Print what the game reports for your name and talents (useful for bug reports) |

The window has a search box (matches names, class, race, spec and professions, or item names on the bank tab), and hovering a row shows details.

## How the data is gathered

- **Level, class, rank, online state** come from the guild roster for everyone, with no addon needed on their side.
- **Race** comes from the roster when the game has the member cached, from seeing them (target, mouseover, group), or from their addon.
- **Spec and professions** cannot be read for other players through the game API, so **each member needs the addon installed**. It reports its own character to the guild over a hidden addon channel, and everyone else stores it. Members without the addon show "no addon" in the window. A member can only ever report their own character.
- **Guild bank**: whoever opens the guild bank vault records every tab they can view (tabs they can't view keep what a higher rank last saw). The snapshot is then shared with every online member, and members who log in later get it automatically.
- **Bank alts**: if your guild keeps stock on bank characters instead, log in on that character and type `/sml bankalt`. Its bags are recorded whenever they change and its bank whenever it visits a banker. These snapshots are shared the same way.

The more officers and members run the addon, the more complete and current everyone's copy is.

## Weekly lottery

Every week, one character who deposited gold into the guild bank wins a share of everything deposited that week (5% by default).

- **Entries**: the first time a character deposits gold in a week, they're in the drawing. One entry per character, however much or often they deposit.
- **The week** closes **Sunday at 9 PM Pacific** by default. The guild server draws an hour later, so the last uploads still count. Percent, day, time, time zone, the delay and whether last week's winner can win again are server settings (see [`ledger-sync/README.md`](ledger-sync/README.md#weekly-lottery)). Repeat winners are allowed by default.
- **Counting deposits**: whenever someone with the addon opens the guild bank, it reads the bank's money log. Each member's addon also notes its own deposits as they happen. Both reach the server through the uploader. A deposit only counts if it reaches the server before the draw, so the more members run the uploader, the better.
- **Paying out**: an officer picks one character as the Guild Banker with `/sml banker`. When the Banker is logged in and a prize is unpaid, a window opens with **Withdraw Winnings** (works only at the guild bank) and **Mail Winnings** (works only at a mailbox, with the winner and amount filled in). It can't be closed until both are done. Then the prize is marked paid, shared with the guild and server, and announced in guild chat. Each step needs a click because WoW doesn't let addons move gold or send mail on their own. The Banker needs 30 copper of their own for postage.
- The lottery needs the guild server: the draw happens there, not in game. The **Lottery** tab in `/sml` shows this week's entries and the last winner.

## Guild server (optional)

Addons can't reach the internet, so on their own members only learn about each other while online at the same time. The optional guild server in [`ledger-sync/`](ledger-sync/README.md) keeps one shared copy for the whole guild: it runs in a Docker container, and each member runs a small uploader app next to the game that sends their SavedVariables to it and downloads everyone's merged data into `ServerData.lua`, which the addon loads on the next login or `/reload`.

## Game version

Targets the **WoW Forever** client, patch 1.60.1, **Interface 16001** (from the [warcraft.wiki.gg build list](https://warcraft.wiki.gg/wiki/Public_client_builds)). The `.toc` also lists Classic Era (11509), and the code falls back to older API names where Forever might differ. If a Forever patch changes the interface number and the addon shows as "out of date", update the first line of `SilvermystLedger.toc` or tick "Load out of date AddOns".

Not yet confirmed in-game: whether Forever has the guild bank vault (both vault and bank-alt modes are built in for that reason), and the exact profession API. On a non-English client, professions are found by the "Professions"/"Secondary Skills" headings, which may need a translation.

## Tests

The logic runs outside the game in a small fake WoW client (Lua 5.1, the same Lua the game uses). It simulates several guild members exchanging data:

```sh
lua5.1 tests/run.lua
```
