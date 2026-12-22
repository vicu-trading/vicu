# Vicu UI Assets

Unified source directory for brand marks, custom UI icons, and app screenshots.

## Directory Layout

- `brand/` — Canonical Vicu "V" brand assets:
  - `vicu-logo.svg` — Full-color composite vector mark (coral-red dip + emerald-green rally)
  - `vicu-logo-transparent.png` — 512×512 transparent PNG
  - `vicu-app-icon-light.png`, `vicu-app-icon-dark.png` — 512×512 App Icon PNGs
  - `vicu-mark-mono.svg` — Monochrome cutout "V" vector mark (Live Activities / small monochrome contexts)
  - `layers/01-Dip.svg`, `layers/02-Turn.svg`, `layers/03-Rally.svg` — Separate iOS 26 Icon Composer vector layers
- `icons/tabs/` — Custom bottom tab bar vector SVGs (`TabHome`, `TabMarkets`, `TabOrders`, `TabMore` + filled variants)
- `screenshots/website/` — Website screenshots
- `appstore/iphone/`, `appstore/iphone-zh-Hans/`, `appstore/ipad/` — Raw App Store captures (English and Simplified Chinese), taken on a Paper account
- `appstore/marketing/` — App Store marketing posters, also used by the README: `posters.html` is the source (`?p=1..10`, `?lang=zh`, `?w=1206`), `en/` and `zh-Hans/` hold the exports at 1320×2868 (`iphone-6.9/`) and 1206×2622 (`iphone-6.3/`)

## Platform Build-Time Targets

Xcode requires compiled assets in their native project locations, so keep these in sync when updating `assets/`:

| Platform | Target Path | Source in `assets/` |
| --- | --- | --- |
| iOS App Icon (Icon Composer) | `Resources/AppIcon.icon/` | `brand/layers/*.svg` |
| iOS Asset Catalog | `Resources/Assets.xcassets/` | `brand/layers/*.svg`, `brand/vicu-mark-mono.svg`, `icons/tabs/*.svg` |
