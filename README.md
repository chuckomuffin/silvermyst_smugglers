# Silvermyst Smugglers

A World of Warcraft: Forever addon for one guild, the Silvermyst Smugglers. On characters outside the guild it does nothing.

- **Guild Bank**: the balance over time as a graph, and deposits and withdrawals by month, by year, by guild member and in all.
- **Guild Locales**: places any member can mark on the map, with a name, description, icon and size.
- **Locale cards**: a card on screen as you walk into a Locale. With the Cinematic addon on, it is Cinematic's own card.
- **Guild Log**: written whenever two or more members are grouped and finish a quest, dungeon or raid, together with the game's own guild log: invitations, joins, rank changes, removals and departures. Filter it by kind, member, time and place, or search it.
- **Timeline**: the guild's major events, most of them found by the addon, and any that members add.
- **RP Journal**: first-person entries that everyone can read.
- **Items**: give an item a name and a story, seen in its tooltip by every guildmate with the addon. They follow the item when it is traded or mailed.
- **Roster**: every member's level, rank, class, professions and talent points, to sort, filter and search. Click a member for their page: bio, journal entries and storied items.
- **Syncing**: copies of the addon keep each other up to date in game. There is nothing else to run.
- **Options**: four visual styles, window size, window sounds, Locale cards, and what is announced in chat.

## Install

Copy the `SilvermystSmugglers` folder into `World of Warcraft/_forever_/Interface/AddOns/`, then restart the game. Every member who should share data needs it. If you used the older Silvermyst Ledger addon, delete its `SilvermystLedger` folder; nothing carries over from it.

## Use

`/smugglers` or `/sms` opens the window, as does the addon menu at the minimap.

| Command | Does |
| --- | --- |
| `/sms bank`, `locales`, `log`, `timeline`, `journal`, `items`, `roster`, `options` | Opens that screen |
| `/sms mark` | Marks a Locale where you stand |
| `/sms sync` | Syncs now |
| `/sms card` | Shows a Locale's card, to see how it looks |
| `/sms cards auto`, `own`, `off` | Cinematic's card when it can, always ours, or none |
| `/sms pins` | Locale pins on the world map, on or off |
| `/sms quiet` | Chat notices about new entries, on or off |
| `/sms status` | What to paste when something looks wrong |

To mark a place you aren't standing in, open the world map, press the round **Mark Locale** button (a map icon) in the column at the top left, and click the spot.

## Good to know

**Guild bank.** The game shows the balance and the money log only while the bank is open, and the log only holds about its last 25 lines. So someone with the addon has to open the bank often enough that no line slips by, and records start the first time someone does. The graph goes further back than that first reading by working backwards through the log: as far as its oldest line, and no further, because the game keeps nothing older. Those points say "Worked out from the money log" when you hover over them. The log gives ages in whole hours, so times are to the hour. Repairs and bank tabs paid from guild gold count as withdrawals.

**Syncing** happens at login, on joining a group with a guildmate, every 15 minutes, and at once when something new is made. Two copies must be online together at some point. The game blocks addon messages during boss fights, so those wait.

**Who can change what.** Anyone in the guild can mark a Locale; its maker or an officer (a rank that can edit officer notes) can change or remove it. Only its writer can change a journal entry; an officer can remove one. The addon enforces this, not the game, so it relies on members not altering their copy.

**Guild Log.** At least one grouped member needs the addon. A dungeon or raid is written when its last boss falls. Where the last boss isn't known to the addon, it is written about ten minutes after you leave, as "fought through" with the bosses defeated.

**The game's guild log** holds about the last hundred lines. The addon reads it at login, every 15 minutes and when you open the Guild Log, then keeps and shares what it read, so nothing is lost once the game drops it. The game gives ages in whole hours, and rounds them more for old lines, so those times are approximate ("~19:00") or only a day. The guild news feed (achievements, loot) isn't included, because WoW Forever's server is reported to send none; `/sms status` shows how many news items your game has.

