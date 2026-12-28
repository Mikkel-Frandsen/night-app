import CryptoKit
import Foundation
import Security

/// The IDs that Philips' own apps use to sign in. They come from the `PHILIPS_IDS` GitHub secret at
/// build time, as "tenant,Air+ client,HomeID client", so they aren't in the code.
struct PhilipsIDs: Equatable {
    let tenant: String
    let airPlus: String
    let homeID: String

    init?(_ text: String?) {
        let parts = (text ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 3 else { return nil }
        tenant = parts[0]
        airPlus = parts[1]
        homeID = parts[2]
    }

    static let current = PhilipsIDs(Bundle.main.object(forInfoDictionaryKey: "PhilipsIDs") as? String)
}

enum PhilipsError: LocalizedError, Equatable {
    case signedOut
    case noPurifier
    case unregistered
    case failed(step: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .signedOut:
            "Sign in to Philips again: remove the purifier in Settings and add it back."
        case .noPurifier:
            "This account has no purifier. Use the email you use in Philips' app."
        case .unregistered:
            "This email has no finished Philips account. Sign in once in Philips' app, then try again."
        case .failed(let step, let reason):
            "Philips' cloud failed while \(step). (\(reason))"
        }
    }
}

struct FoundPurifier: Identifiable, Hashable {
    let id: String
    let name: String
}

/// Signs in to Philips and keeps the session in the Keychain.
///
/// Philips doesn't document any of this. It follows
/// https://github.com/ShorMeneses/philips-airplus-homeassistant and
/// https://github.com/Micheledipaola/homebridge-philips-airplus
final class PhilipsAccount {
    struct Session: Codable, Equatable {
        var accessToken: String
        var refreshToken: String
        var expires: Date
        let clientID: String
        var userID: String?
    }

    private struct App {
        let clientID: String
        let redirect: String
        let scopes: String
    }

    private static let login = "https://cdc.accounts.home.id"
    private static let api = "https://prod.eu-da.iot.versuni.com/api/da/user/self"

    private let ids: PhilipsIDs
    private var session: Session? { didSet { Keychain.save(session) } }
    /// Keeps cookies between the sign-in steps, but not after the app closes.
    private let web = URLSession(configuration: .ephemeral)

    init(ids: PhilipsIDs) {
        self.ids = ids
        session = Keychain.load()
    }

    func signOut() { session = nil }

    // MARK: Signing in

    /// Emails a code. Returns a token that has to be sent back together with the code.
    func sendCode(to email: String) async throws -> String {
        let answer = try await form("\(Self.login)/accounts.auth.otp.email.sendCode",
                                    ["email": email, "apiKey": ids.tenant, "format": "json"], "sending the code")
        guard let token = answer["vToken"] as? String else { throw Self.refusal(answer, "sending the code") }
        return token
    }

