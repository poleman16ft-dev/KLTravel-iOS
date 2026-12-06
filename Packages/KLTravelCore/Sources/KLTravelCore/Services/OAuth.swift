import Foundation

// OAuth 2 authorization-code + PKCE for Google (Sheets/Drive, like GoogleAuth.kt) and Microsoft (Outlook, port of
// MicrosoftAuth.kt). The app opens authorizeUrl in ASWebAuthenticationSession and hands the redirect back to finish().
// No Google or Microsoft SDK is needed.

public struct OAuthException: Error, LocalizedError { public let message: String; public var errorDescription: String? { message } }

public struct OAuthProvider: Sendable {
    public let name: String, clientId: String, redirectUri: String, scopes: String, authorizeUrl: String, tokenUrl: String
    public let extraParams: [(String, String)]
    /// The URL scheme ASWebAuthenticationSession listens for.
    public var callbackScheme: String { redirectUri.substringBefore(":") }

    /// Google: an "iOS" OAuth client (bundle id com.kl.travel) in the KL Cloud project. Its redirect is the reversed client id.
    public static func google(clientId: String, extraScopes: [String] = []) -> OAuthProvider {
        let rev = clientId.split(separator: ".").reversed().joined(separator: ".")
        return OAuthProvider(name: "Google", clientId: clientId, redirectUri: "\(rev):/oauth2redirect",
                             scopes: (["openid", "email"] + GoogleScopes.ALL + extraScopes).joined(separator: " "),
                             authorizeUrl: "https://accounts.google.com/o/oauth2/v2/auth", tokenUrl: "https://oauth2.googleapis.com/token",
                             extraParams: [("access_type", "offline"), ("prompt", "consent"), ("include_granted_scopes", "true")])
    }
    /// The same Azure/Entra registration the Android app uses ("KL Planner", public client, redirect com.kl.travel://oauth).
    public static let microsoft = OAuthProvider(name: "Microsoft", clientId: "ae242d70-fbba-4ca7-a008-2a20e9f0cc94", redirectUri: "com.kl.travel://oauth",
                                                scopes: "openid offline_access email https://graph.microsoft.com/Mail.Read",
                                                authorizeUrl: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
                                                tokenUrl: "https://login.microsoftonline.com/common/oauth2/v2.0/token",
                                                extraParams: [("response_mode", "query"), ("prompt", "consent")])
}

public enum GoogleScopes {
    public static let SPREADSHEETS = "https://www.googleapis.com/auth/spreadsheets"
    public static let DRIVE = "https://www.googleapis.com/auth/drive"
    public static let ALL = [SPREADSHEETS, DRIVE]
    public static let CLOUD_PLATFORM = "https://www.googleapis.com/auth/cloud-platform"
}

public struct TokenResult: Sendable, Equatable, Codable {
    public var accessToken: String, refreshToken: String, email: String
    /// Seconds since 1970 when the access token stops working.
    public var expiresAt: Double
}

public enum OAuth {
    public struct Pkce: Sendable { public let verifier: String, challenge: String }

