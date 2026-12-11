# Pokémon Red builder for Windows

One file that builds **Pokémon Red (UE)** on your own PC from the [pret/pokered](https://github.com/pret/pokered) disassembly. When it's done you get a clean folder with:

- the playable ROM (`pokered.gbc`), checked byte-for-byte against the retail game
- the full source code, ready to modify
- a toolchain that rebuilds it with one command

Nothing in the folder points back to GitHub: there's no `.git` folder, no CI files and no README or INSTALL files that link out. The downloads are deleted when it finishes.

This repository doesn't contain or distribute the game. The ROM is built from source on your computer.

## Run it

**Option A: double-click**

1. Download [Install-PokemonRed.cmd](https://github.com/MaKans1/pokemon-red-builder/releases/latest/download/Install-PokemonRed.cmd).
2. Double-click it. Windows will warn about an unrecognized app: click **More info → Run anyway**.
3. Wait about 5 minutes. The window shows each step and says **Done.** at the end.

**Option B: one line in PowerShell**

```powershell
irm https://raw.githubusercontent.com/MaKans1/pokemon-red-builder/v1.0/Install-PokemonRed.cmd | iex
```

You don't need admin rights.

## What it does

1. **Cygwin.** If `C:\cygwin64` has no `make` and `gcc`, it downloads the official Cygwin installer, checks its digital signature, and installs just `make` and `gcc-core`.
2. **rgbds 0.6.1.** If it's not already in Cygwin, it downloads the official Windows build and checks it against a pinned SHA-256 before copying it into Cygwin's `/usr/local/bin`.
3. **Source.** It downloads pokered at one pinned commit (`1b9540c`) as an archive, so there's no git history.
4. **Strip.** It deletes `.github`, `.gitattributes`, `.gitignore`, `README.md` and `INSTALL.md` from the folder.
5. **Notes.** It writes `BUILD.txt` with build steps for your PC.
6. **Build.** It runs `make red`.
7. **Verify.** It checks that `pokered.gbc` has SHA-1 `ea9bcae617fdf159b045185467ae58b2e4a48b9a`, the hash of the retail cartridge.
8. **Clean up.** It deletes the temporary download folder.

If a step fails, it stops, tells you why, and removes the half-made game folder so you can simply run it again.

## Where things go

| What | Where |
|---|---|
| Game folder | `%USERPROFILE%\PokemonRed` (for example `C:\Users\you\PokemonRed`) |
| Cygwin, make, gcc, rgbds | `C:\cygwin64` and a **Cygwin64 Terminal** Start-menu shortcut |

To use different places, set these before running:

```powershell
$env:POKEMONRED_DIR = 'D:\Games\PokemonRed'   # game folder
$env:POKEMONRED_CYGWIN = 'D:\cygwin64'        # Cygwin location
```

It won't overwrite anything. If the game folder already exists and isn't empty, it stops. If a different rgbds version is already in Cygwin, it stops instead of replacing it.

**To uninstall,** delete the game folder, `C:\cygwin64`, and the Cygwin folder in the Start menu.

## Playing and modifying

- **Play:** open `pokered.gbc` in any Game Boy emulator. Your save (`pokered.sav`) is written next to it.
- **Modify:** edit the `.asm` files, then open **Cygwin64 Terminal**, `cd` to the folder (the exact command is in `BUILD.txt`) and run `make red`. After you change anything, the SHA-1 no longer matches the retail game. That's expected.

## Credits

- [pret](https://github.com/pret) for the pokered disassembly
- [gbdev/rgbds](https://github.com/gbdev/rgbds) for the Game Boy assembler
- [Cygwin](https://cygwin.com)

Pokémon is © Nintendo / Creatures Inc. / GAME FREAK inc. This tool is meant for people who own the game. It isn't affiliated with or endorsed by any of them.
