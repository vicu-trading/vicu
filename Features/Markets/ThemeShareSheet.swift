import SwiftUI
import UIKit

enum ThemeShareMoveDirection: Equatable {
    case positive
    case neutral
    case negative
}

enum ThemeShareAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    func resolvedColorScheme(system: ColorScheme) -> ColorScheme {
        switch self {
        case .system: system
        case .light: .light
        case .dark: .dark
        }
    }
}

enum ThemeShareFormat: String, CaseIterable, Identifiable, Sendable {
    case portrait
    case landscape

    var id: String { rawValue }

    var aspectRatio: CGFloat {
        switch self {
        case .portrait: 3.0 / 4.0
        case .landscape: 16.0 / 9.0
        }
    }

    var renderSize: CGSize {
        switch self {
        case .portrait: CGSize(width: 600, height: 800)
        case .landscape: CGSize(width: 960, height: 540)
        }
    }
}

enum ThemeShareSizingMode: String, CaseIterable, Identifiable, Sendable {
    case byMove
    case balanced

    var id: String { rawValue }
}

struct ThemeShareOptions: Equatable, Sendable {
    var appearance: ThemeShareAppearance = .system
    var format: ThemeShareFormat = .portrait
    var sizingMode: ThemeShareSizingMode = .byMove
    var showsBrief: Bool = true
    var showsHoldings: Bool = false
    var showsQRCode: Bool = true
}

enum ThemeShareSession: Equatable {
    case preMarket
    case regular
    case closed
    case afterHours
    case overnight

    static func resolve(
        priceAsOf: Date?,
        capturedAt: Date,
        intervals: [MarketSessionInterval]
    ) -> ThemeShareSession? {
        guard let priceAsOf else {
            return nil
        }

        let kind: MarketSessionKind
        var regularEnd: Date?
        if let interval = MarketSessionSchedule.activeInterval(at: priceAsOf, in: intervals) {
            kind = interval.session
            regularEnd = interval.session == .regular ? interval.end : nil
        } else {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
            let parts = calendar.dateComponents([.weekday, .hour, .minute], from: priceAsOf)
            guard let weekday = parts.weekday, weekday != 1, weekday != 7,
                  let hour = parts.hour, let minute = parts.minute else {
                return nil
            }

            switch hour * 60 + minute {
            case 240..<570:
                kind = .preMarket
            case 570..<960:
                kind = .regular
                regularEnd = calendar.date(bySettingHour: 16, minute: 0, second: 0, of: priceAsOf)
            case 960..<1200:
                kind = .afterHours
            default:
                kind = .overnight
            }
        }

        switch kind {
        case .preMarket:
            return .preMarket
        case .regular:
            if let regularEnd, capturedAt >= regularEnd {
                return .closed
            }
            return .regular
        case .afterHours:
            return .afterHours
        case .overnight:
            return .overnight
        }
    }
}

struct ThemeShareTile: Identifiable, Equatable {
    let label: String
    let changePercent: Double?
    var isHeld: Bool = false

    var id: String { label }
}

struct ThemeSharePayload: Identifiable {
    struct Brief: Equatable {
        let headline: String
        let analysis: String?
        let slot: ThemeBriefSlot?
        var sessionDateISO: String? = nil
        var isFromPriorSession: Bool = false
    }

    static let maximumTileCount = 24
    static let compactMaximumTileCount = 18
    static let minimumWeightShare = 0.25

    let id = UUID()
    let capturedAt: Date
    private let theme: InvestmentTheme
    private let members: [ThemeMember]
    let slug: String
    let themeName: String
    let quote: ThemeQuoteSummary?
    let heat: ThemeHeat?
    private let cloudBrief: CloudThemeBrief?
    let brief: Brief?
    let tiles: [ThemeShareTile]
    let session: ThemeShareSession?
    let heldSymbols: Set<String>
    let netInflow: Double?

