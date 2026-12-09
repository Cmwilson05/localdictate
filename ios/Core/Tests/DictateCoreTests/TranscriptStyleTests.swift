import XCTest
@testable import DictateCore

final class TranscriptStyleTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "TranscriptStyleTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testDefaultIsClean() {
        XCTAssertEqual(TranscriptStyle.load(from: defaults), .clean)
    }

    func testSaveAndLoad() {
        TranscriptStyle.verbatim.save(to: defaults)
        XCTAssertEqual(TranscriptStyle.load(from: defaults), .verbatim)
        TranscriptStyle.clean.save(to: defaults)
        XCTAssertEqual(TranscriptStyle.load(from: defaults), .clean)
    }

    func testUnknownValueFallsBackToClean() {
        defaults.set("loud", forKey: TranscriptStyle.defaultsKey)
        XCTAssertEqual(TranscriptStyle.load(from: defaults), .clean)
    }

    func testKeyIsNotTheOldMacKey() {
        XCTAssertNotEqual(TranscriptStyle.defaultsKey, "mode")
    }
}
