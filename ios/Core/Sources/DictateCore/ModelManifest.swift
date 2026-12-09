// GENERATED in build step 1 from the Hugging Face API and local shasum. Do not edit by hand.
import Foundation

public struct ModelFile: Sendable, Equatable {
    public let path: String
    public let size: Int
    public let sha256: String
    public init(path: String, size: Int, sha256: String) {
        self.path = path
        self.size = size
        self.sha256 = sha256
    }
}

public enum ModelManifest {
    public static let repo = "FluidInference/cohere-transcribe-2.0-nano-coreml"
    public static let revision = "98f452ae43451bd13c66d9a9ef697f439c5e8a61"
    /// First 8 characters of the revision, used in the folder name.
    public static var shortRevision: String { String(revision.prefix(8)) }
    public static let folderName = "cohere-2.0-nano-q8-\(shortRevision)"
    public static let files: [ModelFile] = [
        ModelFile(path: "q8/cohere_decoder_cache_external_v3.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "59e1059c7766ca10b1bb9117628781d57bbce5109e99dd43a8bef008ddcc62ad"),
        ModelFile(path: "q8/cohere_decoder_cache_external_v3.mlmodelc/coremldata.bin", size: 1127, sha256: "4aee9019bf9be03b38543480feb7a76e01a415762bd96474f8f2f591705dd277"),
        ModelFile(path: "q8/cohere_decoder_cache_external_v3.mlmodelc/metadata.json", size: 8727, sha256: "2b0cea92a591f7870656c67c443da500fd7fcaae1cdb9988f09d077533e8cf45"),
        ModelFile(path: "q8/cohere_decoder_cache_external_v3.mlmodelc/model.mil", size: 198499, sha256: "664cb97f69c9385d15f3fec2d14dea3fb67bd0d69fed42cbcc83d88182a34d4f"),
        ModelFile(path: "q8/cohere_decoder_cache_external_v3.mlmodelc/weights/weight.bin", size: 167981120, sha256: "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f"),
        ModelFile(path: "q8/cohere_encoder.mlmodelc/analytics/coremldata.bin", size: 243, sha256: "c150fc09c261bf8463ba41155267c03c19dbf2be7312077f32c618e26aee574d"),
        ModelFile(path: "q8/cohere_encoder.mlmodelc/coremldata.bin", size: 540, sha256: "576fc238202d7677759121887a2fc97c904a330cafc08d40dbf77b4d83608769"),
        ModelFile(path: "q8/cohere_encoder.mlmodelc/metadata.json", size: 2869, sha256: "f8514a5765b65fcb6851df62365d1d93b1f2399b587834039532d6e4bf3ee5de"),
        ModelFile(path: "q8/cohere_encoder.mlmodelc/model.mil", size: 1301280, sha256: "2b6bcd7b39131ff3b87268781fdcaa14a8c13cef2fd6cb8b48500e23be20c5b8"),
        ModelFile(path: "q8/cohere_encoder.mlmodelc/weights/weight.bin", size: 359977728, sha256: "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
        ModelFile(path: "q8/vocab.json", size: 322131, sha256: "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076")
    ]
    public static var totalSize: Int { files.reduce(0) { $0 + $1.size } }
    public static func downloadURL(for file: ModelFile) -> URL {
        URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(file.path)")!
    }
    /// Path inside the model folder: the manifest path without the leading "q8/".
    public static func localPath(for file: ModelFile) -> String {
        file.path.hasPrefix("q8/") ? String(file.path.dropFirst(3)) : file.path
    }
}
