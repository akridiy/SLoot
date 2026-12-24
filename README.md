> **Release safety notice (22 December 2026):** The optional unsigned Windows installer EXE is on hold after VirusTotal detections. Do not download or run that executable until the review is complete. Use the existing ZIP release and manual installation instructions instead.

[Русская инструкция](docs/F8_RU.md)

# SLoot 0.3.1 alpha | Smart Looting and Corpse Radar

## What's changed since 0.3.0

- Fixed a missed hotkey press after closing the inventory. If the game accepts a loot request but never opens the window, SLoot tries the backpack instead.
- Improved detection of bodies indoors. In the basic panel, Take Best from Body opens the nearby body and collects eligible items in one click. The radar still lets you inspect a body without taking anything.
- Take from Ground checks low items again when the game reports them out of sight. This helps with food, drinks and medical supplies on floors and tables. The mod checks for obstacles again before pickup and recognises more canned foods and energy drinks.
- Take Best prioritises quest items and PDAs even if they have no price or weight. These can exceed your selected weight target. The game decides whether they can be taken.
- Adjusted the close icon on both panels. Changed how To Body accesses the interface and checks for dead characters after a reported crash. The crash fix still needs confirmation in game.
- Ctrl+Shift+R reloads SLoot on supported UE4SS builds while idle. SCraft may also reload if installed. Fully restart the game when installing an update.

## Install or update

1. Back up your saves and your existing LutMaster folder. Exit the game. Install a compatible UE4SS separately for S.T.A.L.K.E.R. 2 on Windows.
2. Extract the ue4ss folder into Stalker2/Binaries/Win64 and allow files to be replaced. Check for ue4ss/Mods/LutMaster/Scripts/main.lua. The ZIP contains no installer or personal settings.
3. Load a save and press F8 or your saved hotkey. Change the language and hotkey under Advanced → Settings.

## Controls and precautions

Take from Ground offers All, Weapons, Supplies and Ammo. To Body and Drop offer category actions with a second click to confirm. Whole Backpack starts immediately. Save first. Completed transfers cannot be undone. This single-player alpha was tested offline. Results can vary with the game build and other mods.

To uninstall, exit the game and move LutMaster out of ue4ss/Mods. Restore your backup to roll back.

The installer source under tools/installer is retained for review only.
