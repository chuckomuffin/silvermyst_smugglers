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
| `/sml lottery` | This week's lottery entries and prize, the rules, and past winners |
| `/sml lottery <setting> <value>` | Officers: change the lottery rules (see [Weekly lottery](#weekly-lottery)) |
| `/sml banker [name\|clear]` | Officers: choose the Guild Banker who draws and pays the lottery (no name: this character) |
| `/sml draw` | Banker or officers: draw any lottery week that is due right now |
| `/sml who <name>` | Print one member's record in chat |
| `/sml sync` | Sync with online members now (it also happens on its own) |
| `/sml bankalt` | Mark the current character as a guild bank alt (toggle) |
| `/sml export`, `/sml exportbank` | Copyable CSV of the roster or the bank (the Export button on the lottery tab exports past draws) |
| `/sml prune` | Forget members who have left the guild |
| `/sml debug` | Print what the game reports for your name and talents (useful for bug reports) |

The window has a search box (matches names, class, race, spec and professions, or item names on the bank tab), and hovering a row shows details.

## How the data is gathered

- **Level, class, rank, online state** come from the guild roster for everyone, with no addon needed on their side.
- **Race** comes from the roster when the game has the member cached, from seeing them (target, mouseover, group), or from their addon.
- **Spec and professions** cannot be read for other players through the game API, so **each member needs the addon installed**. It reports its own character to the guild, and everyone else stores it. Members without the addon show "no addon" in the window.
- **Guild bank**: whoever opens the guild bank vault records every tab they can view (tabs they can't view keep what a higher rank last saw).
- **Bank alts**: if your guild keeps stock on bank characters instead, log in on that character and type `/sml bankalt`. Its bags are recorded whenever they change and its bank whenever it visits a banker.

## How syncing works

Everything syncs inside the game, over a hidden addon channel in guild chat. There is no server, app or website, and nothing to install besides the addon.

- Every member keeps a full copy of the guild's data, and **data hops from member to member**. If Aria plays in the morning and Cobb in the evening, anyone online for both carries Aria's data to Cobb. The more members run the addon, the faster and more complete everyone's copy is.
- **On login**, and every 15 minutes while playing, the addon says hello with a short fingerprint of everything it holds. Online members whose copy differs answer, and the addon swaps just the records that are missing or older on either side with the first one to answer.
- **Changes go out at once** to whoever is online: a respec, a new bank snapshot, a deposit, a new Guild Banker, a lottery draw or payout.
- **Conflicts**: every record carries the time it was made, and the newer one wins. A member's own character record always comes from that member's addon: if anyone passes around a copy that claims to be newer, the member's addon replaces it the next time they're online. Records dated in the future are refused, and whispers are only accepted from current guild members.
- **Limits**: data only moves while at least two members with the addon are online together. Messages go out about one per second to stay under the game's addon message limits, so the first sync of a large guild can take a few minutes in the background. `/sml sync` starts one by hand.

## Weekly lottery

Every week, one character who deposited gold into the guild bank wins a share of everything deposited that week (5% by default).

- **Entries**: the first time a character deposits gold in a week, they're in the drawing. One entry per character, however much or often they deposit.
- **Counting deposits**: whenever someone with the addon opens the guild bank, it reads the bank's money log. Each member's addon also notes its own deposits as they happen. Deposits then spread through the guild like all other data.
- **The draw**: the week closes **Sunday at 9 PM Pacific** by default. An hour later the **Guild Banker's addon draws**, or the next time the Banker is online. Each entry has an equal chance. The winner is picked from a fingerprint of the week and its list of entries, so anyone with the same deposits would get the same winner. The result is shared with the guild and printed in chat. A deposit only counts if it has reached the Banker's addon by the draw, so it helps if the Banker logs in after a few other members have been online since the close.
- **Paying out**: an officer picks one character as the Guild Banker with `/sml banker`. When the Banker is logged in and a prize is unpaid, a window opens with **Withdraw Winnings** (works only at the guild bank) and **Mail Winnings** (works only at a mailbox, with the winner and amount filled in). It can't be closed until both are done. Then the prize is marked paid, shared with the guild and announced in guild chat. Each step needs a click because WoW doesn't let addons move gold or send mail on their own. The Banker needs 30 copper of their own for postage.
- With no Banker set, nothing is drawn automatically, but an officer can draw with `/sml draw`.
- The **Lottery** tab in `/sml` shows this week's entries as your addon knows them, and `/sml lottery` prints the rules and the last few winners.

Officers change the rules in game, and the change syncs to everyone:

| Command | Default | What it does |
| --- | --- | --- |
| `/sml lottery on` / `off` | on | Turn the lottery on or off |
| `/sml lottery percent 5` | 5 | Prize, as a percent of all gold deposited that week |
| `/sml lottery day sunday` | Sunday | The week closes on this day... |
| `/sml lottery time 21:00` | 21:00 | ...at this time (24-hour)... |
| `/sml lottery zone pacific` | Pacific | ...in this time zone: Pacific, Mountain, Arizona, Central, Eastern or UTC (US daylight saving is handled) |
| `/sml lottery delay 60` | 60 | Minutes after the close before the draw, so late deposits can still arrive |
| `/sml lottery repeat on` / `off` | on | `off`: last week's winner can't win again in a row (unless they're the only entry) |

If two draws for the same week ever meet (say the Banker changed mid-week), a paid draw wins, then the earlier one. Officer-only commands are checked on the officer's own client; other members' addons trust what guild members send, so the setter's name is recorded and shown with the rules.

## Game version

Targets the **WoW Forever** client, patch 1.60.1, **Interface 16001** (from the [warcraft.wiki.gg build list](https://warcraft.wiki.gg/wiki/Public_client_builds)). The `.toc` also lists Classic Era (11509), and the code falls back to older API names where Forever might differ. If a Forever patch changes the interface number and the addon shows as "out of date", update the first line of `SilvermystLedger.toc` or tick "Load out of date AddOns".

Not yet confirmed in-game: whether Forever has the guild bank vault (both vault and bank-alt modes are built in for that reason), and the exact profession API. On a non-English client, professions are found by the "Professions"/"Secondary Skills" headings, which may need a translation.

## Tests

The logic runs outside the game in a small fake WoW client (Lua 5.1, the same Lua the game uses). It simulates several guild members logging in and out and exchanging data, including data reaching members who were never online together, and a full lottery week:

```sh
lua5.1 tests/run.lua
```
