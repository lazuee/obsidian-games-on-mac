## Obsidian Games on Mac

> `Obsidian Games on Mac` sets up Wine so you can play ROS: Origin through the Obsidian Games launcher on an Apple silicon Mac.

This project is unofficial. Obsidian Games does not endorse or support it.

### Installation

The app requires macOS 26 or later and Rosetta 2. Game setup uses `python3` to index files
for the launcher. You need 3 GiB free for the engine, plus room to download, extract and
install the game.

If setup reports `Rosetta is not installed.`, this Terminal command installs Rosetta and
accepts Apple's license:

```bash
softwareupdate --install-rosetta --agree-to-license
```

#### Build from source

Use Xcode 26 or later, or the matching Command Line Tools. Check that [`patches/`](patches/)
and [`prebuilt/`](prebuilt/) are both present, then run this from the repository root:

```bash
scripts/make-app.sh --install
```

A successful build prints `==> installed to /Applications/Obsidian Games.app`.
Open the app to start setup:

```bash
open "/Applications/Obsidian Games.app"
```

| Build option | Result |
|---|---|
| Run again with `--install` | Replaces the app in `/Applications` without reinstalling the game. |
| Omit `--install` | Builds `~/Library/Caches/Obsidian Games/build/Obsidian Games.app` only. |
| Use the Command Line Tools without Xcode | Creates `.icns` icons without an `Assets.car` file. |

#### Install a release

