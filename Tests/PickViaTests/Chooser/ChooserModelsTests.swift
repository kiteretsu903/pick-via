import XCTest

@testable import PickViaRuntime
@testable import PickViaSettingsUI
@testable import PickViaCore

final class ChooserModelsTests: XCTestCase {
  @MainActor
  func testSavedRoutingNamesAnAppEvenWhenOnlyOneProfileIsEligible() {
    let target = RouteTarget(id: "chrome-work", browserID: Fixtures.chrome.id, label: "Work",
      profileIdentifier: "Profile 2", profileDisplayName: "Work", mode: .normal, isEnabled: true,
      sortOrder: 0, origin: .detected, availability: .available)
    let snapshot = RoutingTargetSnapshot(applications: [Fixtures.chrome], targets: [target])
    XCTAssertEqual(routingTargetNames(snapshot)[target.id], "Google Chrome · Work")
  }

  func testChooserRehearsalsDoNotExposeLiveRequestActions() {
    for (kind, input, title) in [
      (RouteKind.web, "https://fixture.invalid/sample", "Browser Chooser Preview"),
      (.mail, "mailto:sample@fixture.invalid", "Mail Chooser Preview"),
    ] {
      let request = RoutingRequest(kind: kind, url: URL(string: input)!, isPreview: true)
      let preview = ChooserPresentation.make(request: request, applications: [], targets: [])
      XCTAssertEqual(preview.heading, title)
      XCTAssertNil(preview.displayURL)
      XCTAssertFalse(preview.showsCopyAction)
      XCTAssertFalse(preview.allowsDetails)
      XCTAssertEqual(preview.controls(showingDetails: false), [.cancel])
    }
  }

  func testMailPresentationUsesDirectApplicationRowsAndNoRequestPreview() {
    let presentation = ChooserPresentation.make(
      request: Fixtures.mailRequest,
      applications: [Fixtures.appleMail, Fixtures.outlook],
      targets: [Fixtures.appleMailTarget, Fixtures.outlookTarget]
    )

    XCTAssertEqual(presentation.kind, .mail)
    XCTAssertEqual(presentation.heading, "Open email with")
    XCTAssertNil(presentation.displayURL)
    XCTAssertFalse(presentation.showsCopyAction)
    XCTAssertEqual(presentation.groups.count, 2)
    XCTAssertTrue(
      presentation.groups.allSatisfy {
        if case .direct = $0 { true } else { false }
      })
    XCTAssertNil(presentation.selectedIndex)
  }

  func testMailPresentationFollowsTargetOrderWhenApplicationOrderIsOpposite() {
    let outlookFirst = RouteTarget(
      id: Fixtures.outlookTarget.id,
      applicationID: Fixtures.outlookTarget.applicationID,
      label: Fixtures.outlookTarget.label,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available,
      capability: .mail
    )
    let appleMailSecond = RouteTarget(
      id: Fixtures.appleMailTarget.id,
      applicationID: Fixtures.appleMailTarget.applicationID,
      label: Fixtures.appleMailTarget.label,
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .available,
      capability: .mail
    )

    let presentation = ChooserPresentation.make(
      request: Fixtures.mailRequest,
      applications: [Fixtures.appleMail, Fixtures.outlook],
      targets: [outlookFirst, appleMailSecond]
    )

    XCTAssertEqual(
      presentation.rows.map(\.targetID),
      [Fixtures.outlookTarget.id, Fixtures.appleMailTarget.id]
    )
  }

  func testMailPresentationNeverLeaksURLIntoVisibleStrings() {
    let presentation = Fixtures.mailPresentation(
      "mailto:person@example.com?subject=Secret&body=Private"
    )
    let visible = [
      presentation.heading,
      presentation.displayURL ?? "",
      presentation.emptyStateMessage,
      presentation.errorMessage ?? "",
    ].joined(separator: " ")

    XCTAssertFalse(visible.contains("person@example.com"))
    XCTAssertFalse(visible.contains("Secret"))
    XCTAssertFalse(visible.contains("Private"))
  }

