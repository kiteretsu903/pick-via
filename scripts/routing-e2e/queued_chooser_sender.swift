import AppKit
import CoreServices
import Foundation

@main
enum QueuedChooserSender {
  @MainActor
  static func main() throws {
    let arguments = CommandLine.arguments
    guard arguments.count == 4, let pid = pid_t(arguments[2]), pid > 0,
      let app = NSRunningApplication(processIdentifier: pid),
      app.bundleIdentifier == "dev.bozhenpeng.PickVia.E2E",
      let path = app.bundleURL?.resolvingSymlinksInPath(), path.path == arguments[1],
      Bundle(url: path)?.object(forInfoDictionaryKey: "PickViaE2EAutomation") as? Bool == true,
      let url = URL(string: arguments[3]),
      (url.scheme == "https" && url.host == "staging.fixture.invalid")
        || (url.scheme == "mailto" && url.path == "route-original@example.invalid")
    else { throw CocoaError(.fileReadInvalidFileName) }

    // GURL is the native open-URL event. Wait for the recipient's AppKit handler
    // before moving the chooser or Settings. The send never activates the app or prompts.
    let event = NSAppleEventDescriptor(eventClass: 0x4755_524c, eventID: 0x4755_524c,
      targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
      returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    event.setParam(NSAppleEventDescriptor(string: url.absoluteString), forKeyword: keyDirectObject)
    let options = NSAppleEventDescriptor.SendOptions(
      rawValue: UInt(kAEWaitReply | kAENeverInteract | kAEDoNotPromptForUserConsent))
    let reply = try event.sendEvent(options: options, timeout: 5)
    guard reply.eventClass == kCoreEventClass, reply.eventID == kAEAnswer else {
      throw CocoaError(.fileReadCorruptFile)
    }
    if let status = reply.paramDescriptor(forKeyword: keyErrorNumber), status.int32Value != 0 {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status.int32Value))
    }
  }
}
