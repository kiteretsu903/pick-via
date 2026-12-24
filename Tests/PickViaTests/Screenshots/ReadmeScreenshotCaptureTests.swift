import AppKit
import PickViaCore
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import PickViaRuntime
@testable import PickViaSettingsUI

/// Opt-in product screenshot capture using PickVia's real views and synthetic fixtures.
///
/// Invoke:
/// `PICKVIA_CAPTURE_README_SCREENSHOTS=1 PICKVIA_SCREENSHOT_OUTPUT_DIR=/private/tmp/pickvia-product-captures swift test --disable-sandbox --filter ReadmeScreenshotCaptureTests/testCaptureSyntheticReadmeScreenshots`
///
/// Requires a 2x Retina display and Screen Recording permission.
/// Approved PNGs belong in `docs/screenshots/`; settings, files settings, plus browser and mail
/// backdrop PNGs mirror to `site/assets/`. Keep `docs/screenshots/pickvia-chooser-backdrop.png`
/// unchanged unless changing visual direction.
///
/// Capture judgment: keep fixtures synthetic (no real profiles, emails, or local paths); force
/// Light Mode (`.aqua`) regardless of host theme; use a real active `NSWindow` with
/// `/usr/sbin/screencapture -l` for window and backdrop scenes rather than `cacheDisplay` (which
/// flattens live blur and Liquid Glass); inspect every PNG at 1:1 resolution before replacing
/// tracked assets.
@MainActor
final class ReadmeScreenshotCaptureTests: XCTestCase {
  func testBackdropPNGValidationRejectsNonRetinaDimensions() throws {
    let outputURL = FileManager.default.temporaryDirectory
      .appending(path: "pickvia-non-retina-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: outputURL) }

    let representation = try XCTUnwrap(
      NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 768,
        pixelsHigh: 512,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
      )
    )
    let data = try XCTUnwrap(representation.representation(using: .png, properties: [:]))
    try data.write(to: outputURL, options: .atomic)

    XCTAssertThrowsError(
      try validateCapturedPNG(
        at: outputURL,
        expectedPixelsWide: 1536,
        expectedPixelsHigh: 1024
      )
    ) { error in
      XCTAssertEqual(
        String(describing: error),
        "Captured PNG is 768x512 pixels; expected 1536x1024 pixels"
      )
    }
  }

  func testCaptureSyntheticReadmeScreenshots() throws {
    guard ProcessInfo.processInfo.environment["PICKVIA_CAPTURE_README_SCREENSHOTS"] == "1"
    else { throw XCTSkip("README screenshot capture is opt-in") }

    let fixture = ScreenshotFixture()
    let model = fixture.makeModel()
    model.load()

    let repositoryScreenshotsDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appending(path: "docs/screenshots", directoryHint: .isDirectory)
    let outputPath = try XCTUnwrap(
      ProcessInfo.processInfo.environment["PICKVIA_SCREENSHOT_OUTPUT_DIR"],
      "PICKVIA_SCREENSHOT_OUTPUT_DIR must be set to a review output directory"
    )
    guard !outputPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw ScreenshotCaptureError.invalidOutputDirectory
    }
    let outputDirectory = URL(fileURLWithPath: outputPath, isDirectory: true)
    try FileManager.default.createDirectory(
      at: outputDirectory,
      withIntermediateDirectories: true
    )

    let previousFrontmostApplication = NSWorkspace.shared.frontmostApplication
    let app = NSApplication.shared
    let previousAppAppearance = app.appearance
    let lightAppearance = NSAppearance(named: .aqua)
    app.setActivationPolicy(.regular)
    app.finishLaunching()
    app.appearance = lightAppearance
    defer {
      app.appearance = previousAppAppearance
      previousFrontmostApplication?.activate()
    }

    let browsersNavigation = SettingsNavigation(destination: .browsers)
    try captureSettingsWindow(
      rootView: SettingsRootView()
        .pickViaLocalization()
        .environment(model)
        .environment(browsersNavigation)
        .preferredColorScheme(.light),
      contentSize: NSSize(width: 780, height: 580),
      title: L10n.tr("Browsers"),
      appearance: lightAppearance,
      outputURL: outputDirectory.appending(path: "pickvia-settings@2x.png")
    )

