import SwiftUI

enum AssistantDestination: Hashable, Sendable {
    case theme(slug: String)
    case asset(symbol: String)
}

extension View {
    func assistantSheet(
        _ launch: Binding<AssistantLaunch?>,
        onSelect: ((AssistantDestination) -> Void)? = nil
    ) -> some View {
        modifier(AssistantPresentation(launch: launch, onSelect: onSelect))
    }
}

private struct AssistantPresentation: ViewModifier {
    @Environment(AppModel.self) private var app
    @Binding var launch: AssistantLaunch?
    let onSelect: ((AssistantDestination) -> Void)?
    @State private var pending: AssistantDestination?
    @State private var destination: AssistantDestination?
    @State private var store: AssistantStore?
    @State private var draft = ""
    @State private var viewport = FormViewport(startsAtBottom: true)

    func body(content: Content) -> some View {
        content
            .sheet(item: $launch, onDismiss: finishPresentation) { request in
                VicuAssistantSheet(launch: request, store: $store, draft: $draft, viewport: viewport) { selection in
                    pending = selection
                    launch = nil
                }
            }
            .navigationDestination(item: $destination) { selection in
                switch selection {
                case .asset(let symbol):
                    AssetDetailView(symbol: symbol)
                case .theme(let slug):
                    let theme = app.investmentThemes.first { $0.slug == slug }
                        ?? InvestmentTheme(id: slug, slug: slug, name: slug)
                    ThemeDetailView(theme: theme)
                }
            }
    }

    private func finishPresentation() {
        guard launch == nil else { return }
        store?.close()
        store = nil
        draft = ""
        viewport = FormViewport(startsAtBottom: true)
        guard let pending else { return }
        self.pending = nil
        if let onSelect {
            onSelect(pending)
        } else {
            destination = pending
        }
    }
}

