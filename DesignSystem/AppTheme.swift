import SwiftUI

enum AppTheme {
    enum ColorToken {
        static let actionPrimary = Color(
            uiColor: UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
        )
        static let actionPrimaryForeground = Color(
            uiColor: UIColor { $0.userInterfaceStyle == .dark ? .black : .white }
        )
        static let positive = Color.green
        static let negative = Color.red
        static let warning = Color.orange
        static let error = Color(
            uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? .systemRed.resolvedColor(with: traits)
                    : UIColor(red: 0.863, green: 0.086, blue: 0.063, alpha: 1)
            }
        )
        static let noticeInfo = dynamic(light: (0.04, 0.44, 0.94), dark: (0.36, 0.64, 1.00))
        static let noticeWarning = dynamic(light: (0.85, 0.42, 0.00), dark: (1.00, 0.65, 0.20))
        static let noticeCritical = dynamic(light: (0.86, 0.09, 0.06), dark: (1.00, 0.35, 0.30))
        static let icon = Color(.secondaryLabel)
        static let pageBackground = Color(.systemGroupedBackground)
        static let groupedSurface = Color(.secondarySystemGroupedBackground)
        static let selectedRow = Color(.systemGray5)
        static let plainSurface = Color(.secondarySystemBackground)

        static let temperatureFreezing = dynamic(light: (0.10, 0.36, 0.86), dark: (0.36, 0.56, 1.00))
        static let temperatureCold = dynamic(light: (0.30, 0.58, 0.95), dark: (0.42, 0.70, 1.00))
        static let temperatureMild = dynamic(light: (0.50, 0.52, 0.56), dark: (0.62, 0.64, 0.68))
        static let temperatureWarm = dynamic(light: (0.82, 0.48, 0.04), dark: (1.00, 0.72, 0.25))
        static let temperatureHot = dynamic(light: (0.93, 0.38, 0.05), dark: (1.00, 0.52, 0.18))

        static let temperatureFreezingText = dynamic(light: (0.10, 0.31, 0.74), dark: (0.50, 0.66, 1.00))
        static let temperatureColdText = dynamic(light: (0.20, 0.42, 0.72), dark: (0.58, 0.74, 0.98))
        static let temperatureMildText = Color.primary
        static let temperatureWarmText = dynamic(light: (0.62, 0.36, 0.02), dark: (1.00, 0.76, 0.42))
        static let temperatureHotText = dynamic(light: (0.72, 0.29, 0.04), dark: (1.00, 0.62, 0.34))

        private static func dynamic(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
            Color(UIColor { traits in
                let c = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
            })
        }
    }

    enum Spacing {
        static let pageHorizontal: CGFloat = 20
        static let pageTop: CGFloat = 12
        static let pageBottom: CGFloat = 36
        static let section: CGFloat = 28
        static let group: CGFloat = 12
        static let rowVertical: CGFloat = 14
        static let sidebarAssetRowInsets = EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12)
        static let assetRowInsets = EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 20)
    }

    enum CornerRadius {
        static let groupedSurface: CGFloat = 18
        static let chip: CGFloat = 20
    }

    enum Shadow {
        static let chipRadius: CGFloat = 10
        static let chipY: CGFloat = 4
        static let chipSelectedOpacity: Double = 0.10
        static let chipDefaultOpacity: Double = 0.05
    }
}
