# Keep Rollin'

A Yahtzee-style dice game for World of Warcraft: Forever. Play solo, or with up to five other people.

## Install

Copy the `KeepRollin` folder into `World of Warcraft\_forever_\Interface\AddOns\`, then restart the game or type `/reload`. Everyone in a multiplayer game needs the addon.

## Play

Type `/kr` (or `/keeprollin`), or pick Keep Rollin' from the addon menu by the minimap.

- **Play solo** goes for your best score.
- **Play with others** opens a lobby. Invite your party or raid, your guild, or one player by name, then start the game.

Each turn you get three rolls. Click dice to keep them between rolls, then click a green box to score. Hover over a box's name to see how it scores. Closing the window doesn't end the game.

## Good to know

- The host's game client rolls everyone's dice and checks every move. That keeps players in step, but a host who edits the addon could cheat.
- The game blocks addon messages during boss fights and some other content. A multiplayer game pauses and carries on afterwards.
- Players invited by name or through the guild must be on your realm or a connected one.
- Blizzard doesn't let trial accounts send addon messages, so they can only play solo.

## Development

```
lua5.1 tests/run.lua           # rules, and simulated games between fake clients
luacheck .
python3 tools/make_media.py    # redraws the textures; needs Pillow
```

`Rules.lua` and `Game.lua` hold the game itself, `Net.lua` the message queue, `Session.lua` hosting and joining (the message format is described at the top), and `UI.lua` the window.
