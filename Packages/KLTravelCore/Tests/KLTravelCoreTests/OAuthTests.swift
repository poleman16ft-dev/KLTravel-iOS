import Foundation
import XCTest
@testable import KLTravelCore

final class OAuthTests: XCTestCase {
    func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }

    func testHashesAndPkce() {
        XCTAssertEqual(hex(SHA256.hash(Array("abc".utf8))), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(hex(SHA256.hash([])), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        // RFC 7636 appendix B
        XCTAssertEqual(OAuth.b64Url(SHA256.hash(Array("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk".utf8))), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let p = OAuth.newPkce(); XCTAssertEqual(p.verifier.count, 86); XCTAssertFalse(p.challenge.contains("="))
    }

    func testAuthorizeUrlAndRedirect() throws {
        let g = OAuthProvider.google(clientId: "123-abc.apps.googleusercontent.com")
        XCTAssertEqual(g.redirectUri, "com.googleusercontent.apps.123-abc:/oauth2redirect")
        XCTAssertEqual(g.callbackScheme, "com.googleusercontent.apps.123-abc")
        let u = OAuth.authorizeUrl(g, OAuth.Pkce(verifier: "v", challenge: "c"), "st")
        XCTAssertTrue(u.hasPrefix("https://accounts.google.com/o/oauth2/v2/auth?client_id=123-abc.apps.googleusercontent.com"))
        XCTAssertTrue(u.contains("scope=openid%20email%20https%3A%2F%2Fwww.googleapis.com%2Fauth%2Fspreadsheets"))
        XCTAssertTrue(u.contains("access_type=offline"))
        XCTAssertEqual(try OAuth.code(fromRedirect: "com.kl.travel://oauth?code=XYZ&state=st", state: "st"), "XYZ")
        XCTAssertNil(try OAuth.code(fromRedirect: "com.kl.travel://oauth?error=access_denied&state=st", state: "st"))
        XCTAssertThrowsError(try OAuth.code(fromRedirect: "com.kl.travel://oauth?code=XYZ&state=other", state: "st"))
    }

    func testTokenExchangeAndRefresh() async throws {
        // {"email":"luis@example.com"} as a JWT payload
        let payload = OAuth.b64Url(Array("{\"email\":\"luis@example.com\"}".utf8))
        let t = SeqTransport(HttpResult(200, "{\"access_token\":\"A1\",\"refresh_token\":\"R1\",\"expires_in\":3600,\"id_token\":\"h.\(payload).s\"}"),
                             HttpResult(200, "{\"access_token\":\"A2\",\"expires_in\":3600}"))
        let r = try await OAuth.exchangeCode(t, .microsoft, code: "C", verifier: "V", now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(r, TokenResult(accessToken: "A1", refreshToken: "R1", email: "luis@example.com", expiresAt: 3600))
        XCTAssertTrue(t.requests[0].body!.contains("grant_type=authorization_code") && t.requests[0].body!.contains("code_verifier=V"))
        var saved: TokenResult? = r
        let src = TokenSource(.microsoft, http: t, load: { saved }, save: { saved = $0 })
        let a = try await src.accessToken(now: Date(timeIntervalSince1970: 100)); XCTAssertEqual(a, "A1")
        let b = try await src.accessToken(now: Date(timeIntervalSince1970: 4000)); XCTAssertEqual(b, "A2")
        XCTAssertEqual(saved?.refreshToken, "R1"); XCTAssertEqual(saved?.email, "luis@example.com")
        let expired = SeqTransport(HttpResult(400, "{\"error\":\"invalid_grant\"}"))
        do { _ = try await OAuth.refresh(expired, .microsoft, refreshToken: "R"); XCTFail() } catch { XCTAssertTrue(error.localizedDescription.contains("expired")) }
    }
}