    let filesNavigation = SettingsNavigation(destination: .files)
    filesNavigation.selectedFileHandler = fixture.primaryFileHandlerID
    try captureSettingsWindow(
      rootView: SettingsRootView()
        .pickViaLocalization()
        .environment(model)
        .environment(filesNavigation)
        .preferredColorScheme(.light),
      contentSize: NSSize(width: 780, height: 580),
      title: L10n.tr("Files"),
      appearance: lightAppearance,
      outputURL: outputDirectory.appending(path: "pickvia-files-settings@2x.png")
    )

    let browserPresentation = ChooserPresentation.make(
      request: RoutingRequest(
        kind: .web,
        url: URL(string: "https://example.com/projects/launch-plan")!
      ),
      applications: fixture.browserChooserApplications,
      targets: fixture.browserChooserTargets
    )
    try captureStandaloneView(
      ChooserView(
        presentation: browserPresentation,
        showsURL: true,
        density: .spacious,
        usesLiquidGlass: false,
        onSelection: { _ in },
        onCopyURL: {},
        onOpenSettings: { _ in },
        onCancel: {}
      )
      .preferredColorScheme(.light),
      appearance: lightAppearance,
      outputURL: outputDirectory.appending(path: "pickvia-browser-chooser@2x.png")
    )

    let mailPresentation = ChooserPresentation.make(
      request: RoutingRequest(
        kind: .mail,
        url: URL(string: "mailto:hello@example.com?subject=Project%20update")!
      ),
      applications: fixture.mailApplications,
      targets: fixture.mailTargets
    )
    try captureStandaloneView(
      ChooserView(
        presentation: mailPresentation,
        showsURL: false,
        density: .spacious,
        usesLiquidGlass: false,
        onSelection: { _ in },
        onCopyURL: {},
        onOpenSettings: { _ in },
        onCancel: {}
      )
      .preferredColorScheme(.light),
      appearance: lightAppearance,
      outputURL: outputDirectory.appending(path: "pickvia-mail-chooser@2x.png")
    )

