import Foundation
import Testing
#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

@Suite struct TerminalImageUploadInputPolicyTests {
    private let remote = TerminalImageTransferPlan.uploadFiles(
        [URL(fileURLWithPath: "/tmp/shot.png")],
        .workspaceRemote
    )

    @Test func remoteUploadReleasesInputWhenEnabled() {
        #expect(TerminalImageUploadInputPolicy.releasesInput(for: remote, keepsTyping: true))
    }

    @Test func remoteUploadHoldsInputWhenDisabled() {
        #expect(!TerminalImageUploadInputPolicy.releasesInput(for: remote, keepsTyping: false))
    }

    @Test func localPastesKeepTheirOrdering() {
        #expect(!TerminalImageUploadInputPolicy.releasesInput(for: .insertText("/tmp/shot.png"), keepsTyping: true))
        #expect(!TerminalImageUploadInputPolicy.releasesInput(
            for: .insertTextSegments(["a", "b"], interSegmentDelay: 0), keepsTyping: true))
        #expect(!TerminalImageUploadInputPolicy.releasesInput(for: .reject, keepsTyping: true))
    }

    @Test func enabledByDefaultAndSwitchable() throws {
        let defaults = try #require(UserDefaults(suiteName: "TerminalImageUploadInputPolicyTests"))
        defaults.removePersistentDomain(forName: "TerminalImageUploadInputPolicyTests")
        #expect(TerminalImageUploadInputPolicy.keepsTyping(defaults: defaults))
        defaults.set(false, forKey: TerminalImageUploadInputPolicy.defaultsKey)
        #expect(!TerminalImageUploadInputPolicy.keepsTyping(defaults: defaults))
    }
}
