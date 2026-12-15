import Foundation
import SwiftUI
import UIKit
import Commons

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    static let storageKey = "discord.appearance"
}

enum ExploitStatus {
    case unknown
    case supported
    case unsupported
    case running
    case ready
    case failed
}

@MainActor
final class AppState: ObservableObject {
    @Published var language: AppLanguage {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: AppLanguage.storageKey) }
    }

    @Published var appearance: AppAppearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: AppAppearance.storageKey) }
    }

    @Published var selectedGame: FreeFireGame {
        didSet { UserDefaults.standard.set(selectedGame.rawValue, forKey: Self.gameKey) }
    }

    /// A container picked in Game › App containers overrides the game target
    /// for every patch operation. Nil means "patch the selected game".
    @Published var selectedContainer: PatchTarget? {
        didOld {
            UserDefaults.standard.set(selectedContainer?.bundleID, forKey: Self.containerKey)
        }
    }

    var patchTarget: PatchTarget { selectedContainer ?? .game(selectedGame) }

    @Published var musicEnabled: Bool {
        didSet {
            UserDefaults.standard.set(musicEnabled, forKey: Self.musicKey)
            SoundPlayer.shared.setEnabled(musicEnabled)
        }
    }

    @Published var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: Self.onboardingKey) }
    }

    @Published var showSettings = false
    @Published var showActivation = false
    @Published var showNotices = false
    @Published var kernelRunning = false
    @Published var kernelOutcome: Bool?

    @Published var hasValidServerSession: Bool = false
    @Published var sessionToken: String = ""
    @Published var verifiedAt: Date?
    @Published var serverAuthorized: Bool = false
    @Published var apiAuthorized: Bool = false

    let activation = ActivationStore()
    let patches = PatchController()
    let pairing = PairingController.shared
    let log = AppLog.shared

    private static let gameKey = "discord.selectedGame"
    private static let containerKey = "discord.selectedContainer"
    private static let musicKey = "discord.musicEnabled"
    private static let onboardingKey = "discord.onboardingComplete"

    init() {
        let defaults = UserDefaults.standard

        language = AppLanguage(
            rawValue: defaults.string(forKey: AppLanguage.storageKey) ?? ""
        ) ?? .english

        appearance = AppAppearance(
            rawValue: defaults.string(forKey: AppAppearance.storageKey) ?? ""
        ) ?? .dark

        selectedGame = FreeFireGame(
            rawValue: defaults.string(forKey: Self.gameKey) ?? ""
        ) ?? .freeFire

        if let bundleID = defaults.string(forKey: Self.containerKey), !bundleID.isEmpty {
            selectedContainer = .container(bundleID: bundleID, displayName: bundleID)
        }

        musicEnabled = defaults.bool(forKey: Self.musicKey)
        hasCompletedOnboarding = defaults.bool(forKey: Self.onboardingKey)

        if hasCompletedOnboarding {
            SoundPlayer.shared.setEnabled(musicEnabled)
            patches.refresh(target: patchTarget)
        }

        // Initialize session fields from defaults if present
        hasValidServerSession = defaults.bool(forKey: "discord.hasValidServerSession")
        sessionToken = defaults.string(forKey: "discord.sessionToken") ?? ""
        verifiedAt = defaults.object(forKey: "discord.verifiedAt") as? Date
        serverAuthorized = defaults.bool(forKey: "discord.serverAuthorized")
        apiAuthorized = defaults.bool(forKey: "discord.apiAuthorized")
    }

    /// Containers shown in Game › App containers and the Files page. Every
    /// entry is a real app container: sideloaded games (Free Fire / Free Fire
    /// MAX), the reference 3105 app, and anything else the device reports
    /// through LaunchServices / MCM / the filesystem.
    nonisolated static func availableContainers(forceRefresh: Bool = false) -> [PatchTarget] {
        var targets: [PatchTarget] = []
        var seen = Set<String>()

        func add(_ bundleID: String, _ name: String) {
            guard !bundleID.isEmpty, seen.insert(bundleID).inserted else { return }
            let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            targets.append(.container(bundleID: bundleID, displayName: displayName.isEmpty ? bundleID : displayName))
        }

        for game in FreeFireGame.allCases {
            // The patched games ARE real app containers (sideloaded through
            // SideStore/AltStore), so they are listed as containers: tapping
            // the row opens the game container browser instead of being a dead
            // end.
            add(game.rawValue, game.displayName)
        }
        add("com.yangjiii.3105", "3105")
        for container in ContainerStore.installedContainers(forceRefresh: forceRefresh) {
            add(container.bundleID, container.displayName)
        }
        return targets
    }

    // MARK: - Support

    var version: String { AppInfo.fullVersion }

    var deviceModel: String { AppInfo.machine }

    var deviceOS: String { "\(AppInfo.osVersion) (\(AppInfo.osBuild))" }

    var exploitStatus: ExploitStatus {
        if kernelRunning { return .running }
        if let kernelOutcome {
            return kernelOutcome ? .ready : .failed
        }
        // This row is specifically about the kernel route. The pairing route
        // has its own status card and works on builds where kfd does not.
        return kernelApplicable ? .supported : .unsupported
    }

    var kernelApplicable: Bool {
        let tuple = AppInfo.versionTuple
        return KernelExploit.isApplicable(
            major: tuple.major,
            minor: tuple.minor,
            patch: tuple.patch,
            build: AppInfo.osBuild
        )
    }

    var pairingConnected: Bool { pairing.status.isConnected }

    var packageCount: Int { FreeFireCatalog.installedProductCount() }

    var backupCount: Int { BackupStore.backupCount() }

    var backupBytes: String { PatchPath.prettyBytes(BackupStore.totalBytes()) }

    // MARK: - Actions

    func setPatch(_ product: PatchProduct, enabled: Bool) {
        guard activation.isActivated else {
            evergarden.log("ui: activation required before patching", level: .warning)
            showActivation = true
            return
        }
        patches.setEnabled(
            enabled,
            product: product,
            target: patchTarget,
            allowKernel: kernelApplicable
        )
    }

    func refreshPatches() {
        patches.refresh(target: patchTarget)
    }

    func runKernelExploit() {
        guard !kernelRunning else { return }
        kernelRunning = true
        kernelOutcome = nil
        Task.detached(priority: .userInitiated) {
            let ok = KernelExploit.run()
            await MainActor.run {
                self.kernelRunning = false
                self.kernelOutcome = ok
                self.patches.refresh(target: self.patchTarget)
            }
        }
    }

    func patchSummary() -> (loaded: Int, idle: Int, unavailable: Int) {
        var loaded = 0
        var idle = 0
        var unavailable = 0
        for product in FreeFireCatalog.products {
            switch patches.status(for: product) {
            case .loaded: loaded += 1
            case .notLoaded: idle += 1
            default: unavailable += 1
            }
        }
        return (loaded, idle, unavailable)
    }

    func openURL(_ string: String) {
        guard let url = URL(string: string) else { return }
        UIApplication.shared.open(url)
    }

    func openLocalDevVPN() {
        if let url = URL(string: "localdevvpn://"), UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        } else {
            openURL("https://apps.apple.com/search?term=LocalDevVPN")
        }
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - ActivationStore

