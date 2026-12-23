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
2. In `emuDeckPCSX2QT.ps1`, removed the functions that install PCSX2 and its runtime, add it to Steam and
   write the RetroAchievements login, and the call to the last one.
3. In the same file, the settings are now copied from this repository's `configs/PCSX2/`
   instead of from EmuDeck's folder in the user's application data.
4. Added `prototype/Invoke-Engine.ps1`, the entry script.
5. Added `tests/` (Pester 3.4) and this README.

The PCSX2 setup itself is not connected to the entry script yet: a valid `setup` request
answers `SettingsFailed` and changes nothing.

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

- Paths are full paths on a drive letter, without `..`. `packageDirectory` must exist.
  `currentDirectory` is `null` when there is no earlier setup.
- `resolution` is `720P`, `1080P`, `1440P` or `4K`.
- Progress file, replaced whole: `{"step":"backup|settings|saves|done","percent":0-100}`
- Result file: `{"ok":true,"executable":"pcsx2-qt.exe","backup":null,"error":null}`
- Error codes: `BadRequest`, `Elevated`, `BackupFailed`, `SettingsFailed`, `SavesFailed`.
- Exit code 0 only when `ok` is true. Without a usable `resultPath` nothing is written.
- The engine refuses to run elevated.

## Tests

On Windows, from the repository root: `Invoke-Pester tests` (Pester 3.4, which ships with Windows).
