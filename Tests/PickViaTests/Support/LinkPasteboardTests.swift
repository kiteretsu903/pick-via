import AppKit
import PickViaCore
import XCTest

@testable import PickViaRuntime

final class LinkPasteboardTests: XCTestCase {
  @MainActor
  func testExplicitWebURLsPreserveTypedPreferenceAndTextOrder() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let exact = "https://fixture.invalid/%2F?tag=one+two&tag=%2B#exact"
    let typed = NSPasteboardItem()
    typed.setString(exact, forType: .URL)
    typed.setString("https://alias.invalid", forType: .string)
    let text = NSPasteboardItem()
    text.setString("  http://fixture.invalid/second\r\n\nhttps://fixture.invalid/third#tail\n", forType: .string)
    XCTAssertTrue(board.writeObjects([typed, text]))
    let routes = try XCTUnwrap(LinkPasteboard.invocations(in: board))
    XCTAssertEqual(routes.map { $0.route.kind }, [.web, .web, .web])
    XCTAssertEqual(routes.map { $0.route.url.absoluteString }, [exact,
      "http://fixture.invalid/second", "https://fixture.invalid/third#tail"])
  }

  @MainActor
  func testNonWebAndMalformedLinesAreIgnoredWithoutBlockingValidLinks() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    for invalid in ["arbitrary text", "mailto:sample@example.invalid", "vscode:fixture.invalid",
      "javascript:alert(1)", "file:///tmp/fixture.txt", "https://fixture.invalid:99999999999/",
      "pickvia://choose?url=https%3A%2F%2Ffixture.invalid%2Fentry"] {
      board.clearContents()
      XCTAssertTrue(board.setString("https://fixture.invalid/valid\n" + invalid, forType: .string))
      let routes = try XCTUnwrap(LinkPasteboard.invocations(in: board))
      XCTAssertEqual(routes.map(\.route.url.absoluteString), ["https://fixture.invalid/valid"])

      board.clearContents()
      XCTAssertTrue(board.setString(invalid, forType: .string))
      XCTAssertNil(LinkPasteboard.invocations(in: board))
    }
  }

  @MainActor
  func testAcceptsInternationalizedTextWithoutRepairingMalformedURLs() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    XCTAssertTrue(board.setString("https://例.jp/%2F/こんにちは?x=例%2B+%25#例%23", forType: .string))
    XCTAssertEqual(LinkPasteboard.invocations(in: board)?.first?.route.url.absoluteString,
      "https://xn--fsq.jp/%2F/%E3%81%93%E3%82%93%E3%81%AB%E3%81%A1%E3%81%AF?x=%E4%BE%8B%2B+%25#%E4%BE%8B%23")
    board.clearContents()
    XCTAssertTrue(board.setString("https://e%78例.jp:0443/%2f", forType: .string))
    XCTAssertEqual(LinkPasteboard.invocations(in: board)?.first?.route.url.absoluteString, "https://xn--ex-rt3c.jp:0443/%2f")
    for invalid in ["https://例.jp/hello world", "https://例.jp/%foo", "https://例.jp/hello|world",
      "https://例.jp/abc#two#one", "https://例.jp/[abc]"] {
      board.clearContents()
      XCTAssertTrue(board.setString(invalid, forType: .string))
      XCTAssertNil(LinkPasteboard.invocations(in: board))
    }
  }

}
