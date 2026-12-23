//
//  NotificationExtrasTests.swift
//  boringNotchTests
//

import XCTest

@testable import boringNotch

final class NotificationExtrasTests: XCTestCase {
    func testCodeDisplayGroupsSixDigits() {
        XCTAssertEqual(OTPCodeCopier.display("482910"), "482 910")
        XCTAssertEqual(OTPCodeCopier.display("1234"), "1234")
        XCTAssertEqual(OTPCodeCopier.display("R7K9P2"), "R7K9P2")
    }

    func testNotificationCodeDetection() {
        func note(_ body: String) -> SystemNotification {
            SystemNotification(id: "1", appName: "Messages", bundleID: "com.apple.MobileSMS", title: "Bank", subtitle: nil, body: body, receivedAt: Date())
        }
        XCTAssertEqual(note("Your verification code is 482910").otpCode, "482910")
        XCTAssertNil(note("See you at 9876543210 tomorrow").otpCode)
    }

    func testRippleStylesDifferPerAppAndAreStable() {
        let messages = RippleStyle.forApp("com.apple.MobileSMS")
        let mail = RippleStyle.forApp("com.apple.mail")
        let slack = RippleStyle.forApp("com.tinyspeck.slackmacgap")
        XCTAssertEqual(messages.shape, .rings)
        XCTAssertEqual(mail.shape, .pulse)
        XCTAssertEqual(slack.shape, .wave)
        XCTAssertEqual(RippleStyle.forApp("com.example.unknown"), RippleStyle.forApp("com.example.unknown"))
        let derived = Set((0..<40).map { RippleStyle.forApp("com.vendor.app\($0)").shape.hashValue })
        XCTAssertGreaterThan(derived.count, 1, "unknown apps should not all look the same")
        XCTAssertEqual(RippleStyle.forApp(nil).shape, .rings)
    }
}
