KeepMapOpen 1.0.5
=================

Standalone World of Warcraft Forever addon (Interface 16001).

USAGE

Settings > AddOns > KeepMapOpen, or /keepmapopen, has the "Keep the world map
open" checkbox. It defaults to enabled and is saved in KeepMapOpenDB.

While enabled, the world map closes only through the map key, the map's close
button or Escape. The map key is the "Toggle World Map" keybinding, whatever
key it is set to, and it opens and closes the map as usual. Buttons that run
the same toggle, such as the map micro-button, also still work.

NPC conversations, vendors, quest panels and the quest-log key do not close
the map. Unchecking the box restores normal Blizzard behavior.

Type /reload after updating. Taint from an older version stays in the session
until the UI is reloaded.

Things to know:
- The checkbox appears one frame after the world has loaded.
- If the map is open when you enable the setting, protection starts the next
  time you open the map.
- Escape still cancels a spell cast first; press it again to close the map.
- The map no longer pushes other panels aside, so it can overlap them.
- After switching the map from maximized to minimized it stays anchored at
  the top of the screen until it is reopened. Map-moving addons such as
  ForeverMapMover or Leatrix Maps position it themselves.

HOW IT WORKS

Blizzard's panel manager treats the world map as a non-pushable left panel,
so opening an NPC panel replaces it. While enabled, KeepMapOpen clears the
map's panel "area" attribute. Blizzard then shows the map directly and it
never occupies a panel slot, so there is nothing for an NPC panel to replace.

Remaining hide requests are stopped by replacing WorldMapFrame.Hide and
WorldMapFrame.SetShown on that one frame. The close button's click script is
replaced so it can still close the map.

The map key runs Blizzard's ToggleWorldMap function. KeepMapOpen adds a
post-hook to it with hooksecurefunc. If the map refused a hide request during
that same call, the key was asking to close the map, so the hook closes it.
Presses that only switch the map's layout are left alone.

Escape is detected through a small hidden frame listed in UISpecialFrames,
the list Blizzard closes on Escape. When that sweep hides the frame and the
game-menu key is down, the map is closed. Other sweeps are ignored. If the
client has no IsKeyDown function, every such sweep closes the map.

TAINT HISTORY

Three errors were reported against earlier versions.

1. "attempt to compare a secret number value" when closing the character
   panel (1.0.0). Those versions called HideUIPanel and ShowUIPanel from addon
   code to release the map's panel slot. That most likely left tainted values
   in the panel manager, which later tainted unrelated panels. 1.0.4 no longer
   calls either function.

2. SetPreferredGamepadInteractTarget blocked during startup (1.0.2). 1.0.3
   moved all setup to the frame after PLAYER_ENTERING_WORLD. The exact cause
   was not isolated.

3. SpellStopCasting blocked when pressing Escape (1.0.3). The addon
   registered itself with RegisterGameMenuEscHandler, which tainted Blizzard's
   Escape handler list, so the spell-cancel handler ran tainted. 1.0.4 no
   longer registers an Escape handler.

Replacing WorldMapFrame.Hide still taints the code path that calls it. Those
paths were traced in the Forever UI source and do not write panel-manager
state while the map is outside a panel slot, but this has not been confirmed
in the game client.

VALIDATION

tests\KeepMapOpen.spec.lua is not loaded by the TOC. It runs under Lua 5.1:

  lua -e "assert(loadfile('tests\\KeepMapOpen.spec.lua'))('.')"

The tests fail if the addon calls ShowUIPanel, HideUIPanel or
RegisterGameMenuEscHandler. They cover startup, NPC panels, hide requests,
Escape, the map key, the close button, the disabled setting, enabling while the map is
open, disabling and invalid saved settings. A plain Lua test cannot model
WoW's taint system, so the errors above can only be confirmed gone in game:

- /reload, then press Escape while casting; the cast should cancel.
- Press the map key twice; the map should open, then close.
- Open the map, talk to an NPC, then close and reopen the character panel.
- Check BugSack for errors naming KeepMapOpen.

Forever UI source used for the analysis:
https://github.com/Ketho/wow-ui-source-forever