  func testWebDetailsStripCredentialsWithoutChangingTheOriginalRequest() throws {
    let original = try XCTUnwrap(URL(string: "https://person:secret@example.com/a?q=hello%20there#one"))
    let presentation = ChooserPresentation.make(request: .init(kind: .web, url: original), applications: [], targets: [])
    XCTAssertEqual(presentation.previewURL(original), "https://example.com/a?q=hello%20there#one")
    XCTAssertEqual(presentation.request.url, original)
    XCTAssertTrue(presentation.showsCopyAction)
    XCTAssertFalse(presentation.showsPayloadActions(showingDetails: true))
  }

  func testDualCapabilityApplicationOmitsEnabledMailTarget() {
    let presentation = makePresentation(
      applications: [Fixtures.dualCapabilityChrome],
      targets: [Fixtures.mail, Fixtures.work]
    )

    XCTAssertEqual(presentation.rows, [.target("work", shortcut: .number(1))])
    XCTAssertEqual(
      presentation.groups,
      [.direct(browserID: "chrome", row: .target("work", shortcut: .number(1)))]
    )
  }

  func testBrowserWithOneTargetIsDirectRow() {
    let presentation = makePresentation(
      applications: [Fixtures.chrome],
      targets: [Fixtures.work]
    )

    XCTAssertEqual(
      presentation.groups,
      [.direct(browserID: "chrome", row: .target("work", shortcut: .number(1)))]
    )
  }

  func testMultipleTargetsGroupUnderBrowserAndReceiveShortcuts() {
    let presentation = makePresentation(
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal]
    )

