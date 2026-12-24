import SwiftUI

enum SignalRuleSet: String {
    case dip
    case swing
    case trend
}

extension SymbolSignal {
    var ruleSet: SignalRuleSet {
        for reason in reasons {
            switch reason.factor {
            case .reversal: return .swing
            case .stretch: return horizon == .short ? .dip : .swing
            case .momentum, .volume: return .trend
            case .trend, .relStrength: continue
            }
        }
        if isWeakening {
            return .swing
        }
        if positionLimit != nil {
            return horizon == .short ? .dip : .swing
        }
        if action == .sell || pendingAction == .sell || history.contains(where: { $0.action == .sell }) {
            return .trend
        }
        switch horizon {
        case .short: return .dip
        case .medium: return .swing
        case .long: return .trend
        }
    }
}

enum SignalModelRole: String {
    case filter
    case rank
}

extension SymbolSignal {
    var modelRole: SignalModelRole? {
        guard modelID != nil else { return nil }
        return ruleSet == .swing ? .rank : .filter
    }

    var principleTitleKey: String {
        modelRole == nil ? "principle" : "principle.model"
    }

    var principleStepKeys: [String] {
        let rules = "principle.\(ruleSet.rawValue)"
        guard let modelRole else { return (1...4).map { "\(rules).\($0)" } }
        let outcome = ruleSet == .dip ? "filter_limit" : modelRole.rawValue
        return ["principle.model.\(ruleSet.rawValue)", "principle.model.score", "principle.model.\(outcome)", "\(rules).4"]
    }

    var historyIncludesTrainingData: Bool {
        modelRole == .filter
    }

    var disclaimerKey: String {
        modelRole.map { "disclaimer.model.\($0.rawValue)" } ?? "disclaimer"
    }
}

struct SignalPrincipleSection: View {
    let signal: SymbolSignal
    let locale: Locale

    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(signal.principleStepKeys.enumerated()), id: \.element) { index, key in
                    stepRow(index + 1, key: key)
                }
            }
            .font(AppTypography.rowMeta)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .padding(.bottom, 12)
        } label: {
            Text(L10n.Signals.text(signal.principleTitleKey, locale: locale))
                .font(AppTypography.rowMeta)
                .foregroundStyle(.secondary)
        }
        .disclosureGroupStyle(SignalDisclosureStyle(locale: locale))
        .sensoryFeedback(.selection, trigger: isExpanded)
    }

    private func stepRow(_ step: Int, key: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(step.formatted())
                .font(AppTypography.chip)
                .monospacedDigit()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.Signals.text("\(key).title", locale: locale))
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                Text(L10n.Signals.text("\(key).body", locale: locale))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct SignalDisclosureStyle: DisclosureGroupStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let locale: Locale

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    configuration.label
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(L10n.Signals.text(
                configuration.isExpanded ? "principle.expanded" : "principle.collapsed",
                locale: locale
            ))

            if configuration.isExpanded {
                configuration.content
                    .transition(.opacity)
            }
        }
    }
}
