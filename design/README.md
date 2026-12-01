# Design

Source of truth for Gym Checklist design **values**. Rules for how to use them live in [`docs/ui_ux_design_rules.md`](../docs/ui_ux_design_rules.md); brand assets in [`docs/brand/`](../docs/brand/README.md).

| File | What |
| --- | --- |
| `tokens.json` | Every color (Light/Dark), spacing step, radius, size and opacity, plus Dynamic Type roles and required contrast pairs. |
| `style-lint-baseline.json` | How many raw style literals each screen file may still contain. Counts only go down. |

`GymChecklist/Core/UI/GymTheme.swift` mirrors `tokens.json`: token `surface-base` is `GymTheme.surfaceBase`. The `AccentColor` asset mirrors `accent-foreground`.

## Changing a token

1. Edit `design/tokens.json` (name, value per theme, one-line `usage`).
2. Make the same change in `GymTheme.swift` — colors as `rgb(r, g, b[, alpha:])`, numbers as `CGFloat`/`Double`, aliases as `static let a = b`. For `accent-foreground` also update `AccentColor.colorset`.
3. Run `pwsh -File scripts/verify_design_tokens.ps1` (also runs in Linux checks CI). It fails on any drift, a missing or undocumented token, a contrast pair below its minimum, or a new style literal in `GymChecklist/App` / `GymChecklist/Features`.

## In screens

Use `GymTheme` tokens and the shared components (`gymCard()`, `GymSectionHeader`, `GymPrimaryButtonStyle`, `GymSecondaryButtonStyle`) — no raw `cornerRadius: 12`, `Color.secondary`, `.opacity(0.4)` or `frame(height: 44)`. When a screen file loses literals, lower its count in `style-lint-baseline.json`.

## Design system page

A browsable version (tokens, components, assets, Light/Dark) is kept as a private Claude artifact: https://claude.ai/artifact/XLEt6acVhCdYcPcv3righn — it is built from these files; when they disagree, this folder wins.
