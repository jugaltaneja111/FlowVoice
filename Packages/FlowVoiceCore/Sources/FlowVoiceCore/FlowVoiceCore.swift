import Foundation

public enum FlowVoiceCore {
    public static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
    public static let appGroupID = AppGroupConstants.suiteName
}
