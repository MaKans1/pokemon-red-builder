# Pokémon Red builder for Windows

One file that builds **Pokémon Red (UE)** on your own PC from the [pret/pokered](https://github.com/pret/pokered) disassembly, then installs **AnkiRed**, an Anki add-on that plays it with your reviews. When it's done you get:

- a clean game folder with the playable ROM (`pokered.gbc`), checked byte-for-byte against the retail game
- the full source code, ready to modify, and a toolchain that rebuilds it with one command
- AnkiRed in Anki, already pointed at that folder: start Anki and review

Nothing in the folder points back to GitHub: there's no `.git` folder, no CI files and no README or INSTALL files that link out. The downloads are deleted when it finishes.

This repository doesn't contain or distribute the game. The ROM is built from source on your computer.

## Run it

**Option A: double-click**

1. Download [Install-PokemonRed.cmd](https://github.com/MaKans1/pokemon-red-builder/releases/latest/download/Install-PokemonRed.cmd).
2. Double-click it. Windows will warn about an unrecognized app: click **More info → Run anyway**.
3. Wait about 5 minutes. The window shows each step and says **Done.** at the end. If Anki is open, it waits for you to close it before adding AnkiRed.
4. Start Anki. AnkiRed sets itself up from the game folder the first time (a few seconds) and opens when you review.

**Option B: one line in PowerShell**

```powershell
irm https://raw.githubusercontent.com/MaKans1/pokemon-red-builder/v1.3/Install-PokemonRed.cmd | iex
```

You don't need admin rights.

**Already have it?** Run either option again to update AnkiRed. Your game folder, saves and settings are kept.

**Already built pokered yourself?** Download just [AnkiRed.ankiaddon](https://github.com/MaKans1/pokemon-red-builder/releases/latest/download/AnkiRed.ankiaddon), install it in Anki with **Tools › Add-ons › Install from file…**, restart Anki, then point it at your built folder once with **Tools › AnkiRed › Choose game folder…**. It's made for and tested with pokered commit `1b9540c`, the one this installer uses.

## What it does

1. **Cygwin.** If `C:\cygwin64` has no `make` and `gcc`, it downloads the official Cygwin installer, checks its digital signature, and installs just `make` and `gcc-core`.
2. **rgbds 0.6.1.** If it's not already in Cygwin, it downloads the official Windows build and checks it against a pinned SHA-256 before copying it into Cygwin's `/usr/local/bin`.
3. **Source.** It downloads pokered at one pinned commit (`1b9540c`) as an archive, so there's no git history.
4. **Strip.** It deletes `.github`, `.gitattributes`, `.gitignore`, `README.md` and `INSTALL.md` from the folder.
5. **Notes.** It writes `BUILD.txt` with build steps for your PC.
6. **Build.** It runs `make red`.
7. **Verify.** It checks that `pokered.gbc` has SHA-1 `ea9bcae617fdf159b045185467ae58b2e4a48b9a`, the hash of the retail cartridge.
8. **AnkiRed.** It downloads `AnkiRed.ankiaddon` from this repository's release, checks it against a pinned SHA-256, and puts it in Anki's add-on folder (`%APPDATA%\Anki2\addons21\ankired`), telling it where the game folder is. If Anki isn't installed yet, get it from [apps.ankiweb.net](https://apps.ankiweb.net); AnkiRed is ready for it.
9. **Clean up.** It deletes the temporary download folders.

**Running it again** is safe: a game folder it already finished is kept (the ROM is re-checked), and AnkiRed is updated. Your AnkiRed saves and settings are kept; the old add-on code goes to a zip in `%LOCALAPPDATA%\AnkiRed\backups`.

If a step fails, it stops, tells you why, and removes the half-made game folder so you can simply run it again.

## Where things go

| What | Where |
|---|---|
| Game folder | `%USERPROFILE%\PokemonRed` (for example `C:\Users\you\PokemonRed`) |
| Cygwin, make, gcc, rgbds | `C:\cygwin64` and a **Cygwin64 Terminal** Start-menu shortcut |
| AnkiRed | `%APPDATA%\Anki2\addons21\ankired` (its saves are in `user_files` there, one per PC) |

To use different places, set these before running:

```powershell
$env:POKEMONRED_DIR = 'D:\Games\PokemonRed'   # game folder
$env:POKEMONRED_CYGWIN = 'D:\cygwin64'        # Cygwin location
$env:POKEMONRED_NO_ANKIRED = '1'              # build the game only, no AnkiRed
```

It won't overwrite anything. If the game folder already exists and isn't a finished build from this installer, it stops. If a different rgbds version is already in Cygwin, it stops instead of replacing it.

**To uninstall,** delete the game folder, `C:\cygwin64`, and the Cygwin folder in the Start menu. Remove AnkiRed in Anki under **Tools › Add-ons**.

## Playing and modifying

- **Play with Anki:** each card you answer moves the game on (a step, a line of text, a battle move). An autopilot plays the story and stops for choices that are yours: your name, your starter and any shiny, always.
- **Choose how much you do yourself:** the **AnkiRed** menu in Anki has **Control Settings**. Tick whatever you want to do yourself (moves, evolutions, catching, gym leaders, puzzles and more) and the autopilot waits for you there.
- **Choose how Red plays:** **AnkiRed › Behavior Settings** has 47 numbers and rules, like how many Pokémon to train, when to heal and how much money to spend.
- **Team:** **AnkiRed › Team** shows your PC boxes and your team. Drag Pokémon in or out, and Red makes the changes himself the next time he's near a Pokémon Center. Lock the team to keep it.
- **Daily Recap:** **AnkiRed › Daily Recap** tells you what Red did today, in the game's own text box.
- **Phone Sync:** reviews from your phone count too. Press **AnkiRed › Phone Sync** after syncing, and that many of your next cards count double.
- **Map:** **AnkiRed › Map** shows where you are, where you've been and what's next. Scroll to zoom, drag to move.
- **Controllers** (8BitDo, Xbox, PlayStation, Switch Pro layouts) work through the [Contanki](https://ankiweb.net/shared/info/1898790263) add-on. Select + Start switches between the game and your cards.
- **Play on its own:** open `pokered.gbc` in any Game Boy emulator. Your save (`pokered.sav`) is written next to it.
- **Modify:** edit the `.asm` files, then open **Cygwin64 Terminal**, `cd` to the folder (the exact command is in `BUILD.txt`) and run `make red`. After you change anything, the SHA-1 no longer matches the retail game. That's expected.

## Credits

- [pret](https://github.com/pret) for the pokered disassembly
- [gbdev/rgbds](https://github.com/gbdev/rgbds) for the Game Boy assembler
- [Cygwin](https://cygwin.com)
- [binjgb](https://github.com/binji/binjgb) (MIT), the Game Boy emulator inside AnkiRed

Pokémon is © Nintendo / Creatures Inc. / GAME FREAK inc. This tool is meant for people who own the game. It isn't affiliated with or endorsed by any of them.

## Installer notice

Review the [installer notice](TERMS.md) before running the installer. It asks for your consent to continue.
