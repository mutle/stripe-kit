extension StripeClient {
    /// Exchanges a Standard Connect authorization code using the platform API key.
    ///
    /// Returns only the connected account ID. Do not retry the same authorization code:
    /// Stripe can revoke the connection if a code is consumed more than once.
    public func exchangeConnectOAuthCode(_ code: String) async throws -> String {
        try await handler.exchangeConnectOAuthCode(code)
    }
}

public enum StripeConnectOAuthError: Error, Equatable {
    /// Stripe rejected the grant with `invalid_grant`.
    case rejectedCode
    /// Stripe returned another OAuth error code.
    case api(code: String)
    /// The response did not contain the expected account ID or OAuth error code.
    case invalidResponse
}
