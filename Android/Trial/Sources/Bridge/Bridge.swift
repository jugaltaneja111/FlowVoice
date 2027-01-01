import Foundation
import FlowVoiceCore

@_cdecl("flowvoice_clean")
public func clean(_ text: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    let request = CleanupRequest(rawText: String(cString: text), tone: .casual)
    return strdup(LocalCleanupEngine().cleanup(request).text)
}
