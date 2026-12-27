import Foundation
import Testing
@testable import RemoteMic

@Suite("Monterey compatibility boundaries")
struct MontereyCompatibilityTests {
    @Test func focusTimeoutKeepsNanosecondPrecision() {
        #expect(ComposerFocusRequest.Timeout.seconds(10).nanoseconds == 10_000_000_000)
        #expect(ComposerFocusRequest.Timeout.milliseconds(50).nanoseconds == 50_000_000)
    }

    @Test func formalDeploymentTargetsRemainSeparateFromLocalOptIn() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func deployment(_ variant: String, local: Bool, mode: String = "public") throws -> String? {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-fc", """
                source "$ROOT/scripts/release-variant.sh" || exit 1
                print -r -- "$RELEASE_TRIPLE $RELEASE_MIN_SYSTEM_VERSION"
                """]
            process.environment = [
                "ROOT": root.path,
                "RELEASE_VARIANT": variant,
                "SAYALL_PRIVATE_PLATFORM_MODE": mode,
                "SAYALL_LOCAL_MACOS12": local ? "1" : "0",
            ]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        #expect(try deployment("apple-silicon", local: false) == "arm64-apple-macosx14.0 14.0")
        #expect(try deployment("intel", local: false) == "x86_64-apple-macosx13.0 13.0")
        #expect(try deployment("apple-silicon", local: true) == "arm64-apple-macosx12.0 12.0")
        #expect(try deployment("intel", local: true) == "x86_64-apple-macosx12.0 12.0")
        #expect(try deployment("intel", local: true, mode: "required") == nil)
        #expect(try deployment("unknown", local: true) == nil)
    }
}