    init(
        theme: InvestmentTheme,
        quote: ThemeQuoteSummary?,
        members: [ThemeMember],
        cloudBrief: CloudThemeBrief?,
        locale: Locale,
        sessionIntervals: [MarketSessionInterval] = [],
        capturedAt: Date = .now,
        heldSymbols: Set<String> = [],
        netInflow: Double? = nil
    ) {
        self.capturedAt = capturedAt
        session = ThemeShareSession.resolve(
            priceAsOf: quote?.priceAsOf,
            capturedAt: capturedAt,
            intervals: sessionIntervals
        )
        self.theme = theme.withQuote(nil)
        self.members = members
        slug = theme.slug
        themeName = theme.localizedName(locale: locale)
        self.quote = quote
        heat = theme.heat
        self.cloudBrief = cloudBrief
        let resolvedHeld = Set(heldSymbols.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() })
        self.heldSymbols = resolvedHeld
        self.netInflow = netInflow
        let resolvedBrief = Self.brief(from: cloudBrief, quoteSessionDateISO: quote?.sessionDateISO, locale: locale)
        brief = resolvedBrief
        let tileLimit = resolvedBrief == nil ? Self.maximumTileCount : Self.compactMaximumTileCount
        tiles = Self.tiles(members: members, limit: tileLimit, heldSymbols: resolvedHeld)
    }

    var hasAnyBrief: Bool {
        guard let cloudBrief else { return false }
        return !cloudBrief.driverZh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !cloudBrief.driverEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasMatchedHoldings: Bool {
        guard !heldSymbols.isEmpty else { return false }
        return members.contains { heldSymbols.contains($0.symbol.uppercased()) }
    }

    func hasCurrentSessionBrief(locale: Locale) -> Bool {
        brief(locale: locale) != nil
    }

    func themeName(locale: Locale) -> String {
        theme.localizedName(locale: locale)
    }

    func brief(locale: Locale) -> Brief? {
        Self.brief(from: cloudBrief, quoteSessionDateISO: quote?.sessionDateISO, locale: locale)
    }

    func resolvedBrief(locale: Locale, allowPriorSession: Bool) -> Brief? {
        if let current = brief(locale: locale) {
            return current
        }
        guard allowPriorSession, let cloudBrief else { return nil }
        let snapshot = cloudBrief.toBriefSnapshot(locale: locale)
        guard !snapshot.headline.isEmpty else { return nil }
        return Brief(
            headline: snapshot.headline,
            analysis: snapshot.analysis,
            slot: snapshot.slot,
            sessionDateISO: cloudBrief.sessionDateISO,
            isFromPriorSession: true
        )
    }

    func resolvedTiles(showingBrief: Bool, sizingMode: ThemeShareSizingMode) -> [ThemeShareTile] {
        let limit = showingBrief ? Self.compactMaximumTileCount : Self.maximumTileCount
        return Self.tiles(members: members, limit: limit, heldSymbols: heldSymbols, sizingMode: sizingMode)
    }

    static func normalizedPercent(_ changePercent: Double) -> Double {
        guard changePercent.isFinite else {
            return 0
        }

        let rounded = (changePercent * 100).rounded() / 100
        return rounded == 0 ? 0 : rounded
    }

    static func direction(for changePercent: Double?) -> ThemeShareMoveDirection {
        guard let changePercent else {
            return .neutral
        }

        let normalized = normalizedPercent(changePercent)
        if normalized > 0 {
            return .positive
        }
        if normalized < 0 {
            return .negative
        }
        return .neutral
    }

    static func formattedPercent(_ changePercent: Double?) -> String {
        guard let changePercent else {
            return AppFormatter.placeholder
        }

        let normalized = normalizedPercent(changePercent)
        guard normalized != 0 else {
            return AppFormatter.percent(0)
        }

        return AppFormatter.signedPercent(normalized / 100)
    }

    static func formattedCompactFlow(_ value: Double) -> String {
        guard value.isFinite else { return AppFormatter.placeholder }
        let units: [(divisor: Double, suffix: String, decimals: Int)] = [
            (1_000_000_000, "B", 2),
            (1_000_000, "M", 1),
            (1_000, "K", 0),
            (1, "", 0)
        ]
        let magnitude = abs(value)
        for unit in units {
            let precision = pow(10, Double(unit.decimals))
            let scaled = (magnitude / unit.divisor * precision).rounded() / precision
            if scaled >= 1 {
                let sign = value > 0 ? "+" : "-"
                return "\(sign)$" + String(format: "%.\(unit.decimals)f", scaled) + unit.suffix
            }
        }
        return "$0"
    }

    static func brief(
        from cloudBrief: CloudThemeBrief?,
        quoteSessionDateISO: String?,
        locale: Locale
    ) -> Brief? {
        guard let cloudBrief,
              let briefDate = cloudBrief.sessionDateISO?.trimmingCharacters(in: .whitespacesAndNewlines),
              let quoteDate = quoteSessionDateISO?.trimmingCharacters(in: .whitespacesAndNewlines),
              !briefDate.isEmpty,
              briefDate == quoteDate else {
            return nil
        }

        let snapshot = cloudBrief.toBriefSnapshot(locale: locale)
        guard !snapshot.headline.isEmpty else {
            return nil
        }

        return Brief(
            headline: snapshot.headline,
            analysis: snapshot.analysis,
            slot: snapshot.slot,
            sessionDateISO: briefDate,
            isFromPriorSession: false
        )
    }

    static func tiles(
        members: [ThemeMember],
        limit: Int,
        heldSymbols: Set<String> = [],
        sizingMode: ThemeShareSizingMode = .byMove
    ) -> [ThemeShareTile] {
        let quoted: [ThemeShareTile]
        switch sizingMode {
        case .byMove:
            quoted = members
                .compactMap { member -> ThemeShareTile? in
                    guard let quote = member.quote, quote.changePercent.isFinite else {
                        return nil
                    }
                    return ThemeShareTile(
                        label: member.symbol,
                        changePercent: quote.changePercent,
                        isHeld: heldSymbols.contains(member.symbol.uppercased())
                    )
                }
                .sorted { lhs, rhs in
                    let lhsMove = abs(lhs.changePercent ?? 0)
                    let rhsMove = abs(rhs.changePercent ?? 0)
                    if lhsMove == rhsMove {
                        return lhs.label < rhs.label
                    }
                    return lhsMove > rhsMove
                }
        case .balanced:
            quoted = members.compactMap { member -> ThemeShareTile? in
                guard let quote = member.quote, quote.changePercent.isFinite else {
                    return nil
                }
                return ThemeShareTile(
                    label: member.symbol,
                    changePercent: quote.changePercent,
                    isHeld: heldSymbols.contains(member.symbol.uppercased())
                )
            }
        }

        let cap = max(limit, 2)
        guard quoted.count > cap else {
            return quoted
        }

        let visible = Array(quoted.prefix(cap - 1))
        return visible + [ThemeShareTile(label: "+\(quoted.count - visible.count)", changePercent: nil)]
    }

    static func smallestMove(in tiles: [ThemeShareTile]) -> Double {
        tiles.compactMap(\.changePercent).map(abs).min() ?? 0
    }

    static func largestMove(in tiles: [ThemeShareTile]) -> Double {
        tiles.compactMap(\.changePercent).filter(\.isFinite).map(abs).max() ?? 0
    }

    static func weights(for tiles: [ThemeShareTile], sizingMode: ThemeShareSizingMode = .byMove) -> [Double] {
        switch sizingMode {
        case .byMove:
            let largest = largestMove(in: tiles)
            guard largest > 0 else {
                return tiles.map { _ in 1 }
            }

            let floor = largest * minimumWeightShare
            return tiles.map { tile in
                let move = tile.changePercent.flatMap { $0.isFinite ? abs($0) : nil } ?? 0
                return max(move, floor)
            }
        case .balanced:
            let count = tiles.count
            guard count > 0 else { return [] }
            return tiles.enumerated().map { index, tile in
                if tile.changePercent == nil {
                    return 0.65
                }
                let decay = 1.0 - (Double(index) / Double(max(count, 1))) * 0.48
                return max(decay, 0.52)
            }
        }
    }

    static func sessionDateText(iso: String?, locale: Locale, now: Date = .now) -> String {
        let newYork = TimeZone(identifier: "America/New_York") ?? .gmt
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork

        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = newYork
        style.calendar = calendar
        style.locale = locale

        guard let iso else {
            return now.formatted(style)
        }

        let parts = iso.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              parts.allSatisfy({ part in part.allSatisfy { $0.isASCII && $0.isNumber } }),
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return now.formatted(style)
        }

        let components = DateComponents(year: year, month: month, day: day, hour: 12)
        guard components.isValidDate(in: calendar),
              let date = calendar.date(from: components) else {
            return now.formatted(style)
        }

        return date.formatted(style)
    }
}

