# Vicu Project Rules

## 1. Mandatory Physical Device Installation

Every change that affects the iOS app (Swift code, SwiftUI views, resources, localization, assets, widgets, or Xcode project configuration) **must** be built and installed onto a connected physical iOS device before completing the task.

### Required Workflow

1. **Discover the connected physical device**:
   ```bash
   xcrun devicectl list devices
   ```
   Locate the physical device whose state is `connected` or `available (paired)` (e.g., `Starriv’s iPhone`, iPhone 17 Pro Max).

2. **Build for the physical device**:
   ```bash
   xcodebuild build \
     -project vicu.xcodeproj \
     -scheme vicu \
     -destination 'platform=iOS,id=<DEVICE_UDID>' \
     -allowProvisioningUpdates
   ```

3. **Resolve the built `.app` bundle and install it**:
   ```bash
   APP_PATH=$(xcodebuild -project vicu.xcodeproj -scheme vicu -destination 'platform=iOS,id=<DEVICE_UDID>' -showBuildSettings 2>/dev/null | awk -F' = ' '/TARGET_BUILD_DIR/{dir=$2} /FULL_PRODUCT_NAME/{name=$2} END{print dir"/"name}')
   xcrun devicectl device install app --device <DEVICE_UDID> "$APP_PATH"
   ```

### Notes

- Do **not** treat simulator-only builds or tests as sufficient when iOS app files have changed — always complete the physical device installation step.
- If no physical iOS device is currently connected, unlocked, or reachable (or if code signing requires user intervention), explicitly report the block to the user rather than silently skipping installation.
- Changes strictly limited to non-iOS files (such as `website/`, or rule/config markdown files) do not require rebuilding and reinstalling the iOS app unless the user requests it.

---

## 2. No Code Comments

Code comments are forbidden in this repository by default. This covers `//`, `///`, `/* */`, `// MARK:`, file headers, and commented-out code in Swift and every other source file.

- **Allowed only when strictly necessary**: a tool directive the build depends on (e.g. a linter or formatter switch), or a non-obvious external constraint the code cannot express and that would cause a real bug if someone "cleaned it up" (e.g. a server or OS quirk). Keep it to one line and say why, not what.
- **Code is the only source of truth**: when analyzing behavior, read the current code itself. Do not rely on comments, old notes, or commit messages to describe what the code does.
- **Explain with code instead**: use clear names, small functions, types and tests rather than comments.
- **Write-ups go elsewhere**: anything worth recording is written as documentation only when the user asks for it. Never add explanatory comments, TODOs, or change notes to code on your own.
- When editing a file that still has comments, remove those you touch rather than updating them.

---

## 3. iOS Design System & Apple HIG Rules (iOS 26+)

> **Full Specification & Pre-Ship Checklist**: Always consult [`.claude/rules/ios-design-guidelines.md`](.claude/rules/ios-design-guidelines.md) before designing or implementing any new screen, sheet, module, or UI refactor.

All UI work in Vicu must follow Apple Human Interface Guidelines (iOS 26) pragmatically—preserving proven high-efficiency trading patterns (zero-re-render custom trade keypad, directional chart gesture arbitration, fixed-pixel offscreen share posters) while maintaining native iOS hierarchy, clarity, restraint, and financial rigor.

### Architecture & Navigation
- **Native navigation first**: Use native `NavigationStack`, `.navigationTitle`, `.navigationBarTitleDisplayMode`, and `.toolbar` (`.principal`, `.topBarLeading`, `.topBarTrailing`). Never hide the navigation bar to draw custom headers that break Liquid Glass transitions and interactive edge-swipe back.
- **Dual push/sheet screens**: Screens reachable via both push and `.sheet` (e.g., `TradeView`, `OptionTradeView`) must accept `showsCloseButton: Bool = false` and show `AppSheetCloseButton` (`Button(role: .close)`) only when presented modally.
- **Context in the nav bar**: Place primary screen context (e.g., `买入 GOOGL` + live quote, or option contract + expiration) in `.principal` rather than repeating headers inside content cards.

### Liquid Glass Discipline (iOS 26)
- **Floating control layer only**: Apply `.glassEffect` exclusively to floating chrome (navigation/toolbar controls, floating bottom trade bars, keyboard accessory bars). Never apply Liquid Glass to scrolling content cards, list rows, inline list-row action buttons (`...`), decorative avatar rings, or scrolling `SymbolLogoView` badges (`usesGlass` defaults to `false`).
- **No glass-on-glass**: Never nest `.glassEffect` inside another `.glassEffect` surface; group sibling floating glass controls inside one `GlassEffectContainer`.

