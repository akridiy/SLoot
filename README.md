# SLoot 0.3.3-alpha | Smart Looting and Corpse Radar

> **Release safety notice:** the old optional unsigned installer EXE remains on hold after reported VirusTotal detections. Do not download or run it. Do not disable security protection. Use the manual ZIP. A replacement installer is under source review, not released or signed.

[Русский](docs/F8_RU.md) · [简体中文](docs/README_ZH.md)

SLoot is an open-source single-player S.T.A.L.K.E.R. 2 mod for looting and corpse radar. It requires compatible UE4SS, installed separately.

## Changes in 0.3.3-alpha

- Simplified Chinese joins Russian and English.
- More menu hotkeys, including V; preferences persist. Keys already registered with UE4SS and internal SLoot keys cannot be selected.
- Earlier UI, ground-artifact pickup, 5–100 m search radius and voluntary error-reporting improvements retained.

## Manual installation and removal

1. Close the game and back up your saves and any existing SLoot installation. Install compatible UE4SS separately.
2. Extract the current Simple Install ZIP into the game root (beside Stalker2.exe). This places SLoot in `Stalker2/Binaries/Win64/ue4ss/Mods/LutMaster`.
3. Start the game, load a save and press F8 or your previously selected hotkey. Advanced → Settings changes language or hotkey. Use a key that is not already assigned by the game or another mod.
4. To remove SLoot, exit the game and move only the `LutMaster` folder out of `ue4ss/Mods`. Restore an earlier backup to roll back. Do not remove UE4SS or other mods.

This is an alpha. Test on a backed-up save. Completed transfers are not undoable. Native game item names follow the game language. Chinese menu text and key switching have been tested in an offline mock; final Chinese font rendering in the game still requires an in-game check.

## Self-build

Build instructions in this repository are intended for reviewers and developers, not a recommendation to distribute an unsigned executable. The replacement installer source contains only the verified 0.3.3 runtime Lua files and enabled.txt; the unused decorative JPGs are omitted. No UE4SS, game files, third-party executables or personal settings are distributed.

On Windows, ensure Python 3 and the built-in Microsoft .NET Framework 4 compiler are already available. From a clean checkout:

```powershell
python tools/build_simple_release.py
python tools/installer/build.py --test
```

The first command creates a manual ZIP under `dist/`. The second creates an **unsigned source-review build** under `tools/installer/build/`, verifies the payload against the committed SHA-256 manifest and runs a separate test executable against disposable fixtures. It does not launch the installer UI, the game or the old EXE.

The candidate installer asks the user to select the game folder, checks UE4SS, and installs only SLoot. It has no network access, no registry or process scanning, no elevation, and never starts the game. Existing SLoot is moved to `ue4ss/SLoot-backups`. Valid language/key preferences migrate; custom files remain in the backup.

Candidate removal is reversible: select the game folder, choose Remove / Backup, confirm, and the installer moves only the recognized SLoot folder into `ue4ss/SLoot-backups`. To restore a backup, exit the game, move the current SLoot folder out of Mods, then move the chosen backup to `Mods/LutMaster`.

GitHub Actions build/tests use a Windows runner and pinned official checkout/artifact actions. Pull request runs only test; an explicit manual workflow run on main produces the unsigned review artifact. Signing and release are separate, disabled until review and approval.

## Code signing policy

[Draft code signing policy](CODE_SIGNING.md) · [Draft privacy notice for voluntary bug reports](PRIVACY.md)

There is no approved signing certificate or active SignPath integration at this time. The previous installer remains on hold. The code signing policy is a draft for maintainer review and prospective SignPath Foundation application.
