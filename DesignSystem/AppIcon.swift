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
        static let search = "magnifyingglass"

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
            case .search:
                return search
            }
        }
    }

    enum Portfolio {
        static let history = "chart.xyaxis.line"
        static let modeValue = "dollarsign"
        static let modePerformance = "percent"
    }

    enum Intelligence {
        static let copilot = "sparkles"
        static let shield = "shield.lefthalf.filled"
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
        static let notifications = "bell.badge.fill"
        static let notices = "megaphone.fill"
        static let settings = "gearshape.fill"
    }


    enum Notice {
        static let info = "megaphone.fill"
        static let warning = "bell.fill"
        static let critical = "exclamationmark.triangle.fill"
    }

    enum Settings {
        static let appearance = "circle.lefthalf.filled"
        static let language = "globe"
        static let fractionalShares = "divide.circle.fill"
        static let tradeMarkers = "arrow.up.arrow.down.circle.fill"
        static let signalMarkers = "waveform.path.ecg"
        static let logoDev = "photo.on.rectangle.angled"
        static let apiKey = "key.horizontal.fill"
        static let privacyPolicy = "hand.raised.fill"
        static let termsOfUse = "doc.text.fill"
        static let support = "questionmark.circle.fill"
        static let version = "info.circle.fill"
        static let endpoint = "server.rack"
        static let notifications = "bell.badge.fill"
        static let tradeNotifications = "paperplane.fill"
    }

    enum VicuOAuth {
        static let shield = "checkmark.shield.fill"
    }

    enum Market {
        static let overviewEmpty = "chart.line.uptrend.xyaxis"
        static let regular = "sun.max.fill"
        static let preMarket = "sunrise.fill"
        static let afterHours = "sunset.fill"
        static let overnight = "moon.fill"
        static let closed = "pause.fill"
        static let watchlists = "star.square.on.square"
        static let more = "ellipsis"
    }
}