struct ThemeShareAppearancePicker: View {
    @Environment(\.locale) private var locale
    @Binding var selection: ThemeShareAppearance

    var body: some View {
        Picker(selection: $selection) {
            Text(L10n.string("theme_share.appearance.system", locale: locale)).tag(ThemeShareAppearance.system)
            Text(L10n.string("theme_share.appearance.light", locale: locale)).tag(ThemeShareAppearance.light)
            Text(L10n.string("theme_share.appearance.dark", locale: locale)).tag(ThemeShareAppearance.dark)
        } label: {
            Label(L10n.string("theme_share.menu.appearance", locale: locale), systemImage: "circle.lefthalf.filled")
        }
        .pickerStyle(.menu)
    }
}

struct ThemeShareQRCodeToggle: View {
    @Environment(\.locale) private var locale
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Label(L10n.string("theme_share.toggle.qr", locale: locale), systemImage: "qrcode")
        }
        .menuActionDismissBehavior(.disabled)
    }
}

struct ThemeShareOptionsLabel: View {
    @Environment(\.locale) private var locale

    var body: some View {
        Image(systemName: "slider.horizontal.3")
            .foregroundStyle(.primary)
            .accessibilityLabel(L10n.string("theme_share.menu.options", locale: locale))
    }
}

struct ThemeShareSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    let payload: ThemeSharePayload

    @State private var options: ThemeShareOptions

    init(payload: ThemeSharePayload) {
        self.payload = payload
        _options = State(
            initialValue: ThemeShareOptions(
                appearance: .system,
                format: .portrait,
                sizingMode: .byMove,
                showsBrief: payload.brief != nil,
                showsHoldings: false,
                showsQRCode: true
            )
        )
    }

    private var shareURL: URL? {
        VicuDeepLink.webThemeURL(slug: payload.slug, locale: locale)
    }

    private var renderTriggerID: String {
        "\(payload.id)-\(locale.identifier)-\(colorScheme)-\(options.appearance.rawValue)-\(options.format.rawValue)-\(options.sizingMode.rawValue)-\(options.showsBrief)-\(options.showsHoldings)-\(options.showsQRCode)"
    }

    var body: some View {
        SharePosterSheet(
            title: L10n.ThemeShare.title,
            previewAccessibility: L10n.ThemeShare.previewAccessibility,
            sharePreviewTitle: L10n.ThemeShare.sharePreviewTitle(name: payload.themeName(locale: locale), locale: locale),
            aspectRatio: options.format.aspectRatio,
            contentMaxWidth: options.format == .landscape ? 420 : 370,
            topPadding: 12,
            renderTriggerID: renderTriggerID,
            copyURL: shareURL,
            render: {
                Self.makeRenderedImage(
                    payload: payload,
                    options: options,
                    locale: locale,
                    colorScheme: colorScheme
                )
            },
            toolbarActions: { isSavingImage in
                optionsMenu
                    .disabled(isSavingImage)
            }
        )
        .sensoryFeedback(.selection, trigger: renderTriggerID)
    }

    private var optionsMenu: some View {
        Menu {
            ThemeShareAppearancePicker(selection: $options.appearance)

            Picker(selection: $options.format) {
                Text(verbatim: "3:4").tag(ThemeShareFormat.portrait)
                Text(verbatim: "16:9").tag(ThemeShareFormat.landscape)
            } label: {
                Label(L10n.string("theme_share.menu.format", locale: locale), systemImage: "aspectratio")
            }
            .pickerStyle(.menu)

            Picker(selection: $options.sizingMode) {
                Text(L10n.string("theme_share.sizing.by_move", locale: locale)).tag(ThemeShareSizingMode.byMove)
                Text(L10n.string("theme_share.sizing.balanced", locale: locale)).tag(ThemeShareSizingMode.balanced)
            } label: {
                Label(L10n.string("theme_share.menu.sizing", locale: locale), systemImage: "square.grid.2x2")
            }
            .pickerStyle(.menu)

            Section {
                if payload.hasAnyBrief {
                    Toggle(isOn: $options.showsBrief) {
                        Label(L10n.string("theme_share.toggle.brief", locale: locale), systemImage: AppIcon.Intelligence.copilot)
                    }
                    .menuActionDismissBehavior(.disabled)
                }

                if payload.hasMatchedHoldings {
                    Toggle(isOn: $options.showsHoldings) {
                        Label(L10n.string("theme_share.toggle.holdings", locale: locale), systemImage: "briefcase")
                    }
                    .menuActionDismissBehavior(.disabled)
                }

                ThemeShareQRCodeToggle(isOn: $options.showsQRCode)
            }
        } label: {
            ThemeShareOptionsLabel()
        }
        .tint(.primary)
    }

    @MainActor
    static func makeRenderedImage(
        payload: ThemeSharePayload,
        locale: Locale,
        colorScheme: ColorScheme
    ) -> AssetRenderedShareImage? {
        let options = ThemeShareOptions(
            appearance: .system,
            format: .portrait,
            sizingMode: .byMove,
            showsBrief: payload.brief(locale: locale) != nil,
            showsHoldings: false,
            showsQRCode: false
        )
        return makeRenderedImage(payload: payload, options: options, locale: locale, colorScheme: colorScheme)
    }

    @MainActor
    static func makeRenderedImage(
        payload: ThemeSharePayload,
        options: ThemeShareOptions,
        locale: Locale,
        colorScheme: ColorScheme
    ) -> AssetRenderedShareImage? {
        let resolvedScheme = options.appearance.resolvedColorScheme(system: colorScheme)
        let size = options.format.renderSize
        let content = ThemeShareCard(payload: payload, options: options, locale: locale)
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, resolvedScheme)
            .environment(\.locale, locale)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
        renderer.scale = 2.0
        return renderer.uiImage.flatMap(AssetRenderedShareImage.init(image:))
    }
}

