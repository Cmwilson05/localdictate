import XCTest
@testable import DictateCore

final class SilenceTests: XCTestCase {
    func testPeakGate() {
        XCTAssertTrue(Silence.isEffectivelySilent([Float](repeating: 0.0005, count: 1000)[...]))
        XCTAssertFalse(Silence.isEffectivelySilent(([Float](repeating: 0, count: 999) + [0.01])[...]))
        XCTAssertTrue(Silence.isEffectivelySilent([Float]()[...]))
    }

    func testQuietestWindowFindsTheGap() {
        var s = tone(seconds: 10)
        let gap = 80_000..<(80_000 + 3_200)  // 5.0 s to 5.2 s
        for i in gap { s[i] = 0 }
        let start = Silence.quietestWindowStart(in: s, range: 0..<s.count)!
        XCTAssertGreaterThanOrEqual(start, gap.lowerBound)
        XCTAssertLessThanOrEqual(start, gap.upperBound - Silence.windowSamples)
    }

    func testRangeTooSmallReturnsNil() {
        XCTAssertNil(Silence.quietestWindowStart(in: [Float](repeating: 0, count: 5000), range: 0..<1000))
    }
}
