import SwiftUI
import AuthenticationServices
import CryptoKit
import Security

@MainActor
final class DevicePilot: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = DevicePilot()
    static let root = "https://oarhlbcioaaqxbndrfff.supabase.co"
    static let publicKey = "sb_publishable_O69IfE9whv4Nn0lsd8oHNA_0fzKXvZ6"
    @Published var email: String?
    @Published var message = ""
    @Published var working = false
    private struct Session: Codable {
        /// Only what Google shares at sign-in. A field of another type is ignored rather than refusing the sign-in.
        struct Profile: Codable {
            let name: String?, picture: String?
            private enum Keys: String, CodingKey { case full_name, name, avatar_url, picture }
            init(from decoder: Decoder) throws {
                let box = try? decoder.container(keyedBy: Keys.self)
                func text(_ keys: Keys...) -> String? {
                    for key in keys { if let value = try? box?.decode(String.self, forKey: key), !value.isEmpty { return value } }
                    return nil
                }
                name = text(.full_name, .name)
                picture = text(.avatar_url, .picture)
            }
            func encode(to encoder: Encoder) throws {
                var box = encoder.container(keyedBy: Keys.self)
                try box.encodeIfPresent(name, forKey: .full_name)
                try box.encodeIfPresent(picture, forKey: .avatar_url)
            }
        }
        struct User: Codable { let email: String; let id: UUID; let user_metadata: Profile? }
        let access_token: String
        let refresh_token: String
        let expires_in: Int
        let user: User
    }
    private struct Saved: Codable { let value: Session; let expiry: Date }
    private var saved: Saved?
    private var token: String? { saved?.value.access_token }
    var name: String? { saved?.value.user.user_metadata?.name }
    /// Only pictures that Google itself hosts are loaded.
    var picture: URL? {
        guard let url = saved?.value.user.user_metadata?.picture.flatMap(URL.init(string:)),
              url.scheme == "https", url.host()?.hasSuffix(".googleusercontent.com") == true else { return nil }
        return url
    }
    private let query: [String:Any] = [
        kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:"com.jugaltaneja.flowvoice.session",
        kSecAttrAccount as String:"supabase-v1"
    ]
    override init() {
        super.init()
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        if SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
           let bytes = item as? Data, let local = try? JSONDecoder().decode(Saved.self, from: bytes),
           UserDefaults.standard.string(forKey:"workspace-owner") == local.value.user.id.uuidString,
           !local.value.refresh_token.isEmpty, !local.value.access_token.isEmpty, !local.value.user.email.isEmpty {
            saved = local
            email = local.value.user.email
        }
    }
    private func save(_ result: Session) throws {
        let uid = result.user.id.uuidString
        guard !result.refresh_token.isEmpty, !result.access_token.isEmpty, !result.user.email.isEmpty,
              (UserDefaults.standard.string(forKey:"workspace-owner") ?? uid) == uid else { throw URLError(.userAuthenticationRequired) }
        let next = Saved(value:result,expiry:Date().addingTimeInterval(Double(result.expires_in)))
        let values: [String:Any] = [kSecValueData as String:try JSONEncoder().encode(next),
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values){_,new in new} as CFDictionary,nil)
        }
        guard status == errSecSuccess else { throw URLError(.cannotWriteToFile) }
        UserDefaults.standard.set(uid,forKey:"workspace-owner")
        saved = next
        email = result.user.email
    }
    private var session: ASWebAuthenticationSession?
    private var window: UIWindow?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window ?? UIWindow()
    }

    private func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func login() {
        guard !working else { return }
        window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })?.keyWindow
        guard window != nil else { message = "Open Settings again to sign in."; return }
        let verifier = encode(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
        let challenge = encode(Data(SHA256.hash(data: Data(verifier.utf8))))
        var link = URLComponents(string: Self.root + "/auth/v1/authorize")!
        link.queryItems = [
            URLQueryItem(name: "provider", value: "google"),
            URLQueryItem(name: "redirect_to", value: "flowvoice://auth/callback"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "s256")
        ]
        working = true
        session = ASWebAuthenticationSession(url: link.url!, callbackURLScheme: "flowvoice") { [weak self] url, _ in
            Task { @MainActor in
                guard let self else { return }
                defer { self.working = false; self.session = nil; self.window = nil }
                guard let url, url.scheme == "flowvoice", url.host == "auth", url.path == "/callback",
                      let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value
                else { self.message = "Sign-in cancelled or unavailable."; return }
                do {
                    let data = try await self.call("/auth/v1/token?grant_type=pkce", ["auth_code":code, "code_verifier":verifier])
                    let result = try JSONDecoder().decode(Session.self, from: data)
                    guard !result.access_token.isEmpty, !result.user.email.isEmpty else { throw URLError(.badServerResponse) }
                    let uid = result.user.id.uuidString
                    let defaults = UserDefaults.standard
                    if let owner = defaults.string(forKey: "workspace-owner"), owner != uid {
                        self.message = "Use the Google account linked to this iPhone."
                        return
                    }
                    try self.save(result)
                    self.message = ""
                    Task {
                        if AccountSync.shared.linked { await AccountSync.shared.now() } else { await AccountSync.shared.connect(create: false) }
                    }
                } catch { self.message = "Sign-in failed. Try again." }
            }
        }
        session?.presentationContextProvider = self
        if session?.start() != true { working = false; session = nil; window = nil; message = "Unable to start sign-in." }
    }

    private func call(_ path: String, _ body: [String: String]) async throws -> Data {
        try await send("POST", path, JSONEncoder().encode(body))
    }
    private func send(_ method: String, _ path: String, _ body: Data?) async throws -> Data {
        var request = URLRequest(url: URL(string: Self.root + path)!)
        request.httpMethod = method
        request.setValue(Self.publicKey, forHTTPHeaderField: "apikey")
        if let token, path.hasPrefix("/rest/") { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let client = URLSession(configuration: .ephemeral)
        defer { client.finishTasksAndInvalidate() }
        let (data,response) = try await client.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if path.contains("grant_type=refresh_token") && [400,401,403].contains(status) { logout() }
        else if status == 401, let current = saved { saved = Saved(value:current.value,expiry:.distantPast) }
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        return data
    }

    var owner: String? { saved?.value.user.id.uuidString }

    /// A database request for the signed-in account. Renews the session when it is about to end.
    func request(_ method: String, _ path: String, _ body: Data? = nil) async throws -> Data {
        guard let current = saved else { throw URLError(.userAuthenticationRequired) }
        if current.expiry.timeIntervalSinceNow < 90 {
            let bytes = try await call("/auth/v1/token?grant_type=refresh_token",["refresh_token":current.value.refresh_token])
            guard saved != nil else { throw URLError(.userAuthenticationRequired) }
            try save(JSONDecoder().decode(Session.self,from:bytes))
        }
        return try await send(method, path, body)
    }
    func logout() {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { message = "Unable to sign out. Unlock your phone and retry."; return }
        let access = token
        saved = nil; email = nil; message = "Signed out on this device."
        if let access {
            Task {
                var request = URLRequest(url: URL(string: Self.root + "/auth/v1/logout?scope=local")!)
                request.httpMethod = "POST"
                request.setValue(Self.publicKey,forHTTPHeaderField:"apikey")
                request.setValue("Bearer " + access,forHTTPHeaderField:"Authorization")
                _ = try? await URLSession.shared.data(for:request)
            }
        }
    }
}
