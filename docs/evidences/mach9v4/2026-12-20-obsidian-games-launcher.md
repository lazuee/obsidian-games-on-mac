# Obsidian Games launcher frame — Mach9 0.4.0

2026-12-20 · `mach9v040` (Wine 11.21, ARM64) · macOS 26.7.4 · 2× display

**The black bands are gone.** The launcher's Flutter child now fills the frameless
window. The Mac outline and shadow match CrossOver 26.3 (`cx26v030`), without a
second title bar. The window stayed 1014×634 points before and after the fix.

## Primary evidence — fixed launcher, border-inclusive capture

Captured with `agent_desktop` (`action: "screenshot"`, app `Obsidian Games`,
window `Origin Games`). Only the account name is masked.

![Fixed Mach9 launcher, border-inclusive capture](2026-12-20-obsidian-games-launcher-border.png)

`2026-12-20-obsidian-games-launcher-border.png` · 2120×1360 px (2×) · `window_frame` omitted.

## Final comparison — bottom corners

![Bottom left and right corners of Mach9 before, Mach9 fixed and CX26](2026-12-20-obsidian-games-launcher-comparison.png)

`2026-12-20-obsidian-games-launcher-comparison.png` · 1380×270 px · unscaled
bottom corners from the 2× captures with `window_frame` omitted, on gray.
The final build reopened on the library page. Compare the edges, not the artwork.

Count consecutive completely black rows or columns inward from each edge of the
**tight frame**, not from the shadow. The original Mach9 window had no shadow,
so its uncropped capture already matched the frame. The two remaining black rows
at the bottom of the fixed frame match the top and sit under the Mac outline.

| Capture | Left | Right | Top | Bottom |
| --- | ---: | ---: | ---: | ---: |
| Mach9 before | 16 px | 18 px | 2 px | 20 px |
| Mach9 fixed | 0 px | 0 px | 2 px | 2 px |
| CX26 reference | 0 px | 0 px | 2 px | 4 px |

Both the fixed Mach9 and CX26 captures have 46 px of shadow padding on each side,
38 px above and 54 px below. These pixels are excluded from the table.

## Supplementary views

### Before the fix

![Mach9 launcher with black bands and no shadow](2026-12-20-obsidian-games-launcher-before.png)

`2026-12-20-obsidian-games-launcher-before.png` · 2028×1268 px (2×) · `window_frame` omitted.

### Fixed launcher, tight crop

![Fixed Mach9 launcher without the macOS outline or shadow](2026-12-20-obsidian-games-launcher.png)

`2026-12-20-obsidian-games-launcher.png` · 2028×1268 px (2×) · `window_frame: true`. Use the primary capture to judge the visible border.
