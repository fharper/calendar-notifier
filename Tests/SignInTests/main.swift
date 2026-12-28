// Checks how the sign-in reads Google's answer and what it sends back, without a client secret.
// Run via ./test.sh.
import Foundation

var failures = 0
func check(_ condition: Bool, _ name: String) {
    if condition {
        print("ok    \(name)")
    } else {
        failures += 1
        print("FAIL  \(name)")
    }
}
func message(_ work: () throws -> String) -> String {
    do { return try work() } catch { return "\(error)" }
}
let base = Config.redirectURI

check(
    Config.redirectURI
        == "com.googleusercontent.apps.313467290632-4gkiliqpa5ieui23dnbvmriblnveb4u0:/oauth2callback",
    "the redirect is the client ID reversed")
check(
    message {
        try GoogleAuth.authorizationCode(
            from: URL(string: base + "?state=abc&code=4%2F0Xyz&scope=email")!, state: "abc")
    } == "4/0Xyz",
    "the code is decoded")
check(
    message {
        try GoogleAuth.authorizationCode(
            from: URL(string: base + "?state=other&code=x")!, state: "abc")
    }
        == "Google's answer didn't match this sign-in, try again",
    "another sign-in's answer is refused")
check(
    message {
        try GoogleAuth.authorizationCode(from: URL(string: base + "?state=abc")!, state: "abc")
    }
        == "Google's answer didn't match this sign-in, try again",
    "an answer without a code is refused")
check(
    message {
        try GoogleAuth.authorizationCode(
            from: URL(string: base + "?error=access_denied&state=abc")!, state: "abc")
    }
        == "Google sign-in didn't finish: access_denied", "Google's error is passed on")

let email = "openid https://www.googleapis.com/auth/userinfo.email"
check(
    GoogleAuth.grantsCalendar(email + " https://www.googleapis.com/auth/calendar"),
    "a sign-in with calendar access is kept")
check(!GoogleAuth.grantsCalendar(email), "a sign-in without calendar access is refused")
check(
    !GoogleAuth.grantsCalendar(email + " https://www.googleapis.com/auth/calendar.readonly"),
    "read-only calendar access is refused")
check(!GoogleAuth.grantsCalendar(nil), "an answer without the granted access is refused")

let token = GoogleAuth.tokenForm(code: "c", verifier: "v")
check(
    token["client_secret"] == nil && token["client_id"] == Config.googleClientID
        && token["code_verifier"] == "v"
        && token["redirect_uri"] == Config.redirectURI,
    "the token request has the client ID, the PKCE verifier and no secret")
let refresh = GoogleAuth.refreshForm(refreshToken: "r")
check(
    refresh["client_secret"] == nil && refresh["client_id"] == Config.googleClientID
        && refresh["refresh_token"] == "r",
    "the refresh request has the client ID and no secret")

print(failures == 0 ? "\nAll sign-in tests passed" : "\n\(failures) sign-in test(s) failed")
exit(failures == 0 ? 0 : 1)
