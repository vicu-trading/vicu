import Foundation

extension RealtimeTopic where Frame == ThemeQuotesFrame {
    static let themes = RealtimeTopic("themes") { try? ThemeQuotesFrameDTO.decode($0) }
}

extension RealtimeTopic where Frame == ThemeDetailFrame {
    static func theme(slug: String) -> RealtimeTopic {
        RealtimeTopic("theme:\(slug)") { try? ThemeDetailFrameDTO.decode($0) }
    }
}
