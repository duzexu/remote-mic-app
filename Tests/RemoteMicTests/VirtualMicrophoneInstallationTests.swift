#if SAYALL_LOCAL_MACOS12
import Foundation
import Testing
@testable import RemoteMic

@MainActor
struct VirtualMicrophoneInstallationTests {
    private let mic = AudioDeviceInfo(id: 1, uid: VirtualMicrophonePolicy.deviceUID, name: "SayAll")
    private let other = AudioDeviceInfo(id: 2, uid: "other", name: "SayAll")

    @Test func recognizesBothDirectionsByUIDAndPreservesAlternatives() {
        let legacy = AudioDeviceInfo(id: 3, uid: mic.uid, name: "MiRemoteV 2ch")
        let alternative = AudioDeviceInfo(id: 4, uid: "BlackHole2ch_UID", name: "BlackHole 2ch")
        #expect(MicrophoneAvailability.check(inputs: [mic], outputs: [legacy], filePresent: true) == .ready)
        #expect(MicrophoneAvailability.check(inputs: [], outputs: [mic], filePresent: false) == .existing)
        #expect(MicrophoneAvailability.check(inputs: [mic], outputs: [], filePresent: false) == .existing)
        #expect(MicrophoneAvailability.check(inputs: [], outputs: [], filePresent: true) == .existing)
        #expect(MicrophoneAvailability.check(inputs: [], outputs: [], filePresent: false) == .unknown)
        #expect(MicrophoneAvailability.check(inputs: [other], outputs: [other], filePresent: false) == .missing)
        #expect(MicrophoneAvailability.check(inputs: [], outputs: [alternative], filePresent: false) == .alternative)
    }

    @Test func validatesPayloadAndAuthorizationBoundaries() {
        let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        #expect(VirtualMicrophoneInstaller.archiveMatches(Data("abc".utf8), expected: digest))
        #expect(!VirtualMicrophoneInstaller.archiveMatches(Data("abd".utf8), expected: digest))
        #expect(!VirtualMicrophoneInstaller.archiveMatches(Data(), expected: ""))
        #expect(MicrophoneInstallation.result(code: -128) == .cancelled)
        #expect(MicrophoneInstallation.result(code: -60006) == .cancelled)
        #expect(MicrophoneInstallation.result(code: 22) == .existing)
        #expect(MicrophoneInstallation.result(code: 23) == .duplicate)
        #expect(MicrophoneInstallation.result(code: 24) == .invalid)
        #expect(MicrophoneInstallation.result(code: 25) == .restart)
        #expect(MicrophoneInstallation.result(code: 26) == .directory)
        #expect(MicrophoneInstallation.result(code: 27) == .state)
        #expect(MicrophoneInstallation.result(code: 28) == .link)
        #expect(MicrophoneInstallation.result(code: 29) == .write)
        #expect(MicrophoneInstallation.result(code: 1) == .failed)
    }

    @MainActor private final class Scenario {
        var states: [MicrophoneAvailability] = [.missing]
        var confirmations = 0, installations = 0, waits = 0, refreshes = 0
        var accepted = true, busy = false, busyAfterConfirmation = false
        var response = MicrophoneInstallation.installed
        var events: [String] = []

        func run(automatic: Bool = true, deferred: Bool = false) async -> VirtualMicrophoneSetup.Result {
            await VirtualMicrophoneSetup.run(
                automatic: automatic, deferred: deferred,
                probe: { self.states.count > 1 ? self.states.removeFirst() : self.states[0] },
                busy: { self.busy },
                confirm: {
                    self.confirmations += 1
                    self.busy = self.busyAfterConfirmation
                    return self.accepted
                },
                install: { self.installations += 1; return self.response },
                refresh: { self.refreshes += 1 },
                pause: { self.waits += 1 },
                log: { self.events.append($0) }
            )
        }
    }

