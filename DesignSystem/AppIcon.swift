enum AppIcon {
    enum Tab {
        static let home = "TabHome"
        static let homeFilled = "TabHomeFilled"
        static let markets = "TabMarkets"
        static let marketsFilled = "TabMarketsFilled"
        static let orders = "TabOrders"
        static let ordersFilled = "TabOrdersFilled"
        static let more = "TabMore"
        static let moreFilled = "TabMoreFilled"

        static func assetName(for tab: AppTab, isSelected: Bool) -> String {
            switch tab {
            case .home:
                return isSelected ? homeFilled : home
            case .markets:
                return isSelected ? marketsFilled : markets
            case .orders:
                return isSelected ? ordersFilled : orders
            case .more:
                return isSelected ? moreFilled : more
            }
        }
    }

    enum Portfolio {
        static let connected = "checkmark.seal.fill"
        static let warning = "exclamationmark.triangle.fill"
        static let history = "chart.xyaxis.line"
        static let modeValue = "dollarsign"
        static let modePerformance = "percent"
        static let missingCredentials = "key.slash"
        static let allocation = "chart.pie.fill"
        static let leverage = "gauge.with.dots.needle.67percent"
    }

    enum Intelligence {
        static let copilot = "sparkles"
        static let health = "waveform.path.ecg.rectangle"
        static let rebalance = "scale.3d"
        static let attribution = "chart.bar.xaxis"
        static let shield = "shield.lefthalf.filled"
        static let insight = "lightbulb.max.fill"
        static let send = "arrow.up.circle.fill"
    }

    enum Account {
        static let avatar = "AlpacaTabIcon"
        static let profile = "person.crop.circle.fill"
        static let buyingPower = "creditcard"
        static let cash = "dollarsign.circle"
        static let longMarketValue = "arrow.up.right.circle"
        static let shortMarketValue = "arrow.down.right.circle"
        static let activity = "clock.arrow.circlepath"
        static let activityFill = "checkmark.circle.fill"
        static let activityTransfer = "arrow.left.arrow.right.circle"
        static let activityDividend = "dollarsign.circle.fill"
        static let activityFee = "minus.circle.fill"
        static let activityOption = "slider.horizontal.3"
        static let activityCorporateAction = "building.columns.circle"
        static let activityFailure = "exclamationmark.triangle.fill"
        static let activityMore = "ellipsis.circle"
    }

    enum Position {
        static let empty = "tray"
        static let stock = "building.columns"
        static let etf = "square.grid.2x2"
        static let option = "arrow.trianglehead.branch"
        static let crypto = "bitcoinsign.circle"
    }

    enum More {
        static let orders = "list.bullet.rectangle"
        static let alpaca = "key.fill"
        static let activity = "clock.arrow.circlepath"
        static let notifications = "bell.badge.fill"
        static let settings = "gearshape.fill"
    }


    enum Settings {
        static let appearance = "circle.lefthalf.filled"
        static let language = "globe"
        static let fractionalShares = "divide.circle.fill"
        static let tradeMarkers = "arrow.up.arrow.down.circle.fill"
        static let signalMarkers = "waveform.path.ecg"
        static let logoDev = "photo.on.rectangle.angled"
        static let apiKey = "key.horizontal.fill"
        static let oauth = "person.badge.shield.checkmark.fill"
        static let privacyPolicy = "hand.raised.fill"
        static let termsOfUse = "doc.text.fill"
        static let support = "questionmark.circle.fill"
        static let version = "info.circle.fill"
        static let endpoint = "server.rack"
        static let notifications = "bell.badge.fill"
        static let tradeNotifications = "paperplane.fill"
        static let orderStatusNotifications = "checklist"
        static let accountActivityNotifications = "clock.arrow.circlepath"
    }

    enum VicuOAuth {
        static let shield = "checkmark.shield.fill"
        static let pie = "chart.pie.fill"
        static let ai = "sparkles"
        static let secureEnclave = "lock.shield.fill"
        static let warning = "exclamationmark.triangle.fill"
        static let refresh = "arrow.clockwise"
        static let logout = "rectangle.portrait.and.arrow.right"
        static let deleteAccount = "person.crop.circle.badge.xmark"
    }

    enum Market {
        static let overviewEmpty = "chart.line.uptrend.xyaxis"
        static let equity = "building.columns"
        static let crypto = "bitcoinsign.circle"
        static let regular = "sun.max.fill"
        static let preMarket = "sunrise.fill"
        static let afterHours = "sunset.fill"
        static let overnight = "moon.fill"
        static let closed = "pause.fill"
        static let favorites = "star.fill"
        static let watchlists = "star.square.on.square"
        static let popular = "flame.fill"
        static let leaders = "crown.fill"
        static let more = "ellipsis"
    }
}