private struct ThemeShareCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let payload: ThemeSharePayload
    let options: ThemeShareOptions
    let locale: Locale

    private var style: ShareCardStyle {
        ShareCardStyle(colorScheme: colorScheme)
    }

    private func tint(for direction: ThemeShareMoveDirection, neutralTint: Color) -> Color {
        switch direction {
        case .positive: AppTheme.ColorToken.positive
        case .negative: AppTheme.ColorToken.negative
        case .neutral: neutralTint
        }
    }

    private var changeTint: Color {
        tint(for: ThemeSharePayload.direction(for: payload.quote?.changePercent), neutralTint: style.secondaryText)
    }

    private var activeBrief: ThemeSharePayload.Brief? {
        guard options.showsBrief else { return nil }
        return payload.resolvedBrief(locale: locale, allowPriorSession: true)
    }

    private var activeTiles: [ThemeShareTile] {
        payload.resolvedTiles(showingBrief: activeBrief != nil, sizingMode: options.sizingMode)
    }

    private var qrURL: URL? {
        options.showsQRCode ? VicuDeepLink.webThemeURL(slug: payload.slug, locale: locale) : nil
    }

    var body: some View {
        ZStack {
            ShareCardBackground(accentTint: changeTint, style: style)

            if options.format == .landscape {
                landscapeContent
            } else {
                portraitContent
            }
        }
    }

    private var portraitContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(payload.themeName(locale: locale))
                .font(.system(size: 32, weight: .black, design: .rounded))
                .foregroundStyle(style.primaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.65)
                .fixedSize(horizontal: false, vertical: true)

            heroPercentRow(fontSize: 68)
                .padding(.top, 10)

            if let quote = payload.quote {
                breadth(quote)
                    .padding(.top, 12)
            }

            if payload.heat != nil || payload.netInflow != nil {
                heatStrip
                    .padding(.top, 16)
            }

            if let brief = activeBrief {
                briefCard(brief)
                    .padding(.top, 14)
            }

            if activeTiles.isEmpty {
                Spacer(minLength: 14)
            } else {
                ThemeShareHeatmap(
                    tiles: activeTiles,
                    sizingMode: options.sizingMode,
                    showsHoldings: options.showsHoldings,
                    colorScheme: colorScheme
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.top, 16)
                .padding(.bottom, 16)
            }

            ShareCardFooter(
                timestampText: ThemeSharePayload.sessionDateText(
                    iso: payload.quote?.sessionDateISO,
                    locale: locale,
                    now: payload.capturedAt
                ),
                style: style,
                qrURL: qrURL
            )
        }
        .padding(36)
    }

    private var landscapeContent: some View {
        VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 26) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(payload.themeName(locale: locale))
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundStyle(style.primaryText)
                        .lineLimit(2)
                        .minimumScaleFactor(0.65)
                        .fixedSize(horizontal: false, vertical: true)

                    heroPercentRow(fontSize: 56)
                        .padding(.top, 8)

                    if let quote = payload.quote {
                        breadth(quote)
                            .padding(.top, 10)
                    }

                    if payload.heat != nil || payload.netInflow != nil {
                        heatStrip
                            .padding(.top, 14)
                    }

                    if let brief = activeBrief {
                        ViewThatFits(in: .vertical) {
                            briefCard(brief, compact: true)
                            briefCard(brief, compact: true, showsAnalysis: false)
                        }
                        .padding(.top, 12)
                    }

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: activeTiles.isEmpty ? .infinity : 390, alignment: .leading)

                if !activeTiles.isEmpty {
                    ThemeShareHeatmap(
                        tiles: activeTiles,
                        sizingMode: options.sizingMode,
                        showsHoldings: options.showsHoldings,
                        colorScheme: colorScheme
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .frame(maxHeight: .infinity)

            ShareCardFooter(
                timestampText: ThemeSharePayload.sessionDateText(
                    iso: payload.quote?.sessionDateISO,
                    locale: locale,
                    now: payload.capturedAt
                ),
                style: style,
                qrURL: qrURL
            )
        }
        .padding(32)
    }

    private func heroPercentRow(fontSize: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(ThemeSharePayload.formattedPercent(payload.quote?.changePercent))
                .font(.system(size: fontSize, weight: .black, design: .rounded))
                .monospacedDigit()
                .tracking(-1.5)
                .foregroundStyle(changeTint)
                .lineLimit(1)
                .minimumScaleFactor(0.52)

            VStack(alignment: .leading, spacing: 6) {
                if let rank = payload.heat?.rank, rank > 0 {
                    Text(L10n.format("markets.themes.heat.rank_format", locale: locale, rank))
                        .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(style.primaryText)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(style.pillBackground, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(style.metricBorder, lineWidth: 1)
                        }
                        .fixedSize()
                }

                if let session = payload.session {
                    Text(L10n.ThemeShare.session(session, locale: locale))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(style.secondaryText)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(style.pillBackground, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(style.metricBorder, lineWidth: 1)
                        }
                        .fixedSize()
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func breadth(_ quote: ThemeQuoteSummary) -> some View {
        VStack(spacing: 7) {
            ThemeShareBreadthBar(quote: quote, neutral: style.tertiaryText.opacity(0.45))
                .frame(height: 8)

            HStack {
                Text(L10n.ThemeShare.advancers(count: quote.advancers, locale: locale))
                    .foregroundStyle(AppTheme.ColorToken.positive)

                Spacer(minLength: 8)

                Text(L10n.ThemeShare.decliners(count: quote.decliners, locale: locale))
                    .foregroundStyle(AppTheme.ColorToken.negative)
            }
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
        }
    }

    private var heatStrip: some View {
        HStack(spacing: 0) {
            if let heat = payload.heat {
                ShareCardMetricColumn(
                    title: L10n.string("markets.themes.heat.change_5d", locale: locale),
                    value: ThemeSharePayload.formattedPercent(heat.change5DPercent),
                    valueTint: tint(for: ThemeSharePayload.direction(for: heat.change5DPercent), neutralTint: style.primaryText),
                    style: style
                )

                metricDivider

                ShareCardMetricColumn(
                    title: L10n.string("markets.themes.heat.change_20d", locale: locale),
                    value: ThemeSharePayload.formattedPercent(heat.change20DPercent),
                    valueTint: tint(for: ThemeSharePayload.direction(for: heat.change20DPercent), neutralTint: style.primaryText),
                    style: style
                )
            }

            if let netInflow = payload.netInflow {
                if payload.heat != nil {
                    metricDivider
                }
                ShareCardMetricColumn(
                    title: L10n.string("markets.theme.net_inflow", locale: locale),
                    value: ThemeSharePayload.formattedCompactFlow(netInflow),
                    valueTint: netInflow > 0 ? AppTheme.ColorToken.positive : (netInflow < 0 ? AppTheme.ColorToken.negative : style.primaryText),
                    style: style
                )
            } else if let excess5D = payload.heat?.excess5DPercent {
                metricDivider
                ShareCardMetricColumn(
                    title: L10n.string("markets.theme.excess_5d_short", locale: locale),
                    value: ThemeSharePayload.formattedPercent(excess5D),
                    valueTint: tint(for: ThemeSharePayload.direction(for: excess5D), neutralTint: style.primaryText),
                    style: style
                )
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(style.metricBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(style.metricBorder, lineWidth: 1)
        }
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(style.divider)
            .frame(width: 1)
            .padding(.vertical, 12)
    }

    private func briefCard(_ brief: ThemeSharePayload.Brief, compact: Bool = false, showsAnalysis: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: AppIcon.Intelligence.copilot)
                    .font(.system(size: 11, weight: .bold))

                Text(briefLabel(slot: brief.slot))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .lineLimit(1)

                if brief.isFromPriorSession, let dateISO = brief.sessionDateISO {
                    Spacer(minLength: 6)
                    Text(dateISO)
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(style.tertiaryText)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(style.metricTitleText)

            Text(brief.headline)
                .font(.system(size: compact ? 15 : 18, weight: .heavy, design: .rounded))
                .foregroundStyle(style.primaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            if showsAnalysis, let analysis = brief.analysis {
                Text(analysis)
                    .font(.system(size: compact ? 12 : 14, weight: .medium, design: .rounded))
                    .foregroundStyle(style.secondaryText)
                    .lineSpacing(compact ? 2 : 3)
                    .lineLimit(compact ? 2 : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            }
        }
        .padding(.vertical, compact ? 12 : 14)
        .padding(.horizontal, compact ? 14 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.metricBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(style.metricBorder, lineWidth: 1)
        }
    }

    private func briefLabel(slot: ThemeBriefSlot?) -> String {
        let title = L10n.string("markets.theme.brief_title", locale: locale)
        guard let slot else {
            return title
        }

        let slotKey = switch slot {
        case .preMarket: "markets.theme.brief_slot_pre_market"
        case .intraday: "markets.theme.brief_slot_intraday"
        case .postMarket: "markets.theme.brief_slot_post_market"
        }
        return "\(title) · \(L10n.string(slotKey, locale: locale))"
    }
}

private struct ThemeShareBreadthBar: View {
    let quote: ThemeQuoteSummary
    let neutral: Color

    private var segments: [(count: Int, color: Color)] {
        [
            (quote.advancers, AppTheme.ColorToken.positive),
            (quote.unchanged, neutral),
            (quote.decliners, AppTheme.ColorToken.negative)
        ].filter { $0.count > 0 }
    }

    var body: some View {
        GeometryReader { proxy in
            let segments = segments
            let spacing: CGFloat = 4
            let total = CGFloat(segments.reduce(0) { $0 + $1.count })
            let usable = max(proxy.size.width - spacing * CGFloat(max(segments.count - 1, 0)), 0)

            if segments.isEmpty {
                Capsule().fill(neutral)
            } else {
                HStack(spacing: spacing) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                        Capsule()
                            .fill(segment.color)
                            .frame(width: usable * CGFloat(segment.count) / total)
                    }
                }
            }
        }
    }
}

private struct ThemeShareHeatmap: View {
    private static let baseFontSize: CGFloat = 24
    private static let changeFontScale: CGFloat = 0.8
    private static let minimumTwoLineFontSize: CGFloat = 9.5
    private static let maximumSymbolOnlyFontSize: CGFloat = 14
    private static let minimumSymbolOnlyFontSize: CGFloat = 9

    let tiles: [ThemeShareTile]
    let sizingMode: ThemeShareSizingMode
    let showsHoldings: Bool
    let colorScheme: ColorScheme

    var body: some View {
        Canvas { context, size in
            let rects = SquarifiedTreemapLayout.rects(
                weights: ThemeSharePayload.weights(for: tiles, sizingMode: sizingMode),
                in: size
            )
            let smallestMove = ThemeSharePayload.smallestMove(in: tiles)
            let largestMove = ThemeSharePayload.largestMove(in: tiles)
            let palette = ThemeShareHeatPalette(colorScheme: colorScheme)
            let cells = zip(tiles, rects).filter { $0.1.width > 0 && $0.1.height > 0 }

            for (tile, rect) in cells {
                context.fill(
                    Path(rect.insetBy(dx: -0.25, dy: -0.25)),
                    with: .color(palette.fill(
                        changePercent: tile.changePercent,
                        smallestMove: smallestMove,
                        largestMove: largestMove
                    ))
                )
            }

            var separators = Path()
            for (_, rect) in cells {
                if rect.maxX < size.width - 0.5 {
                    separators.move(to: CGPoint(x: rect.maxX, y: rect.minY))
                    separators.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                }
                if rect.maxY < size.height - 0.5 {
                    separators.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                    separators.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                }
            }
            context.stroke(separators, with: .color(palette.separator), lineWidth: 1)

            if showsHoldings {
                for (tile, rect) in cells where tile.isHeld {
                    let inset = rect.insetBy(dx: 2.5, dy: 2.5)
                    if inset.width > 8 && inset.height > 8 {
                        context.stroke(
                            Path(roundedRect: inset, cornerRadius: 4),
                            with: .color(Color.white.opacity(0.92)),
                            lineWidth: 2
                        )
                        let dotRect = CGRect(x: inset.maxX - 9, y: inset.minY + 4, width: 5, height: 5)
                        context.fill(Path(ellipseIn: dotRect), with: .color(.white))
                    }
                }
            }

            for (tile, rect) in cells {
                drawLabel(for: tile, in: rect, context: &context)
            }
        }
    }

    private func drawLabel(for tile: ThemeShareTile, in rect: CGRect, context: inout GraphicsContext) {
        let unbounded = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
        let available = CGSize(width: rect.width - 8, height: rect.height - 8)
        guard available.width > 0, available.height > 0 else {
            return
        }

        let symbolSize = context.resolve(symbolText(tile.label, size: Self.baseFontSize)).measure(in: unbounded)
        guard symbolSize.width > 0, symbolSize.height > 0 else {
            return
        }

        let changeLabel = tile.changePercent.map { ThemeSharePayload.formattedPercent($0) }

        if let changeLabel {
            let changeSize = context
                .resolve(changeText(changeLabel, size: Self.baseFontSize * Self.changeFontScale))
                .measure(in: unbounded)
            let baseWidth = max(symbolSize.width, changeSize.width)
            let baseHeight = symbolSize.height + changeSize.height
            if baseWidth > 0, baseHeight > 0 {
                let scale = min(1, available.width / baseWidth, available.height / baseHeight)
                if drawTwoLineIfReadable(
                    symbol: tile.label,
                    change: changeLabel,
                    initialFontSize: Self.baseFontSize * scale,
                    available: available,
                    rect: rect,
                    context: &context
                ) {
                    return
                }
            }
        }

        let scale = min(1, available.width / symbolSize.width, available.height / symbolSize.height)
        let cap = changeLabel == nil ? Self.baseFontSize : Self.maximumSymbolOnlyFontSize
        var fontSize = min(Self.baseFontSize * scale, cap)
        guard fontSize >= Self.minimumSymbolOnlyFontSize else {
            return
        }

        var resolved = context.resolve(symbolText(tile.label, size: fontSize))
        var measured = resolved.measure(in: unbounded)
        if measured.width > available.width || measured.height > available.height,
           measured.width > 0,
           measured.height > 0 {
            let fix = min(available.width / measured.width, available.height / measured.height) * 0.98
            fontSize *= fix
            guard fontSize >= Self.minimumSymbolOnlyFontSize else {
                return
            }
            resolved = context.resolve(symbolText(tile.label, size: fontSize))
            measured = resolved.measure(in: unbounded)
            guard measured.width <= available.width + 0.5, measured.height <= available.height + 0.5 else {
                return
            }
        }

        context.drawLayer { layer in
            layer.clip(to: Path(rect.insetBy(dx: 2, dy: 2)))
            layer.draw(resolved, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
        }
    }

    private func drawTwoLineIfReadable(
        symbol: String,
        change: String,
        initialFontSize: CGFloat,
        available: CGSize,
        rect: CGRect,
        context: inout GraphicsContext
    ) -> Bool {
        var fontSize = initialFontSize
        guard fontSize >= Self.minimumTwoLineFontSize else {
            return false
        }

        let unbounded = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
        var resolvedSymbol = context.resolve(symbolText(symbol, size: fontSize))
        var resolvedChange = context.resolve(changeText(change, size: fontSize * Self.changeFontScale))
        var symbolSize = resolvedSymbol.measure(in: unbounded)
        var changeSize = resolvedChange.measure(in: unbounded)

        let measuredWidth = max(symbolSize.width, changeSize.width)
        let measuredHeight = symbolSize.height + changeSize.height
        if measuredWidth > available.width || measuredHeight > available.height,
           measuredWidth > 0,
           measuredHeight > 0 {
            let fix = min(available.width / measuredWidth, available.height / measuredHeight) * 0.98
            fontSize *= fix
            guard fontSize >= Self.minimumTwoLineFontSize else {
                return false
            }

            resolvedSymbol = context.resolve(symbolText(symbol, size: fontSize))
            resolvedChange = context.resolve(changeText(change, size: fontSize * Self.changeFontScale))
            symbolSize = resolvedSymbol.measure(in: unbounded)
            changeSize = resolvedChange.measure(in: unbounded)
        }

        guard max(symbolSize.width, changeSize.width) <= available.width + 0.5,
              (symbolSize.height + changeSize.height) <= available.height + 0.5 else {
            return false
        }

        let top = rect.midY - (symbolSize.height + changeSize.height) / 2
        context.drawLayer { layer in
            layer.clip(to: Path(rect.insetBy(dx: 2, dy: 2)))
            layer.draw(
                resolvedSymbol,
                at: CGPoint(x: rect.midX, y: top + symbolSize.height / 2),
                anchor: .center
            )
            layer.draw(
                resolvedChange,
                at: CGPoint(x: rect.midX, y: top + symbolSize.height + changeSize.height / 2),
                anchor: .center
            )
        }
        return true
    }

    private func symbolText(_ label: String, size: CGFloat) -> Text {
        Text(verbatim: label)
            .font(.system(size: size, weight: .black, design: .rounded))
            .foregroundStyle(ThemeShareHeatPalette.label)
    }

    private func changeText(_ label: String, size: CGFloat) -> Text {
        Text(verbatim: label)
            .font(.system(size: size, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(ThemeShareHeatPalette.label)
    }
}

struct ThemeShareHeatPalette {
    struct RGB: Equatable {
        let red: Double
        let green: Double
        let blue: Double

        func mixed(with other: RGB, amount: Double) -> RGB {
            RGB(
                red: red + (other.red - red) * amount,
                green: green + (other.green - green) * amount,
                blue: blue + (other.blue - blue) * amount
            )
        }

        var color: Color {
            Color(red: red / 255, green: green / 255, blue: blue / 255)
        }

        var contrastAgainstWhite: Double {
            func linearize(_ channel: Double) -> Double {
                let srgb = channel / 255.0
                return srgb <= 0.03928 ? srgb / 12.92 : pow((srgb + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
            return 1.05 / (luminance + 0.05)
        }
    }

    static let label = Color.white

    static let stepCount = 5

    let separator: Color
    private let upSteps: [RGB]
    private let downSteps: [RGB]
    private let flat: RGB
    private let overflow: RGB

    init(colorScheme: ColorScheme) {
        switch colorScheme {
        case .dark:
            upSteps = [
                RGB(red: 44, green: 74, blue: 60),
                RGB(red: 38, green: 92, blue: 62),
                RGB(red: 30, green: 108, blue: 62),
                RGB(red: 20, green: 122, blue: 58),
                RGB(red: 15, green: 132, blue: 57)
            ]
            downSteps = [
                RGB(red: 92, green: 54, blue: 52),
                RGB(red: 124, green: 52, blue: 48),
                RGB(red: 156, green: 50, blue: 44),
                RGB(red: 188, green: 48, blue: 40),
                RGB(red: 217, green: 48, blue: 37)
            ]
            flat = RGB(red: 70, green: 73, blue: 79)
            overflow = RGB(red: 70, green: 73, blue: 79)
            separator = Color.black.opacity(0.32)
        default:
            upSteps = [
                RGB(red: 86, green: 124, blue: 104),
                RGB(red: 52, green: 128, blue: 84),
                RGB(red: 20, green: 124, blue: 60),
                RGB(red: 10, green: 106, blue: 48),
                RGB(red: 4, green: 86, blue: 38)
            ]
            downSteps = [
                RGB(red: 158, green: 104, blue: 98),
                RGB(red: 176, green: 84, blue: 76),
                RGB(red: 200, green: 56, blue: 46),
                RGB(red: 176, green: 38, blue: 30),
                RGB(red: 146, green: 26, blue: 22)
            ]
            flat = RGB(red: 108, green: 113, blue: 121)
            overflow = RGB(red: 108, green: 113, blue: 121)
            separator = Color.white.opacity(0.30)
        }
    }

    static func step(changePercent: Double, smallestMove: Double, largestMove: Double) -> Int {
        let span = largestMove - smallestMove
        guard span > 0, span.isFinite else {
            return stepCount / 2
        }

        let position = min(max((abs(changePercent) - smallestMove) / span, 0), 1)
        return min(Int(position * Double(stepCount)), stepCount - 1)
    }

    func rgb(changePercent: Double?, smallestMove: Double, largestMove: Double) -> RGB {
        guard let changePercent else {
            return overflow
        }

        let normalized = ThemeSharePayload.normalizedPercent(changePercent)
        guard normalized != 0 else {
            return flat
        }

        let step = Self.step(changePercent: changePercent, smallestMove: smallestMove, largestMove: largestMove)
        return normalized > 0 ? upSteps[step] : downSteps[step]
    }

    func fill(changePercent: Double?, smallestMove: Double, largestMove: Double) -> Color {
        rgb(changePercent: changePercent, smallestMove: smallestMove, largestMove: largestMove).color
    }
}