    let backdropURL = repositoryScreenshotsDirectory.appending(path: "pickvia-chooser-backdrop.png")
    let backdrop = try XCTUnwrap(NSImage(contentsOf: backdropURL))
    try captureBackdropWindow(
      ZStack {
        Image(nsImage: backdrop)
          .resizable()
          .scaledToFill()
        ChooserView(
          presentation: browserPresentation,
          showsURL: true,
          density: .compact,
          onSelection: { _ in },
          onCopyURL: {},
          onOpenSettings: { _ in },
          onCancel: {}
        )
        .shadow(color: .black.opacity(0.3), radius: 22, y: 12)
      }
      .frame(width: 768, height: 512)
      .clipped()
      .preferredColorScheme(.light),
      appearance: lightAppearance,
      outputURL: outputDirectory.appending(path: "pickvia-browser-chooser-backdrop@2x.png")
    )
    try captureBackdropWindow(
      ZStack {
        Image(nsImage: backdrop)
          .resizable()
          .scaledToFill()
        ChooserView(
          presentation: mailPresentation,
          showsURL: false,
          density: .spacious,
          onSelection: { _ in },
          onCopyURL: {},
          onOpenSettings: { _ in },
          onCancel: {}
        )
        .shadow(color: .black.opacity(0.3), radius: 22, y: 12)
      }
      .frame(width: 768, height: 512)
      .clipped()
      .preferredColorScheme(.light),
      appearance: lightAppearance,
      outputURL: outputDirectory.appending(path: "pickvia-mail-chooser-backdrop@2x.png")
    )
  }

  private func captureSettingsWindow<Content: View>(
    rootView: Content,
    contentSize: NSSize,
    title: String,
    appearance: NSAppearance?,
    outputURL: URL
  ) throws {
    let hostingController = NSHostingController(rootView: rootView)
    let window = NSWindow(contentViewController: hostingController)
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
    window.toolbarStyle = .unified
    window.titleVisibility = .visible
    window.appearance = appearance
    window.title = title
    window.setContentSize(contentSize)
    window.center()
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    window.makeMain()
    defer { window.orderOut(nil) }
    pumpMainRunLoop(duration: 0.6)
    window.setContentSize(contentSize)
    window.title = title
    InitialWindowFocus.clearNonTextFirstResponder(in: window)
    if let focusedTable = Self.selectedTableViews(in: window.contentView).last {
      window.makeFirstResponder(focusedTable)
    }
    pumpMainRunLoop(duration: 0.4)
    guard window.backingScaleFactor == 2 else {
      throw ScreenshotCaptureError.unsupportedBackingScale(window.backingScaleFactor)
    }

    let capture = Process()
    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    capture.arguments = ["-x", "-o", "-l" + String(window.windowNumber), outputURL.path]
    try capture.run()
    capture.waitUntilExit()
    guard capture.terminationStatus == 0 else {
      throw ScreenshotCaptureError.screencaptureFailed(capture.terminationStatus)
    }
  }

  private func captureStandaloneView<Content: View>(
    _ rootView: Content,
    appearance: NSAppearance?,
    outputURL: URL
  ) throws {
    let hostingView = NSHostingView(rootView: rootView)
    hostingView.appearance = appearance
    let fittingSize = hostingView.fittingSize
    hostingView.frame = NSRect(origin: .zero, size: fittingSize)

    let panel = NSPanel(
      contentRect: hostingView.bounds,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.appearance = appearance
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.contentView = hostingView
    panel.orderFrontRegardless()
    defer { panel.orderOut(nil) }
    pumpMainRunLoop()

    try writePNG(of: hostingView, to: outputURL)
  }

  private func captureBackdropWindow<Content: View>(
    _ rootView: Content,
    appearance: NSAppearance?,
    outputURL: URL
  ) throws {
    let contentSize = NSSize(width: 768, height: 512)
    let hostingView = NSHostingView(rootView: rootView)
    hostingView.appearance = appearance
    hostingView.frame = NSRect(origin: .zero, size: contentSize)

    let window = ScreenshotBackdropWindow(
      contentRect: hostingView.bounds,
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.appearance = appearance
    window.isOpaque = true
    window.backgroundColor = .black
    window.contentView = hostingView
    window.center()
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    window.makeMain()
    defer { window.orderOut(nil) }
    pumpMainRunLoop(duration: 0.5)
    guard window.backingScaleFactor == 2 else {
      throw ScreenshotCaptureError.unsupportedBackingScale(window.backingScaleFactor)
    }

    let capture = Process()
    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    capture.arguments = ["-x", "-o", "-l" + String(window.windowNumber), outputURL.path]
    try capture.run()
    capture.waitUntilExit()
    guard capture.terminationStatus == 0 else {
      throw ScreenshotCaptureError.screencaptureFailed(capture.terminationStatus)
    }
    try validateCapturedPNG(
      at: outputURL,
      expectedPixelsWide: 1536,
      expectedPixelsHigh: 1024
    )
  }

  private func validateCapturedPNG(
    at outputURL: URL,
    expectedPixelsWide: Int,
    expectedPixelsHigh: Int
  ) throws {
    let data: Data
    do {
      data = try Data(contentsOf: outputURL)
    } catch {
      throw ScreenshotCaptureError.capturedPNGUnreadable(outputURL, error.localizedDescription)
    }
    guard let representation = NSBitmapImageRep(data: data) else {
      throw ScreenshotCaptureError.capturedPNGUnreadable(
        outputURL,
        "the file is not a decodable PNG"
      )
    }
    guard
      representation.pixelsWide == expectedPixelsWide,
      representation.pixelsHigh == expectedPixelsHigh
    else {
      throw ScreenshotCaptureError.unexpectedPNGDimensions(
        actualWidth: representation.pixelsWide,
        actualHeight: representation.pixelsHigh,
        expectedWidth: expectedPixelsWide,
        expectedHeight: expectedPixelsHigh
      )
    }
  }

  private func writePNG(of view: NSView, to outputURL: URL) throws {
    view.layoutSubtreeIfNeeded()
    let bounds = view.bounds
    let scale: CGFloat = 2
    guard
      let representation = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(bounds.width * scale),
        pixelsHigh: Int(bounds.height * scale),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
      )
    else {
      throw ScreenshotCaptureError.bitmapAllocationFailed
    }
    representation.size = bounds.size
    view.cacheDisplay(in: bounds, to: representation)
    guard let data = representation.representation(using: .png, properties: [:]) else {
      throw ScreenshotCaptureError.pngEncodingFailed
    }
    try data.write(to: outputURL, options: .atomic)
  }

  private static func selectedTableViews(in view: NSView?) -> [NSTableView] {
    guard let view else { return [] }
    var tables: [NSTableView] = []
    if let table = view as? NSTableView, table.selectedRow >= 0 {
      tables.append(table)
    }
    for subview in view.subviews {
      tables.append(contentsOf: selectedTableViews(in: subview))
    }
    return tables
  }

  private func pumpMainRunLoop(duration: TimeInterval = 0.4) {
    let deadline = Date().addingTimeInterval(duration)
    while Date() < deadline {
      if let event = NSApp?.nextEvent(
        matching: .any,
        until: deadline,
        inMode: .default,
        dequeue: true
      ) {
        NSApp.sendEvent(event)
      } else {
        RunLoop.main.run(mode: .default, before: deadline)
      }
    }
  }
}

