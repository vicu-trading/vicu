import Foundation

extension RealtimeTopic where Frame == VicuDepthResponseDTO {
    static func depth(symbol: String) -> RealtimeTopic {
        RealtimeTopic("depth:\(symbol)") { try? JSONDecoder().decode(VicuDepthResponseDTO.self, from: $0) }
    }
}
