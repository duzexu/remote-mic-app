#if SAYALL_LOCAL_MACOS12
import CryptoKit
import Foundation
import Security

enum MicrophoneInstallation: String {
    case installed, cancelled, busy, existing, duplicate, directory, state, link, write, invalid, restart, failed, timeout

    static func result(code: Int) -> Self {
        switch code {
        case 0: return .installed
        case -128, -60006: return .cancelled
        case 21: return .busy
        case 22: return .existing
        case 23: return .duplicate
        case 24: return .invalid
        case 25: return .restart
        case 26: return .directory
        case 27: return .state
        case 28: return .link
        case 29: return .write
        default: return .failed
        }
    }
}

enum VirtualMicrophoneInstaller {
    static let destination = "/Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver"

    static func archiveMatches(_ bytes: Data, expected: String) -> Bool {
        !bytes.isEmpty && bytes.count <= 128 * 1024 &&
            SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == expected
    }

    private static func verifiedArchive() -> Data? {
        var current: SecCode?
        var code: SecStaticCode?
        guard Bundle.main.object(forInfoDictionaryKey: "SayAllBuildChannel") as? String == "public",
              let digest = Bundle.main.object(forInfoDictionaryKey: "SayAllDriverSHA256") as? String,
              let url = Bundle.main.url(forResource: "VirtualMicrophone", withExtension: "zip"),
              let bytes = try? Data(contentsOf: url),
              archiveMatches(bytes, expected: digest),
              SecCodeCopySelf([], &current) == errSecSuccess, let current,
              SecCodeCopyStaticCode(current, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess else { return nil }
        return bytes
    }

    // Pass the verified bytes, never a path or executable from the user's writable app.
    // Only a random permit identifier and base64 data enter the fixed shell command.
    static let bootstrap = #"""
    set -euo pipefail
    umask 077
    stage=$(/usr/bin/mktemp -d /private/var/root/sayall-mic.XXXXXXXX)
    trap '/bin/rm -rf -- "$stage"' EXIT
    print -rn -- "$1" | /usr/bin/base64 -D > "$stage/payload.zip"
    /usr/bin/ditto -x -k --norsrc --noextattr --noqtn --noacl "$stage/payload.zip" "$stage/files"
    /bin/zsh -f "$stage/files/install.zsh" "$2"
    """#

    static let authorization = """
    on run args
        set cmd to "/bin/zsh -f -c " & quoted form of (item 1 of args) & " install " & quoted form of (item 2 of args) & " " & quoted form of (item 3 of args)
        try
            do shell script cmd with administrator privileges
            return 0
        on error errText number errCode
            return errCode
        end try
    end run
    """

    @MainActor
    static func install(isBusy: @escaping @MainActor () -> Bool) async -> MicrophoneInstallation {
        guard let archive = await Task.detached(operation: { verifiedArchive() }).value else { return .invalid }
        guard !Task.isCancelled, !isBusy() else { return .busy }
        let permit = UUID().uuidString
        let path = "/private/tmp/sayall-mic-" + permit
        guard mkdir(path, 0o700) == 0 else { return .failed }
        defer { rmdir(path) }
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", authorization, bootstrap, archive.base64EncodedString(), permit]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return .failed }
        let started = ProcessInfo.processInfo.systemUptime
        var revoked = false
        while process.isRunning {
            if Task.isCancelled || ProcessInfo.processInfo.systemUptime - started > 120 {
                process.terminate()
                return Task.isCancelled ? .cancelled : .timeout
            }
            if !revoked {
                if isBusy() || utimes(path, nil) != 0 {
                    revoked = true
                    rmdir(path)
                }
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        guard process.terminationStatus == 0,
              let data = try? output.fileHandleForReading.readToEnd(),
              let text = String(data: data, encoding: .utf8),
              let code = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return .failed }
        return MicrophoneInstallation.result(code: code)
    }
}
#endif
