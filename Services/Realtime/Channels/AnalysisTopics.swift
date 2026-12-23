import Foundation

extension RealtimeTopic where Frame == Never {
    static func insight(symbol: String) -> RealtimeTopic {
        RealtimeTopic("insight:\(symbol)") { _ in nil }
    }

    static func signal(symbol: String) -> RealtimeTopic {
        RealtimeTopic("signal:\(symbol)") { _ in nil }
    }
}
