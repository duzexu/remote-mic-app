#if SAYALL_LOCAL_MACOS12
import AppKit

enum MicrophoneAvailability: String {
    case ready, existing, alternative, missing, unknown, link, directory

    static func check(inputs: [AudioDeviceInfo], outputs: [AudioDeviceInfo], filePresent: Bool) -> Self {
        let input = inputs.contains { $0.uid == VirtualMicrophonePolicy.deviceUID }
        let output = outputs.contains { $0.uid == VirtualMicrophonePolicy.deviceUID }
        if input && output { return .ready }
        if filePresent || input || output { return .existing }
        if outputs.isEmpty { return .unknown }
        if VoiceOutputDevicePolicy.hasCompatibleDevice(in: outputs) { return .alternative }
        return .missing
    }

    static func current() async -> Self {
        await Task.detached { () -> MicrophoneAvailability in
            var info = stat()
            let found = lstat(VirtualMicrophoneInstaller.destination, &info) == 0
            if found && (info.st_mode & S_IFMT) == S_IFLNK { return .link }
            if !found && errno != ENOENT { return .directory }
            return check(
                inputs: CoreAudioDeviceCatalog.inputDevices(),
                outputs: CoreAudioDeviceCatalog.outputDevices(),
                filePresent: found
            )
        }.value
    }
}

@MainActor
final class VirtualMicrophoneSetup {
    enum Result: String {
        case ready, existing, skipped, cancelled, busy, invalid, restart, failed, timeout, unknown
        case duplicate, directory, state, link, write
    }

    private var operation = 0
    private var task: Task<Void, Never>?
    private var checkedLaunch = false

    // Earlier builds set the old deferred bit before the user even responded.
    // Only a recorded cancellation can suppress an automatic retry.
    private static let lastResultKey = "SayAllLocalMicrophoneLastResult"

    static func lastResult(in defaults: UserDefaults = .standard) -> Result? {
        defaults.string(forKey: lastResultKey).flatMap(Result.init(rawValue:))
    }

    static func record(_ result: Result, in defaults: UserDefaults = .standard) {
        guard result != .skipped else { return }
        defaults.set(result.rawValue, forKey: lastResultKey)
    }

    private let model: BridgeAppModel
    private let localization: LocalizationStore
    private weak var window: NSWindow?

    init(model: BridgeAppModel, localization: LocalizationStore) {
        self.model = model
        self.localization = localization
    }

    func cancel() {
        task?.cancel()
    }

    func request(in window: NSWindow, automatic: Bool) {
        guard task == nil, !automatic || !checkedLaunch else { return }
        checkedLaunch = true
        self.window = window
        operation += 1
        let id = operation
        task = Task {
            defer { task = nil }
            let start = ProcessInfo.processInfo.systemUptime
            let log: (String) -> Void = { fields in
                AppLogger.shared.write("MIC INSTALL operation_id=\(id) " + fields)
            }
            log("phase=request source=\(automatic ? "launch" : "menu")")
            let result = await Self.run(
                automatic: automatic,
                deferred: Self.lastResult() == .cancelled,
                probe: MicrophoneAvailability.current,
                busy: { self.model.microphoneInstallationBusy },
                confirm: { await self.confirm() },
                install: { await VirtualMicrophoneInstaller.install { self.model.microphoneInstallationBusy } },
                refresh: { self.model.refreshAudioDevices() },
                pause: { try? await Task.sleep(nanoseconds: 500_000_000) },
                log: log
            )
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
            log("phase=completed terminal_result=\(result.rawValue) elapsed_ms=\(elapsed)")
            if !Task.isCancelled { Self.record(result) }
            guard !Task.isCancelled, result != .skipped, result != .cancelled,
                  window.isVisible, window.attachedSheet == nil else { return }
            let alert = NSAlert()
            alert.messageText = localization.text("mic.install.title")
            alert.informativeText = localization.text("mic.install." + result.rawValue)
            alert.addButton(withTitle: localization.text("common.action.ok"))
            _ = await alert.beginSheetModal(for: window)
        }
    }

    private func confirm() async -> Bool? {
        guard let window, window.isVisible, window.attachedSheet == nil else { return nil }
        let alert = NSAlert()
        alert.messageText = localization.text("mic.install.title")
        alert.informativeText = localization.text("mic.install.prompt")
        alert.addButton(withTitle: localization.text("mic.install.action"))
        alert.addButton(withTitle: localization.text("common.action.cancel")).keyEquivalent = "\u{1b}"
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    static func run(
        automatic: Bool, deferred: Bool,
        probe: () async -> MicrophoneAvailability, busy: () -> Bool,
        confirm: () async -> Bool?, install: () async -> MicrophoneInstallation,
        refresh: () -> Void, pause: () async -> Void, log: (String) -> Void
    ) async -> Result {
        let initial = await probe()
        log("phase=check state=\(initial.rawValue) deferred=\(deferred)")
        if Task.isCancelled { return .cancelled }
        if automatic {
            if initial == .ready { return .skipped }
            if deferred || busy() || initial != .missing { return .skipped }
        }
        switch initial {
        case .link: return .link
        case .directory: return .directory
        case .ready: refresh(); return .ready
        case .existing: return .existing
        case .unknown: return .unknown
        case .missing, .alternative: break
        }
        guard !busy() else { return .busy }
        log("phase=confirmation")
        guard let accepted = await confirm(), !Task.isCancelled else { return .skipped }
        guard accepted else { return .cancelled }
        let current = await probe()
        log("phase=recheck state=\(current.rawValue)")
        switch current {
        case .link: return .link
        case .directory: return .directory
        case .ready: refresh(); return .ready
        case .existing: return .existing
        case .unknown: return .unknown
        case .missing, .alternative: break
        }
        guard !busy(), !Task.isCancelled else { return .busy }
        log("phase=authorization timeout_ms=120000")
        let response = await install()
        log("phase=installer result=\(response.rawValue)")
        switch response {
        case .installed, .restart, .existing: break
        case .duplicate: return .duplicate
        case .directory: return .directory
        case .state: return .state
        case .link: return .link
        case .write: return .write
        case .busy: return .busy
        case .invalid: return .invalid
        case .cancelled: return .cancelled
        case .failed: return .failed
        case .timeout: return .timeout
        }
        log("phase=waiting_for_core_audio attempts=20")
        for _ in 0..<20 {
            if Task.isCancelled { return .cancelled }
            if await probe() == .ready {
                refresh()
                log("phase=enumerated input=true output=true refresh=requested")
                return .ready
            }
            await pause()
        }
        refresh()
        log("phase=enumeration result=timeout")
        return .restart
    }
}
#endif
