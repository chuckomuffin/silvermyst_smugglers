# Silvermyst Smugglers

A World of Warcraft: Forever addon for one guild, the Silvermyst Smugglers. On characters outside the guild it does nothing.

- **Guild Bank**: the balance over time as a graph, and deposits and withdrawals by month, by year, by guild member and in all.
- **Guild Locales**: places any member can mark on the map, with a name, description, icon and size.
- **Locale cards**: a card on screen as you walk into a Locale. With the Cinematic addon on, it is Cinematic's own card.
- **Guild Log**: written whenever two or more members are grouped and finish a quest, dungeon or raid.
- **RP Journal**: first-person entries that everyone can read.
- **Syncing**: copies of the addon keep each other up to date in game. There is nothing else to run.

## Install

Copy the `SilvermystSmugglers` folder into `World of Warcraft/_forever_/Interface/AddOns/`, then restart the game. Every member who should share data needs it. If you used the older Silvermyst Ledger addon, delete its `SilvermystLedger` folder; nothing carries over from it.

## Use

`/smugglers` or `/sms` opens the window, as does the addon menu at the minimap.

| Command | Does |
| --- | --- |
| `/sms bank`, `locales`, `log`, `journal` | Opens that tab |
| `/sms mark` | Marks a Locale where you stand |
| `/sms sync` | Syncs now |
| `/sms card` | Shows a Locale's card, to see how it looks |
| `/sms cards auto`, `own`, `off` | Cinematic's card when it can, always ours, or none |
| `/sms pins` | Locale pins on the world map, on or off |
| `/sms quiet` | Chat notices, on or off |
| `/sms status` | What to paste when something looks wrong |

To mark a place you aren't standing in, open the world map, press **Mark Locale** at the bottom left, and click the spot.

## Good to know

**Guild bank.** The game shows the balance and the money log only while the bank is open, and the log only holds about its last 25 lines. So someone with the addon has to open the bank often enough that no line slips by, and records start the first time someone does. The graph goes further back than that first reading by working backwards through the log: as far as its oldest line, and no further, because the game keeps nothing older. Those points say "Worked out from the money log" when you hover over them. The log gives ages in whole hours, so times are to the hour. Repairs and bank tabs paid from guild gold count as withdrawals.

**Syncing** happens at login, on joining a group with a guildmate, every 15 minutes, and at once when something new is made. Two copies must be online together at some point. The game blocks addon messages during boss fights, so those wait.

**Who can change what.** Anyone in the guild can mark a Locale; its maker or an officer (a rank that can edit officer notes) can change or remove it. Only its writer can change a journal entry; an officer can remove one. The addon enforces this, not the game, so it relies on members not altering their copy.

**Guild Log.** At least one grouped member needs the addon. A dungeon or raid is written when its last boss falls. Where the last boss isn't known to the addon, it is written about ten minutes after you leave, as "fought through" with the bosses defeated.

**Locales** can't be marked inside dungeons and raids, where the game doesn't tell addons where you are. The same Locale's card waits ten minutes before it shows again.

**Cinematic** has no way in for other addons, so a Locale is shown through the game's own zone text, which Cinematic turns into its Subzone card. Its Card Vision, Zone and Subzone cards need to be on; otherwise our card shows. Cinematic leaves 10 seconds between place cards, so a Locale entered together with a new subzone gets its card after that. Lower that gap in Cinematic's Zone card settings to see it sooner. The Locale's icon only shows on our own card.

## Working on it

    lua5.1 tests/run.lua              # the tests, on a stand-in for the game client
    luacheck SilvermystSmugglers
    lua5.1 tests/render.lua <folder>  # draws each screen as a web page
