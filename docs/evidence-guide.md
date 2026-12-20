# Evidence guide

UI evidence lives in `docs/evidences/<engine>/` (for example `docs/evidences/cx26/`) as a
Markdown note plus its PNG screenshots. Separate by the Wine engine used for the capture so
CrossOver and Mach9 behavior are not mixed. Each piece of evidence should be reproducible
and easy to review.

## Capturing screenshots

Use the `agent_desktop` tool (not `screencapture` or the CLI directly), and save to
`docs/evidences/<engine>/` through its `path` argument:

```json
{
  "action": "screenshot",
  "app": "Obsidian Games",
  "window_id": "w-…",
  "window_frame": true,
  "path": "docs/evidences/<engine>/YYYY-MM-DD-<subject>.png"
}
```

- Pin the `window_id` from `list_windows` when an app has multiple windows or instances.
- Omit `window_frame` for frameless windows, so the window border and shadow padding are
  not cropped away.
- Use `window_frame: true` when coordinates must match the accessibility frame.

## Writing the Markdown note

Name the note `YYYY-MM-DD-<subject>.md` beside its images. Include:

1. Title, date, app/window captured, and the Wine engine.
2. A **Primary evidence** section with the clearest image (for frameless windows, the
   border-inclusive capture).
3. Any **Supplementary** views, each labeled with what it adds and its limitations.
4. For each image: relative path, pixel size/scale, and the relevant capture options.

Reference images with relative Markdown links (for example
`![description](2026-12-20-obsidian-games-launcher-border.png)`), and name the primary
image explicitly in both prose and alt text.
