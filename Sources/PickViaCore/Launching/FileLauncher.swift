import AppKit
import CoreServices
import Foundation

public enum FileRouteError: Error, Equatable, Sendable {
  case unavailable, targetUnavailable, dispatchFailed, possiblyOpened

  public var userMessage: String {
    switch self {
    case .unavailable: "The file is missing or cannot be accessed."
    case .targetUnavailable: "The selected app is unavailable. Choose another app or update its location in Files settings."
    case .dispatchFailed: "Could not confirm that the file opened. Check the selected app before trying again."
    case .possiblyOpened: "The file may have opened in another app. Check before choosing again."
    }
  }
}

public struct FileLauncher: Sendable {
  typealias OpenApplication = @Sendable (URL, NSWorkspace.OpenConfiguration) async throws
    -> (bundleIdentifier: String?, bundleURL: URL?, processIdentifier: Int32)

  private let catalog: FileCatalog
  private let openApplication: OpenApplication

  public init(catalog: FileCatalog = FileCatalog()) {
    self.init(catalog: catalog) { url, configuration in
      let receiver = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
      return (receiver.bundleIdentifier, receiver.bundleURL, receiver.processIdentifier)
    }
  }

  init(catalog: FileCatalog, openApplication: @escaping OpenApplication) {
    self.catalog = catalog
    self.openApplication = openApplication
  }

  public func launch(url: URL, application: RoutedApplication, target: RouteTarget) async throws -> BrowserLaunchObservation? {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    guard catalog.acceptsInput(url), RoutedFile(url: url) != nil else { throw FileRouteError.unavailable }
    guard case .file(let handlerID) = target.capability,
      target.isEnabled, target.availability == .available, target.applicationID == application.id,
      target.id == FileCatalog.targetID(handlerID: handlerID, appID: application.id)
    else { throw FileRouteError.targetUnavailable }
    guard let current = catalog.application(at: application.applicationURL), current.id == application.id else {
      throw FileRouteError.targetUnavailable
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.allowsRunningApplicationSubstitution = false
    configuration.appleEvent = documentEvent(for: url)
    let receiver: (bundleIdentifier: String?, bundleURL: URL?, processIdentifier: Int32)
    do {
      receiver = try await openApplication(current.applicationURL, configuration)
    } catch {
      throw FileRouteError.dispatchFailed
    }
    guard receiver.bundleIdentifier == current.bundleIdentifier,
      receiver.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == current.applicationURL.path
    else { throw FileRouteError.possiblyOpened }
    return BrowserLaunchObservation(processIdentifier: receiver.processIdentifier, mechanism: .workspace)
  }
}

func documentEvent(for file: URL) -> NSAppleEventDescriptor {
  let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenDocuments),
    targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
  let files = NSAppleEventDescriptor.list()
  files.insert(NSAppleEventDescriptor(fileURL: file), at: 1)
  event.setParam(files, forKeyword: AEKeyword(keyDirectObject))
  return event
}
