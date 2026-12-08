# discord-openh264-fix

Install the OpenH264 library that Discord pins in its own `app.asar` when
`ciscobinary.openh264.org` is geo-blocked and returns HTTP 403
(for example, in Belarus or Russia).

Discord verifies the library by SHA-256 on every start, so the script does the
same: it reads the exact version, filename and hash from Discord's pin,
downloads that file, verifies it and drops it into Discord's asset cache.

It does **not** bundle or redistribute any binaries.

## Why

Discord ships without OpenH264 and downloads it on first run from
`ciscobinary.openh264.org` (a Cisco CloudFront distribution). If that host is
geo-blocked, the download fails and voice/video may not work. Discord also
deletes any cached copy whose hash does not match its pin, so "just put some
`.so` there" is not enough.

## Requirements

- Linux
- Bash 4.4+
- `curl`, `sha256sum`, `bunzip2` (from `bzip2`), standard `coreutils`/`grep`/`sed`

No Python or other runtime is needed.

## Install

```sh
install -Dm755 discord-openh264-fix ~/.local/bin/discord-openh264-fix
```

Make sure `~/.local/bin` is in `PATH`, then:

```sh
discord-openh264-fix
```

Or run it straight from the checkout:

```sh
./discord-openh264-fix
```

Restart Discord afterwards.

## Usage

```
discord-openh264-fix [OPTIONS]

  -n, --dry-run         show what would be done, change nothing
      --config-dir DIR  use this Discord config dir instead of auto-detection
      --asar FILE       read the OpenH264 pin from this app.asar
      --url URL         extra URL to try first (verified by sha256)
      --file PATH       local .so or .so.bz2 (verified by sha256)
      --no-wayback      do not fall back to the Wayback Machine
  -h, --help            show help
      --version         show version
```

### If archive.org is also unreachable

Download the file that Discord asks for on a machine with unrestricted access,
then pass it locally. The script still checks it against Discord's SHA-256:

```sh
discord-openh264-fix --file ~/Downloads/libopenh264-2.7.0-linux64.8.so.bz2
```

The expected filename and hash are printed by the script (and are visible in
Discord's `app.asar`).

You can also point the script at a mirror:

```sh
discord-openh264-fix --url https://example.org/libopenh264-2.7.0-linux64.8.so.bz2
```

## How it works

1. Finds Discord's config directory (native, Flatpak or Snap) and the newest
   `app-<version>/resources/app.asar`, falling back to system-wide installs.
2. Extracts the `OPENH264_PIN` object literal from `app.asar`:
   `version`, `url`, `sha256`, `filename`.
3. If the cache already contains a file with that name and hash, exits.
4. Otherwise tries, in order:
   1. a previously verified backup in `~/.local/share/discord-openh264/`
   2. `--file`, if given
   3. `--url`, if given
   4. the pinned URL
   5. snapshots from the Wayback Machine (CDX API, newest first)
5. Verifies the SHA-256, removes stale files from Discord's cache and installs
   the library into both the cache and the backup directory.

Every source is verified against the hash pinned by Discord, so a corrupted or
wrong download is rejected rather than installed.

## Supported installs

- Native Discord (`~/.config/discord`, `~/.config/discordptb`, ...)
- System-wide installs (`/usr/share/discord`, `/opt/discord`, `/usr/lib/discord`)
- Flatpak (`~/.var/app/com.discordapp.Discord/config/discord`)
- Snap (`~/snap/discord/current/.config/discord`)
- XDG layouts via `XDG_CONFIG_HOME` / `XDG_DATA_HOME`

Use `--config-dir` / `--asar` if your layout is different.

## Troubleshooting

- **"no Discord config directory found"** — start Discord once so it creates
  its config directory, or point the script with `--config-dir`.
- **"OPENH264_PIN not found"** — Discord changed its packaging. Please open an
  issue with the Discord version (the `app-<version>` directory name).
- **Direct download fails with 403** — expected when geo-blocked; the script
  falls back to the Wayback Machine.
- **Archive.org is blocked too** — use `--file` with a copy downloaded through
  a VPN or on another network.
- **Voice still does not work** — restart Discord completely (tray icon →
  Quit) and check the `openh264` cache directory.

## Security

The expected SHA-256 comes from the locally installed `app.asar`, i.e. from
Discord itself. Any download that does not match it is rejected, including
files from the Wayback Machine. Nothing is executed from the downloaded file.

## Uninstall

```sh
rm -f ~/.local/bin/discord-openh264-fix
rm -rf ~/.local/share/discord-openh264
rm -f ~/.config/discord/discord_asset_cache/openh264/libopenh264-*
```

Discord will try to download the library again on the next start.

## Development

```sh
bash -n discord-openh264-fix
shellcheck discord-openh264-fix tests/*.sh
tests/run-tests.sh               # offline, uses a local file:// source
tests/integration-wayback.sh     # online, uses the real Discord pin
```

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
