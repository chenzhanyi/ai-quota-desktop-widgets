import Foundation
import Combine

/// 任務膠囊在偏好設定頁的狀態與動作。
/// 偏好設定（Views）不直接依賴膠囊模組，由 CapsuleController 填入狀態並接上動作。
final class CapsuleSettingsModel: ObservableObject {
    enum Receiver: Equatable { case disabled, ready, offline, occupied }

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

    var refresh: () -> Void = {}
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
}