private struct VicuAssistantSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let launch: AssistantLaunch
    @Binding var store: AssistantStore?
    @Binding var draft: String
    let viewport: FormViewport
    let onSelectDestination: (AssistantDestination) -> Void

    @FocusState private var isInputFocused: Bool

    var body: some View {
        if app.vicuSession?.ready != true {
            AccountAccess(route: .signIn)
        } else {
            assistantBody
        }
    }

    private var assistantBody: some View {
        NavigationStack {
            Group {
                if let store {
                    content(store)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            .navigationTitle(L10n.Assistant.title)
            .navigationBarTitleDisplayMode(.inline)
            .verticalBarsDisabled()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AppSheetCloseButton()
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task {
            guard store == nil else { return }
            let created = AssistantStore(
                scope: launch.scope,
                service: app.services.vicuAssistant,
                account: { [app] in Self.accountTarget(app.activeAccountContext) },
                locale: { [app] in app.preferredLocale }
            )
            store = created
            created.start(task: launch.task)
        }
        .onChange(of: store?.turns.last?.id) { _, _ in
            viewport.target = nil
        }
        .onChange(of: app.showsBrokerManager) { _, showing in
            if showing { dismiss() }
        }
        .onChange(of: app.selectedTab) { _, _ in
            dismiss()
        }
        .onChange(of: app.activeAccountContext?.cacheScopeID) { oldScope, newScope in
            guard oldScope != newScope, let store else { return }
            if store.scope == .portfolio {
                store.resetToTasks()
                store.reloadConfig()
            }
        }
    }

    static func accountTarget(_ context: ActiveAccountContext?) -> VicuAccountTargetDTO? {
        guard let context else { return nil }
        let provider = context.brokerProvider
        let identityID = context.identityID
        return VicuAccountTargetDTO(provider: provider, environment: context.environment, identityID: identityID)
    }

    @ViewBuilder
    private func content(_ store: AssistantStore) -> some View {
        if store.scope == .portfolio && app.activeAccountContext == nil {
            VStack(spacing: 0) {
                scopePicker(store)
                    .pagePadding()
                    .padding(.top, 16)
                PortfolioLockedPreview { dismiss() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if let reason = store.unavailability {
            unavailableView(reason, store: store)
        } else {
            VStack(spacing: 0) {
                if store.turns.isEmpty {
                    ScrollView {
                        launchView(store)
                            .pagePadding()
                            .padding(.vertical, 16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                } else {
                    scopeBar(store)
                    ScrollView {
                        transcript(store)
                            .pagePadding()
                            .padding(.vertical, 16)
                    }
                    .defaultScrollAnchor(.bottom)
                    .preservesFormPosition(in: viewport)
                    .scrollDismissesKeyboard(.interactively)
                }
                composer(store)
            }
            .appFeedback(.answerCompleted, trigger: store.completedAnswers)
        }
    }

    private func unavailableView(_ reason: AssistantUnavailability, store: AssistantStore) -> some View {
        ContentUnavailableView {
            Label {
                Text(L10n.Assistant.unavailableTitle)
            } icon: {
                Image(systemName: AppIcon.Intelligence.copilot)
            }
        } description: {
            switch reason {
            case .turnedOff:
                EmptyView()
            case .signInRequired:
                Text(L10n.Assistant.unavailableSignIn)
            case .loadFailed:
                Text(L10n.Assistant.unavailableLoadFailed)
            }
        } actions: {
            if reason == .loadFailed {
                Button {
                    store.reloadConfig()
                } label: {
                    Text(L10n.Common.retry)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var scopeOptions: [AssistantScope] {
        var options: [AssistantScope] = []
        switch launch.scope {
        case .theme, .stock:
            options.append(launch.scope)
        case .market, .portfolio:
            break
        }
        options.append(.market)
        options.append(.portfolio)
        return options
    }

    private func scopeName(_ scope: AssistantScope) -> String {
        switch scope {
        case .market:
            L10n.string("assistant.scope.market", locale: app.preferredLocale)
        case .theme(_, let name):
            name
        case .stock(let symbol):
            symbol
        case .portfolio:
            L10n.string("assistant.scope.portfolio", locale: app.preferredLocale)
        }
    }

    private func scopePicker(_ store: AssistantStore) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(scopeOptions, id: \.self) { option in
                    let isSelected = option.isSameSubject(as: store.scope)
                    Button {
                        store.select(scope: option)
                    } label: {
                        Text(scopeName(option))
                            .font(AppTypography.control)
                            .lineLimit(1)
                            .foregroundStyle(isSelected ? AppTheme.ColorToken.actionPrimaryForeground : Color.primary)
                            .padding(.horizontal, 16)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(
                                isSelected ? AppTheme.ColorToken.actionPrimary : AppTheme.ColorToken.groupedSurface,
                                in: Capsule()
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .overflowsPageMargins()
        .accessibilityLabel(L10n.Assistant.scopePickerLabel)
    }

    private func launchView(_ store: AssistantStore) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            scopePicker(store)

            if let config = store.config {
                if !config.tasks.isEmpty {
                    taskList(config.tasks, store: store)
                }
            } else if store.isLoadingConfig {
                taskList(Self.placeholderTasks, store: store)
                    .redacted(reason: .placeholder)
                    .disabled(true)
                    .accessibilityHidden(true)
            }

            noticeView(store)
        }
    }

    private static let placeholderTasks = (0..<3).map {
        AssistantTaskOption(task: "placeholder-\($0)", title: String(repeating: "–", count: 12 + $0 * 3))
    }

    private func taskList(_ tasks: [AssistantTaskOption], store: AssistantStore) -> some View {
        VStack(spacing: 0) {
            ForEach(tasks) { task in
                Button {
                    isInputFocused = false
                    store.run(task)
                } label: {
                    HStack(spacing: 8) {
                        Text(task.title)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 8)

                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(store.isOutOfRequests)

                if task.id != tasks.last?.id {
                    AppSheetDivider()
                        .padding(.leading, 16)
                }
            }
        }
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private func scopeBar(_ store: AssistantStore) -> some View {
        HStack(spacing: 8) {
            Text(scopeName(store.scope))
                .font(AppTypography.detail.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 8)

            if let asOf = store.turns.last(where: { $0.context?.asOf != nil })?.context?.asOf {
                Text(L10n.format("assistant.context.as_of", locale: app.preferredLocale, Self.clock(asOf)))
                    .font(AppTypography.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if !store.isStreaming {
                Button {
                    isInputFocused = false
                    store.resetToTasks()
                } label: {
                    Text(L10n.Assistant.newTask)
                        .font(AppTypography.control)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 4)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .pagePadding()
        .padding(.vertical, store.isStreaming ? 10 : 4)
        .background(AppTheme.ColorToken.groupedSurface)
        .overlay(alignment: .bottom) {
            AppSheetDivider()
        }
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private func transcript(_ store: AssistantStore) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(store.turns) { turn in
                AssistantTurnView(
                    turn: turn,
                    isLast: turn.id == store.turns.last?.id,
                    canRetry: store.canRetryLast,
                    locale: app.preferredLocale,
                    onSelect: { target in
                        open(target)
                    },
                    onRetry: {
                        store.retryLast()
                    }
                )
            }

            if !store.isStreaming, !store.followups.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(store.followups) { followup in
                        Button {
                            isInputFocused = false
                            store.ask(followup)
                        } label: {
                            Text(followup.text)
                                .font(AppTypography.description)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .frame(minHeight: 44)
                                .background(
                                    AppTheme.ColorToken.groupedSurface,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isOutOfRequests)
                    }
                }
            }

            if store.turns.contains(where: { !$0.answer.isEmpty }) {
                Text(L10n.Markets.themeBriefDisclaimer)
                    .font(AppTypography.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func open(_ target: AssistantRow.Target) {
        switch target {
        case .theme(let slug):
            onSelectDestination(.theme(slug: slug))
        case .symbol(let symbol):
            onSelectDestination(.asset(symbol: symbol))
        case .url(let url):
            openURL(url)
        }
    }

    @ViewBuilder
    private func noticeView(_ store: AssistantStore) -> some View {
        if let text = noticeText(store) {
            Text(text)
                .font(AppTypography.detail.monospacedDigit())
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    private func noticeText(_ store: AssistantStore) -> String? {
        let locale = app.preferredLocale
        switch store.notice {
        case .dailyLimitReached(let resetsAt):
            return limitText(resetsAt: resetsAt)
        case .rateLimited:
            return L10n.string("assistant.notice.rate_limited", locale: locale)
        case .answerInProgress:
            return L10n.string("assistant.notice.in_progress", locale: locale)
        case .conversationExpired:
            return L10n.string("assistant.notice.expired", locale: locale)
        case .positionsUnavailable:
            return L10n.string("assistant.notice.positions", locale: locale)
        case .freeQuestionDisabled:
            return L10n.string("assistant.notice.free_question_off", locale: locale)
        case nil:
            return store.isOutOfRequests ? limitText(resetsAt: store.config?.resetsAt) : nil
        }
    }

    private func limitText(resetsAt: Date?) -> String {
        let locale = app.preferredLocale
        guard let resetsAt else {
            return L10n.string("assistant.notice.daily_limit", locale: locale)
        }
        return L10n.format("assistant.notice.daily_limit_resets", locale: locale, Self.clock(resetsAt))
    }

    @ViewBuilder
    private func composer(_ store: AssistantStore) -> some View {
        let showsField = store.isFreeQuestionAllowed
        let hasTranscriptNotice = !store.turns.isEmpty && noticeText(store) != nil
        if showsField || store.isStreaming || hasTranscriptNotice {
            VStack(spacing: 8) {
                if !store.turns.isEmpty {
                    noticeView(store)
                }

                if showsField || store.isStreaming {
                    HStack(spacing: 10) {
                        if showsField {
                            ZStack(alignment: .leading) {
                                Text(composerPlaceholder(store))
                                    .foregroundStyle(Color(uiColor: .placeholderText))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .opacity(draft.isEmpty ? 1 : 0)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)

                                TextField("", text: $draft, axis: .vertical)
                                    .accessibilityLabel(Text(composerPlaceholder(store)))
                                    .lineLimit(1...4)
                                    .focused($isInputFocused)
                            }
                            .font(AppTypography.rowTitle)
                            .contentShape(Rectangle())
                            .onTapGesture { isInputFocused = true }
                            .disabled(store.isStreaming || store.isOutOfRequests)
                            .onSubmit {
                                submit(store)
                            }
                            .onChange(of: draft) { _, value in
                                let limit = store.maxQuestionCharacters
                                if value.unicodeScalars.count > limit {
                                    var clamped = value
                                    while clamped.unicodeScalars.count > limit, !clamped.isEmpty {
                                        clamped.removeLast()
                                    }
                                    draft = clamped
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        } else {
                            Text(L10n.Assistant.generating)
                                .font(AppTypography.rowTitle)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                                .background(AppTheme.ColorToken.groupedSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }

                        if store.isStreaming {
                            Button {
                                store.stop()
                            } label: {
                                Image(systemName: "stop.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                                    .frame(width: 44, height: 44)
                                    .background(AppTheme.ColorToken.actionPrimary, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L10n.Assistant.stop)
                        } else {
                            Button {
                                submit(store)
                            } label: {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(canSend(store) ? AppTheme.ColorToken.actionPrimaryForeground : Color(.tertiaryLabel))
                                    .frame(width: 44, height: 44)
                                    .background(
                                        canSend(store) ? AppTheme.ColorToken.actionPrimary : Color(.tertiarySystemFill),
                                        in: Circle()
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(!canSend(store))
                            .accessibilityLabel(L10n.Assistant.send)
                        }
                    }
                }
            }
            .pagePadding()
            .padding(.vertical, 10)
            .background(AppTheme.ColorToken.pageBackground)
            .overlay(alignment: .top) {
                AppSheetDivider()
            }
        }
    }

    private func composerPlaceholder(_ store: AssistantStore) -> LocalizedStringKey {
        if store.isStreaming {
            return L10n.Assistant.generating
        }
        if store.isOutOfRequests {
            return L10n.Assistant.composerLimit
        }
        return L10n.Assistant.composerPlaceholder
    }

    private func canSend(_ store: AssistantStore) -> Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !store.isStreaming
            && !store.isOutOfRequests
    }

    private func submit(_ store: AssistantStore) {
        guard canSend(store) else { return }
        if store.ask(question: draft) {
            draft = ""
            isInputFocused = false
        }
    }
}

private struct AssistantTurnView: View {
    let turn: AssistantTurn
    let isLast: Bool
    let canRetry: Bool
    let locale: Locale
    let onSelect: (AssistantRow.Target) -> Void
    let onRetry: () -> Void

    @State private var didCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer(minLength: 48)
                Text(turn.prompt)
                    .font(AppTypography.description.weight(.medium))
                    .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        AppTheme.ColorToken.actionPrimary,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
            }
            .formPositionMarker(turn.id.uuidString)

            if let sources = sourcesText {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .accessibilityHidden(true)
                    Text(sources)
                        .font(AppTypography.detail)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(turn.answer.parts) { part in
                let marker = "\(turn.id)-\(part.id)"
                switch part {
                case .heading(_, let text):
                    Text(text)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .padding(.top, 2)
                        .accessibilityAddTraits(.isHeader)
                        .formPositionMarker(marker)
                case .paragraph(_, let text):
                    Text(text)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .formPositionMarker(marker)
                case .block(_, let block):
                    AssistantBlockCard(block: block, marker: marker, onSelect: onSelect)
                }
            }

            switch turn.state {
            case .streaming:
                if turn.answer.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(L10n.Assistant.generating)
                }
            case .interrupted:
                recoveryRow(L10n.Assistant.interrupted, tone: .warning)
            case .stopped:
                recoveryRow(L10n.Assistant.stopped, tone: .neutral)
            case .done(let outcome):
                if outcome == .truncated {
                    Text(L10n.Assistant.truncated)
                        .font(AppTypography.caption)
                        .foregroundStyle(.secondary)
                }
                if !turn.answer.isEmpty {
                    actionsRow
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sourcesText: String? {
        guard let sources = turn.context?.sources, !sources.isEmpty else { return nil }
        let names = sources.map { L10n.string("assistant.source.\($0.key)", locale: locale) }
        let formatter = ListFormatter()
        formatter.locale = locale
        guard let list = formatter.string(from: names) else { return nil }
        return L10n.format("assistant.context.read", locale: locale, list)
    }

    private enum RecoveryTone {
        case warning, neutral
    }

    private func recoveryRow(_ text: LocalizedStringKey, tone: RecoveryTone) -> some View {
        HStack(spacing: 12) {
            if tone == .warning {
                Image(systemName: "exclamationmark.triangle")
                    .font(.body)
                    .foregroundStyle(AppTheme.ColorToken.warning)
                    .accessibilityHidden(true)
            }

            Text(text)
                .font(AppTypography.description)
                .foregroundStyle(tone == .warning ? Color.primary : Color.secondary)

            Spacer(minLength: 8)

            if isLast && canRetry {
                Button(action: onRetry) {
                    Text(L10n.Common.retry)
                        .font(AppTypography.control)
                        .foregroundStyle(AppTheme.ColorToken.actionPrimaryForeground)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 36)
                        .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 4)
        .frame(minHeight: 52)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
        .accessibilityElement(children: .contain)
    }

    private var actionsRow: some View {
        HStack(spacing: 0) {
            if isLast && canRetry {
                Button(action: onRetry) {
                    Image(systemName: "arrow.clockwise")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.Assistant.regenerate)
            }

            Button {
                UIPasteboard.general.string = turn.answer.plainText
                didCopy = true
            } label: {
                Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.Common.copy)
            .appFeedback(.copied, trigger: didCopy) { _, copied in copied }
            .task(id: didCopy) {
                guard didCopy else { return }
                try? await Task.sleep(for: .seconds(1.6))
                didCopy = false
            }
        }
        .padding(.leading, -12)
        .padding(.vertical, -6)
    }
}

private extension AssistantContextSource {
    var key: String {
        switch self {
        case .themes: "themes"
        case .flows: "flows"
        case .news: "news"
        case .positions: "positions"
        case .stock: "stock"
        case .temperature: "temperature"
        }
    }
}

private struct AssistantBlockCard: View {
    @Environment(\.marketColors) private var market
    let block: AssistantBlock
    let marker: String
    let onSelect: (AssistantRow.Target) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(block.rows) { row in
                if let target = row.target {
                    Button {
                        onSelect(target)
                    } label: {
                        rowLabel(row, target: target)
                    }
                    .buttonStyle(.plain)
                } else {
                    rowLabel(row, target: nil)
                }

                if row.id != block.rows.last?.id {
                    AppSheetDivider()
                        .padding(.leading, 16)
                }
            }
        }
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
    }

    private func rowLabel(_ row: AssistantRow, target: AssistantRow.Target?) -> some View {
        HStack(alignment: .center, spacing: 8) {
            let title = Text(row.label)
                .font(row.value == nil ? AppTypography.description : AppTypography.rowTitle)
                .foregroundStyle(.primary)
            let detail = Text(row.detail)
                .font(AppTypography.detail)
                .foregroundStyle(.secondary)
            if let value = row.value {
                let amount = Text(Self.text(for: value))
                    .font(AppTypography.rowTitle.monospacedDigit())
                    .foregroundStyle(tint(for: value))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            title
                            if !row.detail.isEmpty { detail }
                        }
                        .fixedSize(horizontal: true, vertical: true)
                        Spacer(minLength: 0)
                        amount.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                title.fixedSize()
                                Spacer(minLength: 0)
                                amount.fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                title
                                amount
                            }
                        }
                        if !row.detail.isEmpty { detail }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    title
                    if !row.detail.isEmpty { detail }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            switch target {
            case .theme, .symbol:
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            case .url:
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            case nil:
                EmptyView()
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .formPositionMarker("\(marker)-\(row.id)")
    }

    static func text(for value: AssistantRow.Value) -> String {
        switch value {
        case .changePercent(let percent):
            AppFormatter.signedPercent(percent / 100)
        case .netInflow(let amount):
            AppFormatter.signedCompactMoney(amount)
        case .weightPercent(let percent):
            AppFormatter.percent(percent / 100, fractionLength: 1)
        case .amount(let amount):
            AppFormatter.money(amount)
        case .price(let price):
            AppFormatter.price(price, category: .stock)
        case .unrealizedPL(let amount):
            AppFormatter.signedMoney(amount)
        }
    }

    private func tint(for value: AssistantRow.Value) -> Color {
        switch value {
        case .changePercent(let percent):
            market.percentRatio(percent / 100, neutral: .primary)
        case .unrealizedPL(let amount):
            market.money(amount, neutral: .primary)
        case .netInflow, .weightPercent, .amount, .price:
            .primary
        }
    }
}
