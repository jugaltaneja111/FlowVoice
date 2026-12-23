import Foundation

/// The address for joining an online meeting, found in a calendar event.
public enum MeetingLink {
    private static let hosts = ["meet.google.com", "zoom.us", "teams.microsoft.com", "teams.live.com", "webex.com", "gotomeeting.com", "whereby.com", "meet.jit.si"]

    public static func find(in texts: [String]) -> URL? {
        for text in texts {
            for part in text.components(separatedBy: CharacterSet(charactersIn: " \n\r\t<>\"'()[],;")) where part.lowercased().hasPrefix("https://") {
                guard let url = URL(string: part.trimmingCharacters(in: CharacterSet(charactersIn: "."))), let host = url.host?.lowercased(),
                      hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }), url.path.count > 1 else { continue }
                return url
            }
        }
        return nil
    }
}
