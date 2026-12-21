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
    @Published var message = "Only random test IDs are shared. Personal data stays local."
    @Published var working = false
    private struct Session: Codable {
        struct User: Codable { let email: String; let id: UUID }
        let access_token: String
        let refresh_token: String
        let expires_in: Int
        let user: User
    }
    private struct Saved: Codable { let value: Session; let expiry: Date }
    private var saved: Saved?
    private var token: String? { saved?.value.access_token }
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
                    self.message = "Signed in on this device. Only test IDs are shared."
                } catch { self.message = "Sign-in failed. Try again." }
            }
        }
        session?.presentationContextProvider = self
        if session?.start() != true { working = false; session = nil; window = nil; message = "Unable to start sign-in." }
    }

    private func call(_ path: String, _ body: [String:String]? = nil) async throws -> Data {
        var request = URLRequest(url: URL(string: Self.root + path)!)
        request.setValue(Self.publicKey, forHTTPHeaderField: "apikey")
        if let token, path.hasPrefix("/rest/") {
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            request.setValue("resolution=merge-duplicates,missing=default", forHTTPHeaderField: "Prefer")
        }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONEncoder().encode(body)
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

    func probe() async {
        guard !working, token != nil else { return }
        working = true
        defer { working = false }
        do {
            if let current = saved, current.expiry.timeIntervalSinceNow < 90 {
                let bytes = try await call("/auth/v1/token?grant_type=refresh_token",["refresh_token":current.value.refresh_token])
                guard saved != nil else { return }
                try save(JSONDecoder().decode(Session.self,from:bytes))
            }
            let sample = UUID().uuidString.lowercased()
            let path = "/rest/v1/flowvoice_probe"
            _ = try await call(path, ["platform":"ios","sample":sample])
            let data = try await call(path + "?select=sample&platform=eq.windows")
            struct Row: Decodable { let sample: UUID }
            let rows = try JSONDecoder().decode([Row].self, from: data)
            let peer = rows.first.map { String($0.sample.uuidString.lowercased().prefix(8)) } ?? "Waiting for Windows"
            message = "iPhone  \(sample.prefix(8))\nWindows  \(peer)"
        } catch { message = "Check your connection or sign in again." }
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

struct DevicePilotPanel: View {
    @ObservedObject var pilot: DevicePilot
    var body: some View {
        Section("Device sync preview") {
            if DevicePilot.publicKey.isEmpty { Text("Awaiting Supabase setup") } else if let email = pilot.email {
                Text(email)
                Button("Send and check test ID") { Task { await pilot.probe() } }
                Button("Sign out") { pilot.logout() }
            } else {
                Button("Sign in with Google") { pilot.login() }
            }
            if pilot.working { ProgressView() }
            Text(pilot.message).font(.footnote).foregroundStyle(.secondary)
        }.disabled(pilot.working)
    }
}
struct FlowVoiceSignIn: View {
    @ObservedObject var pilot: DevicePilot
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image(systemName: "waveform").font(.system(size: 52)).foregroundStyle(.indigo)
                Text("FlowVoice").font(.largeTitle.bold())
                Text("Sign in to open your workspace").font(.title3.weight(.medium))
                Text("The first account you use on this iPhone will be linked to its existing local data. Use the same account each time.")
                Button("Sign in with Google") { pilot.login() }
                    .buttonStyle(.borderedProminent).controlSize(.large).tint(.indigo).disabled(pilot.working)
                if pilot.working { ProgressView() }
                Text(pilot.message).font(.footnote).foregroundStyle(.secondary)
                Link("Privacy policy", destination: URL(string:"https://flowvoice.jtlab.in/privacy")!)
                Link("Terms of service", destination: URL(string:"https://flowvoice.jtlab.in/terms")!)
            }.multilineTextAlignment(.center).padding(30).padding(.top,65)
        }
    }
}