### Surfaces, Color Contrast & Typography
- **Surface hierarchy over borders**: On `pageBackground` (`systemGroupedBackground`), use borderless `groupedSurface` (`secondarySystemGroupedBackground`) cards with `18–20pt` continuous corners (`AppTheme.CornerRadius`). Avoid resting `strokeBorder`s; use a `1.5pt` tinted focus border only on actively focused input cards.
- **Restrained monochrome + single semantic accent**: Keep lists/cards calm and monochrome. Reserve green/red strictly for trade direction (`买入`/`卖出`) and P&L, and orange/warning strictly for genuine risk (margin/short leverage, pending status, denied permissions).
- **Brand icon & WCAG color system**: Vicu's brand mark is the iOS 26 layered Liquid Glass geometric **V** ("buy-the-dip" red-down back bar `#FF453A → #E11D48` + green-up front bar `#34D399 → #059669` in `Resources/AppIcon.icon`, mirrored in-app by `VicuBrandMark` / `AppAccountAvatar`). Global UI is monochrome: accents, links, icons, checkmarks and focus rings use `Color.primary` (`AccentColor` is black in Light, white in Dark); do not use emerald as an accent unless the user names a specific use. Keep inverted monochrome capsules for active filters, and full red/green period P&L tinting on Home portfolio charts (both Value and Performance modes). Standard switches use `.tint(.green)` (or `.tint(AppTheme.ColorToken.warning)` for risk toggles).
- **Typography**: Use semantic `AppTypography` styles for Dynamic Type support and `.monospacedDigit()` on all numeric/financial/time values.

### Controls, Sheets, Inputs & Safety
- **Native controls**: Use `Picker(...).pickerStyle(.segmented)` for mode/status/TIF toggles, native `Toggle` for on/off card options, inverted monochrome capsules (`Color.primary` fill + `Color(.systemBackground)` text) for scrollable selectors and active quick-fills, and pushed `List(.insetGrouped)` + `.searchable` screens (never nested same-axis `ScrollView`s) for multi-select pickers inside sheets.
- **Unified sheets**: Build modal/confirmation sheets using `AppActionSheetContainer`, `AppSheetCloseButton`, `AppSheetInfoCard`, `AppSheetActionButton`, and `AppSheetDivider` (`DesignSystem/Components/AppConfirmationSheet.swift`), enabling `allowsLargeDetent: true` whenever keyboards or variable warnings may appear.
- **Keyboard, locale & CTAs**: Apply `.scrollDismissesKeyboard(.interactively)` on scrollable forms/chats, add `ToolbarItemGroup(placement: .keyboard)` Done buttons on `.decimalPad`/`.numberPad` sheets, accept both `"."` and `","` decimal separators, and keep primary trade CTAs concise and direction-clear (`复核买入` / `复核卖出`).
- **Destructive confirmation**: Every irreversible destructive action (canceling orders, closing positions, deleting watchlists, removing API credentials) must require explicit confirmation via sheet or native `.alert` / `.confirmationDialog`.

### Motion, Loading, Gestures & Accessibility
- **Zero-latency active typing**: Never attach `.contentTransition(.numericText())` or bouncy spring animations to digits the user is actively typing. Reserve `.contentTransition(.numericText())` strictly for passive live updates (quotes, buying power). Keep mode transitions calm and brief (`~0.15s`).
- **Progressive loading & zero layout shift**: Render locally available data on frame 0. For async sections (e.g., FIFO P&L), reuse the real view component with `.redacted(reason: .placeholder)` and neutral monochrome tint for 1:1 height parity. Reserve fixed single-line height for async subtitles (e.g., company name) backed by synchronous in-memory cache lookup.
- **Chart gesture arbitration**: Charts inside `ScrollView` must arbitrate direction—claim horizontal pans and brief long-presses only, yield vertical scrolling to `ScrollView`, and reserve the leading `24pt` edge for native back-swipe.
- **Haptics, hit targets & recovery**: Consult [the sound and haptic guidelines](.claude/rules/ios-feedback-guidelines.md) before changing interactions. Use `AppFeedback` or `.appFeedback` and run `bash .github/scripts/check-feedback.sh`. Ensure `≥ 44×44pt` hit areas; combine list rows with `.accessibilityElement(children: .combine)`; distinguish load errors from empty states with `ContentUnavailableView` + **Retry**; offer an **Open Settings** button when system permissions are denied; never render warning/error toasts with green success tone.

### Financial Domain Rigor
- **Exact `Decimal` math**: Perform all sizing, price stepping, buying power, and P&L math in `Decimal`.
- **Cash-first defaults & uniform display**: Default spot trading to cash-only (opt-in margin/short toggle), shares mode for market orders with extended hours off by default (when the user opts in, submit as a `DAY` limit with a `±3%` protective collar and show the hint), and uniform share/contract quantities in order lists.
- **True FIFO P&L & institutional terminology**: Compute **Realized P&L (`已实现盈亏`)** strictly from FIFO-matched Buy vs Sell fills (`100×` option multiplier) for closed/closing trades, and **Unrealized P&L (`未实现盈亏`)** strictly for still-open lots; never compare closed trades against spot price or fabricate missing cost basis. Follow the bilingual brokerage glossary in `.claude/rules/ios-design-guidelines.md`.
