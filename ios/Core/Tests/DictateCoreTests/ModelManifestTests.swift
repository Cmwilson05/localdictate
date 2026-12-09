import XCTest
@testable import DictateCore

final class ModelManifestTests: XCTestCase {
    func testPinnedFiles() {
        XCTAssertEqual(ModelManifest.revision, "98f452ae43451bd13c66d9a9ef697f439c5e8a61")
        XCTAssertEqual(ModelManifest.files.count, 11)
        let sizes = Dictionary(uniqueKeysWithValues: ModelManifest.files.map { ($0.path, $0.size) })
        XCTAssertEqual(sizes["q8/cohere_encoder.mlmodelc/weights/weight.bin"], 359_977_728)
        XCTAssertEqual(sizes["q8/cohere_decoder_cache_external_v3.mlmodelc/weights/weight.bin"], 167_981_120)
        XCTAssertEqual(ModelManifest.totalSize, 529_794_507)
        XCTAssertTrue(ModelManifest.files.allSatisfy { $0.sha256.count == 64 })
    }

    func testPathsAndURLs() {
        let f = ModelManifest.files.first { $0.path == "q8/vocab.json" }!
        XCTAssertEqual(ModelManifest.localPath(for: f), "vocab.json")
        XCTAssertEqual(ModelManifest.downloadURL(for: f).absoluteString,
            "https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml/resolve/98f452ae43451bd13c66d9a9ef697f439c5e8a61/q8/vocab.json")
        XCTAssertEqual(ModelManifest.folderName, "cohere-2.0-nano-q8-98f452ae")
    }
}
