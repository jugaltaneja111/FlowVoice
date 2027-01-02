import FlowVoiceCore
import Foundation
import OfflineSpeech

// OfflineSpeechCheck <nemotron|tiny> <model folder> <recordings> <output> [whole] [languages=en,hi]
// "whole" compares Nemotron against input that isn't split at pauses.
let arguments = CommandLine.arguments
guard arguments.count >= 5, let engine = OfflineEngine(rawValue: arguments[1]) else {
    print("OfflineSpeechCheck <nemotron|tiny> <model folder> <recordings> <output> [whole]"); exit(2)
}

/// Memory as iOS counts it against a process: now, and the most so far.
func memory() -> String {
    var usage = rusage_info_v4()
    _ = withUnsafeMutablePointer(to: &usage) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    return "\(usage.ri_phys_footprint >> 20) MB, at most \(usage.ri_lifetime_max_phys_footprint >> 20) MB"
}

let languages = arguments.first { $0.hasPrefix("languages=") }.map { $0.dropFirst(10).split(separator: ",").map(String.init) } ?? ["en", "hi"]
let files = engine.model.files(for: languages)
let folder = URL(fileURLWithPath: arguments[2])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for file in files {
    let place = folder.appendingPathComponent(file.path)
    if FileManager.default.fileExists(atPath: place.path) { continue }
    try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
    let (temporary, _) = try await URLSession.shared.download(from: file.url)
    guard try SpeechFile.sha256(temporary) == file.sha256 else { print("Wrong checksum: \(file.path)"); exit(1) }
    if file.isPacked { try SpeechFile.unpack(temporary, to: place) } else { try FileManager.default.moveItem(at: temporary, to: place) }
}
if let missing = OfflineModel.missing(files, in: folder) { print("Model incomplete: \(missing.path)"); exit(1) }

let model: any OfflineRecognizer = engine == .tiny ? TinySpeechModel() : OfflineSpeechModel(splitsAtPauses: !arguments.contains("whole"))
print("RESULT \(engine) memory before loading: \(memory())")
var start = Date()
try await model.load(from: folder, languages: languages)
print("RESULT \(engine) loaded in \(String(format: "%.2f", Date().timeIntervalSince(start))) s, memory \(memory())")
// Loads only what a recording needs from here on, so one language shows its own memory.
await model.unload()
print("RESULT \(engine) unloaded, memory \(memory())")
var lines = ""
var spent = 0.0, sound = 0.0
let recordings = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: arguments[3]), includingPropertiesForKeys: nil)
for url in recordings.filter({ ["wav", "m4a"].contains($0.pathExtension) }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
    start = Date()
    var text = ""
    do { text = try await model.transcribe(url, model: folder, languageCode: "en-IN", languages: languages, hints: []).text }
    catch FlowVoiceAIError.emptyTranscript {}
    catch { print("\(url.lastPathComponent): \(error.localizedDescription)") }
    let took = Date().timeIntervalSince(start)
    spent += took
    sound += Double((try? SpeechFile.samples(url).count) ?? 0) / 16_000
    lines += "\(url.lastPathComponent)\t\(String(format: "%.2f", took))\t\(text)\n"
}
try lines.write(toFile: arguments[4], atomically: true, encoding: .utf8)
print("RESULT \(engine) \(Int(sound)) s of speech in \(String(format: "%.1f", spent)) s, \(String(format: "%.3f", spent / max(sound, 1))) of its length, memory \(memory())")