    @Test func silentLaunchAndDuplicateProtection() async {
        for state in [MicrophoneAvailability.ready, .existing, .alternative, .unknown, .missing] {
            let scenario = Scenario()
            scenario.states = [state]
            let outcome = await scenario.run(deferred: state == .missing)
            #expect(outcome == .skipped)
            #expect(scenario.confirmations == 0 && scenario.installations == 0)
        }
        let concurrent = Scenario()
        concurrent.states = [.missing, .existing]
        let outcome = await concurrent.run()
        #expect(outcome == .existing)
        #expect(concurrent.installations == 0)
    }

    @Test func cancellationAndManualRetryWaitForRealEnumeration() async {
        let scenario = Scenario()
        scenario.accepted = false
        let cancelled = await scenario.run()
        #expect(cancelled == .cancelled)
        #expect(scenario.installations == 0)
        scenario.accepted = true
        scenario.states = [.missing, .missing, .existing, .unknown, .ready]
        let result = await scenario.run(automatic: false, deferred: true)
        #expect(result == .ready)
        #expect(scenario.installations == 1 && scenario.refreshes == 1 && scenario.waits == 2)
        #expect(scenario.events.filter { $0.contains("phase=enumerated") }.count == 1)
        #expect(!scenario.events.joined().contains(mic.uid))
    }

    @Test func failedAuthorizationPathDoesNotSuppressRelaunch() async throws {
        let name = "SayAllTests.Microphone.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "SayAllLocalMicrophoneInstallationDeferred")
        #expect(VirtualMicrophoneSetup.lastResult(in: defaults) == nil)
        let scenario = Scenario()
        scenario.response = .directory
        let failure = await scenario.run(deferred: VirtualMicrophoneSetup.lastResult(in: defaults) == .cancelled)
        #expect(failure == .directory)
        VirtualMicrophoneSetup.record(failure, in: defaults)
        scenario.response = .installed
        scenario.states = [.missing, .missing, .ready]
        let retry = await scenario.run(deferred: VirtualMicrophoneSetup.lastResult(in: defaults) == .cancelled)
        #expect(retry == .ready)
        #expect(scenario.confirmations == 2 && scenario.installations == 2)
        VirtualMicrophoneSetup.record(retry, in: defaults)
        #expect(VirtualMicrophoneSetup.lastResult(in: defaults) == .ready)
    }

    @Test func explicitCancellationSurvivesSilentChecksButNotFailedManualRetry() async throws {
        let name = "SayAllTests.Microphone.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let scenario = Scenario()
        scenario.accepted = false
        VirtualMicrophoneSetup.record(await scenario.run(), in: defaults)
        VirtualMicrophoneSetup.record(.skipped, in: defaults)
        #expect(VirtualMicrophoneSetup.lastResult(in: defaults) == .cancelled)
        scenario.accepted = true
        scenario.response = .duplicate
        let retry = await scenario.run(automatic: false, deferred: true)
        VirtualMicrophoneSetup.record(retry, in: defaults)
        #expect(VirtualMicrophoneSetup.lastResult(in: defaults) == .duplicate)
        defaults.set("unexpected value", forKey: "SayAllLocalMicrophoneLastResult")
        #expect(VirtualMicrophoneSetup.lastResult(in: defaults) == nil)
    }

    @Test func audioActivityBlocksAuthorization() async {
        let scenario = Scenario()
        scenario.busyAfterConfirmation = true
        let outcome = await scenario.run()
        #expect(outcome == .busy)
        #expect(scenario.installations == 0)
    }

    @Test func failureAndTimeoutNeverImplySuccess() async {
        for response in [MicrophoneInstallation.failed, .cancelled, .timeout, .invalid, .duplicate, .directory, .link, .state, .write, .busy] {
            let scenario = Scenario()
            scenario.response = response
            let outcome = await scenario.run()
            #expect(outcome.rawValue == response.rawValue)
            #expect(scenario.waits == 0 && scenario.refreshes == 0)
        }
        let scenario = Scenario()
        let result = await scenario.run()
        #expect(result == .restart)
        #expect(scenario.waits == 20 && scenario.refreshes == 1)
        #expect(scenario.events.last == "phase=enumeration result=timeout")
    }
}
#endif
