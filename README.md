## Obsidian Games on Mac

> `Obsidian Games on Mac` sets up Wine so you can play ROS: Origin through the Obsidian Games launcher on an Apple silicon Mac.

This project is unofficial. Obsidian Games does not endorse or support it.

### Installation

The app requires macOS 15 or later and Rosetta 2. You need 3 GiB free for the engine,
plus room to download, extract and install the game. The app indexes game files itself;
Python is not required.

If setup reports `Rosetta is not installed.`, this Terminal command installs Rosetta and
accepts Apple's license:

```bash
softwareupdate --install-rosetta --agree-to-license
```

#### Build from source

Use Xcode 27 or later: the Command Line Tools alone can't build the app, and Xcode 26's
`actool` can't compile its icons. Check that [`patches/`](patches/)
and [`prebuilt/`](prebuilt/) are both present, then run this from the repository root:

```bash
swift run ogbuild app --install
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
| Set `OG_SIGN_IDENTITY` | Signs with that keychain identity instead of ad hoc, for example `OG_SIGN_IDENTITY="Apple Development: Your Name (CERTID)"`. |

#### How the app is built

[Package.swift](Package.swift) is the only build definition. Each target is in
[Sources/](Sources/):

- [ObsidianCore](Sources/ObsidianCore/) owns the engine, prefix, settings, shortcuts and launch commands.
  [CrossOver.swift](Sources/ObsidianCore/Engine/CrossOver.swift) defines the pinned engine and its
  original files. Run `swift run ogbuild describe` to inspect those values as JSON.
- [ObsidianGames](Sources/ObsidianGames/) is the SwiftUI app. Its [icons](Sources/ObsidianGames/Resources/)
  are compiled by `ogbuild`, not by SwiftPM.
- [ogctl](Sources/ObsidianControl/) runs the same installation, repair and launch commands without the UI.
  The app carries a copy in `Contents/MacOS`.
- [ogbuild](Sources/ObsidianBuild/) builds and archives the app, verifies the prebuilt files and
  rebuilds Wine components. It isn't included in the installed app.

`swift run ogbuild app` builds release copies of the app, `ogctl` and the helper app with SwiftPM, setting
the version from `VERSION` and `BUILD_NUMBER`. It then assembles the bundle: an Info.plist
written from [BundleInfo.swift](Sources/ObsidianCore/Shortcuts/BundleInfo.swift), which the
generated game apps use too, the icons compiled with `actool`, the prebuilt Wine files,
[Sparkle](https://sparkle-project.org) with the helper app that runs it and the Clear Data window
(in `Contents/Helpers`, kept out of the Dock) and the old updater's script. It signs the bundle, ad hoc by default, and checks the signature, the architecture and the
prebuilt files.

`swift test` runs the unit tests. Like the app build, it needs Xcode: point `DEVELOPER_DIR` at
it if `xcode-select` selects the Command Line Tools.

The installed app needs neither SwiftPM nor the checkout. The updater in v1.0.0 and v1.0.1
calls `Contents/Resources/scripts/build.sh` of the new app with Bash, so every release keeps
that [forwarder](scripts/bundle-command.sh).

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

The game is stored outside the engine, in `~/Library/Application Support/Obsidian Games/`: its
files in `game/` and the Windows registry in `registry/`. The bottle only links to them, so
removing or reinstalling the engine leaves the game alone. A game that an earlier version
installed inside the bottle moves there the next time the launcher opens.

#### Use full screen and quit

| Action | What happens |
|---|---|
| Turn on **Settings → Basics → Full Screen** in ROS: Origin | The game moves to its own macOS Space. Turn it off to return to windowed mode. |
| Leave full screen with the green window button | The game returns to the desktop but its **Full Screen** setting stays on. |
| The game quits (⌘Q) or AlphaGuard exits | The launcher reappears if it was minimized. |
| Quit the launcher | The game closes, then Wine shuts down the entire Obsidian Games bottle, including AlphaGuard and background processes. |

On CrossOver, the macOS Game Overlay shows **ROS: Origin** under **Now Playing**.
If it still shows AlphaGuard after an update, quit the game and launcher, reopen
Obsidian Games and sync when prompted.

Minimizing or hiding the launcher keeps the game running. If the launcher exits,
even after a crash or Force Quit, the game has up to 5 seconds to close normally
before Wine shuts down. Other Wine bottles aren't affected.

#### Change settings

With the launcher in front, choose **Obsidian Games → Settings…** (⌘,). This menu item
is only in the launcher, not the installer or the game. Choose a game frame limit or
type one (`0` matches your display), adjust HDR boost, Wine synchronization or logging,
and click **Save**.

- **Frame limit and HDR:** Take effect the next time the game starts. If it’s running,
  quit just the game and click **Play** again. The launcher can stay open.
- **Discord Rich Presence:** Saving turns sharing on or off without restarting the game
  or launcher.
- **Wine synchronization and logging:** Quit both the game and launcher, then reopen the app.

You can also edit `~/Library/Application Support/Obsidian Games/config.conf` manually.
The launcher reads manual edits on startup, so restart it after editing the file.
Use literal `KEY=value` settings, not shell commands. Quoted values, `export`, and trailing
comments are supported. The last assignment wins. The app also accepts `RUST_LOG` and
`WINE_D3DCOMPILER_CACHE` overrides.

| Default in `config.conf` | Effect |
|---|---|
| `MAX_FPS=60` | Caps the game at 60 frames per second. `0` matches the refresh rate of your fastest display, read each time the app opens. |
| `GAME_HDR=0` | Keeps the game in SDR. Set it to `1` for HDR boost. |
| `DISCORD_RPC=0` | Set to `1` to forward Rich Presence to Discord or Equibop. |
| `WINEMSYNC=1` | Enables Wine's macOS thread synchronization. |
| `WINEDEBUG=-all` | Disables Wine debug output. |

If you put your own `mtld3d.conf` beside `ros64.exe`, the app leaves it alone and disables
the frame limit and HDR controls. Set those options in `mtld3d.conf` instead.

#### Share activity with Discord or Equibop

Rich Presence is off by default. Open Discord or Equibop on your Mac. In the launcher’s
**Settings…** (⌘,), check **Enable Discord Rich Presence** and click **Save**. You can
do this before clicking **Play** or while the game is running.

Uncheck the box and click **Save** to disconnect from Discord or Equibop immediately.
While sharing is off, the game stays connected only to the launcher. The launcher
keeps the game’s handshake and latest activity in memory so you can turn sharing
back on without waiting for the game to reconnect. It doesn’t save those messages
to disk. Quitting the game clears the activity and those messages, not your setting.

The bridge forwards the game’s own messages. It doesn’t add the game to Discord’s
**Registered Games** list. If your profile stays empty, check activity sharing in
your client and look for `[discord-rpc]` in `~/Library/Logs/Obsidian Games/wine.log`.
`listening` means the local pipe is ready, even when sharing is off. Only
`connected` means the launcher reached the Mac client.

#### Check for app updates

With the launcher in front, choose **Obsidian Games → Check for Updates…**. This checks
the Mac app against the latest public GitHub release, not the Windows launcher or game.
It only checks when you ask.

If an update is available, its release notes appear. Choose **Install Update** to download
it, then close the game and choose **Install and Relaunch**: the launcher quits, the app in
Applications is replaced and opened again. It syncs the bottle, then opens the launcher.
Your game and settings stay. You don’t need to uninstall the game first.

#### Clear data

In **Settings…**, click **Clear Data…**. Check what to remove, then click **Remove**:

| Item | Removes |
|---|---|
| Wine engine | The engine and the Wine prefix, not the game |
| Game files | The launcher, the game and their data |
| Launcher account | Your sign-in and launcher data |
| Settings | `config.conf` and the app's preferences |
| Downloaded engine | The Wine engine archive |
| Caches | Compiled shaders and other caches |
| Logs | `install.log` and `wine.log` |

Quit the game first. Nothing is removed until you click **Remove**, which closes the
launcher. If you removed the engine or the game, the installer opens afterward. Otherwise
the launcher opens again. Removing the launcher account signs you out. The Windows registry
is removed once both the engine and the game are gone.

#### Update or repair an installation

| What you see | What to do |
|---|---|
| **Install Engine** after an update | Quit the game and launcher, then click **Install Engine** once. The engine or its original files are missing or damaged. The app restores them from a verified archive and keeps your game and settings. It downloads the archive again only if needed. |
| **Cannot update** or **Cannot remove an unrecognized app** | Check the reported path. If a different app occupies it, move that app somewhere safe before retrying. |
| **There are files in both** folders, another launcher profile or a previous Wine prefix is reported | Back up the reported folders. Keep one and move the other outside the bottle before uninstalling. The app won't merge accounts or game folders for you. |
| **Out of sync** | Quit the game, click **Sync**, then **Relaunch**. Sync closes Wine and updates the bottle without downloading or reinstalling the game. |
| **The bottle is busy** above **Launch** | Wait for the other operation to finish, then click **Launch**. The previous message clears while the app retries. |
| Setup or launch fails | Check `install.log` and `wine.log` in `~/Library/Logs/Obsidian Games/`. Click **Collect Logs** to save a ZIP to your Desktop. It replaces your home folder with `~` and your account name in paths with `<user>`. Review it before sharing, as it can include settings and crash reports. |
| Wrong or missing graphics after a game or engine update | Quit the game and launcher, then run `"/Applications/Obsidian Games.app/Contents/MacOS/ogctl" clear-shaders` in Terminal. It deletes the compiled shader caches of mtld3d, d3dcompiler and Metal, which the game rebuilds, so the first frames are slower. The Metal cache is shared with CrossOver.app's bottles, if you have it. |

#### Rebuild Wine components

[CrossOver.swift](Sources/ObsidianCore/Engine/CrossOver.swift) pins [athei/wine at `d23b397`](https://github.com/athei/wine/tree/d23b39774528237cafe49f9a073286f854b779c0)
and [mtld3d at `3cbdd7f`](https://github.com/athei/mtld3d/tree/3cbdd7f7b0ec8401db5d308b37a447b8ca8fe214)
(v0.15.5 plus nine commits, the last before it dropped Intel Wine, and
[patch 033](patches/033-mtld3d-vb-diff-upload.patch)), which translates
Direct3D 9 to Metal. The project stays on CrossOver's x86_64 Wine under Rosetta. AlphaGuard,
the game's anti-cheat, flags native ARM64 Wine as a suspicious tool in its anti-VM check but
accepts CrossOver 26 under Rosetta. [mtld3d v0.16.0](https://github.com/athei/mtld3d/releases/tag/v0.16.0)
dropped support for x86_64 Wine.

Rebuilding Wine components requires Homebrew's `bison`. Both `ntdll` and `win32u` need the
macOS 26.5 SDK from the Command Line Tools. `win32u` also needs Homebrew's `freetype`.

After editing a patch, rebuild its component before packaging the app. For example, run
`swift run ogbuild component ntdll`. Packaging checks the patch order and SHA-256 hashes
against each component's `VERSION` file.

`swift run ogbuild component mtld3d` rebuilds `prebuilt/mtld3d/` from the pinned mtld3d source with
patches named `patches/0NN-mtld3d-*.patch`. It needs [rustup](https://rustup.rs). The first run also
needs `MTLD3D_ACCEPT_MSVC_LICENSE=1`, which accepts Microsoft's license for the Windows SDK
and MSVC runtime that `xwin` downloads (about 1 GB). A rebuilt set changes `SHA256SUMS`, so the
builder prints the new `rendererHash` to put in `CrossOver.swift`.

For the UDP compatibility fixes, rebuild `ntdll` (patch 030) and `ws2_32` (patch 031).
On dual-stack UDP sockets, macOS rejects some IPv4 options. Wine retries them with
their IPv6 equivalents, so the settings affect both protocols. In particular,
`IP_DONTFRAGMENT` also stops oversized IPv6 datagrams from being fragmented.
Winsock accepts `SIO_UDP_NETRESET` without changing ICMP reporting.

For the crash as the game starts, rebuild `shell32` (patch 039). The game's `ros_origin_sdk.dll`
replaces `FindFirstFileW` during startup, and a call that arrives too early appears to jump to address 0.
Wine's folder lookup no longer goes through that function. Only the 64-bit DLL is replaced.

For audio crackle, rebuild `winecoreaudio` (patch 032). It makes CoreAudio pull at most half of
Wine's 10 ms period at a time, so a game that queues about one period no longer runs short and
plays silence at 48 kHz.

For Discord Rich Presence, rebuild `winemac` (patch 036). The launcher serves the
Windows named pipe locally and connects to the Mac client’s Unix socket only while
sharing is on. This adapts
[mac-wine-discord-rpc](https://github.com/snipstxd/mac-wine-discord-rpc) by snipstxd
([MIT](prebuilt/winemac/LICENSE)) without a TCP listener, login item or separate install.

| Command | Purpose |
|---|---|
| `swift run ogctl status` | Reports the installed bottle's state without changing it. Look for `ready=yes` and `patches=ok`. `wineserver=running` means this bottle's Wine is still up. |
| `swift run ogbuild stale` | Lists Wine components that no longer match the patches, engine or Wine source. |
| `swift run ogbuild verify` | Checks the prebuilt files and patch manifests, including mtld3d. |
| `swift run ogbuild extract [--mingw] <new-directory> [--offline]` | Extracts a verified, patched engine or the pinned MinGW toolchain. Use `--offline` for cached archives only. |

#### Build and publish a release

To build and package a version locally, choose a new output directory:

```bash
VERSION=1.2.3 BUILD_NUMBER=42 swift run ogbuild app
swift run ogbuild archive build/release-1.2.3
```

`BUILD_NUMBER` defaults to `VERSION`. The installer and the bundles it creates use the same
values. **Sync** updates existing bundles. `archive` verifies the signature and reads the
version from the built app. It writes `Obsidian-Games-1.2.3.zip` and `SHA256SUMS` together
and refuses to overwrite an existing directory.

To install a build outside `/Applications`, set `OG_APP_INSTALL` to a temporary `.app` path
before running `swift run ogbuild app --install`. Check for Updates… updates the app at
that path if you also set it when launching. This changes only the app destination, not the bottle location.

The [Swift workflow commands](Sources/ObsidianBuild/CI/) select Wine components, check the SDK,
stage and verify build artifacts, validate release tags and package the app. GitHub Actions
handles scheduling, caching, uploads and publishing.

| Trigger | GitHub Actions |
|---|---|
| A patch or shared Swift builder changes, or a component's `VERSION` is stale | [Build patches](.github/workflows/build-patches.yml) rebuilds affected components. On `main`, it commits changed files in `prebuilt/`. |
| `Package.swift`, `Sources/`, `Tests/`, `scripts/` or `prebuilt/` changes, or Build patches succeeds on `main` | [Build app](.github/workflows/build-app.yml) runs `swift test` and `swift run ogbuild app`, then uploads the ZIP. |
| You push a `vX.Y.Z` tag | [Release](.github/workflows/release.yml) sets the app version to `X.Y.Z`, signs the ZIP for Sparkle and publishes it with `SHA256SUMS` and `appcast.xml`. |

Release needs the `SPARKLE_ED_PRIVATE_KEY` secret: the private half of the key in
`BundleInfo.updateKey`, as `generate_keys -x` exports it. Sparkle installs only ZIPs signed
with it, so keep it backed up; a new key means users must install the next release by hand.

The app workflow uses Xcode 27.2 because Xcode 26's `actool` crashes when compiling the icons
on GitHub's runners.

For example, to publish version `0.0.2`:

```bash
git tag v0.0.2
git push origin v0.0.2
```

### Uninstall

Quit the game and launcher. In the installer, click **Uninstall…**, check what to remove,
then click **Remove**. The game files and launcher account stay unless you check them.
If the app opens the launcher instead, use **Settings… → Clear Data…**, or run this in Terminal:

```bash
"/Applications/Obsidian Games.app/Contents/MacOS/ogctl" uninstall
```

From the repository root, `swift run ogctl uninstall` does the same thing. The older
`Contents/Resources/scripts/build.sh` command still forwards to `ogctl` for compatibility
with existing launchers.

`ogctl uninstall` removes the engine, Wine prefix and `config.conf`. In
`~/Library/Application Support/Obsidian Games/`, the game stays in `game/`, the Windows
registry in `registry/` and the launcher profile in `data/`. To play again, click
**Install Engine**. You don't need the installer ZIP.

`ogctl clear-data all` removes everything the app created, including the game. Name items
instead of `all` to remove only those (`engine`, `game`, `profile`, `settings`, `downloads`,
`caches`, `logs`). The installer zips you downloaded stay where they are.

Moving `/Applications/Obsidian Games.app` to the Trash removes only the app. Clear its data
first. No restart is needed.

## License

The app and scripts use the [MIT License](LICENSE.md). The Wine patches in `patches/` and the
Wine components in `prebuilt/` use the GNU LGPL 2.1 or later. mtld3d uses the
[zlib License](prebuilt/mtld3d/LICENSE). Each component in `prebuilt/` includes its license.

Copyright © `2026` `lazuee`
