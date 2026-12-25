import CoreGraphics
import Testing

@testable import TabExtendKit

@Suite struct ScreenFitTests {
    @Test func anIPadUsesTheWholeScreen() {
        let insets = pictureInsets(phone: false, top: 32, left: 0, right: 0)
        #expect(insets == PictureInsets())
    }

    @Test func aPhoneInPortraitStaysBelowTheDynamicIsland() {
        #expect(pictureInsets(phone: true, top: 62, left: 0, right: 0) == PictureInsets(top: 62))
    }

    @Test func aPhoneInLandscapeStaysClearOfTheSides() {
        #expect(pictureInsets(phone: true, top: 0, left: 62, right: 62) == PictureInsets(left: 62, right: 62))
    }

    /// The status bar is hidden while streaming and its 20 points come and go
    /// with it: honoring them would resize the picture, restart the session,
    /// show the bar again and never stop.
    @Test func aHomeButtonPhonesStatusBarIsIgnored() {
        #expect(pictureInsets(phone: true, top: 20, left: 0, right: 0) == PictureInsets())
    }

    @Test func aPhoneReportsAFinerScreenThanAnIPad() {
        // 2 pixels per point, streamed at full size.
        #expect(densityDpi(phone: false, scale: 2, streamWidth: 1668, viewPixels: 1668) == 264)
        #expect(densityDpi(phone: true, scale: 3, streamWidth: 1170, viewPixels: 1170) == 459)
        // A smaller stream on the same glass has fewer dots per inch.
        #expect(densityDpi(phone: false, scale: 2, streamWidth: 834, viewPixels: 1668) == 132)
    }

    @Test func aNewShapeNeedsANewStream() {
        let (tall, wide) = (CGSize(width: 1170, height: 2390), CGSize(width: 2250, height: 1170))
        #expect(needsNewStream(size: wide, streamed: tall, pairing: false))
        #expect(!needsNewStream(size: tall, streamed: tall, pairing: false))
    }

    /// The computer holds the first connection while it asks its user to allow
    /// the code, and turns away others. Reconnecting then loses the pairing.
    @Test func aPairingInProgressIsNotInterrupted() {
        let (tall, wide) = (CGSize(width: 1170, height: 2390), CGSize(width: 2250, height: 1170))
        #expect(!needsNewStream(size: wide, streamed: tall, pairing: true))
    }
}
