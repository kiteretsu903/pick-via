import AppKit
@preconcurrency import ApplicationServices
import PickViaCore
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import PickViaRuntime
@testable import PickViaSettingsUI

/// Opt-in product screenshot capture using PickVia's real views and synthetic fixtures.
///
/// Invoke:
/// `PICKVIA_CAPTURE_README_SCREENSHOTS=1 PICKVIA_SCREENSHOT_LOCALES=all PICKVIA_SCREENSHOT_APPEARANCE=both PICKVIA_SCREENSHOT_OUTPUT_DIR=/private/tmp/pickvia-product-captures swift test --disable-sandbox --filter ReadmeScreenshotCaptureTests/testCaptureSyntheticReadmeScreenshots`
///
/// Requires a 2x Retina display and Screen Recording permission.
/// Approved captures are encoded to WebP in `site/assets/screenshots/<locale>/` and shared by
/// both the localized website and localized READMEs. Keep
/// `docs/screenshots/pickvia-chooser-backdrop.jpg` and
/// `docs/screenshots/pickvia-chooser-backdrop-dark.jpg` unchanged unless changing visual direction.
///
/// Capture judgment: keep fixtures synthetic (no real profiles, emails, or local paths); force
/// explicit Light (`.aqua`) or Dark (`.darkAqua`) appearance regardless of host theme; use a real
/// active `NSWindow` with `/usr/sbin/screencapture -l` for window and backdrop scenes rather than
/// `cacheDisplay` (which flattens live blur and Liquid Glass); inspect every PNG at 1:1 resolution
/// before replacing tracked assets.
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
    let outputRoot = URL(fileURLWithPath: outputPath, isDirectory: true)
    try FileManager.default.createDirectory(
      at: outputRoot,
      withIntermediateDirectories: true
    )

    let requestedLocalesRaw = ProcessInfo.processInfo.environment["PICKVIA_SCREENSHOT_LOCALES"]?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let locales: [String]
    if let requestedLocalesRaw, !requestedLocalesRaw.isEmpty {
      if requestedLocalesRaw.lowercased() == "all" {
        locales = L10n.languages.map(\.code)
      } else {
        locales = requestedLocalesRaw
          .split(separator: ",")
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty }
      }
    } else {
      locales = ["en"]
    }

    let requestedAppearancesRaw = ProcessInfo.processInfo.environment["PICKVIA_SCREENSHOT_APPEARANCE"]?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    let appearances: [(suffix: String, nsAppearance: NSAppearance?, colorScheme: ColorScheme, backdropFile: String)]
    switch requestedAppearancesRaw {
    case nil, "", "light":
      appearances = [("", NSAppearance(named: .aqua), .light, "pickvia-chooser-backdrop.jpg")]
    case "dark":
      appearances = [("-dark", NSAppearance(named: .darkAqua), .dark, "pickvia-chooser-backdrop-dark.jpg")]
    case "both":
      appearances = [
        ("", NSAppearance(named: .aqua), .light, "pickvia-chooser-backdrop.jpg"),
        ("-dark", NSAppearance(named: .darkAqua), .dark, "pickvia-chooser-backdrop-dark.jpg"),
      ]
    default:
      throw ScreenshotCaptureError.invalidAppearance(requestedAppearancesRaw ?? "")
    }

    let previousLanguage = UserDefaults.standard.object(forKey: L10n.preferenceKey)
    let previousFrontmostApplication = NSWorkspace.shared.frontmostApplication
    let app = NSApplication.shared
    let previousAppAppearance = app.appearance
    app.setActivationPolicy(.regular)
    app.finishLaunching()
    defer {
      if let previousLanguage {
        UserDefaults.standard.set(previousLanguage, forKey: L10n.preferenceKey)
      } else {
        UserDefaults.standard.removeObject(forKey: L10n.preferenceKey)
      }
      L10n.invalidateCache()
      app.appearance = previousAppAppearance
      previousFrontmostApplication?.activate()
    }

    for mode in appearances {
      app.appearance = mode.nsAppearance
      let backdropURL = repositoryScreenshotsDirectory.appending(path: mode.backdropFile)
      let backdrop = try XCTUnwrap(NSImage(contentsOf: backdropURL))

      for locale in locales {
        UserDefaults.standard.set(locale, forKey: L10n.preferenceKey)
        L10n.invalidateCache()
        let isRTL = L10n.isRightToLeft(locale)

        let localeOutputDirectory = outputRoot.appending(path: locale, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
          at: localeOutputDirectory,
          withIntermediateDirectories: true
        )

        let fixture = ScreenshotFixture(locale: locale)
        let model = fixture.makeModel()
        model.load()

        let browsersNavigation = SettingsNavigation(destination: .browsers)
        try captureSettingsWindow(
          rootView: SettingsRootView()
            .pickViaLocalization()
            .environment(model)
            .environment(browsersNavigation)
            .preferredColorScheme(mode.colorScheme),
          contentSize: NSSize(width: 780, height: 580),
          title: L10n.tr("Browsers"),
          appearance: mode.nsAppearance,
          isRTL: isRTL,
          outputURL: localeOutputDirectory.appending(path: "settings\(mode.suffix).png")
        )

        let filesNavigation = SettingsNavigation(destination: .files)
        filesNavigation.selectedFileHandler = fixture.primaryFileHandlerID
        try captureSettingsWindow(
          rootView: SettingsRootView()
            .pickViaLocalization()
            .environment(model)
            .environment(filesNavigation)
            .preferredColorScheme(mode.colorScheme),
          contentSize: NSSize(width: 780, height: 580),
          title: L10n.tr("Files"),
          appearance: mode.nsAppearance,
          isRTL: isRTL,
          outputURL: localeOutputDirectory.appending(path: "files-settings\(mode.suffix).png")
        )

        let browserPresentation = ChooserPresentation.make(
          request: RoutingRequest(
            kind: .web,
            url: URL(string: "https://example.com/projects/launch-plan")!
          ),
          applications: fixture.browserChooserApplications,
          targets: fixture.browserChooserTargets
        )
        let mailPresentation = ChooserPresentation.make(
          request: RoutingRequest(
            kind: .mail,
            url: URL(string: "mailto:hello@example.com?subject=Project%20update")!
          ),
          applications: fixture.mailApplications,
          targets: fixture.mailTargets
        )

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
            .shadow(color: .black.opacity(0.35), radius: 22, y: 12)
          }
          .frame(width: 768, height: 512)
          .clipped()
          .preferredColorScheme(mode.colorScheme),
          appearance: mode.nsAppearance,
          isRTL: isRTL,
          outputURL: localeOutputDirectory.appending(path: "browser-chooser\(mode.suffix).png")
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
            .shadow(color: .black.opacity(0.35), radius: 22, y: 12)
          }
          .frame(width: 768, height: 512)
          .clipped()
          .preferredColorScheme(mode.colorScheme),
          appearance: mode.nsAppearance,
          isRTL: isRTL,
          outputURL: localeOutputDirectory.appending(path: "mail-chooser\(mode.suffix).png")
        )
      }
    }
  }

  func testCaptureWebsiteStudioScreenshots() throws {
    guard ProcessInfo.processInfo.environment["PICKVIA_CAPTURE_WEBSITE_STUDIO"] == "1"
    else { throw XCTSkip("Website studio screenshot capture is opt-in") }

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
    let outputRoot = URL(fileURLWithPath: outputPath, isDirectory: true)
    try FileManager.default.createDirectory(
      at: outputRoot,
      withIntermediateDirectories: true
    )

    let requestedLocalesRaw = ProcessInfo.processInfo.environment["PICKVIA_SCREENSHOT_LOCALES"]?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let locales: [String]
    if let requestedLocalesRaw, !requestedLocalesRaw.isEmpty {
      if requestedLocalesRaw.lowercased() == "all" {
        locales = L10n.languages.map(\.code)
      } else {
        locales = requestedLocalesRaw
          .split(separator: ",")
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty }
      }
    } else {
      locales = ["en"]
    }

    let requestedAppearancesRaw = ProcessInfo.processInfo.environment["PICKVIA_SCREENSHOT_APPEARANCE"]?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    let appearances: [(suffix: String, nsAppearance: NSAppearance?, colorScheme: ColorScheme, backdropFile: String)]
    switch requestedAppearancesRaw {
    case "light":
      appearances = [("", NSAppearance(named: .aqua), .light, "pickvia-chooser-backdrop.jpg")]
    case "dark":
      appearances = [("-dark", NSAppearance(named: .darkAqua), .dark, "pickvia-chooser-backdrop-dark.jpg")]
    case nil, "", "both":
      appearances = [
        ("", NSAppearance(named: .aqua), .light, "pickvia-chooser-backdrop.jpg"),
        ("-dark", NSAppearance(named: .darkAqua), .dark, "pickvia-chooser-backdrop-dark.jpg"),
      ]
    default:
      throw ScreenshotCaptureError.invalidAppearance(requestedAppearancesRaw ?? "")
    }

    let tempDirectory = FileManager.default.temporaryDirectory
      .appending(path: "pickvia-studio-file-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDirectory) }
    let samplePDFURL = tempDirectory.appending(path: "contract-draft.pdf")
    try Data("%PDF-1.4\n".utf8).write(to: samplePDFURL, options: .atomic)

    let previousLanguage = UserDefaults.standard.object(forKey: L10n.preferenceKey)
    let previousFrontmostApplication = NSWorkspace.shared.frontmostApplication
    let app = NSApplication.shared
    let previousAppAppearance = app.appearance
    app.setActivationPolicy(.regular)
    app.finishLaunching()
    defer {
      if let previousLanguage {
        UserDefaults.standard.set(previousLanguage, forKey: L10n.preferenceKey)
      } else {
        UserDefaults.standard.removeObject(forKey: L10n.preferenceKey)
      }
      L10n.invalidateCache()
      app.appearance = previousAppAppearance
      previousFrontmostApplication?.activate()
    }

    for mode in appearances {
      app.appearance = mode.nsAppearance
      let backdropURL = repositoryScreenshotsDirectory.appending(path: mode.backdropFile)
      let backdrop = try XCTUnwrap(NSImage(contentsOf: backdropURL))

      for locale in locales {
        UserDefaults.standard.set(locale, forKey: L10n.preferenceKey)
        L10n.invalidateCache()
        let isRTL = L10n.isRightToLeft(locale)

        let localeOutputDirectory = outputRoot.appending(path: locale, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
          at: localeOutputDirectory,
          withIntermediateDirectories: true
        )

        let fixture = ScreenshotFixture(locale: locale)
        let model = fixture.makeModel()
        model.load()

        let heroPresentation = ChooserPresentation.make(
          request: RoutingRequest(
            kind: .web,
            url: URL(string: "https://example.com/projects/launch-plan")!
          ),
          applications: fixture.browserChooserApplications,
          targets: fixture.heroBrowserTargets
        )
        try captureBackdropWindow(
          ZStack {
            Image(nsImage: backdrop)
              .resizable()
              .scaledToFill()
            ChooserView(
              presentation: heroPresentation,
              showsURL: true,
              density: .balanced,
              onSelection: { _ in },
              onCopyURL: {},
              onOpenSettings: { _ in },
              onCancel: {}
            )
            .shadow(color: .black.opacity(0.35), radius: 22, y: 12)
          }
          .frame(width: 1280, height: 580)
          .clipped()
          .preferredColorScheme(mode.colorScheme),
          contentSize: NSSize(width: 1280, height: 580),
          appearance: mode.nsAppearance,
          isRTL: isRTL,
          outputURL: localeOutputDirectory.appending(path: "hero-wide\(mode.suffix).png")
        )

        let filePresentation = ChooserPresentation.make(
          request: RoutingRequest(
            kind: .file,
            url: samplePDFURL
          ),
          applications: fixture.fileChooserApplications,
          targets: fixture.fileChooserTargets
        )
        try captureBackdropWindow(
          ZStack {
            Image(nsImage: backdrop)
              .resizable()
              .scaledToFill()
            ChooserView(
              presentation: filePresentation,
              showsURL: false,
              density: .spacious,
              onSelection: { _ in },
              onCopyURL: {},
              onOpenSettings: { _ in },
              onCancel: {}
            )
            .shadow(color: .black.opacity(0.35), radius: 22, y: 12)
          }
          .frame(width: 768, height: 512)
          .clipped()
          .preferredColorScheme(mode.colorScheme),
          contentSize: NSSize(width: 768, height: 512),
          appearance: mode.nsAppearance,
          isRTL: isRTL,
          outputURL: localeOutputDirectory.appending(path: "file-chooser\(mode.suffix).png")
        )

        let rulesPolicy = fixture.webRoutingPolicy
        try model.routingPolicySettings.save(rulesPolicy, for: .web)
        try captureRulesWindow(
          rootView: RoutingPolicyEditor(kind: .web, policy: rulesPolicy)
            .pickViaLocalization()
            .environment(model)
            .preferredColorScheme(mode.colorScheme),
          sampleURL: "https://docs.example.com/q4-roadmap",
          expectedMatchText: L10n.tr("Matched exception: {0}", "docs.example.com"),
          appearance: mode.nsAppearance,
          isRTL: isRTL,
          outputURL: localeOutputDirectory.appending(path: "rules-settings\(mode.suffix).png")
        )
      }
    }
  }

  private func captureRulesWindow<Content: View>(
    rootView: Content,
    sampleURL: String,
    expectedMatchText: String,
    appearance: NSAppearance?,
    isRTL: Bool,
    outputURL: URL
  ) throws {
    let contentSize = NSSize(width: 570, height: 560)
    let hostingController = NSHostingController(rootView: rootView)
    hostingController.view.userInterfaceLayoutDirection = isRTL ? .rightToLeft : .leftToRight
    let window = NSWindow(contentViewController: hostingController)
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
    window.toolbarStyle = .unified
    window.titleVisibility = .visible
    window.appearance = appearance
    window.title = L10n.tr("Routing & Test…")
      .trimmingCharacters(in: CharacterSet(charactersIn: "….").union(.whitespaces))
    window.setContentSize(contentSize)
    window.center()
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    window.makeMain()
    defer { window.orderOut(nil) }
    pumpMainRunLoop(duration: 0.6)

    if let scrollView = Self.subviews(in: window.contentView, of: NSScrollView.self).first,
      let documentView = scrollView.documentView
    {
      let maxY = max(0, documentView.bounds.height - scrollView.contentView.bounds.height)
      scrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY))
      scrollView.reflectScrolledClipView(scrollView.contentView)
      pumpMainRunLoop(duration: 0.25)
    }

    let textField = try XCTUnwrap(
      Self.subviews(in: window.contentView, of: NSTextField.self).first {
        $0.accessibilityIdentifier() == "routing-preview-sample"
      } ?? Self.subviews(in: window.contentView, of: NSTextField.self).first {
        $0.isEditable
      },
      "Could not find Test URL field in RoutingPolicyEditor"
    )
    window.makeFirstResponder(textField)
    pumpMainRunLoop(duration: 0.15)
    if let editor = window.fieldEditor(false, for: textField) as? NSTextView {
      editor.string = sampleURL
      editor.didChangeText()
    } else {
      textField.stringValue = sampleURL
      textField.sendAction(textField.action, to: textField.target)
    }
    pumpMainRunLoop(duration: 0.25)

    let axApp = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
    let axElements = Self.axDescendants(of: axApp)
    let testButtonAX = try XCTUnwrap(
      axElements.first(where: {
        Self.axString($0, kAXIdentifierAttribute) == "run-routing-preview"
          || Self.axString($0, kAXTitleAttribute) == L10n.tr("Test Routing")
      }),
      "Could not find Test Routing AX element; found: \(axElements.compactMap { el -> String? in let id = Self.axString(el, kAXIdentifierAttribute) ?? ""; let title = Self.axString(el, kAXTitleAttribute) ?? ""; let role = Self.axString(el, kAXRoleAttribute) ?? ""; return (id.isEmpty && title.isEmpty) ? nil : "\(role)[\(id)|\(title)]" })"
    )
    let pressResult = AXUIElementPerformAction(testButtonAX, kAXPressAction as CFString)
    XCTAssertEqual(
      pressResult, .success,
      "Failed to press Test Routing button via AXUIElementPerformAction: \(pressResult.rawValue)"
    )
    pumpMainRunLoop(duration: 0.6)

    window.makeFirstResponder(nil)
    if let scrollView = Self.subviews(in: window.contentView, of: NSScrollView.self).first,
      let documentView = scrollView.documentView
    {
      let maxY = max(0, documentView.bounds.height - scrollView.contentView.bounds.height)
      scrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY))
      scrollView.reflectScrolledClipView(scrollView.contentView)
      pumpMainRunLoop(duration: 0.25)
    }
    pumpMainRunLoop(duration: 0.3)

    let renderedTexts = Self.axDescendants(of: axApp).flatMap { el -> [String] in
      [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute].compactMap {
        Self.axString(el, $0)
      }
    }
    XCTAssertTrue(
      renderedTexts.contains { $0.contains(expectedMatchText) },
      "Expected routing preview match summary '\(expectedMatchText)'; saw texts: \(renderedTexts)"
    )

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

  private func captureSettingsWindow<Content: View>(
    rootView: Content,
    contentSize: NSSize,
    title: String,
    appearance: NSAppearance?,
    isRTL: Bool,
    outputURL: URL
  ) throws {
    let hostingController = NSHostingController(rootView: rootView)
    hostingController.view.userInterfaceLayoutDirection = isRTL ? .rightToLeft : .leftToRight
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

  private func captureBackdropWindow<Content: View>(
    _ rootView: Content,
    contentSize: NSSize = NSSize(width: 768, height: 512),
    appearance: NSAppearance?,
    isRTL: Bool,
    outputURL: URL
  ) throws {
    let hostingView = NSHostingView(rootView: rootView)
    hostingView.appearance = appearance
    hostingView.userInterfaceLayoutDirection = isRTL ? .rightToLeft : .leftToRight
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
      expectedPixelsWide: Int(contentSize.width) * 2,
      expectedPixelsHigh: Int(contentSize.height) * 2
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

  private static func axAttribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value
  }

  private static func axString(_ element: AXUIElement, _ name: String) -> String? {
    axAttribute(element, name) as? String
  }

  private static func axDescendants(of root: AXUIElement) -> [AXUIElement] {
    var result: [AXUIElement] = []
    var visited = Set<AXUIElement>()
    func walk(_ element: AXUIElement, depth: Int) {
      guard depth < 24, visited.insert(element).inserted else { return }
      result.append(element)
      if let windows = axAttribute(element, kAXWindowsAttribute) as? [AXUIElement] {
        for win in windows { walk(win, depth: depth + 1) }
      }
      if let children = axAttribute(element, kAXChildrenAttribute) as? [AXUIElement] {
        for child in children { walk(child, depth: depth + 1) }
      }
    }
    walk(root, depth: 0)
    return result
  }

  private static func subviews<T: NSView>(in view: NSView?, of type: T.Type) -> [T] {
    guard let view else { return [] }
    var matches: [T] = []
    if let typed = view as? T {
      matches.append(typed)
    }
    for subview in view.subviews {
      matches.append(contentsOf: subviews(in: subview, of: type))
    }
    return matches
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
  case invalidAppearance(String)
  case unsupportedBackingScale(CGFloat)
  case screencaptureFailed(Int32)
  case capturedPNGUnreadable(URL, String)
  case unexpectedPNGDimensions(
    actualWidth: Int,
    actualHeight: Int,
    expectedWidth: Int,
    expectedHeight: Int
  )

  var description: String {
    switch self {
    case .invalidOutputDirectory:
      return "PICKVIA_SCREENSHOT_OUTPUT_DIR must not be empty"
    case .invalidAppearance(let value):
      return "PICKVIA_SCREENSHOT_APPEARANCE must be light, dark, or both; got \(value)"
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
    }
  }
}

private struct ScreenshotFixture {
  let applications: [RoutedApplication]
  let settingsTargets: [RouteTarget]
  let browserChooserApplications: [RoutedApplication]
  let browserChooserTargets: [RouteTarget]
  let heroBrowserTargets: [RouteTarget]
  let mailApplications: [RoutedApplication]
  let mailTargets: [RouteTarget]
  let fileChooserApplications: [RoutedApplication]
  let fileChooserTargets: [RouteTarget]
  let webRoutingPolicy: RoutingPolicy
  let fileHandlers: [FileHandler]
  let primaryFileHandlerID: FileHandler.ID
  let fileCatalog: FileCatalog

  private static let localizedProfileNames: [String: (personal: String, work: String, research: String)] = [
    "en": ("Personal", "Work", "Research"),
    "zh-Hans": ("个人", "工作", "研究"),
    "zh-Hant": ("個人", "工作", "研究"),
    "ja": ("個人", "仕事", "リサーチ"),
    "ko": ("개인", "업무", "리서치"),
    "es": ("Personal", "Trabajo", "Investigación"),
    "fr": ("Personnel", "Travail", "Recherche"),
    "de": ("Persönlich", "Arbeit", "Recherche"),
    "pt-BR": ("Pessoal", "Trabalho", "Pesquisa"),
    "ru": ("Личный", "Работа", "Исследования"),
    "ar": ("شخصي", "عمل", "بحث"),
    "hi": ("व्यक्तिगत", "कार्य", "शोध"),
  ]

  @MainActor init(locale: String = "en") {
    let profileNames = Self.localizedProfileNames[locale] ?? ("Personal", "Work", "Research")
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

    let defaultLabel = L10n.tr("Default")
    let privateLabel = L10n.tr("Private")

    settingsTargets = [
      Self.browserTarget(
        application: chrome, label: profileNames.personal, profile: profileNames.personal, mode: .normal, order: 0),
      Self.browserTarget(
        application: chrome, label: profileNames.work, profile: profileNames.work, mode: .normal, order: 1),
      Self.browserTarget(
        application: chrome, label: privateLabel, profile: nil, mode: .private, order: 2),
      Self.browserTarget(
        application: firefox, label: defaultLabel, profile: nil, mode: .normal, order: 3),
      Self.browserTarget(
        application: firefox, label: profileNames.research, profile: profileNames.research, mode: .normal, order: 4),
      Self.browserTarget(
        application: safari, label: defaultLabel, profile: nil, mode: .normal, order: 5),
      Self.browserTarget(
        application: brave, label: defaultLabel, profile: nil, mode: .normal, order: 6),
      Self.browserTarget(
        application: brave, label: privateLabel, profile: nil, mode: .private, order: 7),
      Self.browserTarget(
        application: edge, label: defaultLabel, profile: nil, mode: .normal, order: 8),
    ]

    browserChooserApplications = [chrome, firefox, brave, safari]
    browserChooserTargets = [
      Self.browserTarget(
        application: chrome, label: profileNames.personal, profile: profileNames.personal, mode: .normal, order: 0),
      Self.browserTarget(
        application: chrome, label: profileNames.work, profile: profileNames.work, mode: .normal, order: 1),
      Self.browserTarget(
        application: firefox, label: defaultLabel, profile: nil, mode: .normal, order: 2),
      Self.browserTarget(
        application: firefox, label: profileNames.research, profile: profileNames.research, mode: .normal, order: 3),
      Self.browserTarget(
        application: brave, label: defaultLabel, profile: nil, mode: .normal, order: 4),
      Self.browserTarget(
        application: brave, label: privateLabel, profile: nil, mode: .private, order: 5),
      Self.browserTarget(
        application: safari, label: "Safari", profile: nil, mode: .normal, order: 6),
    ]
    heroBrowserTargets = [
      Self.browserTarget(
        application: chrome, label: profileNames.personal, profile: profileNames.personal, mode: .normal, order: 0),
      Self.browserTarget(
        application: chrome, label: profileNames.work, profile: profileNames.work, mode: .normal, order: 1),
      Self.browserTarget(
        application: firefox, label: "Firefox \(profileNames.research)", profile: profileNames.research, mode: .normal, order: 2),
      Self.browserTarget(
        application: brave, label: "Brave \(privateLabel)", profile: nil, mode: .private, order: 3),
      Self.browserTarget(
        application: safari, label: "Safari", profile: nil, mode: .normal, order: 4),
    ]
    let chromeWorkTargetID = settingsTargets[1].id
    let firefoxResearchTargetID = settingsTargets[4].id
    let bravePrivateTargetID = settingsTargets[7].id
    webRoutingPolicy = RoutingPolicy(
      usualAction: .ask,
      rules: [
        RoutingRule(
          id: UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1")!,
          name: "docs.example.com",
          isEnabled: true,
          conditions: [.host("docs.example.com", includeSubdomains: false)],
          action: .open(chromeWorkTargetID)
        ),
        RoutingRule(
          id: UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa2")!,
          name: "news.example.com",
          isEnabled: true,
          conditions: [.host("news.example.com", includeSubdomains: false)],
          action: .open(bravePrivateTargetID)
        ),
        RoutingRule(
          id: UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa3")!,
          name: "research.example.com",
          isEnabled: true,
          conditions: [.host("research.example.com", includeSubdomains: false)],
          action: .open(firefoxResearchTargetID)
        ),
      ]
    )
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
    let filePreviewApp = Self.fileApp(
      "com.apple.Preview",
      name: "Preview",
      path: previewURL.path
    )
    let fileSafariApp = Self.fileApp(
      "com.apple.Safari",
      name: "Safari",
      path: safariURL.path
    )
    let fileChromeApp = Self.fileApp(
      "com.google.Chrome",
      name: "Google Chrome",
      path: chromeURL.path
    )
    fileChooserApplications = [filePreviewApp, fileSafariApp, fileChromeApp]
    fileChooserTargets = fileChooserApplications.enumerated().map { index, application in
      RouteTarget(
        id: FileCatalog.targetID(handlerID: pdfID, appID: application.id),
        applicationID: application.id,
        label: application.displayName,
        isEnabled: true,
        sortOrder: index,
        origin: .detected,
        availability: .available,
        capability: .file(handlerID: pdfID)
      )
    }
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

  private static func fileApp(
    _ bundleIdentifier: String,
    name: String,
    path: String
  ) -> RoutedApplication {
    RoutedApplication(
      id: bundleIdentifier,
      displayName: name,
      bundleIdentifier: bundleIdentifier,
      capabilities: [.file(isAvailable: true)],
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
