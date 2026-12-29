import SwiftUI

struct OrdersFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    @Binding private var criteria: OrdersFilterCriteria
    @State private var draft: OrdersFilterCriteria
    @State private var detent: PresentationDetent = .height(580)

    let orders: [AlpacaOrder]
    let availableSymbols: [String]

    @ScaledMetric(relativeTo: .caption) private var chipWidth = 92.0

    private var compactColumns: [GridItem] {
        [GridItem(.adaptive(minimum: chipWidth), spacing: 8)]
    }

    private var draftResultCount: Int {
        draft.filteredOrders(from: orders).count
    }

    init(criteria: Binding<OrdersFilterCriteria>, orders: [AlpacaOrder], availableSymbols: [String]) {
        _criteria = criteria
        _draft = State(initialValue: criteria.wrappedValue)
        self.orders = orders
        self.availableSymbols = availableSymbols
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    sideSection
                    statusSection
                    timeSection
                    symbolSection
                }
                .pagePadding()
                .padding(.top, 10)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                applyFooter
            }
            .navigationTitle(L10n.Orders.filterTitle(locale: locale))
            .navigationBarTitleDisplayMode(.inline)
            .verticalBarsDisabled()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L10n.Orders.filterReset(locale: locale)) {
                        withAnimation(.snappy) {
                            draft = OrdersFilterCriteria()
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(draft.isDefault ? Color(.tertiaryLabel) : Color.primary)
                    .disabled(draft.isDefault)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    AppSheetCloseButton()
                }
            }
        }
        .presentationDetents([.height(580), .large], selection: $detent)
        .onChange(of: draft.timeRange, initial: true) { _, range in
            if range == .custom { detent = .large }
        }
        .presentationDragIndicator(.visible)
    }

    private var applyFooter: some View {
        AppSheetActionButton(
            title: "\(L10n.Orders.filterApply(locale: locale)) (\(draftResultCount))",
            tint: AppTheme.ColorToken.actionPrimary
        ) {
            criteria = draft.normalized()
            dismiss()
        }
        .pagePadding()
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea(edges: .bottom))
    }

    private var statusSection: some View {
        CompactFilterSection(title: L10n.Orders.filterStatus(locale: locale)) {
            LazyVGrid(columns: compactColumns, alignment: .leading, spacing: 8) {
                ForEach(OrderStatusFilter.allCases) { filter in
                    CompactFilterChip(
                        title: filter.title(locale: locale),
                        systemImage: filter.systemImage,
                        isSelected: draft.status == filter
                    ) {
                        withAnimation(.snappy) {
                            draft.status = filter
                        }
                    }
                }
            }
        }
    }

    private var timeSection: some View {
        CompactFilterSection(title: L10n.Orders.filterTime(locale: locale)) {
            VStack(spacing: 10) {
                LazyVGrid(columns: compactColumns, alignment: .leading, spacing: 8) {
                    ForEach(OrderTimeFilter.allCases) { filter in
                        CompactFilterChip(
                            title: filter.title(locale: locale),
                            isSelected: draft.timeRange == filter
                        ) {
                            withAnimation(.snappy) {
                                draft.timeRange = filter
                            }
                        }
                    }
                }

                if draft.timeRange == .custom {
                    VStack(spacing: 8) {
                        compactDatePicker(
                            title: L10n.Orders.filterStartDate(locale: locale),
                            selection: $draft.customStartDate
                        )
                        .onChange(of: draft.customStartDate) { _, newValue in
                            if newValue > draft.customEndDate {
                                draft.customEndDate = newValue
                            }
                        }

                        compactDatePicker(
                            title: L10n.Orders.filterEndDate(locale: locale),
                            selection: $draft.customEndDate
                        )
                        .onChange(of: draft.customEndDate) { _, newValue in
                            if newValue < draft.customStartDate {
                                draft.customStartDate = newValue
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private var symbolSection: some View {
        CompactFilterSection(title: L10n.Orders.filterSymbols(locale: locale), style: .plain) {
            if availableSymbols.isEmpty {
                Text(L10n.Orders.filterNoSymbols(locale: locale))
                    .font(AppTypography.rowMeta)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                SymbolFilterDropdown(
                    availableSymbols: availableSymbols,
                    selectedSymbols: $draft.symbols
                )
            }
        }
    }

    private var sideSection: some View {
        CompactFilterSection(title: L10n.Orders.filterSide(locale: locale), style: .plain) {
            Picker(L10n.Orders.filterSide(locale: locale), selection: $draft.side) {
                ForEach(OrderSideFilter.allCases) { filter in
                    Text(filter.title(locale: locale))
                        .tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: .infinity)
        }
    }

    private func compactDatePicker(title: String, selection: Binding<Date>) -> some View {
        DatePicker(title, selection: selection, displayedComponents: .date)
            .tint(Color(.systemGray))
            .font(AppTypography.rowMeta)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

}

private enum CompactFilterSectionStyle {
    case card
    case plain
}

private struct CompactFilterSection<Content: View>: View {
    let title: String
    let style: CompactFilterSectionStyle
    let content: Content

    init(
        title: String,
        style: CompactFilterSectionStyle = .card,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.style = style
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(AppTypography.sectionHeader)
                .foregroundStyle(.secondary)

            sectionContent
        }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch style {
        case .card:
            content
                .appSheetCard(horizontalPadding: 12, verticalPadding: 12, cornerRadius: 20)
        case .plain:
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct SymbolFilterDropdown: View {
    @Environment(\.locale) private var locale
    @Binding var selectedSymbols: Set<String>
    let availableSymbols: [String]

    init(availableSymbols: [String], selectedSymbols: Binding<Set<String>>) {
        self.availableSymbols = availableSymbols
        _selectedSymbols = selectedSymbols
    }

    private var summary: String {
        guard !selectedSymbols.isEmpty else {
            return L10n.Orders.filterAllSymbols(locale: locale)
        }

        let selectedAvailableSymbols = availableSymbols.filter { selectedSymbols.contains($0) }
        if selectedAvailableSymbols.count == 1, let symbol = selectedAvailableSymbols.first {
            return symbol
        }

        return L10n.Orders.filterSymbolSelectionCount(selectedSymbols.count, locale: locale)
    }

    var body: some View {
        NavigationLink {
            OrdersSymbolPickerView(
                availableSymbols: availableSymbols,
                selectedSymbols: $selectedSymbols
            )
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "tag")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22)

                Text(summary)
                    .font(AppTypography.control)
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 10)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct OrdersSymbolPickerView: View {
    @Environment(\.locale) private var locale
    let availableSymbols: [String]
    @Binding var selectedSymbols: Set<String>
    @State private var query = ""

    private var filteredSymbols: [String] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedQuery.isEmpty else {
            return availableSymbols
        }
        return availableSymbols.filter { $0.uppercased().contains(normalizedQuery) }
    }

    var body: some View {
        List {
            Section {
                Button {
                    selectedSymbols.removeAll()
                } label: {
                    symbolRowContent(
                        title: L10n.Orders.filterAllSymbols(locale: locale),
                        isSelected: selectedSymbols.isEmpty
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selectedSymbols.isEmpty ? .isSelected : [])
            }

            Section {
                if filteredSymbols.isEmpty {
                    Text(L10n.Orders.filterSymbolNoMatches(locale: locale))
                        .font(AppTypography.rowMeta)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredSymbols, id: \.self) { symbol in
                        let isSelected = selectedSymbols.contains(symbol)
                        Button {
                            toggleSymbol(symbol)
                        } label: {
                            symbolRowContent(title: symbol, isSelected: isSelected)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.ColorToken.pageBackground.ignoresSafeArea())
        .verticalBarsDisabled()
        .navigationTitle(L10n.Orders.filterSymbols(locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text(L10n.Orders.filterSymbolSearchPlaceholder(locale: locale))
        )
        .textInputAutocapitalization(.characters)
        .autocorrectionDisabled()
        .appFeedback(.selection, trigger: selectedSymbols)
    }

    private func symbolRowContent(title: String, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(AppTypography.rowMeta.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 8)

            if isSelected {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
        }
        .contentShape(Rectangle())
    }

    private func toggleSymbol(_ symbol: String) {
        if selectedSymbols.contains(symbol) {
            selectedSymbols.remove(symbol)
        } else {
            selectedSymbols.insert(symbol)
        }
    }
}

private struct CompactFilterChip: View {
    let title: String
    var systemImage: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 16, height: 16)
                }

                Text(title)
                    .font(AppTypography.caption.weight(.semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? AppTheme.ColorToken.actionPrimaryForeground : .primary)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity)
            .background(chipBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(chipBorder)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var chipBackground: Color {
        isSelected ? AppTheme.ColorToken.actionPrimary : Color(.tertiarySystemGroupedBackground)
    }

    private var chipBorder: Color {
        isSelected ? .clear : Color(.separator).opacity(0.25)
    }
}
