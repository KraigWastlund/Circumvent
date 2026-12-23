import KraigFeedback
import XCTest
@testable import Circumvent

final class FeedbackStatusTextTests: XCTestCase {
    /// The two failures from issue #33: functions code 5 (not deployed) and 16 (App Check).
    func testNotFoundAndUnauthenticatedGetPlainMessages() {
        let notFound = FeedbackFailureDetail.classify(NSError(domain: FeedbackFailureDetail.functionsDomain, code: 5)).error
        let unauthenticated = FeedbackFailureDetail.classify(NSError(domain: FeedbackFailureDetail.functionsDomain, code: 16)).error
        XCTAssertTrue(ChatterificFeedback.statusText(.failed(notFound)).contains("couldn't reach the feedback service"))
        XCTAssertTrue(ChatterificFeedback.statusText(.failed(unauthenticated)).contains("couldn't confirm this copy of the app"))
    }

    func testEveryFailedSendSaysNotSentAndThatTheMessageIsKept() {
        let errors: [FeedbackError] = [.rateLimited(until: .now), .notConfigured, .unavailable, .appCheck, .invalid, .rejected]
        for error in errors {
            let text = ChatterificFeedback.statusText(.failed(error))
            XCTAssertTrue(text.hasPrefix("Not sent."), "\(error)")
            XCTAssertTrue(text.contains("Your message is still here"), "\(error)")
        }
    }

    func testOtherStatusesKeepTheKitText() {
        for status in [FeedbackFormStatus.idle, .sending, .sent] {
            XCTAssertEqual(ChatterificFeedback.statusText(status), FeedbackFormStatus.plainText(status))
        }
    }
}