    XCTAssertEqual(
      presentation.groups,
      [
        .group(
          browserID: "chrome",
          rows: [
            .target("work", shortcut: .number(1)),
            .target("personal", shortcut: .number(2)),
          ]
        )
      ]
    )
  }

  func testIdenticalCustomLabelsIdentifyTheApplicationInDirectRows() {
    let other = RoutedApplication(
      id: "edge", family: .chromium, displayName: "Microsoft Edge",
      bundleIdentifier: "com.microsoft.edgemac",
      applicationURL: URL(fileURLWithPath: "/Applications/Microsoft Edge.app"),
      executableURL: nil, isAvailable: true)
    let first = Fixtures.target(id: "first", label: "Work")
    let second = Fixtures.target(id: "second", browserID: other.id, label: "Work")
    let presentation = makePresentation(
      applications: [Fixtures.chrome, other], targets: [first, second])
    XCTAssertEqual(presentation.distinctLabels()[first.id], "Work (\(Fixtures.chrome.displayName))")
    XCTAssertEqual(presentation.distinctLabels()[second.id], "Work (\(other.displayName))")
    let hidden = Fixtures.target(id: second.id, browserID: other.id, label: "Work", isEnabled: false)
    let review = ChooserPresentation.distinctLabels(applications: [Fixtures.chrome, other], targets: [first, hidden])
    XCTAssertEqual(review, presentation.distinctLabels())
  }

  func testCustomFilePickerNameUsesTheSavedName() {
    let app = Fixtures.chrome
    let choice = FileApplicationChoice(bundleIdentifier: app.bundleIdentifier)
    let target = FileCatalog.target(for: app, in: UUID(), choice: choice)
    XCTAssertEqual(ChooserPresentation.label(for: target, applicationName: app.displayName, style: nil), target.label)
    let style = PickerTargetStyle(name: String(repeating: "A", count: 80))
    XCTAssertEqual(ChooserPresentation.label(for: target, applicationName: app.displayName, style: style), style.name)
  }

  func testCustomPickerNamesCannotCollideWithGeneratedDisambiguation() throws {
    let apps = ["First", "Second", "Third"].map { name in
      RoutedApplication(id: name, displayName: name, bundleIdentifier: "test.\(name)",
        capabilities: [.file(isAvailable: true)], applicationURL: URL(filePath: "/\(name).app"))
    }
    let targets = apps.map { FileCatalog.target(for: $0, in: UUID(), choice: nil) }
    let styles: [RouteTarget.ID: PickerTargetStyle] = [targets[0].id: .init(name: "Desk"),
      targets[1].id: .init(name: "Desk"), targets[2].id: .init(name: "Desk (First)")]
    let labels = ChooserPresentation.distinctLabels(applications: apps, targets: targets, styles: styles)
    XCTAssertEqual(labels[targets[0].id], "Desk (1)")
    XCTAssertEqual(labels[targets[1].id], "Desk (Second)")
    XCTAssertNil(labels[targets[2].id])
  }

  func testDisabledUnavailableAndMissingBrowserTargetsAreOmitted() {
    let presentation = makePresentation(
      applications: [Fixtures.chrome, Fixtures.missingBrowser],
      targets: [
        Fixtures.work,
        Fixtures.target(id: "disabled", isEnabled: false),
        Fixtures.target(id: "unavailable", availability: .unavailable),
        Fixtures.target(id: "missing-app", browserID: "missing"),
        Fixtures.target(id: "missing-browser", browserID: "missing-browser"),
      ]
    )

    XCTAssertEqual(presentation.rows, [.target("work", shortcut: .number(1))])
    XCTAssertEqual(
      presentation.groups,
      [.direct(browserID: "chrome", row: .target("work", shortcut: .number(1)))]
    )
  }

  func testTargetSortOrderIsStableForTies() {
    let presentation = makePresentation(
      applications: [Fixtures.chrome],
      targets: [
        Fixtures.target(id: "later", sortOrder: 2),
        Fixtures.target(id: "tie-a", sortOrder: 1),
        Fixtures.target(id: "tie-b", sortOrder: 1),
        Fixtures.target(id: "first", sortOrder: 0),
      ]
    )

    XCTAssertEqual(
      presentation.rows.map(\.targetID),
      ["first", "tie-a", "tie-b", "later"]
    )
  }

  func testShortcutsUseNumbersThenLettersAndStopAfterZ() {
    let targets = (0..<36).map {
      Fixtures.target(id: "target-\($0)", sortOrder: $0)
    }
    let presentation = makePresentation(applications: [Fixtures.chrome], targets: targets)

    XCTAssertEqual(presentation.rows[0].shortcut, .number(1))
    XCTAssertEqual(presentation.rows[8].shortcut, .number(9))
    XCTAssertEqual(presentation.rows[9].shortcut, .letter("A"))
    XCTAssertEqual(presentation.rows[34].shortcut, .letter("Z"))
    XCTAssertNil(presentation.rows[35].shortcut)
    XCTAssertEqual(
      presentation.rows.compactMap { $0.shortcut?.label },
      (1...9).map(String.init) + Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init)
    )
  }

  func testShortcutParserAcceptsOnlyASCIINumbersAndLetters() {
    XCTAssertEqual(ChooserShortcut.parse("0"), .number(0))
    XCTAssertEqual(ChooserShortcut.parse("1"), .number(1))
    XCTAssertEqual(ChooserShortcut.parse("9"), .number(9))
    XCTAssertEqual(ChooserShortcut.parse("A"), .letter("A"))
    XCTAssertEqual(ChooserShortcut.parse("Z"), .letter("Z"))
    XCTAssertEqual(ChooserShortcut.parse("a"), .letter("A"))
    XCTAssertEqual(ChooserShortcut.parse("z"), .letter("Z"))

    for character: Character in ["١", "１", "ı", "-"] {
      XCTAssertNil(ChooserShortcut.parse(character), "Unexpected shortcut for \(character)")
    }
    XCTAssertNil(ChooserShortcut.parse(nil))
  }

  func testFilteringOccursBeforeShortcutAssignmentWithoutGaps() {
    var targets = (0..<10).map {
      Fixtures.target(id: "target-\($0)", sortOrder: $0 + 1)
    }
    targets.append(Fixtures.target(id: "disabled", isEnabled: false, sortOrder: 0))
    targets.append(
      Fixtures.target(id: "unavailable", sortOrder: 0, availability: .unavailable)
    )

    let presentation = makePresentation(applications: [Fixtures.chrome], targets: targets)

    XCTAssertEqual(presentation.rows.first?.shortcut, .number(1))
    XCTAssertEqual(presentation.rows.last?.shortcut, .letter("A"))
  }

  func testAssignedKeyTakesPriorityWithoutDuplicatingAutomaticHint() {
    let presentation = ChooserPresentation.make(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal],
      assignedKeys: ["personal": "1", "not-visible": "2"]
    )

    XCTAssertNil(presentation.rows.first?.shortcut)
    XCTAssertEqual(presentation.rows.last?.shortcut, .number(1))
    XCTAssertEqual(presentation.handle(.shortcut(.number(1))), .select("personal"))
  }

  func testPresentationStartsNeutralAndReturnDoesNothing() {
    let presentation = makePresentation(
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal]
    )

    XCTAssertNil(presentation.selectedIndex)
    XCTAssertEqual(presentation.handle(.returnKey), .none)
  }

  func testDownFromNeutralSelectsFirstThenWraps() {
    var presentation = makePresentation(
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal]
    )

    presentation.moveSelection(.down)
    XCTAssertEqual(presentation.selectedIndex, 0)
    presentation.moveSelection(.up)
    XCTAssertEqual(presentation.selectedIndex, 1)
    presentation.moveSelection(.down)
    XCTAssertEqual(presentation.selectedIndex, 0)
  }

  func testUpFromNeutralSelectsLast() {
    var presentation = makePresentation(
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal]
    )

    presentation.moveSelection(.up)

    XCTAssertEqual(presentation.selectedIndex, 1)
  }

  func testReturnSelectsExplicitCurrentRowAndEscapeCancels() {
    var presentation = makePresentation(
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal]
    )
    presentation.moveSelection(.down)
    presentation.moveSelection(.down)

    XCTAssertEqual(presentation.handle(.returnKey), .select("personal"))
    XCTAssertEqual(presentation.handle(.escape), .cancel)
  }

  func testShortcutKeySelectsMatchingNumberAndLetter() {
    let targets = (0..<10).map {
      Fixtures.target(id: "target-\($0)", sortOrder: $0)
    }
    let presentation = makePresentation(applications: [Fixtures.chrome], targets: targets)

    XCTAssertEqual(presentation.handle(.shortcut(.number(2))), .select("target-1"))
    XCTAssertEqual(presentation.handle(.shortcut(.letter("A"))), .select("target-9"))
    XCTAssertEqual(presentation.handle(.shortcut(.letter("Z"))), .none)
  }

  func testTargetAfterZRemainsReachableWithArrowAndReturn() {
    let targets = (0..<36).map {
      Fixtures.target(id: "target-\($0)", sortOrder: $0)
    }
    var presentation = makePresentation(applications: [Fixtures.chrome], targets: targets)

    XCTAssertNil(presentation.rows[35].shortcut)
    presentation.moveSelection(.up)
    XCTAssertEqual(presentation.handle(.returnKey), .select("target-35"))
  }

  func testErrorStatePreservesCurrentSelection() {
    var presentation = makePresentation(
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal]
    )
    presentation.moveSelection(.down)
    presentation.moveSelection(.down)

    presentation.setError(LaunchFailure(message: "Safe launch error"))

    XCTAssertEqual(presentation.selectedIndex, 1)
    XCTAssertEqual(presentation.errorMessage, "Safe launch error")
  }

  func testMakePreservesExplicitSelectionAcrossRerender() {
    let presentation = ChooserPresentation.make(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal],
      error: LaunchFailure(message: "Safe launch error"),
      preservingSelection: "personal"
    )

    XCTAssertEqual(presentation.selectedIndex, 1)
  }

  func testMakePreservesNeutralSelectionAcrossRerender() {
    let presentation = ChooserPresentation.make(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal],
      error: LaunchFailure(message: "Safe launch error"),
      preservingSelection: nil
    )

    XCTAssertNil(presentation.selectedIndex)
  }

  func testMakeDropsSelectionWhenPreservedTargetIsMissing() {
    let presentation = ChooserPresentation.make(
      request: Fixtures.request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work, Fixtures.personal],
      preservingSelection: "missing"
    )

    XCTAssertNil(presentation.selectedIndex)
  }

  func testDisplayURLRemovesCredentials() throws {
    let request = RoutingRequest(
      kind: .web,
      url: try XCTUnwrap(URL(string: "https://person:secret@example.com/private?q=1")))

    let presentation = ChooserPresentation.make(
      request: request,
      applications: [Fixtures.chrome],
      targets: [Fixtures.work]
    )

    XCTAssertEqual(presentation.displayURL, "https://example.com/private?q=1")
  }

  private func makePresentation(
    applications: [RoutedApplication],
    targets: [RouteTarget]
  ) -> ChooserPresentation {
    ChooserPresentation.make(
      request: Fixtures.request,
      applications: applications,
      targets: targets
    )
  }
}

