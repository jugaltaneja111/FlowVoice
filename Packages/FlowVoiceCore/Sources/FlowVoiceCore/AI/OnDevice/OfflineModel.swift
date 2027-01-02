import Foundation

/// The speech models that can be downloaded to the app.
public enum OfflineEngine: String, Codable, CaseIterable, Sendable {
    case nemotron, tiny

    public var model: OfflineModel { self == .tiny ? .tiny : .nemotron }

    /// TinyASR's other languages are separate downloads that FlowVoice doesn't offer, so Apple Speech reads those.
    public func understands(_ languageCode: String) -> Bool {
        self == .nemotron || ["en", "hi"].contains(languageCode.lowercased().prefix { $0.isLetter })
    }
}

/// A downloadable speech model, fixed to one revision. Every file is checked before use.
public struct OfflineModel: Sendable {
    public struct File: Sendable, Equatable {
        public let url: URL
        /// Where the file is kept, and its size there.
        public let path: String
        public let bytes: Int64
        /// What is downloaded. The checksum is of the download, which for TinyASR is compressed.
        public let downloadBytes: Int64
        public let sha256: String
        public var isPacked: Bool { url.pathExtension == "gz" }
    }

    public let engine: OfflineEngine
    public let name: String
    public let revision: String
    public let minimumMemory: UInt64
    public let freeSpaceNeeded: Int64
    public let files: [File]
    /// Holds the revision that finished setting up.
    public let readyKey: String
    public let loadingKey: String

    public var providerName: String { name + " · On device" }
    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.downloadBytes } }

    /// The first file that is absent or has the wrong size.
    public func missing(in folder: URL) -> File? {
        files.first { file in
            let size = (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(file.path).path))?[.size] as? NSNumber
            return size?.int64Value != file.bytes
        }
    }
}

// MARK: NVIDIA Nemotron 3.5 for Apple devices

extension OfflineModel {
    public static let nemotron: OfflineModel = {
        let revision = "a70b9d1c33594f1f4cf3f4eca9b4a0a8f44a9f59"
        func file(_ folder: String, _ path: String, _ bytes: Int64, _ sha: String) -> File {
            File(url: URL(string: "https://huggingface.co/FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML/resolve/\(revision)/\(folder)/2240ms/\(path)")!,
                 path: path, bytes: bytes, downloadBytes: bytes, sha256: sha)
        }
        func multilingual(_ path: String, _ bytes: Int64, _ sha: String) -> File { file("multilingual", path, bytes, sha) }
        func shared(_ path: String, _ bytes: Int64, _ sha: String) -> File { file("encoder-v2", path, bytes, sha) }
        let encoder = "encoder_v2.mlmodelc", decoder = "decoder_joint.mlmodelc"
        return OfflineModel(
            engine: .nemotron, name: "Nemotron", revision: revision,
            // Phones with 4 GB of memory can close the app while the model is loaded.
            minimumMemory: 5_000_000_000, freeSpaceNeeded: 2_000_000_000,
            files: [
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
            ],
            readyKey: "offlineModel.ready", loadingKey: "offlineModel.loading")
    }()

    /// Nemotron sometimes starts Hindi in Arabic script. Languages that use the script are left alone.
    public static func mistookHindi(_ text: String, languageCode: String) -> Bool {
        let language = languageCode.lowercased().prefix { $0.isLetter }
        return !["ar", "ur", "fa", "ps", "sd", "ug"].contains(String(language))
            && text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
    }
}

// MARK: TinyASR

extension OfflineModel {
    public static let english = "en-ru-uk.tzf", hindi = "hi-mr-ur.tzf", voices = "silero_vad.onnx", languages = "tinylid.bin"

    /// The same files as the Android app (ModelStore.kt).
    public static let tiny: OfflineModel = {
        let revision = "688bb321efd4609a4ff1378647faba0a6ce4e48e"
        func file(_ path: String, _ bytes: Int64, _ download: Int64, _ sha: String) -> File {
            File(url: URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/\(revision)/models/\(path).gz")!,
                 path: path, bytes: bytes, downloadBytes: download, sha256: sha)
        }
        return OfflineModel(
            engine: .tiny, name: "TinyASR", revision: revision, minimumMemory: 0, freeSpaceNeeded: 400_000_000,
            files: [
                file(hindi, 42_916_681, 31_845_582, "e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed"),
                file(english, 38_257_705, 33_400_935, "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53"),
                file(voices, 2_204_103, 1_936_861, "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13"),
                file(languages, 4_443_098, 3_877_996, "40237963d6012b31ac8a62a3efe887f0a1a1a07ed6dd99bf0b3e48b739029876"),
            ],
            readyKey: "tinyASR.ready", loadingKey: "tinyASR.loading")
    }()
}
