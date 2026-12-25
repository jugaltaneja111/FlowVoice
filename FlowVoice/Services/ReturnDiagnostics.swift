import UIKit
import OSLog

// TEMPORARY: prints what iOS keeps about the previous app. Removed before a build is shared.
@MainActor enum ReturnDiagnostics {
    static let log = Logger(subsystem: "com.jugaltaneja.flowvoice", category: "diag")
    static func say(_ text: String) {
        var rest = Substring(text)
        while !rest.isEmpty { let part = rest.prefix(900); print(part); log.notice("\(String(part), privacy: .public)"); rest = rest.dropFirst(900) }
    }
    static let words = ["navigation", "breadcrumb", "backto", "previousapp", "hostbundle", "hostprocess", "hostpid", "hostapplication", "sourcebundle"]
    static func dump(_ object: NSObject, _ name: String) {
        var type: AnyClass? = Swift.type(of: object)
        while let current = type, current != NSObject.self {
            var count: UInt32 = 0
            if let list = class_copyIvarList(current, &count) {
                for i in 0..<Int(count) {
                    guard let raw = ivar_getName(list[i]) else { continue }
                    let ivar = String(cString: raw)
                    guard words.contains(where: ivar.lowercased().contains) else { continue }
                    let kind = ivar_getTypeEncoding(list[i]).map { String(cString: $0) } ?? "?"
                    let value: String
                    if kind.hasPrefix("@") { value = object_getIvar(object, list[i]).map { String(describing: $0) } ?? "nil" }
                    else if kind == "i" {
                        value = String(Unmanaged.passUnretained(object).toOpaque().load(fromByteOffset: ivar_getOffset(list[i]), as: Int32.self))
                    } else { value = "-" }
                    say("\(name) \(current) ivar \(ivar) \(kind) = \(value)")
                }
                free(list)
            }
            if let list = class_copyMethodList(current, &count) {
                let names = (0..<Int(count)).map { NSStringFromSelector(method_getName(list[$0])) }
                    .filter { n in words.contains(where: n.lowercased().contains) }
                if !names.isEmpty { say("\(name) \(current) methods \(names.joined(separator: " "))") }
                free(list)
            }
            type = class_getSuperclass(current)
        }
    }
}

extension ReturnDiagnostics {
    nonisolated static func saw(_ change: [NSKeyValueChangeKey: Any]?) {
        let text = String(describing: change?[.newKey] ?? "nothing")
        DispatchQueue.main.async { MainActor.assumeIsolated { say("state \(text)") } }
    }
}
