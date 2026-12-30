import XCTest
import Foundation
import AsyncHTTPClient
import NIOCore
import NIOHTTP1
import StripeKit

final class ConnectOAuthTests: XCTestCase {
    func testExchangeSendsBasicAuthenticatedFormAndReturnsOnlyAccountID() async throws {
        let code = "code+&= %/\u{00E9}"
        let client = StripeClient(apiKey: "sk_test_123") { request in
            XCTAssertEqual(request.url, "https://connect.stripe.com/oauth/token")
            XCTAssertEqual(request.method, .POST)
            XCTAssertEqual(request.headers["Authorization"], ["Basic c2tfdGVzdF8xMjM6"])
            XCTAssertEqual(request.headers["Content-Type"], ["application/x-www-form-urlencoded"])

            var body = try await XCTUnwrap(request.body).collect(upTo: 1024)
            let form = try XCTUnwrap(body.readString(length: body.readableBytes))
            var components = URLComponents()
            components.percentEncodedQuery = form.replacingOccurrences(of: "+", with: "%20")
            XCTAssertEqual(components.queryItems?.count, 2)
            XCTAssertTrue(components.queryItems?.contains(URLQueryItem(name: "code", value: code)) == true)
            XCTAssertTrue(components.queryItems?.contains(URLQueryItem(name: "grant_type", value: "authorization_code")) == true)

            return HTTPClientResponse(
                status: .ok,
                body: .bytes(ByteBuffer(string: #"{"stripe_user_id":"acct_123","access_token":"secret","refresh_token":"secret"}"#))
            )
        }

        let accountID = try await client.exchangeConnectOAuthCode(code)
        XCTAssertEqual(accountID, "acct_123")
    }

    func testExchangeMapsOAuthErrorsWithoutDescriptions() async throws {
        try await assertExchangeError(.rejectedCode, status: .badRequest,
                                      json: #"{"error":"invalid_grant","error_description":"sensitive details"}"#)
        try await assertExchangeError(.api(code: "invalid_client"), status: .unauthorized,
                                      json: #"{"error":"invalid_client","error_description":"sensitive details"}"#)
    }

    func testExchangeRejectsResponsesWithoutExpectedFields() async throws {
        try await assertExchangeError(.invalidResponse, status: .ok, json: #"{"access_token":"secret"}"#)
        try await assertExchangeError(.invalidResponse, status: .ok, json: #"{"stripe_user_id":""}"#)
        try await assertExchangeError(.invalidResponse, status: .badGateway, json: "<html>gateway error</html>")
        try await assertExchangeError(.invalidResponse, status: .badRequest, json: #"{"stripe_user_id":"acct_123"}"#)
    }

    private func assertExchangeError(
        _ expected: StripeConnectOAuthError, status: HTTPResponseStatus, json: String,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let client = StripeClient(apiKey: "sk_test_123") { _ in
            HTTPClientResponse(status: status, body: .bytes(ByteBuffer(string: json)))
        }

        do {
            _ = try await client.exchangeConnectOAuthCode("code")
            XCTFail("Expected OAuth exchange to fail", file: file, line: line)
        } catch let error as StripeConnectOAuthError {
            XCTAssertEqual(error, expected, file: file, line: line)
            XCTAssertFalse(String(describing: error).contains("sensitive details"), file: file, line: line)
        }
    }
}
