import XCTest
import AsyncHTTPClient
import NIOCore
import NIOHTTP1
@testable import StripeKit

final class ConnectCheckoutDecodingTests: XCTestCase {
    private final class RequestRecorder {
        var requests: [(request: HTTPClientRequest, body: String)] = []
    }

    private func client(responding json: String, recorder: RequestRecorder = RequestRecorder()) -> StripeClient {
        StripeClient(apiKey: "sk_test_123") { request in
            var body = ""
            if let requestBody = request.body {
                var collected = try await requestBody.collect(upTo: 1024 * 1024)
                body = collected.readString(length: collected.readableBytes) ?? ""
            }
            recorder.requests.append((request, body))
            return HTTPClientResponse(status: .ok, body: .bytes(ByteBuffer(string: json)))
        }
    }

    // Shape of a Clover (2026-02-25) checkout.session with shipping and automatic tax.
    private let cloverSession = """
    {
      "id": "cs_test_a1",
      "object": "checkout.session",
      "created": 1767100000,
      "mode": "payment",
      "status": "complete",
      "payment_status": "paid",
      "submit_type": "subscribe",
      "ui_mode": "hosted",
      "automatic_tax": { "enabled": true, "status": "complete" },
      "collected_information": {
        "business_name": "Acme GmbH",
        "individual_name": null,
        "shipping_details": {
          "name": "Jane Doe",
          "address": { "city": "Berlin", "country": "DE", "line1": "Hauptstr. 1", "postal_code": "10115" }
        }
      },
      "customer_details": {
        "email": "jane@example.com",
        "name": "Jane Doe",
        "business_name": "Acme GmbH",
        "individual_name": "Jane Doe",
        "tax_exempt": "none",
        "tax_ids": [{ "type": "eu_vat", "value": "123" }, { "type": "zz_future_id", "value": "456" }]
      },
      "shipping_options": [
        { "shipping_amount": 500, "shipping_rate": "shr_123" }
      ],
      "total_details": {
        "amount_discount": 0,
        "amount_shipping": 500,
        "amount_tax": 190,
        "breakdown": {
          "discounts": [],
          "taxes": [
            {
              "amount": 190,
              "taxability_reason": "standard_rated",
              "taxable_amount": 1000,
              "rate": {
                "id": "txr_123",
                "object": "tax_rate",
                "created": 1767100000,
                "percentage": 19.0,
                "inclusive": false,
                "tax_type": "gst"
              }
            }
          ]
        }
      }
    }
    """

    func testDecodesCloverCheckoutSession() async throws {
        let session = try await client(responding: cloverSession).sessions.retrieve(id: "cs_test_a1", expand: nil)

        XCTAssertNil(session.shippingDetails)
        XCTAssertEqual(session.collectedInformation?.businessName, "Acme GmbH")
        XCTAssertEqual(session.collectedInformation?.shippingDetails?.name, "Jane Doe")
        XCTAssertEqual(session.collectedInformation?.shippingDetails?.address?.postalCode, "10115")
        XCTAssertEqual(session.customerDetails?.businessName, "Acme GmbH")
        XCTAssertEqual(session.customerDetails?.individualName, "Jane Doe")
        XCTAssertEqual(session.customerDetails?.taxIds?.map(\.type), [.euVat, .unknown])
        XCTAssertEqual(session.shippingOptions?.first?.shippingAmount, 500)
        XCTAssertEqual(session.submitType, .subscribe)

        let tax = try XCTUnwrap(session.totalDetails?.breakdown?.taxes?.first)
        XCTAssertEqual(tax.taxabilityReason, "standard_rated")
        XCTAssertEqual(tax.taxableAmount, 1000)
        XCTAssertNil(tax.rate?.taxType)
    }

    func testDecodesAccountWithUnknownDisabledReason() async throws {
        let json = """
        {
          "id": "acct_123",
          "object": "account",
          "type": "standard",
          "charges_enabled": false,
          "payouts_enabled": false,
          "details_submitted": true,
          "requirements": {
            "currently_due": ["external_account"],
            "disabled_reason": "requirements.some_future_reason",
            "errors": [
              { "code": "some_future_error_code", "reason": "Something new", "requirement": "external_account" }
            ]
          }
        }
        """
        let account = try await client(responding: json).connectAccounts.retrieve(account: "acct_123")

        XCTAssertEqual(account.requirements?.disabledReason, .other)
        XCTAssertNil(account.requirements?.errors?.first?.code)
        XCTAssertEqual(account.requirements?.errors?.first?.requirement, "external_account")
        XCTAssertEqual(account.requirements?.currentlyDue, ["external_account"])
    }

    func testKnownDisabledReasonStillDecodes() throws {
        let data = Data(#"["rejected.fraud", "requirements.past_due"]"#.utf8)
        let reasons = try JSONDecoder().decode([ConnectAccountRequirementsDisabledReason].self, from: data)
        XCTAssertEqual(reasons, [.rejectedFraud, .requirementsPastDue])
    }

    func testRefundWithUnrecognizedStatusDecodes() async throws {
        let json = """
        { "id": "re_123", "object": "refund", "created": 1767100000, "amount": 1000, "status": "requires_action" }
        """
        let refund = try await client(responding: json).refunds.retrieve(refund: "re_123", expand: nil)

        XCTAssertNil(refund.status)
        XCTAssertEqual(refund.amount, 1000)
    }

    func testRefundWithKnownStatusDecodes() async throws {
        let json = """
        { "id": "re_123", "object": "refund", "created": 1767100000, "status": "succeeded" }
        """
        let refund = try await client(responding: json).refunds.retrieve(refund: "re_123", expand: nil)

        XCTAssertEqual(refund.status, .succeeded)
    }

    func testAccountLinkSendsReturnURL() async throws {
        let recorder = RequestRecorder()
        let json = #"{"object": "account_link", "created": 1767100000, "expires_at": 1767100300, "url": "https://connect.stripe.com/setup/s/abc"}"#
        let link = try await client(responding: json, recorder: recorder).accountLinks.create(account: "acct_123",
                                                                                             refreshUrl: "https://example.com/refresh",
                                                                                             returnUrl: "https://example.com/return",
                                                                                             type: .accountOnboarding,
                                                                                             collect: nil)

        XCTAssertEqual(link.url, "https://connect.stripe.com/setup/s/abc")
        let sent = try XCTUnwrap(recorder.requests.first)
        XCTAssertEqual(sent.request.method, .POST)
        XCTAssertTrue(sent.request.url.hasPrefix("https://api.stripe.com/v1/account_links"))
        XCTAssertEqual(sent.request.headers.first(name: "Authorization"), "Bearer sk_test_123")

        var components = URLComponents()
        components.percentEncodedQuery = sent.body
        let params = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(params["return_url"], "https://example.com/return")
        XCTAssertEqual(params["refresh_url"], "https://example.com/refresh")
        XCTAssertEqual(params["account"], "acct_123")
        XCTAssertEqual(params["type"], "account_onboarding")
        XCTAssertNil(params["success_url"])
    }
}
