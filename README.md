# Enemy Range Centers

A [Beyond All Reason](https://www.beyondallreason.info/) widget that marks the center point of enemy **anti-nuke** circles, **shield** bubbles (Keeper etc.) and **radar jammer** circles, so you can see exactly where the coverage comes from.

- Each kind gets its own color: anti-nuke yellow, shield light blue, jammer pink.
- Markers are sized in the world, so they shrink as you zoom out like the range circles do, but never below a few pixels.
- Buildings that drop out of sight stay marked (dimmed) at their last known position until you see the spot again and they're gone.
- Mobile units are tracked while visible.
- When spectating with full view, every team's antis, shields and jammers are marked.

## Install

Copy `gui_enemy_range_centers.lua` into your BAR data folder:

```
<BAR data>/LuaUI/Widgets/gui_enemy_range_centers/gui_enemy_range_centers.lua
```

Then enable **Enemy Range Centers** in the widget list (or run `/luaui reload` in game).

## Options

Under **Settings → Plugin → Enemy Range Centers**, each on by default and saved between games:

| Option | Shows |
|---|---|
| Anti-nuke centers | Center of enemy anti-nuke coverage circles |
| Shield centers | Center of enemy shield bubbles |
| Radar jammer centers | Center of enemy radar jammer circles |

The same toggles are available as chat commands, which keep the settings in sync:

```
/enemycenters_anti
/enemycenters_shield
/enemycenters_jammer
```

## License

GNU GPL v2 or later. See [LICENSE](LICENSE).
