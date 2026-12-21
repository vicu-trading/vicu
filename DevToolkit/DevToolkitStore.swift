import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class DevToolkitStore {
    static let shared = DevToolkitStore()

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: DevToolkitKeys.enabled)
            #if DEBUG
            DevHeaderRules.update(isEnabled: isEnabled, rules: headerRules)
            #endif
            syncWindow()
        }
    }

    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored weak var toastCenter: AppToastCenter?
    private var attachmentRevision: UInt64 = 0

    var level: DevToolkitAccess.Level {
        _ = attachmentRevision
        return DevToolkitAccess.level(for: app?.vicuSession)
    }
    var showsFloatingEntry: Bool {
        didSet {
            UserDefaults.standard.set(showsFloatingEntry, forKey: DevToolkitKeys.floatingEntry)
            syncWindow()
        }
    }

    var isVisible: Bool { isEnabled && showsFloatingEntry }

    #if DEBUG
    var customEndpoints: [DevEndpoint] {
        didSet { DevToolkitDefaults.save(customEndpoints, DevToolkitDefaults.customEndpoints) }
    }

    var headerRules: [DevHeaderRule] {
        didSet {
            DevToolkitDefaults.save(headerRules, DevToolkitDefaults.headerRules)
            DevHeaderRules.update(isEnabled: isEnabled, rules: headerRules)
            syncWindow()
        }
    }

    var lastLoginEmail: String {
        didSet { UserDefaults.standard.set(lastLoginEmail, forKey: DevToolkitDefaults.lastLoginEmail) }
    }

    private(set) var currentEndpoint: DevEndpoint
    @ObservationIgnored private var isExiting = false
    #endif

    private init() {
        let defaults = UserDefaults.standard
        let enabled = defaults.bool(forKey: DevToolkitKeys.enabled)
        isEnabled = enabled
        showsFloatingEntry = defaults.object(forKey: DevToolkitKeys.floatingEntry) as? Bool ?? Self.floatingEntryDefault
        #if DEBUG
        let rules = DevToolkitDefaults.load([DevHeaderRule].self, DevToolkitDefaults.headerRules) ?? []
        customEndpoints = DevEndpointRegistry.customs
        headerRules = rules
        lastLoginEmail = defaults.string(forKey: DevToolkitDefaults.lastLoginEmail) ?? ""
        currentEndpoint = DevEndpointRegistry.launchEndpoint
        DevHeaderRules.update(isEnabled: enabled, rules: rules)
        #endif
    }

    #if DEBUG
    var builtInEndpoints: [DevEndpoint] { DevEndpointRegistry.builtIns }
    var allEndpoints: [DevEndpoint] { builtInEndpoints + customEndpoints }
    var activeEndpoint: DevEndpoint { currentEndpoint }
    var activeRuleCount: Int { headerRules.filter(\.isEffective).count }
    #endif

    func attach(app: AppModel, toastCenter: AppToastCenter) {
        self.app = app
        self.toastCenter = toastCenter
        attachmentRevision &+= 1
        AppDiagnostics.register(app: app)
        DevToolkitWindowController.existing?.applyAppearance(app.appearanceMode)
        syncWindow()
    }

    private func syncWindow() {
        if isVisible {
            DevToolkitWindowController.shared.refresh()
        } else {
            DevToolkitWindowController.existing?.refresh()
        }
    }

    private static var floatingEntryDefault: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    @discardableResult
    func registerUnlockTap() -> Bool {
        defer { syncWindow() }
        if isEnabled {
            toastCenter?.show("开发者选项已开启", systemImage: "hammer")
        } else {
            isEnabled = true
            toastCenter?.show("已开启开发者选项", systemImage: "hammer")
        }
        return true
    }

    #if DEBUG

    func saveEndpoint(_ endpoint: DevEndpoint) {
        if let index = customEndpoints.firstIndex(where: { $0.id == endpoint.id }) {
            customEndpoints[index] = endpoint
        } else {
            customEndpoints.append(endpoint)
        }
        if currentEndpoint.id == endpoint.id && currentEndpoint.apiURL == endpoint.apiURL {
            currentEndpoint = endpoint
            DevToolkitWindowController.shared.refresh()
        }
    }

    func deleteEndpoint(_ endpoint: DevEndpoint) {
        customEndpoints.removeAll { $0.id == endpoint.id }
        if UserDefaults.standard.string(forKey: DevToolkitDefaults.activeEndpoint) == endpoint.id {
            UserDefaults.standard.set(DevEndpointRegistry.defaultID, forKey: DevToolkitDefaults.activeEndpoint)
        }
    }

    func switchAndExit(to endpoint: DevEndpoint) {
        guard !isExiting else { return }
        isExiting = true
        UserDefaults.standard.set(endpoint.id, forKey: DevToolkitDefaults.activeEndpoint)
        UserDefaults.standard.synchronize()
        let suspend = #selector(NSXPCConnection.suspend)
        if UIApplication.shared.responds(to: suspend) {
            UIApplication.shared.perform(suspend)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            exit(0)
        }
    }

    func saveRule(_ rule: DevHeaderRule) {
        var normalized = rule
        normalized.name = rule.trimmedName
        normalized.pathContains = rule.trimmedPath
        if let index = headerRules.firstIndex(where: { $0.id == normalized.id }) {
            headerRules[index] = normalized
        } else {
            headerRules.append(normalized)
        }
    }

    func deleteRule(_ rule: DevHeaderRule) {
        headerRules.removeAll { $0.id == rule.id }
    }

    func devLogin(email: String) async throws {
        guard let app else { throw APIClientError.cancelled }
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        try await app.devLogin(email: trimmed, loginBaseURL: activeEndpoint.effectiveLoginURL)
        lastLoginEmail = trimmed
    }
    #endif
}
