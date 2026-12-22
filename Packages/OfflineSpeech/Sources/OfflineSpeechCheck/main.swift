import FlowVoiceCore
import Foundation
import OfflineSpeech

let arguments = CommandLine.arguments
guard arguments.count >= 4 else { print("OfflineSpeechCheck <model folder> <recordings> <output> [whole]"); exit(2) }
let folder = URL(fileURLWithPath: arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for file in OfflineModel.files {
    let place = folder.appendingPathComponent(file.path)
    if !FileManager.default.fileExists(atPath: place.path) {
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        let (temporary, _) = try await URLSession.shared.download(from: file.url)
        try FileManager.default.moveItem(at: temporary, to: place)
    }
    guard try OfflineSpeechModel.sha256(place) == file.sha256 else { print("Wrong checksum: \(file.path)"); exit(1) }
}
guard OfflineModel.missing(in: folder) == nil else { print("Model incomplete"); exit(1) }

let model = OfflineSpeechModel(splitsAtPauses: !arguments.contains("whole"))
var start = Date()
try await model.load(from: folder)
print("Loaded in \(Int(Date().timeIntervalSince(start))) s")
var lines = ""
let recordings = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: arguments[2]), includingPropertiesForKeys: nil)
for url in recordings.filter({ ["wav", "m4a"].contains($0.pathExtension) }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
    start = Date()
    var text = ""
    do { text = try await model.transcribe(url, model: folder).text } catch FlowVoiceAIError.emptyTranscript {}
    lines += "\(url.lastPathComponent)\t\(String(format: "%.2f", Date().timeIntervalSince(start)))\t\(text)\n"
}
try lines.write(toFile: arguments[3], atomically: true, encoding: .utf8)
print(lines)
