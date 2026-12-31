import Foundation

enum APIPaths {
    enum VicuServer {
        static let defaultBaseURL = URL(string: "https://api.vicu.trading")!
        static let defaultCallbackScheme = "vicu"

        static var resolvedBaseURL: URL {
            #if DEBUG
            if let override = ProcessInfo.processInfo.environment["VICU_SERVER_URL"]?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !override.isEmpty,
               let url = URL(string: override) {
                return url
            }
            if let url = DevEndpointRegistry.launchOverrideURL {
                return url
            }
            #endif
            if let plistURL = (Bundle.main.object(forInfoDictionaryKey: "VicuServerBaseURL") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !plistURL.isEmpty,
               let url = URL(string: plistURL) {
                return url
            }
            return defaultBaseURL
        }

        static var resolvedEndpointDisplay: String {
            let url = resolvedBaseURL
            guard let host = url.host(), !host.isEmpty else {
                return url.absoluteString
            }
            if let port = url.port {
                return "\(host):\(port)"
            }
            return host
        }

        static func endpointScoped(_ name: String, endpoint: String = resolvedEndpointDisplay) -> String {
            "\(name).\(endpoint)"
        }

        static func webSocketBaseURL(from httpBaseURL: URL) -> URL {
            guard var components = URLComponents(url: httpBaseURL, resolvingAgainstBaseURL: false) else {
                return URL(string: "wss://api.vicu.trading")!
            }
            if components.scheme == "http" {
                components.scheme = "ws"
            } else {
                components.scheme = "wss"
            }
            return components.url ?? URL(string: "wss://api.vicu.trading")!
        }

        static func webSocketQuotesURL(from httpBaseURL: URL) -> URL? {
            webSocketBaseURL(from: httpBaseURL).appendingPathComponent(Market.quotesWebSocket)
        }

        enum Auth {
            static let requestEmailCode = "vicu.auth.v1.AuthService/RequestEmailCode"
            static let verifyEmailCode = "vicu.auth.v1.AuthService/VerifyEmailCode"
            #if DEBUG
            static let devLogin = "vicu.auth.v1.AuthService/DevLogin"
            #endif
            static let listPasskeys = "vicu.auth.v1.AuthService/ListPasskeys"
            static let renamePasskey = "vicu.auth.v1.AuthService/RenamePasskey"
            static let deletePasskey = "vicu.auth.v1.AuthService/DeletePasskey"
            static let startOAuthProvider = "vicu.auth.v1.AuthService/StartOAuthProvider"
            static let loginWithOAuthProvider = "vicu.auth.v1.AuthService/LoginWithOAuthProvider"
            static let startLinkAuthProvider = "vicu.auth.v1.AuthService/StartLinkAuthProvider"
            static let linkAuthProvider = "vicu.auth.v1.AuthService/LinkAuthProvider"
            static let unlinkAuthIdentity = "vicu.auth.v1.AuthService/UnlinkAuthIdentity"
            static let startLinkAlpacaOAuth = "vicu.auth.v1.AuthService/StartLinkAlpacaOAuth"
            static let linkAlpacaOAuth = "vicu.auth.v1.AuthService/LinkAlpacaOAuth"
            static let startLinkBrokerOAuth = "vicu.auth.v1.AuthService/StartLinkBrokerOAuth"
            static let linkBrokerOAuth = "vicu.auth.v1.AuthService/LinkBrokerOAuth"
            static let deleteAccount = "vicu.auth.v1.AuthService/DeleteAccount"
            static let refresh = "vicu.auth.v1.AuthService/Refresh"
            static let logout = "vicu.auth.v1.AuthService/Logout"
            static let getMe = "vicu.auth.v1.AuthService/GetMe"
            static let getAuthProviders = "vicu.auth.v1.AuthService/GetAuthProviders"
            static let beginPasskeyRegistration = "vicu.auth.v1.AuthService/BeginPasskeyRegistration"
            static let finishPasskeyRegistration = "vicu.auth.v1.AuthService/FinishPasskeyRegistration"
            static let beginPasskeyLogin = "vicu.auth.v1.AuthService/BeginPasskeyLogin"
            static let finishPasskeyLogin = "vicu.auth.v1.AuthService/FinishPasskeyLogin"
            static let startGuestSession = "vicu.auth.v1.AuthService/StartGuestSession"
        }

        enum Brokerage {
            static let listBrokerConnections = "vicu.app.v1.BrokerageService/ListBrokerConnections"
            static let unlinkBrokerConnection = "vicu.app.v1.BrokerageService/UnlinkBrokerConnection"
            static let getPortfolio = "vicu.app.v1.BrokerageService/GetPortfolio"
            static let getInstrument = "vicu.app.v1.BrokerageService/GetInstrument"
            static let getTradingCalendar = "vicu.app.v1.BrokerageService/GetTradingCalendar"
            static let listBrokers = "vicu.app.v1.BrokerageService/ListBrokers"
            static let getBrokerPrecisions = "vicu.app.v1.BrokerageService/GetBrokerPrecisions"
        }

        enum Trading {
            static let getAccount = "vicu.app.v1.TradingService/GetAccount"
            static let getPortfolioHistory = "vicu.app.v1.TradingService/GetPortfolioHistory"
            static let closePosition = "vicu.app.v1.TradingService/ClosePosition"
            static let listOrders = "vicu.app.v1.TradingService/ListOrders"
            static let getOrder = "vicu.app.v1.TradingService/GetOrder"
            static let placeOrder = "vicu.app.v1.TradingService/PlaceOrder"
            static let replaceOrder = "vicu.app.v1.TradingService/ReplaceOrder"
            static let cancelOrder = "vicu.app.v1.TradingService/CancelOrder"
            static let getAsset = "vicu.app.v1.TradingService/GetAsset"
            static let getMarketSchedule = "vicu.app.v1.TradingService/GetMarketSchedule"
        }

        enum Watchlists {
            static let list = "vicu.app.v1.WatchlistService/ListUserWatchlists"
            static let create = "vicu.app.v1.WatchlistService/CreateUserWatchlist"
            static let rename = "vicu.app.v1.WatchlistService/RenameUserWatchlist"
            static let delete = "vicu.app.v1.WatchlistService/DeleteUserWatchlist"
            static let addSymbols = "vicu.app.v1.WatchlistService/AddUserWatchlistSymbols"
            static let removeSymbols = "vicu.app.v1.WatchlistService/RemoveUserWatchlistSymbols"
            static let reorderSymbols = "vicu.app.v1.WatchlistService/ReorderUserWatchlistSymbols"
            static let merge = "vicu.app.v1.WatchlistService/MergeUserWatchlists"
            static let importBroker = "vicu.app.v1.WatchlistService/ImportBrokerWatchlists"
        }

        enum Market {
            static let getQuotes = "vicu.app.v1.MarketService/GetQuotes"
            static let getCandlesticks = "vicu.app.v1.MarketService/GetCandlesticks"
            static let getDepth = "vicu.app.v1.MarketService/GetDepth"
            static let getOptionChainExpiries = "vicu.app.v1.MarketService/GetOptionChainExpiries"
            static let getOptionChain = "vicu.app.v1.MarketService/GetOptionChain"
            static let getOptionQuotes = "vicu.app.v1.MarketService/GetOptionQuotes"
            static let quotesWebSocket = "ws/v1/market/quotes"
        }

        enum Notices {
            static let publicWebSocket = "ws/v1/notices"
            static let listActive = "vicu.app.v1.NoticeService/ListActiveNotices"
        }

        enum Themes {
            static let listThemes = "vicu.app.v1.ThemeService/ListThemes"
            static let getTheme = "vicu.app.v1.ThemeService/GetTheme"
            static let getThemeHistory = "vicu.app.v1.ThemeService/GetThemeHistory"
        }

        enum Companies {
            static let searchCompanies = "vicu.app.v1.CompanyService/SearchCompanies"
            static let batchGetCompanyBriefs = "vicu.app.v1.CompanyService/BatchGetCompanyBriefs"
            static let batchGetAssetLogos = "vicu.app.v1.CompanyService/BatchGetAssetLogos"
            static let getAssetLogo = "vicu.app.v1.CompanyService/GetAssetLogo"
        }

        enum MarketIntelligence {
            static let getMarketPulse = "vicu.app.v1.MarketIntelligenceService/GetMarketPulse"
            static let getThemeBrief = "vicu.app.v1.MarketIntelligenceService/GetThemeBrief"
            static let getStockInsight = "vicu.app.v1.MarketIntelligenceService/GetStockInsight"
            static let getMarketTemperature = "vicu.app.v1.MarketIntelligenceService/GetMarketTemperature"
        }

        enum Signals {
            static let getSymbolSignals = "vicu.app.v1.SignalService/GetSymbolSignals"
            static let listBuySignals = "vicu.app.v1.SignalService/ListBuySignals"
        }

        enum Notifications {
            static let registerPushDevice = "vicu.app.v1.NotificationService/RegisterPushDevice"
            static let unregisterPushDevice = "vicu.app.v1.NotificationService/UnregisterPushDevice"
            static let getPreferences = "vicu.app.v1.NotificationService/GetNotificationPreferences"
            static let updatePreferences = "vicu.app.v1.NotificationService/UpdateNotificationPreferences"
        }

        enum Assistant {
            static let getAssistantConfig = "vicu.app.v1.AssistantService/GetAssistantConfig"
            static let streamAnswer = "vicu.app.v1.AssistantService/StreamAnswer"
        }
    }
}
