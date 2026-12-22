import Foundation

/// NVIDIA Nemotron 3.5 for Apple devices, fixed to one revision. Every file is checked before use.
public enum OfflineModel {
    public struct File: Sendable, Equatable {
        public let source: String
        public let path: String
        public let bytes: Int64
        public let sha256: String
        public var url: URL {
            URL(string: "https://huggingface.co/FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML/resolve/\(OfflineModel.revision)/\(source)")!
        }
    }

    public static let revision = "a70b9d1c33594f1f4cf3f4eca9b4a0a8f44a9f59"
    /// Phones with 4 GB of memory can close the app while the model is loaded.
    public static let minimumMemory: UInt64 = 5_000_000_000
    public static let freeSpaceNeeded: Int64 = 2_000_000_000
    /// Holds the revision that finished setting up.
    public static let readyKey = "offlineModel.ready"
    public static let loadingKey = "offlineModel.loading"
    public static let providerName = "Nemotron · On device"

    private static let encoder = "encoder_v2.mlmodelc", decoder = "decoder_joint.mlmodelc"
    public static let files: [File] = [
        multilingual("metadata.json", 3005, "070ae181941003ff3e7d7ff8e5c5d47aebd026e8458549cef0c9a6803dbec004"),
        multilingual("tokenizer.json", 284_969, "fb70c8fcb6472cda2bdb799b156a8941e72762344a7c636d3b1275f1d53c4a6b"),
        multilingual("\(decoder)/analytics/coremldata.bin", 243, "8a8e98a54ed1f16c3d5125816a002b991e167d620beb8fcc557f26d9a1c092f8"),
        multilingual("\(decoder)/coremldata.bin", 454, "6404b542fb5d5faa79648fc96a79a0b981cbd087df0378adefd1f45ae56dd86e"),
        multilingual("\(decoder)/model.mil", 15_801, "62144df8c1928d571c1df508a576f2d574a6bd6b1f2dba7f3f15cf9605805d6a"),
        multilingual("\(decoder)/weights/weight.bin", 48_782_272, "01f21eb747fbc53bd0ed7efebea1bf0aa655ebf2816f21d0bb6554c9b7fcfc0b"),
        shared("\(encoder)/analytics/coremldata.bin", 243, "af569fd95237bdf8b91d38094691bfc990fcf3534316fa615bac5964c02809e4"),
        shared("\(encoder)/coremldata.bin", 573, "d5471a4edf55ce02dab51e5d01c86b419a7659bcdd6aac216ba6f0b795eae8bf"),
        shared("\(encoder)/model.mil", 1_019_128, "51787fce434d42079f68f07144ff1c4ee675a383fef7aae24a3a6291d711f093"),
        shared("\(encoder)/weights/weight.bin", 565_336_640, "2e00be98049a22e095452c020f183d2b23728e145cc814ba031436931b4f2e8f"),
    ]
    public static var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    private static func multilingual(_ path: String, _ bytes: Int64, _ sha: String) -> File {
        File(source: "multilingual/2240ms/" + path, path: path, bytes: bytes, sha256: sha)
    }
    private static func shared(_ path: String, _ bytes: Int64, _ sha: String) -> File {
        File(source: "encoder-v2/2240ms/" + path, path: path, bytes: bytes, sha256: sha)
    }

    /// The model sometimes starts Hindi in Arabic script. Languages that use the script are left alone.
    public static func mistookHindi(_ text: String, languageCode: String) -> Bool {
        let language = languageCode.lowercased().prefix { $0.isLetter }
        return !["ar", "ur", "fa", "ps", "sd", "ug"].contains(String(language))
            && text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
    }

    /// The first file that is absent or has the wrong size.
    public static func missing(in folder: URL) -> File? {
        files.first { file in
            let size = (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(file.path).path))?[.size] as? NSNumber
            return size?.int64Value != file.bytes
        }
    }
}