private enum Fixtures {
  static let request = RoutingRequest(
    kind: .web,
    url: URL(string: "https://example.com/a")!
  )

  static let mailRequest = RoutingRequest(
    kind: .mail,
    url: URL(string: "mailto:person@example.com")!
  )

  static let chrome = RoutedApplication(
    id: "chrome",
    family: .chromium,
    displayName: "Google Chrome",
    bundleIdentifier: "com.google.Chrome",
    applicationURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
    executableURL: nil,
    isAvailable: true
  )

  static let appleMail = RoutedApplication(
    id: "apple-mail",
    displayName: "Mail",
    bundleIdentifier: "com.apple.mail",
    capabilities: [.mail(isAvailable: true)],
    applicationURL: URL(fileURLWithPath: "/System/Applications/Mail.app")
  )

  static let outlook = RoutedApplication(
    id: "outlook",
    displayName: "Microsoft Outlook",
    bundleIdentifier: "com.microsoft.Outlook",
    capabilities: [.mail(isAvailable: true)],
    applicationURL: URL(fileURLWithPath: "/Applications/Microsoft Outlook.app")
  )

  static let appleMailTarget = RouteTarget(
    id: RouteTarget.mailID(bundleIdentifier: appleMail.bundleIdentifier),
    applicationID: appleMail.id,
    label: appleMail.displayName,
    isEnabled: true,
    sortOrder: 0,
    origin: .detected,
    availability: .available,
    capability: .mail
  )