private final class ScreenshotBackdropWindow: NSWindow {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
}

private enum ScreenshotCaptureError: Error, CustomStringConvertible {
  case invalidOutputDirectory
  case unsupportedBackingScale(CGFloat)
  case screencaptureFailed(Int32)
  case capturedPNGUnreadable(URL, String)
  case unexpectedPNGDimensions(
    actualWidth: Int,
    actualHeight: Int,
    expectedWidth: Int,
    expectedHeight: Int
  )
  case bitmapAllocationFailed
  case pngEncodingFailed

  var description: String {
    switch self {
    case .invalidOutputDirectory:
      return "PICKVIA_SCREENSHOT_OUTPUT_DIR must not be empty"
    case .unsupportedBackingScale(let scale):
      let renderedScale = String(format: "%g", Double(scale))
      return "WindowServer screenshot capture requires a 2x backing scale; got \(renderedScale)x"
    case .screencaptureFailed(let status):
      return "screencapture exited with status \(status)"
    case .capturedPNGUnreadable(let url, let reason):
      return "Could not read captured PNG at \(url.path): \(reason)"
    case .unexpectedPNGDimensions(
      let actualWidth,
      let actualHeight,
      let expectedWidth,
      let expectedHeight
    ):
      let actual = "\(actualWidth)x\(actualHeight)"
      let expected = "\(expectedWidth)x\(expectedHeight)"
      return "Captured PNG is \(actual) pixels; expected \(expected) pixels"
    case .bitmapAllocationFailed:
      return "Could not allocate a Retina bitmap"
    case .pngEncodingFailed:
      return "Could not encode PNG"
    }
  }
}

private struct ScreenshotFixture {
  let applications: [RoutedApplication]
  let settingsTargets: [RouteTarget]
  let browserChooserApplications: [RoutedApplication]
  let browserChooserTargets: [RouteTarget]
  let mailApplications: [RoutedApplication]
  let mailTargets: [RouteTarget]
  let fileHandlers: [FileHandler]
  let primaryFileHandlerID: FileHandler.ID
  let fileCatalog: FileCatalog

