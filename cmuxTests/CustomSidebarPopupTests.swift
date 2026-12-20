import Foundation
import Testing

#if canImport(cmux_DEV)
@testable import cmux_DEV
#elseif canImport(cmux)
@testable import cmux
#endif

@Suite("Custom sidebar pop-up requests")
struct CustomSidebarPopupTests {
    private let files = ["cockpit": URL(fileURLWithPath: "/tmp/sidebars/cockpit.js")]
    private func lookup(_ name: String) -> URL? { files[name] }

    @Test("A show request names an existing sidebar and gets a clamped size")
    func showClampsSize() throws {
        let request = try CustomSidebarPopupRequest.parse(
            params: ["name": " cockpit ", "width": 50, "height": "9000"],
            fileURL: lookup
        ).get()
        #expect(request.name == "cockpit")
        #expect(request.fileURL == files["cockpit"])
        #expect(request.size == CGSize(
            width: CustomSidebarPopupRequest.sizeRange.lowerBound,
            height: CustomSidebarPopupRequest.sizeRange.upperBound
        ))
    }

    @Test("Without a size the pop-up uses the default")
    func defaultSize() throws {
        let request = try CustomSidebarPopupRequest.parse(params: ["name": "cockpit"], fileURL: lookup).get()
        #expect(request.size == CustomSidebarPopupRequest.defaultSize)
    }

    @Test("A missing name or sidebar file is rejected", arguments: [
        [:] as [String: Any],
        ["name": "   "],
        ["name": "nope"],
    ])
    func rejects(_ params: [String: Any]) {
        guard case .failure = CustomSidebarPopupRequest.parse(params: params, fileURL: lookup) else {
            Issue.record("accepted \(params)")
            return
        }
    }

    @Test("Show and hide travel as one notification; hide carries no request")
    func notificationRoundTrip() throws {
        let request = try CustomSidebarPopupRequest.parse(params: ["name": "cockpit"], fileURL: lookup).get()
        let shown = CustomSidebarPopupRequest.notification(for: request)
        #expect(shown.name == CustomSidebarPopupRequest.notificationName)
        #expect(CustomSidebarPopupRequest.request(from: shown) == request)
        #expect(CustomSidebarPopupRequest.request(from: CustomSidebarPopupRequest.notification(for: nil)) == nil)
    }
}