  static let outlookTarget = RouteTarget(
    id: RouteTarget.mailID(bundleIdentifier: outlook.bundleIdentifier),
    applicationID: outlook.id,
    label: outlook.displayName,
    isEnabled: true,
    sortOrder: 1,
    origin: .detected,
    availability: .available,
    capability: .mail
  )

  static let dualCapabilityChrome = RoutedApplication(
    id: chrome.id,
    displayName: chrome.displayName,
    bundleIdentifier: chrome.bundleIdentifier,
    capabilities: [
      .browser(family: .chromium, isAvailable: true),
      .mail(isAvailable: true),
    ],
    applicationURL: chrome.applicationURL
  )

  static let missingBrowser = RoutedApplication(
    id: "missing-browser",
    family: .firefox,
    displayName: "Missing Browser",
    bundleIdentifier: "example.missing",
    applicationURL: URL(fileURLWithPath: "/Applications/Missing.app"),
    executableURL: nil,
    isAvailable: false
  )

  static let work = target(id: "work", label: "Work", sortOrder: 0)
  static let personal = target(id: "personal", label: "Personal", sortOrder: 1)
  static let mail = RouteTarget(
    id: RouteTarget.mailID(bundleIdentifier: dualCapabilityChrome.bundleIdentifier),
    applicationID: dualCapabilityChrome.id,
    label: "Google Chrome Mail",
    isEnabled: true,
    sortOrder: 2,
    origin: .detected,
    availability: .available,
    capability: .mail
  )

  static func mailPresentation(_ url: String) -> ChooserPresentation {
    ChooserPresentation.make(
      request: RoutingRequest(kind: .mail, url: URL(string: url)!),
      applications: [appleMail, outlook],
      targets: [appleMailTarget, outlookTarget]
    )
  }

  static func target(
    id: String,
    browserID: String = "chrome",
    label: String? = nil,
    isEnabled: Bool = true,
    sortOrder: Int = 0,
    availability: TargetAvailability = .available
  ) -> RouteTarget {
    RouteTarget(
      id: id,
      browserID: browserID,
      label: label ?? id,
      profileIdentifier: id,
      profileDisplayName: label ?? id,
      mode: .normal,
      isEnabled: isEnabled,
      sortOrder: sortOrder,
      origin: .detected,
      availability: availability
    )
  }
}
