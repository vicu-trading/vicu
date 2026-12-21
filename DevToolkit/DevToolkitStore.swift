import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class DevToolkitStore {
    static let shared = DevToolkitStore()

    var isEnabled: Bool {
        didSet {
            #if DEBUG
            UserDefaults.standard.set(isEnabled, forKey: DevToolkitKeys.enabled)
            DevHeaderRules.update(isEnabled: isEnabled, rules: headerRules)
            #else
            if isEnabled, isAvailable, let userID = app?.vicuSession?.userID {
                UserDefaults.standard.set(userID, forKey: DevToolkitKeys.releaseEnabledUserID)
            } else if UserDefaults.standard.object(forKey: DevToolkitKeys.releaseEnabledUserID) != nil {
                UserDefaults.standard.removeObject(forKey: DevToolkitKeys.releaseEnabledUserID)
            }
            #endif
            syncWindow()
        }
    }

    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored weak var toastCenter: AppToastCenter?

    var isAvailable: Bool { DevToolkitAccess.isAllowed(app?.vicuSession) }
    var isVisible: Bool { isEnabled && isAvailable }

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
        #if DEBUG
        let defaults = UserDefaults.standard
        let enabled = defaults.bool(forKey: DevToolkitKeys.enabled)
        isEnabled = enabled
        let rules = DevToolkitDefaults.load([DevHeaderRule].self, DevToolkitDefaults.headerRules) ?? []
        customEndpoints = DevEndpointRegistry.customs
        headerRules = rules
        lastLoginEmail = defaults.string(forKey: DevToolkitDefaults.lastLoginEmail) ?? ""
        currentEndpoint = DevEndpointRegistry.launchEndpoint
        DevHeaderRules.update(isEnabled: enabled, rules: rules)
        #else
        isEnabled = false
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
        #if !DEBUG
        syncReleaseEnabledState()
        #endif
        DevToolkitWindowController.existing?.applyAppearance(app.appearanceMode)
        syncWindow()
    }

    func handleSessionChange() {
        #if !DEBUG
        syncReleaseEnabledState()
        #endif
        syncWindow()
    }

    private func syncWindow() {
        if isVisible {
            DevToolkitWindowController.shared.refresh()
        } else {
            DevToolkitWindowController.existing?.refresh()
        }
    }

    #if !DEBUG
    private func syncReleaseEnabledState() {
        let storedUserID = UserDefaults.standard.string(forKey: DevToolkitKeys.releaseEnabledUserID)
        guard isAvailable, let userID = app?.vicuSession?.userID else {
            if storedUserID != nil,
               app?.isCredentialBootstrapComplete == true || app?.vicuSession != nil {
                UserDefaults.standard.removeObject(forKey: DevToolkitKeys.releaseEnabledUserID)
            }
            if isEnabled {
                isEnabled = false
            }
            return
        }
        let shouldEnable = storedUserID == userID
        if storedUserID != nil, !shouldEnable {
            UserDefaults.standard.removeObject(forKey: DevToolkitKeys.releaseEnabledUserID)
        }
        if isEnabled != shouldEnable {
            isEnabled = shouldEnable
        }
    }
    #endif

    @discardableResult
    func registerUnlockTap() -> Bool {
        guard isAvailable else { return false }
        defer { syncWindow() }
        if isEnabled {
            toastCenter?.show("开发者工具已开启", systemImage: "hammer")
        } else {
            isEnabled = true
            toastCenter?.show("已开启开发者工具", systemImage: "hammer")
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