  @MainActor init() {
    let chrome = Self.browser(
      "com.google.Chrome",
      name: "Google Chrome",
      family: .chromium,
      path: "/Applications/Google Chrome.app"
    )
    let firefox = Self.browser(
      "org.mozilla.firefox",
      name: "Firefox",
      family: .firefox,
      path: "/Applications/Firefox.app"
    )
    let safari = Self.browser(
      "com.apple.Safari",
      name: "Safari",
      family: .safari,
      path: "/Applications/Safari.app"
    )
    let brave = Self.browser(
      "com.brave.Browser",
      name: "Brave Browser",
      family: .chromium,
      path: "/Applications/Brave Browser.app"
    )
    let edge = Self.browser(
      "com.microsoft.edgemac",
      name: "Microsoft Edge",
      family: .chromium,
      path: "/Applications/Microsoft Edge.app"
    )

    let appleMail = Self.mail(
      "com.apple.mail",
      name: "Mail",
      path: "/System/Applications/Mail.app"
    )
    let outlook = Self.mail(
      "com.microsoft.Outlook",
      name: "Microsoft Outlook",
      path: "/Applications/Microsoft Outlook.app"
    )
    let thunderbird = Self.mail(
      "org.mozilla.thunderbird",
      name: "Thunderbird",
      path: "/Applications/Thunderbird.app"
    )

    let browsers = [chrome, firefox, safari, brave, edge]
    mailApplications = [appleMail, outlook, thunderbird]
    applications = browsers + mailApplications

    settingsTargets = [
      Self.browserTarget(
        application: chrome, label: "Personal", profile: "Personal", mode: .normal, order: 0),
      Self.browserTarget(
        application: chrome, label: "Work", profile: "Work", mode: .normal, order: 1),
      Self.browserTarget(
        application: chrome, label: "Private", profile: nil, mode: .private, order: 2),
      Self.browserTarget(
        application: firefox, label: "Default", profile: nil, mode: .normal, order: 3),
      Self.browserTarget(
        application: firefox, label: "Research", profile: "Research", mode: .normal, order: 4),
      Self.browserTarget(
        application: safari, label: "Default", profile: nil, mode: .normal, order: 5),
      Self.browserTarget(
        application: brave, label: "Default", profile: nil, mode: .normal, order: 6),
      Self.browserTarget(
        application: brave, label: "Private", profile: nil, mode: .private, order: 7),
      Self.browserTarget(
        application: edge, label: "Default", profile: nil, mode: .normal, order: 8),
    ]

    browserChooserApplications = [chrome, firefox, brave, safari]
    browserChooserTargets = [
      Self.browserTarget(
        application: chrome, label: "Personal", profile: "Personal", mode: .normal, order: 0),
      Self.browserTarget(
        application: chrome, label: "Work", profile: "Work", mode: .normal, order: 1),
      Self.browserTarget(
        application: firefox, label: "Default", profile: nil, mode: .normal, order: 2),
      Self.browserTarget(
        application: firefox, label: "Research", profile: "Research", mode: .normal, order: 3),
      Self.browserTarget(
        application: brave, label: "Default", profile: nil, mode: .normal, order: 4),
      Self.browserTarget(
        application: brave, label: "Private", profile: nil, mode: .private, order: 5),
      Self.browserTarget(
        application: safari, label: "Safari", profile: nil, mode: .normal, order: 6),
    ]
    mailTargets = mailApplications.enumerated().map { index, application in
      RouteTarget(
        id: RouteTarget.mailID(bundleIdentifier: application.bundleIdentifier),
        applicationID: application.id,
        label: application.displayName,
        isEnabled: true,
        sortOrder: index,
        origin: .detected,
        availability: .available,
        capability: .mail
      )
    }

    let previewURL = URL(fileURLWithPath: "/System/Applications/Preview.app")
    let booksURL = URL(fileURLWithPath: "/System/Applications/Books.app")
    let textEditURL = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
    let safariURL = URL(fileURLWithPath: "/Applications/Safari.app")
    let chromeURL = URL(fileURLWithPath: "/Applications/Google Chrome.app")
    let firefoxURL = URL(fileURLWithPath: "/Applications/Firefox.app")
    let vscodeURL = URL(fileURLWithPath: "/Applications/Visual Studio Code.app")
    let sublimeURL = URL(fileURLWithPath: "/Applications/Sublime Text.app")

    let appURLsByBundleID: [String: URL] = [
      "com.apple.Preview": previewURL,
      "com.apple.iBooksX": booksURL,
      "com.apple.TextEdit": textEditURL,
      "com.apple.Safari": safariURL,
      "com.google.Chrome": chromeURL,
      "org.mozilla.firefox": firefoxURL,
      "com.microsoft.VSCode": vscodeURL,
      "com.sublimetext.4": sublimeURL,
    ]
    let urlsByTypeID: [String: [URL]] = [
      UTType.pdf.identifier: [previewURL, safariURL, chromeURL, booksURL, firefoxURL],
      UTType.png.identifier: [previewURL, safariURL, chromeURL],
      (FileMatch(extension: "md")?.contentType?.identifier ?? "net.daringfireball.markdown"): [
        vscodeURL, textEditURL, sublimeURL,
      ],
      UTType.json.identifier: [vscodeURL, sublimeURL, textEditURL],
      UTType.svg.identifier: [safariURL, chromeURL, previewURL, vscodeURL],
    ]
    let defaultURLByTypeID: [String: URL] = [
      UTType.pdf.identifier: previewURL,
      UTType.png.identifier: previewURL,
      (FileMatch(extension: "md")?.contentType?.identifier ?? "net.daringfireball.markdown"): textEditURL,
      UTType.json.identifier: textEditURL,
      UTType.svg.identifier: previewURL,
    ]

    fileCatalog = FileCatalog(
      lookup: { _ in [] },
      lookupType: { type in urlsByTypeID[type.identifier] ?? [] },
      lookupDefaultType: { type in defaultURLByTypeID[type.identifier] },
      applicationURL: { bundleID in appURLsByBundleID[bundleID] }
    )

    let pdfID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    let pngID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    let mdID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
    let jsonID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
    let svgID = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!

    let previewDefault = FileDefaultApplication(
      bundleIdentifier: "com.apple.Preview",
      applicationPath: previewURL.path,
      displayName: "Preview"
    )
    let textEditDefault = FileDefaultApplication(
      bundleIdentifier: "com.apple.TextEdit",
      applicationPath: textEditURL.path,
      displayName: "TextEdit"
    )

    primaryFileHandlerID = pdfID
    fileHandlers = [
      FileHandler(
        id: pdfID,
        name: ".pdf",
        matches: [FileMatch(extension: "pdf")!],
        applications: [
          FileApplicationChoice(bundleIdentifier: "com.apple.Preview", isIncluded: true),
          FileApplicationChoice(bundleIdentifier: "com.apple.Safari", isIncluded: true),
          FileApplicationChoice(bundleIdentifier: "com.google.Chrome", isIncluded: true),
        ],
        policy: RoutingPolicy(usualAction: .ask),
        pickerOrder: ["com.apple.Preview", "com.apple.Safari", "com.google.Chrome"],
        previousDefaultApplication: previewDefault
      ),
      FileHandler(
        id: pngID,
        name: ".png",
        matches: [FileMatch(extension: "png")!],
        applications: [
          FileApplicationChoice(bundleIdentifier: "com.apple.Preview", isIncluded: true),
          FileApplicationChoice(bundleIdentifier: "com.apple.Safari", isIncluded: true),
          FileApplicationChoice(bundleIdentifier: "com.google.Chrome", isIncluded: true),
        ],
        policy: RoutingPolicy(
          usualAction: .open(FileCatalog.targetID(handlerID: pngID, appID: "com.apple.Preview")),
          pickerModifiers: [.option]
        ),
        previousDefaultApplication: previewDefault
      ),
      FileHandler(
        id: mdID,
        name: ".md",
        matches: [FileMatch(extension: "md")!],
        applications: [
          FileApplicationChoice(bundleIdentifier: "com.sublimetext.4", isIncluded: true),
          FileApplicationChoice(bundleIdentifier: "com.microsoft.VSCode", isIncluded: true),
          FileApplicationChoice(bundleIdentifier: "com.apple.TextEdit", isIncluded: true),
        ],
        policy: RoutingPolicy(
          usualAction: .open(FileCatalog.targetID(handlerID: mdID, appID: "com.sublimetext.4")),
          pickerModifiers: [.option]
        ),
        previousDefaultApplication: textEditDefault
      ),
      FileHandler(
        id: jsonID,
        name: ".json",
        matches: [FileMatch(extension: "json")!],
        applications: [
          FileApplicationChoice(bundleIdentifier: "com.microsoft.VSCode", isIncluded: true),
          FileApplicationChoice(bundleIdentifier: "com.sublimetext.4", isIncluded: true),
          FileApplicationChoice(bundleIdentifier: "com.apple.TextEdit", isIncluded: true),
        ],
        policy: RoutingPolicy(usualAction: .ask),
        previousDefaultApplication: textEditDefault
      ),
      FileHandler(
        id: svgID,
        name: ".svg",
        matches: [FileMatch(extension: "svg")!],
        applications: [
          FileApplicationChoice(bundleIdentifier: "com.apple.Safari", isIncluded: true),
          FileApplicationChoice(bundleIdentifier: "com.google.Chrome", isIncluded: true),
          FileApplicationChoice(bundleIdentifier: "com.microsoft.VSCode", isIncluded: true),
        ],
        policy: RoutingPolicy(usualAction: .ask),
        previousDefaultApplication: previewDefault
      ),
    ]
  }

