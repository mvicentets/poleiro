import AppKit
import CryptoKit
import Foundation
import Security

/// Guarda segredos no Keychain do macOS (não em arquivo).
enum Keychain {
    private static let service = "app.poleiro"

    private static func base(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key]
    }

    static func set(_ data: Data, for key: String) {
        SecItemDelete(base(key) as CFDictionary)
        var add = base(key)
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> Data? {
        var q = base(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    static func delete(_ key: String) { SecItemDelete(base(key) as CFDictionary) }
}

/// Conta do Spotify pela API oficial (login no site do Spotify, sem senha passando pelo Poleiro).
/// Usa o fluxo "PKCE", feito para apps no computador: não precisa de senha secreta do app.
@MainActor
final class SpotifyClient: ObservableObject {
    static let redirect = "poleiro://spotify-callback"
    private static let scopes = [
        "user-read-playback-state", "user-read-currently-playing",
        "playlist-read-private", "playlist-read-collaborative",
        "user-modify-playback-state",   // tocar pela API, sem abrir a janela do Spotify
    ].joined(separator: " ")

    struct Token: Codable {
        var access: String
        var refresh: String
        var expires: Date
        var scope: String?
    }

    enum APIError: LocalizedError {
        case notConnected, bad
        /// code: status HTTP; path: o que foi pedido; detail: a explicação que o Spotify mandou.
        case http(Int, String, String)
        var errorDescription: String? {
            switch self {
            case .notConnected: return "Spotify não conectado."
            case let .http(c, path, detail):
                return "Spotify recusou (\(c)) em \(path)" + (detail.isEmpty ? "" : ": \(detail)")
            case .bad: return "Resposta inesperada do Spotify."
            }
        }
        var status: Int? { if case let .http(c, _, _) = self { return c }; return nil }
    }

    @Published var clientID: String {
        didSet { UserDefaults.standard.set(clientID.trimmingCharacters(in: .whitespaces), forKey: "spotifyClientID") }
    }
    @Published private(set) var connected = false
    @Published private(set) var waitingForBrowser = false
    @Published var authError: String?

    /// A autorização fica num arquivo que só a sua conta do Mac pode ler (permissão 600).
    /// Não usa o Keychain: com o app sem assinatura paga, o macOS pediria a senha das chaves a cada versão.
    private static var tokenFile: URL { Store.dir.appendingPathComponent("spotify-token.json") }

    private var token: Token? {
        didSet {
            let url = Self.tokenFile
            if let token, let data = try? JSONEncoder().encode(token) {
                FileManager.default.createFile(atPath: url.path, contents: data,
                                               attributes: [.posixPermissions: 0o600])
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
            connected = token != nil
        }
    }
    private var verifier = ""
    private var state = ""

    init() {
        clientID = Demo.on ? "" : (UserDefaults.standard.string(forKey: "spotifyClientID") ?? "")
        if !Demo.on, let data = try? Data(contentsOf: Self.tokenFile),
           let t = try? JSONDecoder().decode(Token.self, from: data) {
            token = t
            connected = true
        }
    }

    // MARK: Login

    func connect() {
        let id = clientID.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { authError = "Cole o Client ID primeiro."; return }
        authError = nil
        verifier = Self.randomURLSafe(48)
        state = Self.randomURLSafe(12)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [
            .init(name: "client_id", value: id),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.redirect),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "scope", value: Self.scopes),
            .init(name: "state", value: state),
        ]
        waitingForBrowser = true
        NSWorkspace.shared.open(c.url!)
    }

    /// Chamado quando o navegador volta para poleiro://spotify-callback?code=…
    func handleCallback(_ url: URL) {
        waitingForBrowser = false
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func q(_ n: String) -> String? { items.first { $0.name == n }?.value }
        if let e = q("error") { authError = e == "access_denied" ? "Você não autorizou no Spotify." : "Spotify: \(e)"; return }
        guard q("state") == state, !state.isEmpty, let code = q("code") else {
            authError = "Resposta do login não confere. Tente conectar de novo."
            return
        }
        Task {
            do {
                token = try await tokenRequest([
                    "grant_type": "authorization_code",
                    "code": code,
                    "redirect_uri": Self.redirect,
                    "client_id": clientID.trimmingCharacters(in: .whitespaces),
                    "code_verifier": verifier,
                ], keepRefresh: nil)
                authError = nil
            } catch {
                authError = "Não deu para concluir o login: \(error.localizedDescription)"
            }
        }
    }

    func disconnect() { token = nil }

    // MARK: API

    /// Se a conexão já tem permissão de controlar o player (conexões antigas não têm).
    var canControlPlayback: Bool { token?.scope?.contains("user-modify-playback-state") == true }

    /// Comando ao player pela API (PUT/POST), sem resposta útil.
    func send(_ method: String, _ path: String, json: [String: Any]? = nil) async throws {
        let body = try json.map { try JSONSerialization.data(withJSONObject: $0) }
        _ = try await request(path, retry: true, method: method, body: body)
    }

    func get(_ path: String) async throws -> [String: Any] {
        let data = try await request(path, retry: true)
        if data.isEmpty { return [:] }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw APIError.bad }
        return obj
    }

    private func request(_ path: String, retry: Bool, method: String = "GET", body: Data? = nil) async throws -> Data {
        let access = try await validAccessToken()
        var req = URLRequest(url: URL(string: "https://api.spotify.com/v1" + path)!)
        req.httpMethod = method
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        req.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401, retry, var t = token {
            t.expires = .distantPast
            token = t
            return try await request(path, retry: false, method: method, body: body)
        }
        if code == 204 { return Data() }
        guard (200..<300).contains(code) else {
            let shortPath = path.components(separatedBy: "?").first ?? path
            throw APIError.http(code, shortPath, Self.errorMessage(data))
        }
        return data
    }

    private func validAccessToken() async throws -> String {
        guard let t = token else { throw APIError.notConnected }
        if t.expires > Date().addingTimeInterval(60) { return t.access }
        do {
            let new = try await tokenRequest([
                "grant_type": "refresh_token",
                "refresh_token": t.refresh,
                "client_id": clientID.trimmingCharacters(in: .whitespaces),
            ], keepRefresh: t.refresh)
            token = new
            return new.access
        } catch let e as APIError where e.status == 400 {
            token = nil          // acesso revogado: pede para conectar de novo
            throw APIError.notConnected
        }
    }

    private func tokenRequest(_ params: [String: String], keepRefresh: String?) async throws -> Token {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet.alphanumerics.union(.init(charactersIn: "-._~"))
        req.httpBody = params.map {
            "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw APIError.http(code, "login", Self.errorMessage(data)) }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = obj["access_token"] as? String else { throw APIError.bad }
        let expiresIn = obj["expires_in"] as? Double ?? 3600
        let refresh = obj["refresh_token"] as? String ?? keepRefresh ?? ""
        let scope = obj["scope"] as? String ?? token?.scope
        PlayQueue.log("login/renovação: permissões = \(scope ?? "(nenhuma informada)")")
        return Token(access: access, refresh: refresh, expires: Date().addingTimeInterval(expiresIn), scope: scope)
    }

    /// Tira a explicação do erro que o Spotify manda no corpo da resposta.
    private static func errorMessage(_ data: Data) -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data.prefix(200), encoding: .utf8) ?? ""
        }
        if let e = obj["error"] as? [String: Any] { return e["message"] as? String ?? "" }
        return (obj["error_description"] as? String) ?? (obj["error"] as? String) ?? ""
    }

    private static func randomURLSafe(_ bytes: Int) -> String {
        var b = [UInt8](repeating: 0, count: bytes)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes, &b)
        return Data(b).base64URL
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
