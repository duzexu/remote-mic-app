import AppKit
import Combine
import Foundation
import ServiceManagement

enum LoginItemRegistrationStatus: Equatable {
    case notRegistered
    case enabled
    case requiresApproval
}

protocol LoginItemControlling: AnyObject {
    var status: LoginItemRegistrationStatus { get }

    func register() throws
    func unregister() throws
    func openLoginItemsSettings()
}

@available(macOS 13.0, *)
private final class SystemLoginItemController: LoginItemControlling {
    private let service = SMAppService.mainApp

    var status: LoginItemRegistrationStatus {
        switch service.status {
        case .enabled:
            .enabled
        case .requiresApproval:
            .requiresApproval
        case .notRegistered, .notFound:
            .notRegistered
        @unknown default:
            .notRegistered
        }
    }

    func register() throws {
        try service.register()
    }

    func unregister() throws {
        try service.unregister()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Monterey users manage login items in System Preferences; never claim registration.
private final class LegacyLoginItemController: LoginItemControlling {
    private enum Failure: Error { case automaticRegistrationUnavailable }
    var status: LoginItemRegistrationStatus { .notRegistered }

    func register() throws {
        AppLogger.shared.write("LOGIN ITEM phase=failed result=unsupported reason=legacy_system")
        openLoginItemsSettings()
        throw Failure.automaticRegistrationUnavailable
    }

    func unregister() throws {
        throw Failure.automaticRegistrationUnavailable
    }

    func openLoginItemsSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preferences.users?startupItemsPref") else { return }
        let opened = NSWorkspace.shared.open(url)
        AppLogger.shared.write("LOGIN ITEM settings phase=completed result=\(opened ? "opened" : "failed")")
    }
}

final class LoginItemService: ObservableObject {
    @Published private(set) var status: LoginItemRegistrationStatus
    @Published private(set) var didFailToUpdate = false

    private let controller: LoginItemControlling

    init(controller: LoginItemControlling? = nil) {
        let resolved: LoginItemControlling
        if let controller {
            resolved = controller
        } else if #available(macOS 13.0, *) {
            resolved = SystemLoginItemController()
        } else {
            resolved = LegacyLoginItemController()
        }
        self.controller = resolved
        status = resolved.status
    }

    var isEnabled: Bool {
        switch status {
        case .enabled, .requiresApproval:
            true
        case .notRegistered:
            false
        }
    }

    var requiresApproval: Bool {
        status == .requiresApproval
    }

    func refresh(clearFailure: Bool = true) {
        status = controller.status
        if clearFailure {
            didFailToUpdate = false
        }
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        didFailToUpdate = false

        do {
            if enabled {
                try controller.register()
            } else {
                try controller.unregister()
            }
        } catch {
            AppLogger.shared.write("LOGIN ITEM update_failed requested_enabled=\(enabled)")
            refresh(clearFailure: false)
            didFailToUpdate = enabled != isEnabled
            return
        }

        refresh(clearFailure: false)
        didFailToUpdate = enabled != isEnabled
        if didFailToUpdate {
            AppLogger.shared.write("LOGIN ITEM status_mismatch requested_enabled=\(enabled)")
        }
    }

    func openLoginItemsSettings() {
        controller.openLoginItemsSettings()
    }
}
