enum AppTab: String, CaseIterable, Identifiable {
    case home
    case markets
    case orders
    case more
    case search

    var id: String { rawValue }
}
