//
//  StripeRequest.swift
//  Stripe
//
//  Created by Anthony Castelli on 4/13/17.
//
//

import Foundation
import NIO
import NIOFoundationCompat
import NIOHTTP1
import AsyncHTTPClient

internal let APIBase = "https://api.stripe.com/"
internal let FilesAPIBase = "https://files.stripe.com/"
internal let APIVersion = "v1/"

extension HTTPClientRequest.Body {
    public static func string(_ string: String) -> Self {
        .bytes(.init(string: string))
    }
    
    public static func data(_ data: Data) -> Self {
        .bytes(.init(data: data))
    }
}

struct StripeAPIHandler {
    private let execute: (HTTPClientRequest) async throws -> HTTPClientResponse
    private let apiKey: String
    private let decoder = JSONDecoder()

    init(httpClient: HTTPClient, apiKey: String) {
        self.init(apiKey: apiKey) { request in
            try await httpClient.execute(request, timeout: .seconds(60))
        }
    }

    init(apiKey: String, execute: @escaping (HTTPClientRequest) async throws -> HTTPClientResponse) {
        self.execute = execute
        self.apiKey = apiKey
        decoder.dateDecodingStrategy = .secondsSince1970
        decoder.keyDecodingStrategy = .convertFromSnakeCase
    }

    func exchangeConnectOAuthCode(_ code: String) async throws -> String {
        let credentials = Data("\(apiKey):".utf8).base64EncodedString()
        var request = HTTPClientRequest(url: "https://connect.stripe.com/oauth/token")
        request.method = .POST
        request.headers = ["Authorization": "Basic \(credentials)",
                           "Content-Type": "application/x-www-form-urlencoded"]
        request.body = .string(["grant_type": "authorization_code", "code": code].queryParameters)

        let response = try await execute(request)
        let body = try await response.body.collect(upTo: 64 * 1024)
        if (200..<300).contains(response.status.code) {
            guard let result = try? decoder.decode(ConnectOAuthAccount.self, from: body),
                  !result.stripeUserId.isEmpty else {
                throw StripeConnectOAuthError.invalidResponse
            }
            return result.stripeUserId
        }

        guard let result = try? decoder.decode(ConnectOAuthFailure.self, from: body),
              !result.error.isEmpty else {
            throw StripeConnectOAuthError.invalidResponse
        }
        throw result.error == "invalid_grant"
            ? StripeConnectOAuthError.rejectedCode
            : StripeConnectOAuthError.api(code: result.error)
    }

    private struct ConnectOAuthAccount: Decodable {
        let stripeUserId: String
    }

    private struct ConnectOAuthFailure: Decodable {
        let error: String
    }
    
    func send<T: Codable>(method: HTTPMethod,
                          path: String,
                          query: String = "",
                          body: HTTPClientRequest.Body = .bytes(.init(string: "")),
                          headers: HTTPHeaders) async throws -> T {
                
        var _headers: HTTPHeaders = ["Stripe-Version": "2026-02-25.clover",
                                     "Authorization": "Bearer \(apiKey)",
                                     "Content-Type": "application/x-www-form-urlencoded"]
        headers.forEach { _headers.replaceOrAdd(name: $0.name, value: $0.value) }
            
        var request = HTTPClientRequest(url: "\(path)?\(query)")
        request.headers = _headers
        request.method = method
        request.body = body
        
        let response = try await execute(request)
        let responseData = try await response.body.collect(upTo: 1024 * 1024 * 100) // 500mb to account for data downloads.
        
        guard response.status == .ok else {
            let error = try self.decoder.decode(StripeError.self, from: responseData)
            throw error
        }
        return try self.decoder.decode(T.self, from: responseData)
    }
}