If `Obsidian-Games-<version>.zip` is available on [Releases](https://github.com/lazuee/obsidian-games-on-mac/releases),
download and unzip it. Move `Obsidian Games.app` to `/Applications` and open it.

The app isn't notarized. If macOS blocks the first launch and you trust the download,
go to **System Settings → Privacy & Security** and click **Open Anyway**.

### Usage

#### Install ROS: Origin

The app includes patched Wine components, not the full engine or game. It rejects installer
ZIPs of 9 GB or less. Without the full client, the launcher downloads the game again inside
Wine, which is slower.

1. [Download the full ROS: Origin installer ZIP](https://dl.rosorigin.com/mediafire) to `~/Downloads`.
   MediaFire lists the 9.62 GB installer as `8.96GB`. It passes the 9,000,000,000-byte check.
2. Click **Install Engine** in `Obsidian Games.app`. The app downloads and verifies the
   CrossOver 26.3 engine (Wine 11.0), then creates a Wine environment called a bottle.
3. The app looks in `~/Downloads`. If it misses your ZIP, click **Choose File…**.
   You can also select the extracted folder or `ROSOrigin-Full-Setup*.exe` with all its
   numbered `.bin` files beside it.
4. Click **Run Installer**, then **Launch** when setup finishes.

After setup, `Obsidian Games.app` opens the launcher directly unless the bottle needs an update.

#### Use full screen and quit

| Action | What happens |
|---|---|
| Turn on **Settings → Basics → Full Screen** in ROS: Origin | The game moves to its own macOS Space. Turn it off to return to windowed mode. |
| Leave full screen with the green window button | The game returns to the desktop but its **Full Screen** setting stays on. |
| The game quits (⌘Q) or AlphaGuard exits | The launcher reappears if it was minimized. |
| Quit the launcher | The game closes, then Wine shuts down the entire Obsidian Games bottle, including AlphaGuard and background processes. |

Minimizing or hiding the launcher keeps the game running. If the launcher exits,
even after a crash or Force Quit, the game has up to 5 seconds to close normally
before Wine shuts down. Other Wine bottles aren't affected.

#### Change settings

With the launcher in front, choose **Obsidian Games → Settings…** (⌘,). This menu item
is only in the launcher, not the installer or the game. Choose a game frame limit or
type one (`0` for unlimited), adjust HDR boost, Wine synchronization or logging, and
click **Save**.

- **Frame limit and HDR:** Take effect the next time the game starts. If it’s running,
  quit just the game and click **Play** again. The launcher can stay open.
- **Wine synchronization and logging:** Quit both the game and launcher, then reopen the app.

You can also edit `~/Library/Application Support/Obsidian Games/config.conf` manually.
The launcher reads manual edits on startup, so restart it after editing the file.

| Default in `config.conf` | Effect |
|---|---|
| `MAX_FPS=60` | Caps the game at 60 frames per second. Set it to `0` for no cap. |
| `GAME_HDR=0` | Keeps the game in SDR. Set it to `1` for HDR boost. |
| `WINEMSYNC=1` | Enables Wine's macOS thread synchronization. |
| `WINEDEBUG=-all` | Disables Wine debug output. |

If you put your own `mtld3d.conf` beside `ros64.exe`, the app leaves it alone and disables
the frame limit and HDR controls. Set those options in `mtld3d.conf` instead.

#### Check for app updates

With the launcher in front, choose **Obsidian Games → Check for Updates…**. This checks
the Mac app against the latest public GitHub release, not the Windows launcher or game.
It only checks when you ask. **Version History** opens the project’s releases in your browser.

If an update is available, choose **View Update on GitHub** to download the ZIP. Quit
the game and launcher, then [replace the app in Applications](#install-a-release).
You don’t need to uninstall the game first.

#### Update or repair an installation

| What you see | What to do |
|---|---|
| **Install Engine** after an update | Quit the game and launcher, then click **Install Engine** once. Older installs didn't back up Wine's Metal bridge. The app restores it from a verified archive and keeps your game and settings. It downloads the archive again only if needed. |
| **Out of sync** | Quit the game, click **Sync**, then **Relaunch**. Sync closes Wine and updates the bottle without downloading or reinstalling the game. |
| Setup or launch fails | Check `install.log` and `wine.log` in `~/Library/Logs/Obsidian Games/`. Click **Collect Logs** to save a ZIP to your Desktop. Review it before sharing, as it can include settings and crash reports. |

#### Rebuild Wine components

[`scripts/config.sh`](scripts/config.sh) pins [athei/wine at `d23b397`](https://github.com/athei/wine/tree/d23b39774528237cafe49f9a073286f854b779c0)
and [mtld3d at `3cbdd7f`](https://github.com/athei/mtld3d/tree/3cbdd7f7b0ec8401db5d308b37a447b8ca8fe214)
(v0.15.5 plus nine commits, the last before it dropped Intel Wine, and
[patch 033](patches/033-mtld3d-vb-diff-upload.patch)), which translates
Direct3D 9 to Metal. The default engine is CrossOver's x86_64 Wine under Rosetta. AlphaGuard,
the game's anti-cheat, flags native ARM64 Wine as a suspicious tool in its anti-VM check but
accepts CrossOver 26 under Rosetta. [mtld3d v0.16.0](https://github.com/athei/mtld3d/releases/tag/v0.16.0)
dropped support for x86_64 Wine.

Rebuilding Wine components requires Homebrew's `bison`. Both `ntdll` and `win32u` need the
macOS 26.5 SDK from the Command Line Tools. `win32u` also needs Homebrew's `freetype`.

After editing a patch, rebuild its component before packaging the app. For example, run
`scripts/build-ntdll.sh` for `ntdll`. Packaging checks the patch order and SHA-256 hashes
against each component's `VERSION` file. Packaging, installation and Sync also check that each
library matches the architecture of its destination in Wine.

`scripts/build-mtld3d.sh` rebuilds `prebuilt/mtld3d/` from the pinned mtld3d source with
patches named `patches/0NN-mtld3d-*.patch`. It needs [rustup](https://rustup.rs). The first run also
needs `MTLD3D_ACCEPT_MSVC_LICENSE=1`, which accepts Microsoft's license for the Windows SDK
and MSVC runtime that `xwin` downloads (about 1 GB). A rebuilt set changes `SHA256SUMS`, so the
script prints the new `MTLD3D_MANIFEST_SHA256` to put in `scripts/config.sh`.

For the UDP compatibility fixes, rebuild `ntdll` (patch 030) and `ws2_32` (patch 031).
On dual-stack UDP sockets, macOS rejects some IPv4 options. Wine retries them with
their IPv6 equivalents, so the settings affect both protocols. In particular,
`IP_DONTFRAGMENT` also stops oversized IPv6 datagrams from being fragmented.
Winsock accepts `SIO_UDP_NETRESET` without changing ICMP reporting.

For audio crackle, rebuild `winecoreaudio` (patch 032). It makes CoreAudio pull at most half of
Wine's 10 ms period at a time, so a game that queues about one period no longer runs short and
plays silence at 48 kHz.

| Command | What it checks |
|---|---|
| `scripts/build.sh status` | Reports the installed bottle's state without changing it. Look for `ready=yes` and `patches=ok`. |
| `scripts/stale-prebuilt.sh` | Lists components that no longer match the patches, engine or Wine source. |
| `scripts/test.sh` | Tests installation, recovery, launcher settings, update checks and source verification offline in a temporary checkout. |
| `scripts/test-app.sh <built.app>` | Checks the signed installer and packaged commands against a disposable bottle before release. |
| `scripts/test-udp.sh` | Tests 32-bit and 64-bit Winsock over loopback in a temporary bottle, using the archives cached by `scripts/build-ws2_32.sh`. |

The Swift app runs on Apple silicon, and the default Wine engine is x86_64 under
Rosetta. `--arm64` selects a separate experimental runtime with its own folders,
and it never falls back to the Intel one. It cannot launch yet: `build.sh --arm64
status` lists what is missing. See the [runtime notes](runtime/arm64/README.md).
Launch and settings commands also check the prefix architecture before running Wine.
For a relative installer path that starts with `-`, use `./` before the name.

#### Build and publish a release

To set the app version and build number locally, run:

```bash
VERSION=1.2.3 BUILD_NUMBER=42 scripts/make-app.sh
```

`BUILD_NUMBER` defaults to `VERSION`. The installer and the bundles it creates use the same
values. **Sync** updates existing bundles.

| Trigger | GitHub Actions |
|---|---|
| A patch or shared build script changes, or a component's `VERSION` is stale | [Build patches](.github/workflows/build-patches.yml) rebuilds affected components. On `main`, it commits changed files in `prebuilt/`. |
| `app/`, `scripts/`, `prebuilt/` or `runtime/arm64/` changes, or Build patches succeeds on `main` | [Build app](.github/workflows/build-app.yml) runs the offline tests, builds the app and checks the signed bundle with `scripts/test-app.sh` before uploading the ZIP. |
| You push a `vX.Y.Z` tag | [Release](.github/workflows/release.yml) sets the app version to `X.Y.Z` and publishes the ZIP and `SHA256SUMS`. |

The app workflow uses Xcode 27.2 because Xcode 26's `actool` crashes when compiling the icons
on GitHub's runners.

For example, to publish version `0.0.2`:

```bash
git tag v0.0.2
git push origin v0.0.2
```

### Uninstall

Quit the game and launcher. In the installer, click **Uninstall…**, then **Uninstall**.
If the app opens the launcher instead, run this in Terminal:

```bash
"/Applications/Obsidian Games.app/Contents/Resources/scripts/build.sh" uninstall
```

From the repository root, `scripts/build.sh uninstall` does the same thing.

Uninstall removes the engine, Wine prefix, game files and `config.conf`. Your downloads stay
where they are. The launcher profile stays in `~/Library/Application Support/Obsidian Games/obs_launcher/`.
Move `/Applications/Obsidian Games.app` to the Trash to remove the app itself. No restart is needed.

## License

The app and scripts use the [MIT License](LICENSE.md). The Wine patches in `patches/` and the
Wine components in `prebuilt/` use the GNU LGPL 2.1 or later. mtld3d uses the
[zlib License](prebuilt/mtld3d/LICENSE). Each component in `prebuilt/` includes its license.

Copyright © `2026` `lazuee`
