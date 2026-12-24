# Retro setup engine

A cut-down copy of EmuDeck for Windows that a game launcher runs as a hidden child process.
It takes one JSON request, runs one action and writes progress and result files.

This is **not an official EmuDeck project**. The EmuDeck authors did not make, review or endorse it
and do not support it.

## Origin and license

- Upstream: <https://github.com/EmuDeck/emudeck-we>
- Starting commit: `a64e0c3fcdff2b511820d9f77afc2382fdc2ac20`
- License: GNU General Public License version 3 (GPL-3.0), unchanged, in [LICENSE](LICENSE).
  The changes are released under the same license.

## Changes from EmuDeck

Made on 2026-12-24:

1. Removed everything except `LICENSE`, `.gitignore`, `functions/EmuScripts/emuDeckPCSX2QT.ps1` and
   `configs/PCSX2/`. This takes out the installers, updaters, the other emulators and their settings,
   the other functions, the bundled tools, store data, images and the upstream `readme.md`.
2. Rewrote `emuDeckPCSX2QT.ps1`. Kept from EmuDeck: the scale for each resolution, the bios and games
   folders, and the two save links. Removed: installing PCSX2 and its runtime, adding it to Steam, the
   RetroAchievements functions, uninstalling, and the functions that did nothing.
3. The settings start from this repository's `configs/PCSX2/`, or from the user's own `inis` folder when
   there is a current install. In the second case only the values the launcher needs are changed.
4. Settings that differ from EmuDeck's: the controller's face buttons use PCSX2's new names
   (`FaceSouth` and so on), the `ResetVM` shortcut is removed, `SetupWizardIncomplete = false` is added.
   The Guide button no longer switches the analog sticks off, because launchers use it.
5. Added `prototype/SafeFiles.ps1`: the settings backup, the save links and the ini edits.
6. Added `prototype/Invoke-Engine.ps1`, the entry script.
7. Added the `reset` action, which gives an install the shipped settings again.
8. Added `tests/` (Pester 3.4) and this README.

## What setup does

1. **Backup:** copies `inis`, `gamesettings` and `inputprofiles` of the current install to
   `<engineRoot>\Backups\pcsx2-<yyyyMMdd-HHmmss>`.
2. **Settings:** copies the user's `gamesettings`, `inputprofiles`, `cheats`, `patches`, `textures`, `covers`,
   `snaps` and `videos` from the current install, a linked folder as the same link. Then writes `inis\PCSX2.ini` and `portable.ini` in `packageDirectory`.
3. **Saves:** makes `memcards` and `sstates` in `packageDirectory` junctions to
   `<engineRoot>\saves\pcsx2\saves` and `...\states`. Real folders in the current install are copied there
   first and stay as they are.

A saved game is never overwritten. When the save folder holds a different card with the same name,
that one stays and the other goes to `incoming-<yyyyMMdd-HHmmss>` in the save folder.
A folder memory card counts as one card, and a card appears under its name only when all of it is copied.
Until then it is `.retro-engine-copy-<8 hex digits>`; one left by a killed run is removed by the next.

## What reset does

It works in place on the PCSX2 in `currentDirectory`, without a new package.

1. **Backup:** the same as in setup. When it fails, nothing is changed.
2. **Settings:** builds a new `PCSX2.ini` beside the old one, as a first setup would write it, and then swaps it in
   with one rename. Until then, and when the rename fails, the old file stays as it is.

The new file keeps from the old one: `[Folders]` except `Bios`, `[MemoryCards]`, `[Filenames]`, and the game folders
in `[GameList]` (`RecursivePaths` and `Paths`). `ExcludedPaths` is reset. Damaged lines are left out, and without an old file nothing is kept.
Everything else stays as it is: saves, links, `gamesettings`, `inputprofiles`, cheats and textures.
A read-only or locked `PCSX2.ini` gives `SettingsFailed` and stays as it is, in most cases before a backup is made.
A link gives `SettingsFailed` too, because it could lead to the user's own PCSX2: any folder below `engineRoot` down to
`inis`, or `PCSX2.ini` itself. A link above `engineRoot` is allowed.
A killed reset can leave `PCSX2.ini.retro-engine-new`. It is never used, backed up or taken to a new install.

## Use

```
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File prototype\Invoke-Engine.ps1 -Request <path>
```

Request (UTF-8 JSON, all fields required):

```json
{
  "version": 1,
  "action": "setup",
  "emulator": "pcsx2",
  "packageDirectory": "C:\\path\\to\\unpacked\\emulator",
  "currentDirectory": null,
  "engineRoot": "C:\\path\\to\\engine",
  "gamesRoot": "D:\\Emulation",
  "resolution": "1080P",
  "progressPath": "C:\\path\\to\\progress.json",
  "resultPath": "C:\\path\\to\\result.json"
}
```

- `action` is `setup` or `reset`.
- Paths are full paths on a drive letter, without `..`.
- For `setup`, `packageDirectory` must exist.
  `currentDirectory` is `null` when there is no earlier setup. The two may not contain each other,
  and neither may contain `engineRoot`.
- For `reset`, `packageDirectory` must be `null`, and `currentDirectory` must be a folder in `engineRoot` that holds
  `pcsx2-qt.exe`.
- `resolution` is `720P`, `1080P`, `1440P` or `4K`.
- Progress file, replaced whole: `{"step":"backup|settings|saves|done","percent":0-100}`. `reset` has no `saves` step.
- Result file: `{"ok":true,"executable":"pcsx2-qt.exe","backup":null,"incoming":null,"error":null}`
  `backup` is the `pcsx2-<yyyyMMdd-HHmmss>` folder, also when a later step fails, or `null` without one.
  `incoming` is the folder that holds saves which conflict with the active ones, from this run or stored
  by an earlier one, or `null`. When memory cards and states both conflict it is the memory cards' folder.
  For `reset` it is always `null`.
  All five fields are always there.
- Error codes: `BadRequest`, `Elevated`, `BackupFailed`, `SettingsFailed`, `SavesFailed`.
- Exit code 0 only when `ok` is true. Without a usable `resultPath` nothing is written.
- The engine refuses to run elevated.

## Tests

On Windows, from the repository root: `Invoke-Pester tests` (Pester 3.4, which ships with Windows).
