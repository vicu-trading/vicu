#if DEBUG
import Foundation

extension AppNotice {
    static var samples: [AppNotice] {
        [
            sample(
                severity: .warning,
                title: Copy(english: "Order routing is degraded and orders may be delayed", chinese: "交易通道异常，下单可能延迟"),
                body: Copy(english: "Sample notice.", chinese: "这是一条示例公告。"),
                surfaces: [.login, .global],
                minutesAgo: 12
            ),
            sample(
                severity: .info,
                title: Copy(english: "Try sounds and haptics", chinese: "体验声音与触感"),
                body: Copy(
                    english: "Go to More › Sounds & Haptics to preview the feedback and adjust its strength.",
                    chinese: "前往「更多 › 声音与触感」，试听操作音效，调整触感力度。"
                ),
                surfaces: [.home],
                minutesAgo: 420
            ),
            sample(
                severity: .warning,
                title: Copy(english: "Index quotes are delayed", chinese: "指数行情延迟"),
                body: Copy(english: "Sample notice.", chinese: "这是一条示例公告。"),
                surfaces: [.markets],
                minutesAgo: 30
            ),
            sample(
                severity: .info,
                title: Copy(english: "Sample stock notice", chinese: "示例个股公告"),
                body: Copy(english: "Sample notice.", chinese: "这是一条示例公告。"),
                surfaces: [.asset],
                minutesAgo: 90,
                symbols: ["AAPL", "GOOGL", "MSFT", "NVDA", "TSLA"]
            ),
            sample(
                severity: .info,
                title: Copy(english: "Chart patterns are now available", chinese: "新版本已上线：形态识别"),
                body: Copy(english: "Sample notice.", chinese: "这是一条示例公告。"),
                surfaces: [],
                minutesAgo: 13_000,
                linkTitle: Copy(english: "Release notes", chinese: "更新日志"),
                linkAddress: "/changelog/"
            )
        ]
    }

    private static func sample(
        severity: Severity,
        title: Copy,
        body: Copy,
        surfaces: [Surface],
        minutesAgo: Double,
        symbols: [String] = [],
        linkTitle: Copy = Copy(english: "", chinese: ""),
        linkAddress: String = ""
    ) -> AppNotice {
        AppNotice(
            id: "sample-\(title.english)",
            severity: severity,
            title: title,
            body: body,
            linkTitle: linkTitle,
            linkAddress: linkAddress,
            isDismissible: true,
            revision: 1,
            publishedAt: .now.addingTimeInterval(-minutesAgo * 60),
            endsAt: nil,
            surfaces: surfaces,
            symbols: symbols,
            audience: .everyone
        )
    }
}
#endif
