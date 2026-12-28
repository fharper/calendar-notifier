/// The app's Google sign-in client. It's an iOS-type OAuth client, which has no secret, so its ID can sit in the code.
enum Config {
    static let googleClientID =
        "313467290632-4gkiliqpa5ieui23dnbvmriblnveb4u0.apps.googleusercontent.com"
    /// Google sends the sign-in back to the client ID reversed, a scheme only the app's sign-in window listens to.
    static let redirectScheme =
        "com.googleusercontent.apps."
        + googleClientID.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
    static let redirectURI = redirectScheme + ":/oauth2callback"
}
