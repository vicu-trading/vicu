import SwiftUI

struct DisclosureScopeRow: View {
    let systemImage: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)

            Text(text)
                .font(AppTypography.detail)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }
}

struct PaperAccountConnectedSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(AppToastCenter.self) private var toastCenter
    @Environment(\.locale) private var locale

    let prompt: PaperAccountConnectedPrompt

    @State private var errorMessage: String?

    private var accountSummary: String {
        let envTitle = TradeEnvironment.paper.titleText(locale: locale)
        if let accountLabel = prompt.accountLabel, !accountLabel.isEmpty {
            return "\(envTitle) · \(accountLabel)"
        }
        return envTitle
    }

    var body: some View {
        AppActionSheetContainer(
            title: L10n.Broker.longbridgePaperConnectedTitle(locale: locale),
            isSubmitting: app.isOAuthAuthorizing,
            minHeight: 320,
            maxHeight: 560,
            fallbackHeight: 380,
            allowsLargeDetent: true
        ) {
            VStack(alignment: .leading, spacing: 16) {
                AppSheetWarningBanner(
                    message: L10n.Broker.longbridgePaperConnectedMessage(locale: locale),
                    systemImage: "exclamationmark.triangle",
                    tint: AppTheme.ColorToken.warning
                )
                .padding(.top, 2)

                HStack(alignment: .center, spacing: 12) {
                    Text(L10n.BrokerSettings.environment)
                        .font(AppTypography.detail)
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 8)

                    Text(accountSummary)
                        .font(AppTypography.detail.weight(.medium).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    AppTheme.ColorToken.groupedSurface,
                    in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
                )
                .accessibilityElement(children: .combine)

                HStack(spacing: 12) {
                    Button {
                        app.dismissPaperAccountConnectedPrompt()
                        toastCenter.show(
                            app.connectedAccountToastMessage(for: .paper, provider: prompt.provider, locale: locale),
                            systemImage: "exclamationmark.triangle.fill",
                            tone: .warning
                        )
                    } label: {
                        Text(L10n.Broker.longbridgePaperConnectedKeepPaper)
                            .font(.headline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 50)
                            .background(Color(.secondarySystemFill), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(AppSheetPressButtonStyle())
                    .disabled(app.isOAuthAuthorizing)
                    .accessibilityIdentifier("oauth.paper_connected.keep_paper")

                    Button {
                        Task {
                            await switchToLive()
                        }
                    } label: {
                        LoginActionLabel(
                            title: L10n.Broker.longbridgePaperConnectedSwitchLive,
                            isLoading: app.isOAuthAuthorizing,
                            errorMessage: errorMessage,
                            retryTitle: "vicu_oauth.retry",
                            foreground: AppTheme.ColorToken.actionPrimaryForeground,
                            height: 50
                        )
                        .background(AppTheme.ColorToken.actionPrimary, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(AppSheetPressButtonStyle())
                    .disabled(app.isOAuthAuthorizing)
                    .accessibilityIdentifier("oauth.paper_connected.switch_live")
                }
                .padding(.top, 4)
                .padding(.bottom, 6)
            }
        }
        .accessibilityIdentifier("oauth.paper_connected.sheet")
    }

    private func switchToLive() async {
        errorMessage = nil
        switch await app.connectBroker(.longbridge, selectConnected: true) {
        case .success(let environment):
            guard app.vicuSession?.ready == true else { return }
            if environment == .live {
                toastCenter.show(app.connectedAccountToastMessage(for: .live, provider: prompt.provider, locale: locale))
                app.dismissPaperAccountConnectedPrompt()
            }
        case .failure(let message):
            errorMessage = message
        case .cancelled:
            break
        }
    }
}

struct LongbridgeNetworkNotice: View {
    @State private var confirms = false

    @Binding var isConfirmed: Bool
    let isDisabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(L10n.Broker.longbridgeNetworkNoticeTitle)
                        .font(AppTypography.detail.weight(.semibold))
                        .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .font(AppTypography.detail.weight(.semibold))
                        .foregroundStyle(AppTheme.ColorToken.warning)
                }
                .accessibilityAddTraits(.isHeader)

                LongbridgeNetworkPathDiagram()

                Text(L10n.Broker.longbridgeNetworkNoticeMessage)
                    .font(AppTypography.detail)
                    .foregroundStyle(.secondary)
                    .lineSpacing(AppTypography.secondaryLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 14)

            AppSheetDivider()

            Toggle(isOn: $confirms) {
                Text(L10n.Broker.longbridgeNetworkNoticeConfirm)
                    .font(AppTypography.detail)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(ConsentCheckboxToggleStyle())
            .disabled(isDisabled)
            .accessibilityIdentifier("oauth.disclosure.longbridge_network_notice.confirm")
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
        .onAppear { isConfirmed = confirms }
        .onChange(of: confirms) { isConfirmed = confirms }
    }
}

private struct ConsentCheckboxToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: configuration.isOn ? "checkmark.circle.fill" : "circle")
                    .font(AppTypography.detail)
                    .imageScale(.large)
                    .foregroundStyle(configuration.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.tertiaryLabel)))
                    .frame(width: 24)
                    .accessibilityHidden(true)

                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 44)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

private struct LongbridgeNetworkPathDiagram: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(verbatim: "Vicu")
                hop(isBlocked: false)
                Text(L10n.Broker.longbridgeNetworkNoticeHopProvider)
                hop(isBlocked: true)
                Text(L10n.Broker.longbridgeNetworkNoticeHopLongbridge)
            }
            .fixedSize(horizontal: true, vertical: true)

            VStack(spacing: 4) {
                Text(verbatim: "Vicu")
                Image(systemName: "arrow.down")
                Text(L10n.Broker.longbridgeNetworkNoticeHopProvider)
                Image(systemName: "xmark")
                    .fontWeight(.bold)
                    .foregroundStyle(AppTheme.ColorToken.warning)
                Text(L10n.Broker.longbridgeNetworkNoticeHopLongbridge)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
        }
        .font(AppTypography.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 32)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(L10n.Broker.longbridgeNetworkNoticeIllustrationLabel))
    }

    private func hop(isBlocked: Bool) -> some View {
        ZStack {
            HopLine()
                .stroke(Color(.separator), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: isBlocked ? [3, 3] : []))
                .frame(height: 1)

            if isBlocked {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(AppTheme.ColorToken.warning)
                    .padding(3)
                    .background(Color(.secondarySystemGroupedBackground), in: Circle())
            }
        }
        .frame(width: 28)
    }
}

private struct HopLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
