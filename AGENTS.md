# AGENTS.md

Guidance for AI coding agents working in this repository.

## Project

Obsidian Games on Mac: a macOS app (Swift, in `app/`) plus shell scripts (`scripts/`)
that run ROS: Origin through the Obsidian Games launcher on Apple silicon. The default
runtime is CrossOver 26 Wine (x86_64, under Rosetta). Wine is customized with numbered
patches in `patches/`, and the built binaries ship in `prebuilt/`.

## Code style

- If a code file exceeds 200 lines of code, consider modularizing it.
- Shell scripts use `bash` with `set -euo pipefail`, and quote every path
  (paths contain spaces, such as `Obsidian Games.app`).
- Comments explain why, not what. No filler or narration comments.

## Wine patches and prebuilt binaries

- Patches in `patches/` are numbered and apply in order. Add new ones at the end
  and never renumber existing ones.
- A patch change needs its component rebuilt (`scripts/build-<component>.sh`) and the
  result committed under `prebuilt/<component>/` with its `VERSION`.
- Don't hand-edit anything in `prebuilt/`. Regenerate it with the build scripts.
- Check each binary against its destination in `PATCH_FILES`, not the Swift app's
  architecture. A `win64` prefix can have different system DLL architectures;
  verify `kernel32.dll` before replacing the engine or updating the prefix.
- Keep source review separate from runtime installation. Record immutable
  revisions and license notices with `runtime/arm64/audit_sources.py`. A source
  inventory is not a build, signing authorization or a redistribution decision.
- Fetch dependencies from their own upstreams. Keep research-only references out
  of the project and PR text. Preserve notices for code actually used.
- Stop Wine (`wineserver -k`) before `scripts/build.sh patches`, which refuses to run
  while any Wine process is alive.
- Opening `/Applications/Obsidian Games.app` re-patches the engine from the app
  bundle's own `prebuilt/`. To test a rebuilt component, run
  `scripts/make-app.sh --install`, then open the app.
- Keep `--arm64` opt-in. Never reuse the default engine, bottle or settings for
  an explicit runtime request. If its artifacts are missing, fail before touching
  the default installation; do not fall back.
- Do not propose mtld3d 0.16.0 and later (AlphaGuard flags them).

## Testing

- `scripts/test.sh` runs the offline integration checks, including the launcher
  settings and update tests (`test-launcher-*.m`), and must pass before any
  commit. Also run `scripts/test-udp.sh` when you touch the UDP patches (030, 031).
- Tests must never touch a real bottle, the real `~/Library/Application Support`
  or `/Applications`. Use temporary directories and `OG_*` overrides.
- Game and launcher behavior can't be driven by computer use. Ask the user to click
  Play, and read the logs. Report offline checks separately from a successful
  game session with AlphaGuard active.

## Verification

- Verify every task, implementation or plan before declaring it done. Fix failures
  and re-run the affected checks. Review every changed line before committing.
- When a draft PR tracks work across sessions, keep its description current:
  completed changes, checks and results, blockers, and the next unverified step.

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
- Before publishing, confirm that `origin` and the `gh --repo` target both point
  to `lazuee/obsidian-games-on-mac`. Don't infer the target from the folder name.