  @MainActor
  func makeModel() -> AppModel {
    let config = PickViaConfig(
      schemaVersion: PickViaConfig.currentSchemaVersion,
      applications: applications,
      targets: settingsTargets + mailTargets
    )
    let policySettings = RoutingPolicySettings(
      store: nil,
      fileCatalog: fileCatalog,
      fileDefaultHandler: ScreenshotFileDefaultHandler()
    )
    try? policySettings.saveFileHandlers(fileHandlers)
    return AppModel(
      configStore: ScreenshotConfigStore(config: config),
      browserCatalog: ScreenshotBrowserCatalog(config: config),
      mailCatalog: ScreenshotMailCatalog(config: config),
      preferences: ScreenshotPreferences(),
      defaultBrowser: ScreenshotDefaultHandler(),
      loginItem: ScreenshotLoginItem(),
      routing: ScreenshotRouting(),
      routingPolicySettings: policySettings
    )
  }

  private static func browser(
    _ bundleIdentifier: String,
    name: String,
    family: BrowserFamily,
    path: String
  ) -> RoutedApplication {
    RoutedApplication(
      id: bundleIdentifier,
      family: family,
      displayName: name,
      bundleIdentifier: bundleIdentifier,
      applicationURL: URL(fileURLWithPath: path),
      executableURL: nil,
      isAvailable: true
    )
  }

