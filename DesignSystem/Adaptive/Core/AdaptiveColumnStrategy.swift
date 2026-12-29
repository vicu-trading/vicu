import CoreGraphics

struct AdaptiveSplit: Equatable, Sendable {
    let leadingWidth: CGFloat
    let trailingX: CGFloat
    let trailingWidth: CGFloat

    var spacing: CGFloat {
        trailingX - leadingWidth
    }
}

protocol AdaptiveColumnStrategy: Sendable {
    func split(in window: AdaptiveWindow) -> AdaptiveSplit?
}

struct FoldAlignedColumns: AdaptiveColumnStrategy {
    var minWidth: CGFloat = 680
    var minColumnWidth: CGFloat = 300
    var spacing: CGFloat = 24

    func split(in window: AdaptiveWindow) -> AdaptiveSplit? {
        guard window.width >= minWidth else { return nil }
        let center = foldCenter(in: window) ?? window.width / 2
        let trailingX = center + spacing / 2
        return AdaptiveSplit(
            leadingWidth: center - spacing / 2,
            trailingX: trailingX,
            trailingWidth: window.width - trailingX
        )
    }

    private func foldCenter(in window: AdaptiveWindow) -> CGFloat? {
        let limit = minColumnWidth + spacing / 2
        guard let foldX = window.foldX, foldX >= limit, foldX <= window.width - limit else { return nil }
        return foldX
    }
}

struct SingleColumn: AdaptiveColumnStrategy {
    func split(in window: AdaptiveWindow) -> AdaptiveSplit? {
        nil
    }
}
