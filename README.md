# WoW Forever Kill Recorder

Minimal addon MVP for recording player deaths:

- killer name and class when the client can resolve them
- nearby hostile participants from recent combat events
- player/participant levels when a visible unit exposes them
- zone and subzone

## Settings UI

Open the game's native `Options -> AddOns -> 死亡记录器` page:

- `启用姓名板提醒` maps to `/krec alert on` and `/krec alert off`
- `提醒对象: 仅击杀者` maps to `/krec mode killer`
- `提醒对象: 击杀者和参与者` maps to `/krec mode all`

The chat commands remain available.

## Minimap button and records

The button beside the minimap uses one click for each common action:

- left-click: open the native settings page
- right-click: open the record viewer

The record viewer has `战场`, `野外`, and `全部` tabs. Records are stored
locally without a count limit. Chat output intentionally shows only the
latest 20 entries to avoid flooding the chat window.

Names are stored as returned by the client. Visible text is limited to 12
characters with an ellipsis as a safety guard for the Forever name limit.

Repeated killers are shown as `名字 ×N`. When the combat log confirms that
you killed that player, the record shows `复仇✓` and `我击杀 N 次`.
The revenge counter only counts player targets confirmed by the
`PARTY_KILL` combat-log event; it does not count creature kills.

Each record also lists assists as `助攻：姓名（职业，等级级）`. Outdoor
records keep up to 5 assists by default. Battleground records save only the
killer by default; enable the native setting `战场记录：助攻` to save up to
5 assists there too.

The records window has three views: `战场` and `野外` show individual death
records, while `击杀统计` groups killer and assist history by player. Click a
player to expand every matching death with time, location, role, and the
other players present. In `击杀统计`, click `最近时间`, `击杀我次数`,
`复仇`, or `复仇次数` to toggle ascending/descending order. The revenge
state and revenge count are separate columns.

The native settings are separated into `姓名板提醒` and `死亡记录`.
`显示复仇状态` controls the revenge text for both killers and assists;
`战场记录：助攻` controls whether battleground assists are saved.

Extra commands:

- `/krec records` / `/krec records bg` / `/krec records outdoor`
- `/krec clear` / `/krec clear bg` / `/krec clear outdoor`

## Repeat-kill reminder

Known killers get a skull marker above their nameplate when they become
visible. The default `killer` mode only marks recorded killers, which avoids
turning a battleground into a wall of alerts. The same target prints at most
one reminder per 60 seconds.

- `/krec mode killer` - mark only previous killers (recommended)
- `/krec mode all` - also mark recorded participants
- `/krec mode off` - disable nameplate reminders
- `/krec alert on` / `/krec alert off` - enable or disable reminders

## Install

Copy the `WoWForeverKillRecorder` folder into the client's `Interface\AddOns`
directory, then restart the game or run `/reload`.

## Commands

- `/krec` - show the latest death
- `/krec list` - list recorded deaths
- `/krec clear` - clear saved records

The addon intentionally records `未知` when the client does not expose a
level or a participant cannot be resolved to a visible unit. Combat-log data
does not reliably include arbitrary enemy levels.
