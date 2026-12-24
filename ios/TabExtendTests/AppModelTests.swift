import Testing

@testable import TabExtend

private let link = "tabextend://pair?host=10.0.0.9&port=47420&fp=" + String(repeating: "ab", count: 32)
    + "&token=" + String(repeating: "01", count: 16)

@MainActor
@Suite struct AppModelTests {
    @Test func aLinkFromOutsideWaitsForTheUsersYes() {
        let model = AppModel()
        model.open(link: link, fromOutside: true)
        #expect(model.linkToConfirm != nil)
        #expect(!model.isPairing)
        model.cancelLink()
        #expect(model.linkToConfirm == nil && !model.isPairing)
    }

    @Test func aLinkDoesNotInterruptThePicture() {
        let model = AppModel()
        model.screen = .streaming
        model.open(link: link, fromOutside: true)
        #expect(model.screen == .streaming)
        model.cancelLink()
        #expect(model.screen == .streaming)
    }
}
