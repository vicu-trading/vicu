import Foundation

extension RealtimeTopic where Frame == Never {
    static func insight(symbol: String) -> RealtimeTopic {
        RealtimeTopic("insight:\(symbol)") { _ in nil }
    }

    static func signal(symbol: String) -> RealtimeTopic {
        RealtimeTopic("signal:\(symbol)") { _ in nil }
    }

    static var pulse: RealtimeTopic {
        RealtimeTopic("pulse") { _ in nil }
    }

    static var temperature: RealtimeTopic {
        RealtimeTopic("temperature") { _ in nil }
    }

    static var notices: RealtimeTopic {
        RealtimeTopic("notices") { _ in nil }
    }

    static func brief(slug: String) -> RealtimeTopic {
        RealtimeTopic("brief:\(slug)") { _ in nil }
    }
}
