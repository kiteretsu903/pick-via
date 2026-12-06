import AppKit

@main
enum PasteboardSender {
  @MainActor
  static func main() throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard arguments.count == 2, arguments[1].hasPrefix("pickvia-e2e-policy-"),
      !arguments[1].contains("/") else { throw CocoaError(.fileReadInvalidFileName) }
    let pasteboard = NSPasteboard(name: .init("dev.bozhenpeng.PickVia.E2E." + arguments[1]))
    if arguments[0] == "clear" {
      pasteboard.releaseGlobally()
      return
    }
    let text: String
    switch arguments[0] {
    case "clipboard":
      text = "https://entry.fixture.invalid/copied?q=one%2Btwo+three&k=1&k=2#exact\nhttps://entry.fixture.invalid/next?x=%25"
    case "bad-clipboard":
      text = "https://entry.fixture.invalid/never-sent\nOrdinary fixture text"
    case "bad-mailto":
      text = "https://entry.fixture.invalid/never-sent\nmailto:fixture@example.invalid"
    case "bad-scheme":
      text = "https://entry.fixture.invalid/never-sent\nzoommtg:fixture"
    case "bad-wrapper":
      text = "pickvia://open?url=https%3A%2F%2Fentry.fixture.invalid%2Fnever-sent"
    case "bad-rich":
      let rich = NSAttributedString(string: "Named fixture link", attributes: [.link: "https://entry.fixture.invalid/never-sent"])
      let bytes = try rich.data(from: NSRange(location: 0, length: rich.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
      let item = NSPasteboardItem()
      item.setData(bytes, forType: .rtf)
      pasteboard.clearContents()
      guard pasteboard.writeObjects([item]) else { throw CocoaError(.fileWriteUnknown) }
      return
    default: throw CocoaError(.fileReadInvalidFileName)
    }
    pasteboard.clearContents()
    guard pasteboard.setString(text, forType: .string) else { throw CocoaError(.fileWriteUnknown) }
  }
}
