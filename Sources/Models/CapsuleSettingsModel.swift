import Foundation
import Combine

/// This preference belongs to the app, not to macOS Screen Recording permission.
enum CapsuleCapture {
    static let key = "capsule.allowCapture.v1"
    static func load(from defaults:UserDefaults) -> Bool { defaults.bool(forKey:key) }
    static func save(_ enabled:Bool, to defaults:UserDefaults) { defaults.set(enabled,forKey:key) }
}

/// Only explicit monitoring choices persist. System grants, routes,
/// drafts and task contents are deliberately absent from this record.
struct CapsuleWatchOptions: Codable, Equatable {
    let history: Bool
    let grok: Bool
    let forms: Bool

    private static let key = "capsule.monitoring.v1"
    static let off = Self(history:false,grok:false,forms:false)

    static func load(from defaults:UserDefaults) -> Self {
        guard let data = defaults.data(forKey:key),
              let value = try? JSONDecoder().decode(Self.self,from:data),
              !value.forms || value.grok else { return .off }
        return value
    }

    func save(to defaults:UserDefaults) {
        if let encoded = try? JSONEncoder().encode(self) { defaults.set(encoded,forKey:Self.key) }
    }
}

/// 任務膠囊在偏好設定頁的狀態與動作。
/// 偏好設定（Views）不直接依賴膠囊模組，由 CapsuleController 填入狀態並接上動作。
final class CapsuleSettingsModel: ObservableObject {
    enum Receiver: Equatable { case disabled, ready, offline, occupied }
    enum RemoteStatus: Equatable { case disabled, unconfigured, connecting, waitingForPair, pairedOffline, connected }

    struct Display: Identifiable, Equatable {
        let id: UInt32?
        let name: String
    }
    struct Source: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String
        let ok: Bool
    }
    struct Pending: Identifiable, Equatable {
        let id: String
        let title: String
        let front: Bool
    }
    struct Cue: Identifiable, Equatable {
        let id: String
        let label: String
        var enabled: Bool
    }
    enum Demo: String, CaseIterable, Identifiable {
        case done, single, multi, grok, approval
        var id: String { rawValue }
    }

    @Published var receiver: Receiver = .disabled
    @Published var monitoring = false
    @Published var grokReminders = false
    @Published var grokForms = false
    @Published var grokStatus = ""
    @Published var accessibilityGranted = false
    @Published var remoteCapture = false
    @Published var pinnedDisplay: UInt32? = nil
    @Published var displays: [Display] = []
    @Published var sources: [Source] = []
    @Published var pending: [Pending] = []
    @Published var soundsEnabled = true
    @Published var cues: [Cue] = []
    @Published var volumeLevels: [String] = []
    @Published var volumeLevel = 1
    @Published var receiverCheck: String? = nil
    @Published var checkingReceiver = false
    @Published var channelPath = ""
    @Published var configMessage: String? = nil

    // 手機遠程同步狀態（由 CapsuleRemoteBridge 透過 CapsuleController 填入）
    @Published var remoteEnabled = false
    @Published var remoteRelayURL = ""
    @Published var remoteAdminURL = ""
    @Published var remoteStatus: RemoteStatus = .disabled
    @Published var remotePeerName = ""
    @Published var remoteFingerprint: String?
    var confirmRemotePhone: (String) -> Void = { _ in }
    @Published var remotePairCode: String? = nil
    @Published var remotePairURL: String? = nil
    @Published var remotePairExpiresAt: Date? = nil
    @Published var remoteError: String? = nil
    @Published var remoteAllowLockedReplies = false
    @Published var remoteAllowLockedNativeForms = false
    @Published var remoteAllowCommands = false
    @Published var remoteBusy = false

    var refresh: () -> Void = {}
    // Only navigation to System Settings is user-initiated. Never prompt from a refresh.
    var openAccessibilitySettings: () -> Void = {}
    var windowAlertsPaused: Bool {
        receiver == .ready && monitoring && !accessibilityGranted
    }
    func updateAccessibility(_ granted: Bool) {
        if granted != accessibilityGranted { accessibilityGranted = granted }
    }
    var reconnect: () -> Void = {}
    var checkReceiver: () -> Void = {}
    var setMonitoring: (Bool) -> Void = { _ in }
    var setGrokReminders: (Bool) -> Void = { _ in }
    var setGrokForms: (Bool) -> Void = { _ in }
    var setRemoteCapture: (Bool) -> Void = { _ in }
    var chooseDisplay: (UInt32?) -> Void = { _ in }
    var setSoundsEnabled: (Bool) -> Void = { _ in }
    var setCue: (String, Bool) -> Void = { _, _ in }
    var setVolume: (Int) -> Void = { _ in }
    var preview: (String) -> Void = { _ in }
    var showDemo: (Demo) -> Void = { _ in }
    var focusPending: (String) -> Void = { _ in }
    var showPending: () -> Void = {}
    var generateConfig: () -> Void = {}
    var openGuide: () -> Void = {}
    var setRemoteEnabled: (Bool) -> Void = { _ in }
    var setRemoteAllowLockedReplies: (Bool) -> Void = { _ in }
    var setRemoteAllowLockedNativeForms: (Bool) -> Void = { _ in }
    var setRemoteAllowCommands: (Bool) -> Void = { _ in }
    var startRemotePairing: (String, String) -> Void = { _, _ in }
    var saveRemoteWebPassword: @MainActor (String, String, String, String, @escaping @MainActor @Sendable (String?) -> Void) -> Void = { _, _, _, _, _ in }
    var revokeRemotePairing: () -> Void = {}
}
