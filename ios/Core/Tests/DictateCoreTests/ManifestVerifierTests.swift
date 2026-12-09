import XCTest
@testable import DictateCore

final class ManifestVerifierTests: XCTestCase {
    func testKnownDigestAndMismatch() throws {
        let dir = tempDir(); let url = dir.appendingPathComponent("f.txt")
        try "abc".write(to: url, atomically: true, encoding: .utf8)
        let known = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        XCTAssertEqual(try ManifestVerifier.sha256(of: url), known)
        XCTAssertTrue(ManifestVerifier.verify(url, against: ModelFile(path: "x", size: 3, sha256: known)))
        XCTAssertFalse(ManifestVerifier.verify(url, against: ModelFile(path: "x", size: 4, sha256: known)))
        XCTAssertFalse(ManifestVerifier.verify(url, against: ModelFile(path: "x", size: 3, sha256: String(repeating: "0", count: 64))))
        XCTAssertFalse(ManifestVerifier.verify(dir.appendingPathComponent("missing"), against: ModelFile(path: "x", size: 3, sha256: known)))
    }
}
