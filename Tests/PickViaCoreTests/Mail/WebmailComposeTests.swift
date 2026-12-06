import Foundation
import Testing

@testable import PickViaCore

struct WebmailComposeTests {
  @Test func browserHandlersWrapOneSanitizedMailtoAndKeepRepeatedCopies() throws {
    let input = try #require(URL(string:
      "MAILTO:sales%2Bwork@example.invalid,%22Comma%2C%20Local%22@example.invalid?" +
      "%74o=second%40example.invalid&cc=c%40example.invalid&CC=d%40example.invalid&" +
      "bcc=e%40example.invalid&subject=Caf%C3%A9%20%2B%20%25&body=one%0D%0Atwo%26%23&From=blocked"))
    let compose = try WebmailCompose(url: input)
    #expect(compose.to == ["sales+work@example.invalid", "\"Comma, Local\"@example.invalid", "second@example.invalid"])
    #expect(compose.cc == ["c@example.invalid", "d@example.invalid"])
    #expect(compose.bcc == ["e@example.invalid"])
    #expect(compose.subject == "Café + %")
    #expect(compose.body == "one\r\ntwo&#")
    for (provider, field) in [(WebmailProvider.gmail, "url"), (.fastmail, "mailto")] {
      let endpoint = try provider.composeURL(for: input)
      #expect(endpoint.host == provider.endpoint.host)
      #expect(endpoint.path == provider.endpoint.path)
      let query = try #require(URLComponents(url: endpoint, resolvingAgainstBaseURL: false)?.queryItems)
      let wrapped = try #require(query.first { $0.name == field }?.value)
      #expect(wrapped == "mailto:sales%2Bwork@example.invalid,%22Comma%2C%20Local%22@example.invalid,second@example.invalid?cc=c%40example.invalid%2Cd%40example.invalid&bcc=e%40example.invalid&subject=Caf%C3%A9%20%2B%20%25&body=one%0D%0Atwo%26%23")
      let reconstituted = try #require(URL(string: wrapped))
      #expect(try WebmailCompose(url: reconstituted) == compose)
    }
  }

  @Test func outlookEscapesLiteralPlusAndDeclinesUnsupportedCopies() throws {
    let input = try #require(URL(string: "mailto:?to=one+tag%40example.invalid&To=two%40example.invalid&subject=%26%20%C3%A9&body=%25%0D%0A%23"))
    for provider in [WebmailProvider.outlookWork, .outlookPersonal] {
      let result = try provider.composeURL(for: input)
      #expect(result.absoluteString == provider.endpoint.absoluteString +
        "?to=one%2Btag%40example.invalid%2Ctwo%40example.invalid&subject=%26%20%C3%A9&body=%25%0D%0A%23")
      let copied = try #require(URL(string: "mailto:one@example.invalid?cc=copy@example.invalid"))
      #expect(throws: WebmailComposeError.unsupportedCopyRecipients) { try provider.composeURL(for: copied) }
      #expect(try provider.composeURL(for: URL(string: "mailto:")!) == provider.endpoint)
    }
  }

  @Test func ambiguousOrMalformedFieldsAreRejectedWithoutAffectingNativeMailValidation() throws {
    for text in [
      "mailto:one@example.invalid?subject=&SuBJeCt=second", "mailto:a@example.invalid?body=first&body=second",
      "mailto:one@example.invalid?subject=%0Alater", "mailto:?to=one%0D%0A@example.invalid",
      "mailto:one@example.invalid?body=%FF", "mailto:one@example.invalid?to",
      "mailto:a@example.invalid#hidden", "mailto://one@example.invalid", "mailto:not-an-address",
      "mailto://%FF?to=one@example.invalid", "mailto://%FF?subject=fixture",
      "mailto:%22one%22%22two%22@example.invalid", "mailto:one@invalid..example",
    ] {
      let url = try #require(URL(string: text))
      #expect(try URLValidator.validate(url).kind == .mail)
      #expect(throws: WebmailComposeError.invalidMailLink) { try WebmailProvider.gmail.composeURL(for: url) }
    }
  }

  @Test func recipientRulesAndConversionAgreeOnQuotedAddressesAndEmptyRoles() throws {
    let input = try #require(URL(string:
      "mailto:%22Jane%2C%20HQ%22@work.invalid?Cc=%22Copy%40Desk%22%40work.invalid&" +
      "bcc=one%40mixed.invalid&to=&bcc="))
    let compose = try WebmailCompose(url: input)
    #expect(compose.to == ["\"Jane, HQ\"@work.invalid"])
    #expect(compose.cc == ["\"Copy@Desk\"@work.invalid"])
    #expect(compose.bcc == ["one@mixed.invalid"])
    #expect(RoutingCondition.mailRecipientDomains(in: input) == ["work.invalid", "work.invalid", "mixed.invalid"])
    let malformedBody = try #require(URL(string: "mailto:%22Jane%2C%20HQ%22@work.invalid?body=%FF"))
    #expect(RoutingCondition.mailRecipientDomains(in: malformedBody) == ["work.invalid"])
    #expect(throws: WebmailComposeError.invalidMailLink) { try WebmailProvider.gmail.composeURL(for: malformedBody) }
  }

  @Test func validAddressLiteralsRoundTripAndRemainUnclassifiedByDNSRules() throws {
    for address in ["fixture@%5B192.0.2.1%5D", "fixture@%5BIPv6%3A2001%3Adb8%3A%3A1%5D"] {
      let mail = "mailto:\(address)"
      let url = try #require(URL(string: mail))
      let gmail = try WebmailProvider.gmail.composeURL(for: url)
      #expect(URLComponents(url: gmail, resolvingAgainstBaseURL: false)?.queryItems?.last?.value == mail)
      #expect(RoutingCondition.mailRecipientDomains(in: url) == nil)
    }
    let invalid = try #require(URL(string: "mailto:fixture@%5BIPv6%3Agibberish%5D"))
    #expect(throws: WebmailComposeError.invalidMailLink) { try WebmailProvider.gmail.composeURL(for: invalid) }
  }

  @Test func currentWebmailDestinationsRoundTripAndRejectDuplicates() throws {
    var policies = RoutingPolicies()
    let target = WebmailDestination(provider: .gmail, browserTargetID: "browser-work")
    policies.webmailDestinations = [target]
    let roundTrip = try JSONDecoder().decode(RoutingPolicies.self, from: JSONEncoder().encode(policies))
    #expect(roundTrip == policies)
    policies.webmailDestinations = [target, target]
    #expect(throws: RoutingPolicyError.invalidWebmailDestination) { try policies.validate() }
  }
}
