# AnkiRed installer for Pokemon Red

Use the local [Install-PokemonRed.cmd](Install-PokemonRed.cmd) to install or update AnkiRed for a compatible Pokemon Red build already on your PC. The installer downloads only the pinned AnkiRed add-on and verifies its SHA-256 checksum. It does not download or build the game, modify game files, or install Cygwin or RGBDS.

## Migration from v1.3

Version 1.3 built the game from source and installed AnkiRed. This version only installs or updates the add-on. If you used v1.3, you can keep its game folder when it contains the files and folders listed below; no rebuild is needed.

## Before you run it

Use a local game folder that you are authorized to use. The installer checks the following layout. AnkiRed checks the ROM and symbols in more detail on first use.

```text
PokemonRed\
  pokered.gbc       (nonempty file)
  pokered.sym       (nonempty file)
  charmap.asm       (nonempty file)
  data\maps\
  engine\
  maps\
  scripts\
  constants\
  gfx\blocksets\
```

The default game folder is `%USERPROFILE%\PokemonRed`. Set `POKEMONRED_DIR` to use another folder. If the configured folder is missing or does not meet the requirements, the installer asks for a folder to use.

The default Anki add-ons folder is `%APPDATA%\Anki2\addons21`; AnkiRed is installed in its `ankired` subfolder. Set `POKEMONRED_ANKI_ADDONS` to use a different add-ons folder. The legacy `POKEMONRED_NO_ANKIRED` switch is not supported: if it has any nonempty value, the installer stops because this version always installs AnkiRed.

## Run it

From PowerShell, inspect and run the local installer file:

```powershell
Get-Content -Raw -LiteralPath .\Install-PokemonRed.cmd
.\Install-PokemonRed.cmd
```

To choose custom folders, set the environment variables before running the installer:

```powershell
$env:POKEMONRED_DIR = 'D:\Games\PokemonRed'
$env:POKEMONRED_ANKI_ADDONS = 'D:\Anki\addons21'
```

The installer checks that the required files exist and are nonempty before downloading AnkiRed. It does not compare the ROM with a retail checksum.

**Running it again** is safe: a game folder it already finished is kept (the ROM is re-checked), and AnkiRed is updated. Your AnkiRed saves and settings are kept; the old add-on code goes to a zip in `%LOCALAPPDATA%\AnkiRed\backups`.

After installation, start Anki and review cards to play. AnkiRed can also be opened from Anki's menus.

## Updates and backups

Close Anki before updating; if it is still open, the installer waits for you to close it. Run the local installer again to update AnkiRed. Existing `meta.json` and `user_files` are kept, including AnkiRed saves and settings and the saved `game_folder` setting. To change that setting after an update, use **Tools > AnkiRed > Choose game folder**.

## Playing

- Each answered card advances the game; the autopilot plays through the story and stops for choices such as your name and starter.
- **Control Settings** lets you choose which actions to handle yourself. **Behavior Settings** controls how Red plays.
- **Team** manages your party, **Daily Recap** summarizes progress, **Phone Sync** counts phone reviews, and **Map** shows your location and route.
- Controller layouts work through the [Contanki add-on](https://ankiweb.net/shared/info/1898790263). Open `pokered.gbc` in a Game Boy emulator to play outside Anki; its save file is `pokered.sav` beside the ROM.
- The source files remain in your selected folder for your own changes. This installer does not set up a build toolchain or rebuild them.

## Credits

- [pret](https://github.com/pret) for the pokered disassembly
- [gbdev/rgbds](https://github.com/gbdev/rgbds) for the Game Boy assembler
- [Cygwin](https://cygwin.com)
- [binjgb](https://github.com/binji/binjgb) (MIT), the Game Boy emulator inside AnkiRed

Pokémon is © Nintendo / Creatures Inc. / GAME FREAK inc. This tool is meant for people who own the game. It isn't affiliated with or endorsed by any of them.