  private static func mail(
    _ bundleIdentifier: String,
    name: String,
    path: String
  ) -> RoutedApplication {
    RoutedApplication(
      id: bundleIdentifier,
      displayName: name,
      bundleIdentifier: bundleIdentifier,
      capabilities: [.mail(isAvailable: true)],
      applicationURL: URL(fileURLWithPath: path)
    )
  }

  private static func browserTarget(
    application: RoutedApplication,
    label: String,
    profile: String?,
    mode: BrowserMode,
    order: Int
  ) -> RouteTarget {
    let identity =
      application.family == .firefox && profile != nil
      ? "firefox-profile-v1:64c1b2743b8f168cd1847de57912d041fe0b5dba870ac27bb9750a46ba689e7a"
      : profile
    return RouteTarget(
      id: BrowserCatalog.targetID(
        bundleIdentifier: application.bundleIdentifier,
        profileIdentifier: identity,
        mode: mode
      ),
      browserID: application.id,
      label: label,
      profileIdentifier: profile,
      profileDisplayName: profile,
      profileIdentity: identity,
      mode: mode,
      isEnabled: true,
      sortOrder: order,
      origin: .detected,
      availability: .available
    )
  }
}

private struct ScreenshotConfigStore: ConfigStoring {
  let config: PickViaConfig
  func load() throws -> PickViaConfig { config }
  func loadOutcome() -> ConfigLoadOutcome { .loaded(config) }
  func save(_ config: PickViaConfig) throws {}
}

private struct ScreenshotBrowserCatalog: BrowserDiscovering {
  let config: PickViaConfig
  func scanResult() -> BrowserScanResult {
    BrowserScanResult(browsers: [])
  }
  func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig {
    self.config
  }
}

private struct ScreenshotMailCatalog: MailDiscovering {
  let config: PickViaConfig
  func scanResult() -> MailScanResult {
    MailScanResult(applications: [])
  }
  func reconcile(_ scan: MailScanResult, with config: PickViaConfig) -> PickViaConfig {
    self.config
  }
}

@MainActor
private final class ScreenshotPreferences: PreferencesStoring {
  func bool(forKey key: String) -> Bool? { nil }
  func integer(forKey key: String) -> Int? { 3 }
  func set(_ value: Bool, forKey key: String) {}
  func set(_ value: Int, forKey key: String) {}
}

@MainActor
private final class ScreenshotDefaultHandler: DefaultHandlerServicing {
  func status() -> DefaultHandlerStatus {
    DefaultHandlerStatus(http: .isDefault, https: .isDefault, mailto: .isDefault)
  }
  func requestDefault(for schemes: [String]) async throws {}
}

@MainActor
private final class ScreenshotLoginItem: LoginItemServicing {
  var isEnabled: Bool { true }
  func setEnabled(_ enabled: Bool) throws {}
}

@MainActor
private final class ScreenshotFileDefaultHandler: FileDefaultHandlerServicing {
  func status(for match: FileMatch) -> FileDefaultStatus { .isPickVia }
  func setPickViaAsDefault(for match: FileMatch) async throws {}
  func setDefaultApplication(at applicationURL: URL, for match: FileMatch) async throws {}
}

@MainActor
private final class ScreenshotRouting: AppRouting {
  func accept(_ invocation: RouteInvocation, context: RoutingContext) {}
  func shortcutDestinations(for kind: RouteKind) -> RoutingTargetSnapshot { .init(applications: [], targets: []) }
  func openShortcutURL(_ url: URL, in targetID: RouteTarget.ID, kind: RouteKind) async throws {}
  func preview(_ url: URL) {}
  func refreshCurrent() {}
  func setContextualChooserSettingsOpen(_ isOpen: Bool) {}
  func excludeNewChooserRule(_ ruleID: RoutingRule.ID, for requestID: UUID) {}
}