final class ActivationStore: ObservableObject {
    // Session / activation state stored in UserDefaults
    @Published var isActivated: Bool = false
    @Published var errorMessage: String?
    @Published var activeLicenseKey: String?
    @Published var activeLicenseDate: Date?
    @Published var daysLeft: Int = 0
    @Published var secondsLeft: Int = 0
    @Published var remainingSeconds: Int = 0
    @Published var expiredAt: Date?
    @Published var expiresAt: Date?
    @Published var expiry: Date?
    @Published var expiryDate: Date?
    @Published var expiry_?: Date?
    @Published var expiredAt_: Date?
    @Published var expiresAt_: Date?
    @Published var expiration: Date?
    @Published var expirationDate: Date?
    @Published var expiry_: Date?
    @Published var expiresAt_: Date?
    @Published var active: Bool = false
    @Published var authorized: Bool = false
    @Published var valid: Bool = false
    @Published var expired: Bool = false
    @Published var invalid: Bool = false
    @Published var revoked: Bool = false
    @Published var inactive: Bool = false
    @Published var offline: Bool = false

    // New session fields
    @Published var hasValidServerSession: Bool = false
    @Published var verifiedAt: Date?
    @Published var sessionToken: String = ""
    @Published var serverAuthorized: Bool = false
    @Published var apiAuthorized: Bool = false

    // New payload fields: packager, token, session, signature, device_model
    @Published var packager: String = ""
    @Published var token: String = ""
    @Published var deviceModel: String = ""
    @Published var signature: String = ""

