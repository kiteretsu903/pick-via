import Foundation
import Testing
@testable import PickViaCore

struct RouteInvocationTests {
  @Test(arguments: ["pickvia://open", "PICKVIA://OPEN"])
  func preservesEscapingAndTheOriginalQueryOrder(prefix: String) throws {
    let address = URL(string: prefix + "?url=https%3A%2F%2Fexample.invalid%2Fa%252Fb%3Fx%3Da%2520b%26x%3Da%2Bb%23part%2523two")!
    let invocation = try RouteInvocation(url: address)
    #expect(invocation.intent == .applyRules)
    #expect(invocation.route.kind == .web)
    #expect(invocation.route.url.absoluteString == "https://example.invalid/a%2Fb?x=a%20b&x=a+b#part%23two")
  }

  @Test func chooserIntentPreservesMailBodyLineBreaks() throws {
    let address = URL(string: "pickvia://choose?url=mailto%3Aexample%40example.invalid%3Fbody%3DLine%25201%250D%250ALine%25202")!
    let invocation = try RouteInvocation(url: address)
    #expect(invocation.intent == .choose)
    #expect(invocation.route.kind == .mail)
    #expect(invocation.route.url.absoluteString == "mailto:example@example.invalid?body=Line%201%0D%0ALine%202")
  }

  @Test func nativeFilesUseTheOriginalURL() throws {
    let file = URL(filePath: "/private/tmp/Original #1.txt")
    let invocation = try RouteInvocation(nativeFileURL: file)
    #expect(invocation.route.kind == .file)
    #expect(invocation.route.url == file)
    #expect(invocation.intent == .applyRules)
  }

  @Test(arguments: [
    "pickvia://open", "pickvia://open?url=", "pickvia://open?url", "pickvia://settings?url=https://example.invalid",
    "pickvia://open?url=https://example.invalid&url=https://duplicated.invalid",
    "pickvia://open?url=https://example.invalid&target=other", "pickvia://open?url=https://example.invalid#outer",
    "pickvia://open/extra?url=https://example.invalid", "pickvia://operator@open?url=https://example.invalid",
    "pickvia://open:10?url=https://example.invalid", "pickvia://open?url=https://example.invalid/%0A",
    "pickvia://open:?url=https://example.invalid", "pickvia://open:9223372036854775808?url=https://example.invalid",
    "pickvia://open?url=file%3A%2F%2F%2Ftmp%2Fexample", "pickvia://open?url=https%3A%2F%2F",
    "pickvia://open?url=pickvia%3Aopen%3Furl%3Dhttps%3A%2F%2Fexample.invalid",
    "pickvia://open-with-history?url=https://example.invalid", "pickvia:open?url=https://example.invalid"
  ])
  func rejectsMalformedInvocationsBeforeRouting(_ raw: String) throws {
    let url = try #require(URL(string: raw))
    #expect(throws: URLValidationError.invalidInvocation) { try RouteInvocation(url: url) }
  }
}
