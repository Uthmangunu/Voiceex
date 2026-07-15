import XCTest
@testable import Musa

final class MusaSafetyPolicyTests: XCTestCase {
    func testNeverTypesWhenTargetDisappears() {
        XCTAssertEqual(MusaSafetyPolicy.insertionDecision(targetExists: false, targetIsActive: false, attemptsRemaining: 20), .fail)
    }

    func testNeverTypesAfterActivationTimeout() {
        XCTAssertEqual(MusaSafetyPolicy.insertionDecision(targetExists: true, targetIsActive: false, attemptsRemaining: 0), .fail)
    }

    func testWaitsForInactiveTargetAndTypesOnlyWhenActive() {
        XCTAssertEqual(MusaSafetyPolicy.insertionDecision(targetExists: true, targetIsActive: false, attemptsRemaining: 10), .wait)
        XCTAssertEqual(MusaSafetyPolicy.insertionDecision(targetExists: true, targetIsActive: true, attemptsRemaining: 10), .type)
    }

    func testMinorCorrectionIsAcceptedButRewriteIsRejected() {
        XCTAssertTrue(MusaSafetyPolicy.preservesSpeakerWords(original: "Send the invoice to Tinubu tomorrow", edited: "Send the invoices to Tinubu tomorrow."))
        XCTAssertFalse(MusaSafetyPolicy.preservesSpeakerWords(original: "Send the invoice to Tinubu tomorrow", edited: "Please distribute the financial document promptly."))
    }

    func testWorkModeExplicitlyForbidsProfessionalizingVocabulary() {
        XCTAssertTrue(MusaSafetyPolicy.modeGuidance(.work).contains("Do not professionalize"))
    }
}