    public static func randomBytes(_ n: Int) -> [UInt8] { (0..<n).map { _ in UInt8.random(in: 0...255) } }
    public static func b64Url(_ b: [UInt8]) -> String {
        Data(b).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    public static func newPkce() -> Pkce {
        let v = b64Url(randomBytes(64))
        return Pkce(verifier: v, challenge: b64Url(SHA256.hash(Array(v.utf8))))
    }
    public static func newState() -> String { b64Url(randomBytes(16)) }

    static func enc(_ s: String) -> String { WebLink.enc(s) }
    static func form(_ pairs: [(String, String)]) -> String { pairs.map { "\(enc($0.0))=\(enc($0.1))" }.joined(separator: "&") }

    public static func authorizeUrl(_ p: OAuthProvider, _ pkce: Pkce, _ state: String, loginHint: String? = nil) -> String {
        var q: [(String, String)] = [("client_id", p.clientId), ("response_type", "code"), ("redirect_uri", p.redirectUri), ("scope", p.scopes),
                                     ("code_challenge", pkce.challenge), ("code_challenge_method", "S256"), ("state", state)] + p.extraParams
        if let h = loginHint, h.isNotBlank { q.append(("login_hint", h)) }
        return p.authorizeUrl + "?" + form(q)
    }

    /// Reads the code from the redirect, checking the state. Nil code + no error = the person cancelled.
    public static func code(fromRedirect url: String, state: String) throws -> String? {
        guard let comps = URLComponents(string: url) else { return nil }
        let items = Dictionary((comps.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        if let e = items["error"] {
            if e == "access_denied" { return nil }
            throw OAuthException(message: items["error_description"].flatMap { $0.isBlank ? nil : $0 } ?? e)
        }
        guard items["state"] == state else { throw OAuthException(message: "Sign-in answer didn't match the request. Try again.") }
        return items["code"]
    }

    public static func exchangeCode(_ http: Transport, _ p: OAuthProvider, code: String, verifier: String, now: Date = Date()) async throws -> TokenResult {
        let j = try await postToken(http, p, [("client_id", p.clientId), ("grant_type", "authorization_code"), ("code", code),
                                              ("redirect_uri", p.redirectUri), ("code_verifier", verifier)] + (p.name == "Microsoft" ? [("scope", p.scopes)] : []))
        let access = j["access_token"].string, refresh = j["refresh_token"].string
        if access.isBlank || refresh.isBlank { throw OAuthException(message: "\(p.name) did not return a usable token") }
        return TokenResult(accessToken: access, refreshToken: refresh, email: emailFromIdToken(j["id_token"].string),
                           expiresAt: now.timeIntervalSince1970 + (j["expires_in"].double ?? 3600))
    }

    public static func refresh(_ http: Transport, _ p: OAuthProvider, refreshToken: String, now: Date = Date()) async throws -> TokenResult {
        let j = try await postToken(http, p, [("client_id", p.clientId), ("grant_type", "refresh_token"), ("refresh_token", refreshToken)] +
                                    (p.name == "Microsoft" ? [("scope", p.scopes)] : []))
        let access = j["access_token"].string
        if access.isBlank { throw OAuthException(message: "\(p.name) did not return a usable token") }
        return TokenResult(accessToken: access, refreshToken: j["refresh_token"].string.ifBlank(refreshToken), email: emailFromIdToken(j["id_token"].string),
                           expiresAt: now.timeIntervalSince1970 + (j["expires_in"].double ?? 3600))
    }

    static func postToken(_ http: Transport, _ p: OAuthProvider, _ fields: [(String, String)]) async throws -> J {
        let r = try await http.send("POST", p.tokenUrl, headers: ["Content-Type": "application/x-www-form-urlencoded"], body: form(fields))
        let j = J.parse(r.body)
        if !(200...299).contains(r.code) {
            let msg = j["error_description"].string.ifBlank(j["error"].string).ifBlank("\(p.name) sign-in failed (HTTP \(r.code))")
            if j["error"].string == "invalid_grant" { throw OAuthException(message: "Your \(p.name) sign-in has expired. Sign in again.") }
            throw OAuthException(message: msg.substringBefore("\r\n"))
        }
        return j
    }

    public static func emailFromIdToken(_ idToken: String) -> String {
        let parts = idToken.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count > 1 else { return "" }
        var p = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while p.count % 4 != 0 { p += "=" }
        guard let d = Data(base64Encoded: p) else { return "" }
        let j = J.parse(String(decoding: d, as: UTF8.self))
        return j["email"].string.ifBlank(j["preferred_username"].string)
    }
}

/// Keeps one provider's tokens and hands out a fresh access token, refreshing when it's about to run out.
public final class TokenSource: @unchecked Sendable {
    public let provider: OAuthProvider
    let http: Transport
    let load: () -> TokenResult?, save: (TokenResult?) -> Void
    private var cached: TokenResult?
    public init(_ provider: OAuthProvider, http: Transport, load: @escaping () -> TokenResult?, save: @escaping (TokenResult?) -> Void) {
        self.provider = provider; self.http = http; self.load = load; self.save = save
    }
    public var signedIn: Bool { (cached ?? load()) != nil }
    public var email: String { (cached ?? load())?.email ?? "" }
    public func store(_ t: TokenResult) { cached = t; save(t) }
    public func signOut() { cached = nil; save(nil) }
    public func accessToken(now: Date = Date()) async throws -> String {
        guard var t = cached ?? load() else { throw OAuthException(message: "Sign in with \(provider.name) first.") }
        if t.expiresAt - 60 > now.timeIntervalSince1970 { cached = t; return t.accessToken }
        let fresh = try await OAuth.refresh(http, provider, refreshToken: t.refreshToken, now: now)
        if fresh.email.isBlank { t = TokenResult(accessToken: fresh.accessToken, refreshToken: fresh.refreshToken, email: t.email, expiresAt: fresh.expiresAt) } else { t = fresh }
        store(t)
        return t.accessToken
    }
}

/// SHA-256 (CryptoKit isn't on Linux, where the core is tested).
public enum SHA256 {
    static let K: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
        0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
        0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
        0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]
    public static func hash(_ message: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        var m = message; let ml = UInt64(message.count) * 8
        m.append(0x80); while m.count % 64 != 56 { m.append(0) }
        for i in (0..<8).reversed() { m.append(UInt8((ml >> (UInt64(i) * 8)) & 0xff)) }
        func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
        for chunk in stride(from: 0, to: m.count, by: 64) {
            var w = [UInt32](repeating: 0, count: 64)
            for i in 0..<16 { w[i] = (0..<4).reduce(0) { $0 << 8 | UInt32(m[chunk + i * 4 + $1]) } }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
            for i in 0..<64 {
                let S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25), ch = (e & f) ^ (~e & g)
                let t1 = hh &+ S1 &+ ch &+ K[i] &+ w[i]
                let S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22), maj = (a & b) ^ (a & c) ^ (b & c)
                let t2 = S0 &+ maj
                hh = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
            }
            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d; h[4] = h[4] &+ e; h[5] = h[5] &+ f; h[6] = h[6] &+ g; h[7] = h[7] &+ hh
        }
        return h.flatMap { v in (0..<4).map { UInt8((v >> (24 - 8 * UInt32($0))) & 0xff) } }
    }
}
