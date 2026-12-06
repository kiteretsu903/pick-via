#if PICKVIA_E2E_AUTOMATION
  import AppKit
  import ApplicationServices
  import Foundation
  import PickViaCore

  @MainActor
  final class E2ECoreChooser {
    private enum Input: String, CaseIterable { case web, mail, file, cancel }
    private static let groupID = UUID(uuidString: "B239D665-23FA-4DDE-897B-4E857D452A22")!
    private let directory: URL
    let pasteboard: NSPasteboard
    private let work = "dev.bozhenpeng.PickVia.E2E.ReceiverWork"
    private let personal = "dev.bozhenpeng.PickVia.E2E.ReceiverPersonal"

    init?(directory: URL) {
      guard Self.marker(directory.appending(path: "run-core-chooser"))
        || Self.marker(directory.appending(path: "run-core-settings")) else { return nil }
      self.directory = directory
      pasteboard = .withUniqueName()
    }

    func run(_ picker: ChooserPanelController, settings: RoutingPolicySettings,
      settingsAction: SettingsNavigationAction) async {
      defer { pasteboard.releaseGlobally() }
      if Self.marker(directory.appending(path: "run-core-settings")) {
        await E2ECoreSettings(directory: directory, action: settingsAction).run()
        return
      }
      do {
        let phase = try String(contentsOf: directory.appending(path: "core-chooser-phase"), encoding: .utf8)
        guard ["first", "restart"].contains(phase) else { throw Failure("phase") }
        if phase == "first" { try saveFileChoices(settings) }
        try verifySavedFileChoices(settings)
        try report("setup-\(phase)")
        for input in Input.allCases {
          let url = address(for: input)
          let active = try await wait("\(phase)-\(input.rawValue)") {
            picker.activePickerForFixture.flatMap { $0.presentation.request.url == url ? $0 : nil }
          }
          let requestID = active.presentation.request.id
          let panel = active.window
          guard panel.isVisible, panel.isKeyWindow, active.presentation.selectedIndex == nil else {
            throw Failure("neutral native picker for \(input.rawValue)")
          }
          try send("\r", code: 36, to: panel)
          pasteboard.clearContents()
          pasteboard.setString("core fixture sentinel", forType: .string)
          let before = pasteboard.changeCount
          try send("c", code: 8, modifiers: [.command, .option], to: panel)
          try send("c", code: 8, modifiers: .command, repeated: true, to: panel)
          guard pasteboard.changeCount == before else { throw Failure("modified or repeated Copy") }
          try send("c", code: 8, modifiers: .command, to: panel)
          if input == .web {
            guard pasteboard.string(forType: .string) == url.absoluteString else { throw Failure("original web Copy") }
          } else if pasteboard.changeCount != before {
            throw Failure("mail or file Copy")
          }
          if input == .mail {
            _ = try await wait("native mail heading") {
              E2ENativeAccessibility.element("chooser-heading").flatMap {
                E2ENativeAccessibility.text(of: $0) == active.presentation.heading ? true : nil
              }
            }
            guard active.presentation.allowsDetails, active.presentation.displayURL == nil,
              !visibleWindowText.contains(where: { $0.contains("DO_NOT_SHOW_CORE_BODY") }) else {
              throw Failure("mail payload is hidden")
            }
          }
          let copied = pasteboard.string(forType: .string)
          if active.presentation.allowsDetails {
            try send("i", code: 34, modifiers: .command, to: panel)
            if input == .mail {
              _ = try await wait("explicit native mail Details") {
                self.visibleWindowText.contains { $0.contains("DO_NOT_SHOW_CORE_BODY") } ? true : nil
              }
            }
            try send("c", code: 8, modifiers: .command, to: panel)
            guard pasteboard.string(forType: .string) == copied else { throw Failure("Copy while viewing Details") }
            try send("\u{1b}", code: 53, to: panel)
            guard picker.requestIDForFixture == requestID, panel.isVisible else { throw Failure("Details closed the request") }
            if input == .mail {
              _ = try await wait("mail payload hidden after Details") {
                let text = self.visibleWindowText
                return text.contains(active.presentation.heading)
                  && !text.contains { $0.contains("DO_NOT_SHOW_CORE_BODY") } ? true : nil
              }
            }
          }
          let fileIDs = [personal, work].map { FileCatalog.targetID(handlerID: Self.groupID, appID: $0) }
          if input == .file || input == .cancel {
            guard active.presentation.rows.map(\.targetID) == fileIDs,
              active.presentation.rows.map(\.shortcut?.label) == ["X", "W"] else {
              throw Failure("saved file order and keys: ids=\(active.presentation.rows.map(\.targetID)); keys=\(active.presentation.rows.map { $0.shortcut?.label ?? "none" }); error=\(active.presentation.errorMessage ?? "none")")
            }
          }
          try report("ready-\(phase)-\(input.rawValue)", requestID: requestID,
            keys: active.presentation.rows.compactMap(\.shortcut?.label), copiedValue: copied)
          _ = try await wait("continue \(input.rawValue)") {
            Self.marker(self.directory.appending(path: "core-chooser-continue-\(phase)-\(input.rawValue)")) ? true : nil
          }
          guard picker.requestIDForFixture == requestID else { throw Failure("request changed before explicit choice") }
          if input == .cancel {
            try send("\u{1b}", code: 53, to: panel)
          } else {
            let target = input == .web ? "com.google.Chrome||normal"
              : input == .mail ? RouteTarget.mailID(bundleIdentifier: personal) : fileIDs[0]
            guard let row = active.presentation.rows.first(where: { $0.targetID == target }), let key = row.shortcut?.label else {
              throw Failure("selected target and shortcut")
            }
            try send(key, code: 0, to: panel)
            try send(key, code: 0, repeated: true, to: panel)
          }
          _ = try await wait("settled \(input.rawValue)") { picker.requestIDForFixture != requestID ? true : nil }
          try report("finished-\(phase)-\(input.rawValue)")
        }
        try report("complete-\(phase)")
      } catch is CancellationError {
        return
      } catch {
        try? report("failed", error: (error as? Failure)?.stage ?? String(describing: error))
      }
    }

    private func saveFileChoices(_ settings: RoutingPolicySettings) throws {
      try settings.save(RoutingPolicy(), for: .web)
      try settings.save(RoutingPolicy(), for: .mail)
      var group = FileHandler(id: Self.groupID, name: "Core text files", matches: [.fileExtension("txt")],
        applications: [work, personal].map { identifier in
          FileApplicationChoice(bundleIdentifier: identifier,
            applicationPath: directory.appending(path: identifier == work ? "Work Receiver.app" : "Personal Receiver.app").path)
        })
      group.pickerOrder = [personal, work]
      try settings.saveFileHandlers([group])
      let ids = Set([work, personal].map { FileCatalog.targetID(handlerID: group.id, appID: $0) })
      for (identifier, key) in [(personal, "X"), (work, "W")] {
        try settings.savePickerCustomization(key: key, style: .init(),
          for: FileCatalog.targetID(handlerID: group.id, appID: identifier), kind: .file, retaining: ids)
      }
    }

    private func verifySavedFileChoices(_ settings: RoutingPolicySettings) throws {
      guard let group = settings.fileHandlers.first(where: { $0.id == Self.groupID }),
        group.matches == [.fileExtension("txt")], group.pickerOrder == [personal, work],
        Set(group.applications.filter(\.isIncluded).map(\.id)) == Set([work, personal]),
        settings.policies.pickerKeys?.assignments(for: .file) == [
          FileCatalog.targetID(handlerID: group.id, appID: personal): "X",
          FileCatalog.targetID(handlerID: group.id, appID: work): "W"] else {
        throw Failure("saved file choices after launch")
      }
    }

    private func address(for input: Input) -> URL {
      switch input {
      case .web: URL(string: "https://core-chooser.fixture.invalid/original?q=one%2Btwo&tag=x&tag=y#exact%2F")!
      case .mail: URL(string: "mailto:fixture@core-chooser.fixture.invalid?subject=Hidden%20Subject&body=DO_NOT_SHOW_CORE_BODY%2B%25")!
      case .file: directory.appending(path: "files/Notes 100%.txt")
      case .cancel: directory.appending(path: "files/Cancel 100%.txt")
      }
    }

    private var visibleWindowText: [String] {
      E2ENativeAccessibility.elements().flatMap { element in
        [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute].compactMap {
          E2ENativeAccessibility.attribute(element, $0) as? String
        }
      }
    }

    private func send(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = [],
      repeated: Bool = false, to panel: NSWindow) throws {
      guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
        characters: characters, charactersIgnoringModifiers: characters, isARepeat: repeated, keyCode: code) else {
        throw Failure("native key event")
      }
      NSApp.sendEvent(event)
    }

    private static func marker(_ url: URL) -> Bool {
      let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
      return values?.isRegularFile == true && values?.isSymbolicLink == false && values?.fileSize == 0
    }

    private func wait<Value>(_ stage: String, _ read: () -> Value?) async throws -> Value {
      let deadline = ContinuousClock.now + .seconds(12)
      while ContinuousClock.now < deadline {
        guard Self.marker(directory.appending(path: "run-core-chooser")) else { throw CancellationError() }
        if let result = read() { return result }
        try await Task.sleep(for: .milliseconds(40))
      }
      throw Failure(stage)
    }

    private func report(_ stage: String, requestID: UUID? = nil, keys: [String]? = nil,
      copiedValue: String? = nil, error: String? = nil) throws {
      try JSONEncoder().encode(Report(pid: ProcessInfo.processInfo.processIdentifier, requestID: requestID,
        keys: keys, copiedValue: copiedValue, error: error))
        .write(to: directory.appending(path: "core-chooser-\(stage).json"), options: .atomic)
    }

    private struct Report: Encodable {
      let pid: Int32
      let requestID: UUID?
      let keys: [String]?
      let copiedValue: String?
      let error: String?
    }
    private struct Failure: Error { let stage: String; init(_ stage: String) { self.stage = stage } }
  }
#endif
