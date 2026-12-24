import SwiftUI

struct TechnicalPatternPresentation: Identifiable {
    let pattern: TechnicalPattern
    let bars: [TechnicalBar]

    var id: TechnicalPatternKind { pattern.kind }
}

struct AssetTechnicalsPanel: View {
    @Environment(AppModel.self) private var app

    let symbol: String
    let openPattern: (TechnicalPatternPresentation) -> Void

    var body: some View {
        if let snapshot = app.technicalSnapshot(for: symbol), !snapshot.patterns.isEmpty {
            AssetDetailSection(L10n.Technicals.title) {
                TechnicalPatternCarousel(snapshot: snapshot) { pattern in
                    openPattern(TechnicalPatternPresentation(pattern: pattern, bars: snapshot.bars))
                }
            }
        }
    }
}