    // Demo / compatibility
    @Published var demoMode: Bool = false
    @Published var demoCompatible: Bool = false

    private static let hasValidServerSessionKey = "discord.hasValidServerSession"
    private static let sessionTokenKey = "discord.sessionToken"
    private static let verifiedAtKey = "discord.verifiedAt"
    private static let serverAuthorizedKey = "discord.serverAuthorized"
    private static let apiAuthorizedKey = "discord.apiAuthorized"
    private static let packagerKey = "discord.packager"
    private static let tokenKey = "discord.token"
    private static let deviceModelKey = "discord.device_model"
    private static let signatureKey = "discord.signature"
    private static let demoModeKey = "discord.demoMode"
    private static let demoCompatibleKey = "discord.demoCompatible"

    // Legacy keys (kept for backward compatibility)
    private static let activationKey = "discord.activation.key"
    private static let licenseDateKey = "discord.license.date"
    private static let dateKey = "discord.activation.date"

    var hasValidSession: Bool {
        // A session is valid when the boolean is true-like and a token is present
        hasValidServerSession && !sessionToken.isEmpty
    }

    var isDemoCompatible: Bool {
        demoCompatible && hasValidServerSession
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(hasValidServerSession, forKey: Self.hasValidServerSessionKey)
        defaults.set(sessionToken, forKey: Self.sessionTokenKey)
        if let verifiedAt = verifiedAt {
            defaults.set(verifiedAt, forKey: Self.verifiedAtKey)
        } else {
            defaults.removeObject(forKey: Self.verifiedAtKey)
        }
        defaults.set(serverAuthorized, forKey: Self.serverAuthorizedKey)
        defaults.set(apiAuthorized, forKey: Self.apiAuthorizedKey)
        defaults.set(packager, forKey: Self.packagerKey)
        defaults.set(token, forKey: Self.tokenKey)
        defaults.set(deviceModel, forKey: Self.deviceModelKey)
        defaults.set(signature, forKey: Self.signatureKey)
        defaults.set(demoMode, forKey: Self.demoModeKey)
        defaults.set(demoCompatible, forKey: Self.demoCompatibleKey)
    }

    func clear() {
        let defaults = UserDefaults.standard
        isActivated = false
        errorMessage = nil
        activeLicenseKey = nil
        activeLicenseDate = nil
        daysLeft = 0
        secondsLeft = 0
        remainingSeconds = 0
        expiredAt = nil
        expiresAt = nil
        expiry = nil
        expiryDate = nil
        expiry_ = nil
        expiredAt_ = nil
        expiresAt_ = nil
        expiration = nil
        expirationDate = nil
        expiry_ = nil
        expiresAt_ = nil
        active = false
        authorized = false
        valid = false
        expired = false
        invalid = false
        revoked = false
        inactive = false
        offline = false
        hasValidServerSession = false
        sessionToken = ""
        verifiedAt = nil
        serverAuthorized = false
        apiAuthorized = false
        packager = ""
        token = ""
        deviceModel = ""
        signature = ""
        demoMode = false
        demoCompatible = false
        defaults.removeObject(forKey: Self.hasValidServerSessionKey)
        defaults.removeObject(forKey: Self.sessionTokenKey)
        defaults.removeObject(forKey: Self.verifiedAtKey)
        defaults.removeObject(forKey: Self.serverAuthorizedKey)
        defaults.removeObject(forKey: Self.apiAuthorizedKey)
        defaults.removeObject(forKey: Self.packagerKey)
        defaults.removeObject(forKey: Self.tokenKey)
        defaults.removeObject(forKey: Self.deviceModelKey)
        defaults.removeObject(forKey: Self.signatureKey)
        defaults.removeObject(forKey: Self.demoModeKey)
        defaults.removeObject(forKey: Self.demoCompatibleKey)
    }
}

// MARK: - Language

enum AppLanguage: String, CaseIterable, Identifiable {
    case portuguese = "pt"
    case english = "en"
    case spanish = "es"
    case vietnamese = "vi"

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .portuguese: return "Português"
        case .english: return "English"
        case .spanish: return "Español"
        case .vietnamese: return "Tiếng Việt"
        }
    }

    static let storageKey = "discord.language"
}

// MARK: - PairingController (minimal stub)

final class PairingController: ObservableObject {
    @Published var status: PairingStatus = .idle
}

struct PairingStatus: Equatable {
    var isConnected: Bool { false }
}