    /// Signs in and returns the purifiers on the account.
    func signIn(email: String, code: String, token: String) async throws -> [FoundPurifier] {
        let answer = try await form("\(Self.login)/accounts.auth.otp.email.login", [
            "email": email, "code": code, "vToken": token, "apiKey": ids.tenant, "format": "json",
        ], "checking the code")
        if answer["errorCode"] as? Int == 206001 { throw PhilipsError.unregistered }
        guard let login = (answer["sessionInfo"] as? [String: Any])?["cookieValue"] as? String else {
            throw Self.refusal(answer, "checking the code")
        }

        // Accounts made in the HomeID app only show their devices to that app's ID.
        var lastError: Error = PhilipsError.noPurifier
        for app in apps {
            do {
                var new = try await authorize(app, login: login)
                let found = try await purifiers(new.accessToken)
                guard !found.isEmpty else { continue }
                new.userID = try? await get("", new.accessToken, "reading the account")["id"] as? String
                session = new
                return found
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private var apps: [App] {
        [
            App(clientID: ids.airPlus, redirect: "com.philips.air://loginredirect", scopes: """
                openid email profile address DI.Account.read DI.Account.write DI.AccountProfile.read \
                DI.AccountProfile.write DI.AccountGeneralConsent.read DI.AccountGeneralConsent.write \
                DI.GeneralConsent.read subscriptions profile_extended consents DI.AccountSubscription.read \
                DI.AccountSubscription.write
                """),
            App(clientID: ids.homeID, redirect: "com.philips.ka.oneka.app.prod://oauthredirect", scopes: """
                openid profile email offline_access DI.Account.read DI.AccountProfile.read \
                DI.AccountProfile.write DI.AccountGeneralConsent.read DI.AccountGeneralConsent.write \
                DI.GeneralConsent.read DI.GeneralConsent.write VoiceProvider.read VoiceProvider.write \
                subscriptions consent profile_extended DI.AccountSubscription.write DI.AccountSubscription.read
                """),
        ]
    }

    private var issuer: String { "\(Self.login)/oidc/op/v1.0/\(ids.tenant)" }

    private func authorize(_ app: App, login: String) async throws -> Session {
        let step = "signing in"
        let verifier = Self.random(48)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL

        let first = try await redirect("\(issuer)/authorize", [
            "client_id": app.clientID, "response_type": "code", "redirect_uri": app.redirect, "scope": app.scopes,
            "state": Self.random(12), "code_challenge": challenge, "code_challenge_method": "S256", "prompt": "none",
        ], step)
        guard let context = first["context"] else { throw PhilipsError.failed(step: step, reason: "no context") }

        let ticket = try await form("\(Self.login)/socialize.getIDs",
                                    ["APIKey": ids.tenant, "includeTicket": "true", "format": "json"], step)
        guard let ticket = ticket["gmidTicket"] as? String else { throw Self.refusal(ticket, step) }

        let second = try await redirect("\(issuer)/authorize/continue", [
            "context": context, "login_token": login, "gmidTicket": ticket, "client_id": app.clientID,
        ], step)
        guard let code = second["code"] else {
            throw PhilipsError.failed(step: step, reason: second["errorMessage"] ?? "no sign-in code")
        }

        let tokens = try await form("\(issuer)/token", [
            "client_id": app.clientID, "grant_type": "authorization_code", "code": code,
            "redirect_uri": app.redirect, "code_verifier": verifier,
        ], step)
        return try Self.session(tokens, clientID: app.clientID, step: step)
    }

    // MARK: Using the account

    /// A session whose access token is good for at least 5 more minutes.
    func validSession() async throws -> Session {
        guard let current = session else { throw PhilipsError.signedOut }
        guard current.expires < .now + 300 else { return current }
        let step = "renewing the sign-in"
        let answer = try await form("\(issuer)/token", [
            "grant_type": "refresh_token", "refresh_token": current.refreshToken, "client_id": current.clientID,
        ], step)
        if answer["error"] as? String == "invalid_grant" { throw PhilipsError.signedOut }
        let new = try Self.session(answer, clientID: current.clientID, step: step, old: current)
        session = new
        return new
    }

    /// Philips' message service wants this next to the access token.
    func signature(for session: Session) async throws -> String {
        let step = "asking for access"
        guard let signature = try await get("/signature", session.accessToken, step)["signature"] as? String else {
            throw PhilipsError.failed(step: step, reason: "no signature")
        }
        return signature
    }

    private func purifiers(_ accessToken: String) async throws -> [FoundPurifier] {
        let answer = try await get("/device", accessToken, "looking for the purifier")
        return (answer["devices"] as? [[String: Any]] ?? []).compactMap { device in
            guard let id = (device["uuid"] ?? device["id"]) as? String else { return nil }
            let name = (device["name"] ?? device["deviceName"] ?? device["friendlyName"]) as? String
            return FoundPurifier(id: id, name: name ?? "Air purifier")
        }
    }

    // MARK: Requests

    private func form(_ url: String, _ fields: [String: String], _ step: String) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.encode(fields).utf8)
        return try await json(request, step, acceptsErrors: true)
    }

    private func get(_ path: String, _ accessToken: String, _ step: String) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: Self.api + path)!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // This server only answers clients it recognizes.
        request.setValue("okhttp/4.12.0", forHTTPHeaderField: "User-Agent")
        return try await json(request, step, acceptsErrors: false)
    }

    private func json(_ request: URLRequest, _ step: String, acceptsErrors: Bool) async throws -> [String: Any] {
        let (data, response) = try await web.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let value = try? JSONSerialization.jsonObject(with: data)
        guard acceptsErrors || status == 200 else { throw PhilipsError.failed(step: step, reason: "HTTP \(status)") }
        if let list = value as? [[String: Any]] { return ["devices": list] }
        guard let object = value as? [String: Any] else {
            throw PhilipsError.failed(step: step, reason: "HTTP \(status), unreadable answer")
        }
        return object
    }

    /// Returns what the server put in the address it redirects to, without following it.
    private func redirect(_ url: String, _ fields: [String: String], _ step: String) async throws -> [String: String] {
        let request = URLRequest(url: URL(string: "\(url)?\(Self.encode(fields))")!)
        let (_, response) = try await web.data(for: request, delegate: NoRedirects())
        guard let response = response as? HTTPURLResponse,
              let location = response.value(forHTTPHeaderField: "Location"),
              let items = URLComponents(string: location)?.queryItems else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw PhilipsError.failed(step: step, reason: "HTTP \(status), expected a redirect")
        }
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }
    }

    static func encode(_ fields: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)" }
            .joined(separator: "&")
    }

    private static func session(_ answer: [String: Any], clientID: String, step: String,
                                old: Session? = nil) throws -> Session {
        guard let access = answer["access_token"] as? String,
              let refresh = answer["refresh_token"] as? String ?? old?.refreshToken else {
            throw refusal(answer, step)
        }
        let seconds = (answer["expires_in"] as? NSNumber)?.doubleValue
            ?? (answer["expires_in"] as? String).flatMap(Double.init) ?? 3600
        return Session(accessToken: access, refreshToken: refresh, expires: .now + seconds,
                       clientID: clientID, userID: old?.userID)
    }

    private static func refusal(_ answer: [String: Any], _ step: String) -> PhilipsError {
        let reason = answer["errorDetails"] ?? answer["errorMessage"] ?? answer["error_description"] ?? answer["error"]
        let code = (answer["errorCode"] as? Int).map { " \($0)" } ?? ""
        return .failed(step: step, reason: "\(reason as? String ?? "unknown error")\(code)")
    }

    private static func random(_ count: Int) -> String {
        Data((0..<count).map { _ in UInt8.random(in: .min ... .max) }).base64URL
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                                completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private enum Keychain {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "PhilipsAccount",
    ]

    static func save(_ session: PhilipsAccount.Session?) {
        SecItemDelete(query as CFDictionary)
        guard let data = session.flatMap({ try? JSONEncoder().encode($0) }) else { return }
        var item = query
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func load() -> PhilipsAccount.Session? {
        var item = query
        item[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(PhilipsAccount.Session.self, from: data)
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
