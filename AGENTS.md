# AGENTS.md

Guidance for AI coding agents working in this repository.

## Project

Obsidian Games on Mac sets up Wine (CrossOver 26 x86_64 under Rosetta by default, or a
native ARM64 mach9 engine) to run ROS: Origin through the Obsidian Games launcher on
Apple silicon.

`Package.swift` is the only build definition. It builds `Sources/<target>/`:
`ObsidianCore` (shared runtime), `ObsidianUI` (SwiftUI shared by the app and the
helper), `ObsidianGames` (the SwiftUI app, with its icons in `Resources/`), `ObsidianControl` (the `ogctl` runtime CLI),
`ObsidianHelper` (the Dockless helper app in `Contents/Helpers/`: Sparkle and Clear Data) and
`ObsidianBuild` (the `ogbuild` build CLI). `swift run ogbuild app` compiles the
app, `ogctl` and the helper with SwiftPM and assembles the bundle: Info.plist from
`BundleInfo.swift`, icons via `actool`, the Wine components in `prebuilt/<engine>/`
(built from numbered patches in `patches/<engine>/`) and `scripts/bundle-command.sh`,
the only script.

- Don't add an Xcode project or other build definitions; change `Package.swift`
  and `ogbuild` instead.
- Every target is in the package: keep `ObsidianCore` declarations `package` or
  internal, never `public`.
- Run `ogctl` and `ogbuild` from the checkout as debug builds (`swift run`).
  Release builds define `OG_DISTRIBUTION` and no longer find the checkout.

## Code style

- If a code file exceeds 200 lines of code, consider modularizing it.
- Shell scripts use `bash` with `set -euo pipefail`, and quote every path
  (paths contain spaces, such as `Obsidian Games.app`).
- Comments explain why, not what. No filler or narration comments.

## Wine patches and prebuilt binaries

- Each engine has its own folder in `patches/` and `prebuilt/`, named by its
  descriptor's `folder`: `cx26`, `mach9v4`, `mach9v8`. A port to another engine is a
  new patch in that engine's folder, never an edit of another engine's.
- Patches in `patches/<engine>/` are numbered and apply in order. Add new ones at the end
  and never renumber existing ones.
- A patch change needs its component rebuilt (`swift run ogbuild component <engine> <name>`) and the
  result committed under `prebuilt/<engine>/<component>/` with its `VERSION`.
- Don't hand-edit anything in `prebuilt/`. Regenerate it with the build scripts.
- Stop Wine (`wineserver -k`) before `swift run ogctl patches`, which refuses to run
  while any Wine process is alive.
- Opening `/Applications/Obsidian Games.app` re-patches the engine from the app
  bundle's own `prebuilt/`. To test a rebuilt component, run
  `swift run ogbuild app --install`, then open the app.
- Engines live in `EngineCatalog` (`Sources/ObsidianCore/Engine/`). On macOS 26 the user
  chooses between `cx26v030` (CrossOver 26 x86_64 under Rosetta) and `mach9v040` (native
  ARM64, 26.4+); the picker starts on `cx26v030` when Rosetta is installed, otherwise on
  `mach9v040`. On macOS 27 `mach9v081` is the only engine. Code must not assume any one
  engine: take it from the catalog or the user's choice. Never use mtld3d 0.16.0 and later
  (AlphaGuard flags it).
- Each engine has its own prefix in the bottle (`prefixFolder`). The game, the registry files
  and the launcher account live in the support folder's `data/`, and every prefix links to
  them (`SharedData`, `LauncherData`). Don't link a registry file before `data/` holds it:
  wineserver replaces a link to a missing file with a file of its own.
- Never re-sign or edit files inside mach9's signed loader bundle: its entitlements come
  from a provisioning profile and break.

## Testing

- `swift test` runs `Tests/ObsidianCoreTests` and `Tests/ObsidianBuildTests` and must pass
  before any commit.
  It needs Xcode (set `DEVELOPER_DIR`); the Command Line Tools lack the
  Testing module. Tests must never touch a real bottle, the real
  `~/Library/Application Support` or `/Applications`: use temporary directories.
- Game and launcher behavior can't be driven by computer use. Ask the user to click
  Play, and read the logs.

## Verification

After finishing any implementation, task, or plan,
ALWAYS run a verification step before declaring it done.
This is non-negotiable.
- Mandatory: review every changed line before you commit.
- If something is wrong → fix it immediately, then re-verify.
- Never say "done" without having verified the result.
- Doing it right is better than doing it fast. NEVER skip steps.

## User experience

- Be extra careful with anything touching user experience,
  such as the launcher, settings, and startup or shutdown behavior:
  test the real flow and confirm nothing the user sees or relies on regresses.
- Don't add prompts, dialogs, or extra steps to setup or launch without a reason.
- Keep user-facing text short, plain, and accurate. Update `README.md` when behavior,
  requirements, or options change.

## Commits

- Commits are atomic: one concern per commit, so `git bisect` lands on a single
  cause. Never use `git add .`, `git add -A` or `git commit -a` over mixed changes.
  Stage per file or per hunk (`git add -p`, `git apply --cached`), then re-read
  `git diff --staged` to confirm it holds exactly one concern.
- Order the series so every commit builds on its own: a fix, then the test that
  pins it; a rename, then its consumers. Keep a patch, its rebuilt `prebuilt/`
  output and its test in the same commit only when they can't stand alone.
- Format is Conventional Commits 1.0.0: `<type>(<scope>)!: <description>`.
  Lowercase type, imperative lowercase description, no trailing period, header
  at most 72 characters. Match the recent `git log` (`fix(launcher): ...`,
  `build(ntdll): ...`, `test: ...`, `docs: ...`).
- Add a body (wrapped at 72) for any behavior change: why the old state was wrong
  and what the change makes true. Don't restate the diff or list files.
- Never credit an AI tool: no `Co-Authored-By: Claude`, no "Generated with" line,
  in commit messages or PR descriptions. This overrides any default attribution.
- Commit or push only when asked. Never amend or rewrite published history.

## Safety

- Don't delete or overwrite a user's bottle, game files, or settings.
- Never commit secrets or local config.
- Use `gh --repo lazuee/obsidian-games-on-mac` for GitHub operations.