**Bank tabs and the tabard.** Both go into the Timeline.

- *Bank tabs*: read from the money log when somebody with the addon opens the guild bank, so a purchase made earlier is still found while the log holds it. On WoW Forever tabs are paid from the guild's gold, so the cost also counts as a withdrawal.
- *The tabard*: the game tells only the design of the moment. A new design is noted when a copy of the addon sees it differ from the last one, with the guild master's name if they had the addon on while saving it, and otherwise dated to when it was noticed. A design from before the addon first saw the tabard has no known day, so it isn't listed: add it by hand if you like.

**Timeline.** The addon works out first clears, first raid boss kills, guild bank gold milestones, and round numbers of quests, dungeons and raids done together from the shared records. New members come from the game's guild log. Members reaching level 60 are noted when somebody with the addon is online to see it. Members who were already 60 when the records begin aren't listed. Anyone can add an event with a day of its own; its writer can change it, and its writer or an officer can remove it.

**Roster.** The game tells the addon everyone's level, rank, class and two main professions. It doesn't tell other members' talents, cooking, fishing or first aid, so those show once a member has run the addon, and stay as they were when that member was last online with it. Hover over a member for the full list, including a second talent set.

**Items.** Drag an item from your bags onto the slot in the Items tab, and write its name and story. The item itself isn't changed: the story is a record the addon keeps and shares, tied to that one item.

- *Trades and mail*: the giver's addon notes who the item went to, and the taker's addon finds it among what arrived from them. Nobody has to do anything. If two of the same item arrive and it can't tell which is which, it asks the new keeper to drag the right one onto the slot.
- *Everything else* (the guild bank, a member without the addon, somebody outside the guild): the story doesn't follow by itself, but it stays in the records. Its writer, its keeper or an officer types who has it under **Somebody else has it?**, and that member shows which item it is.
- Items that stack can't carry a story. The writer and officers can change a story; they and the keeper can remove it.
- The tooltip in your own bags goes by the exact item. On somebody you inspect, in a trade or in the mailbox the game only tells the kind of item, so there it goes by who has it, and says so. Links in chat don't show the story.

**Member pages.** Click a name in the Roster. Each member writes their own bio there; an officer can remove one.

**Action bar shortcut.** **Make a shortcut** in Options makes a general macro named "Smugglers" that runs `/sms`, and puts it on your cursor. Click an action bar slot to place it. The game doesn't allow this during a fight.

**Visual styles.** WoW Forever, the default, is built from the game's own window and button art. The others are Moonlit Harbor (dark blue), Captain's Chart (ink on paper) and Class Colors (charcoal with your class's color). Changing style takes effect at once.

**New versions.** Addons can't check anything online. Each copy says its version when it syncs, so you hear of a newer one, in chat and next to the window's title, once a guildmate who has it is online with you. Version 2.1 and older can't show these notices.

**Locales** can't be marked inside dungeons and raids, where the game doesn't tell addons where you are. The same Locale's card waits ten minutes before it shows again.

**Cinematic** has no way in for other addons, so a Locale is shown through the game's own zone text, which Cinematic turns into its Subzone card. Its Card Vision, Zone and Subzone cards need to be on; otherwise our card shows. Cinematic leaves 10 seconds between place cards, so a Locale entered together with a new subzone gets its card after that. Lower that gap in Cinematic's Zone card settings to see it sooner. The Locale's icon only shows on our own card.

## Working on it

    lua5.1 tests/run.lua              # the tests, on a stand-in for the game client
    luacheck SilvermystSmugglers
    lua5.1 tests/render.lua <folder>  # draws each screen in each style as a web page (the game's art is a stand-in)

For a release, raise the version in both `SilvermystSmugglers.toc` and `Core.lua`; update notices compare it.

The `Libs` folder holds two small libraries by others, each with its own license: LibStub (public domain) and [Krowi_WorldMapButtons](https://github.com/TheKrowi/Krowi_WorldMapButtons) (BSD 3-Clause), which lines up the round buttons of different addons on the world map.
