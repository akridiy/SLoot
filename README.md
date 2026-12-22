> **Release safety notice (22 December 2026):** The optional unsigned Windows installer EXE is on hold after VirusTotal detections. Do not download or run that executable until the review is complete. Use the existing ZIP release and manual installation instructions instead.

# SLoot 0.2.0 alpha

SLoot adds a loot panel to the inventory in S.T.A.L.K.E.R. 2 on Windows. The mod folder is named LutMaster for compatibility with earlier releases.

## Install

1. Back up your saves. Install a compatible version of UE4SS in the game's `Stalker2\Binaries\Win64` folder.
2. Run SLoot-Setup.exe, check the detected game folder, choose the language and hotkey, then click Install Mod. For a manual install, extract the ZIP into the Win64 folder. You should see `ue4ss\Mods\LutMaster\Scripts\main.lua`.
3. Start the game, load a save and press F8 or your chosen key. The installer stores the previous mod folder under `ue4ss\SLoot-backups` when updating. It does not install UE4SS.

## Controls

- **Take Best Loot** uses the inventory price and available carrying capacity to select whole stacks. Items with missing prices or weights are skipped. The inventory value can differ from a trader's offer.
- **Weight limit, kg** sets the total backpack weight after looting. Enter a number or use the plus and minus buttons. Best Loot always respects the backpack's capacity.
- **Take from Ground** works without a body. The ground filter and weight limit also apply here. If the weight limit is enabled, items with unknown weight stay on the ground.
- **Move Backpack to Body** immediately deposits all eligible backpack contents into the open body. This affects the entire backpack. Locked items and recognized quest items stay with you. There is no confirmation or undo.
- **Advanced** opens the radar, item search, body selector, grouped ammo, quick categories and restocking. Select an item to see its sources and change the quantity. Use L on a backpack item to lock it or X on an item to exclude its type. Repeat to clear.
- Open **Advanced → Settings** and click **Language** or **Hotkey** to cycle through the options. In Russian the path is **Дополнительно → Настройки → Язык / Клавиша**. The language and hotkey are saved in preferences.ini in the mod folder. Other panel changes last for this session. Native item names follow the game's language.
- The default key is F8. Other options are Insert, Home, End, F3, Num 1 and Num 2. Choose a key unused by the game and your other mods. If a key is already registered in UE4SS, SLoot tries an available alternative.
- Press × or the hotkey to hide the panel and return to normal looting. Closing stops pending actions. Completed transfers remain in place.

## Remove

Exit the game and move the LutMaster folder out of ue4ss\Mods. To roll back, restore the previous LutMaster folder from the timestamped backup. Leave other mods in place.


## Build from source

The installer source is under `tools/installer/Setup.cs`. On Windows, with Python 3 and the .NET Framework 4 compiler installed, `python tools/installer/build.py` produces the release ZIP and unsigned installer in `dist/`. This is a source review repository; installer signing and distribution are pending security review.
