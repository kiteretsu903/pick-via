import Foundation
import PickViaCore
import XCTest

@testable import PickViaRuntime
@testable import PickViaSettingsUI

final class BrowserSettingsViewTests: XCTestCase {
  func testBrowserSettingsHelpersExcludeEnabledMailTargetForDualCapabilityApplication() {
    let application = RoutedApplication(
      id: "com.google.Chrome",
      displayName: "Google Chrome",
      bundleIdentifier: "com.google.Chrome",
      capabilities: [
        .browser(family: .chromium, isAvailable: true),
        .mail(isAvailable: true),
      ],
      applicationURL: URL(fileURLWithPath: "/Applications/Google Chrome.app")
    )
    let webTarget = RouteTarget(
      id: "com.google.Chrome|Profile 1|normal",
      browserID: application.id,
      label: "Work",
      profileIdentifier: "Profile 1",
      profileDisplayName: "Work",
      profileIdentity: "Profile 1",
      mode: .normal,
      isEnabled: true,
      sortOrder: 0,
      origin: .detected,
      availability: .available
    )
    let mailTarget = RouteTarget(
      id: RouteTarget.mailID(bundleIdentifier: application.bundleIdentifier),
      applicationID: application.id,
      label: "Google Chrome Mail",
      isEnabled: true,
      sortOrder: 1,
      origin: .detected,
      availability: .available,
      capability: .mail
    )

    XCTAssertEqual(
      browserSettingsTargets(
        browserID: application.id,
        targets: [mailTarget, webTarget]
      ).map(\.id),
      [webTarget.id]
    )
    XCTAssertEqual(
      availableProfileChoices(
        browserID: application.id,
        targets: [mailTarget, webTarget]
      ),
      [BrowserProfileChoice(identifier: "Profile 1", displayName: "Work")]
    )
  }

  func testAddTargetCapabilitiesCoverAllCombinationsWithoutFamilyPolicy() throws {
    let opera = settingsBrowser(
      bundleIdentifier: "com.operasoftware.Opera",
      persistedFamily: .firefox
    )
    let duckDuckGo = settingsBrowser(
      bundleIdentifier: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
      persistedFamily: .safari
    )
    let chrome = settingsBrowser(
      bundleIdentifier: "com.google.Chrome",
      persistedFamily: .safari
    )
    let shortcutDescriptor = BrowserDescriptor(
      bundleIdentifier: "com.example.settings-workspace",
      family: .safari,
      displayName: "Workspace Browser",
      profileStrategy: .none,
      launchStrategy: .workspace,
      privateStrategy: .unsupported,
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .workspace,
        browserPrivate: false,
        profile: false,
        profilePrivate: false
      )
    )
    let shortcut = RoutedApplication(
      id: shortcutDescriptor.bundleIdentifier,
      family: shortcutDescriptor.family,
      displayName: shortcutDescriptor.displayName,
      bundleIdentifier: shortcutDescriptor.bundleIdentifier,
      applicationURL: URL(fileURLWithPath: "/Applications/Workspace Browser.app"),
      executableURL: nil,
      isAvailable: true
    )
    let normalOnly = [settingsTarget(browser: opera, mode: .normal)]
    let normalAndPrivate = [
      settingsTarget(browser: duckDuckGo, mode: .normal),
      settingsTarget(browser: duckDuckGo, mode: .private),
    ]
    let profile = settingsTarget(
      browser: chrome,
      profileIdentifier: "Profile 1",
      mode: .normal
    )
    let normalAndProfiles = [
      settingsTarget(browser: shortcut, mode: .normal),
      settingsTarget(browser: shortcut, profileIdentifier: "Work Helper", mode: .normal),
    ]
    let allThree =
      [settingsTarget(browser: chrome, mode: .normal), profile] + [
        settingsTarget(browser: chrome, mode: .private),
        settingsTarget(browser: chrome, profileIdentifier: "Profile 1", mode: .private),
      ]

    let operaCapabilities = browserTargetCapabilities(for: opera, targets: normalOnly)
    XCTAssertTrue(operaCapabilities.supportsRoute(hasProfile: false, mode: .normal))
    XCTAssertFalse(operaCapabilities.supportsRoute(hasProfile: false, mode: .private))
    XCTAssertFalse(operaCapabilities.supportsRoute(hasProfile: true, mode: .normal))

    let duckDuckGoCapabilities = browserTargetCapabilities(
      for: duckDuckGo,
      targets: normalAndPrivate
    )
    XCTAssertTrue(duckDuckGoCapabilities.supportsRoute(hasProfile: false, mode: .normal))
    XCTAssertTrue(duckDuckGoCapabilities.supportsRoute(hasProfile: false, mode: .private))
    XCTAssertFalse(duckDuckGoCapabilities.supportsRoute(hasProfile: true, mode: .normal))
    let unavailableDuckDuckGoPrivate = browserTargetCapabilities(
      for: duckDuckGo,
      targets: [
        settingsTarget(browser: duckDuckGo, mode: .normal),
        settingsTarget(browser: duckDuckGo, mode: .private, availability: .unavailable),
      ]
    )
    XCTAssertFalse(
      unavailableDuckDuckGoPrivate.supportsRoute(hasProfile: false, mode: .private)
    )

    let shortcutCapabilities = browserTargetCapabilities(
      for: shortcut,
      descriptor: shortcutDescriptor,
      targets: normalAndProfiles
    )
    XCTAssertTrue(shortcutCapabilities.supportsRoute(hasProfile: false, mode: .normal))
    XCTAssertFalse(shortcutCapabilities.supportsRoute(hasProfile: true, mode: .normal))
    XCTAssertFalse(shortcutCapabilities.supportsRoute(hasProfile: false, mode: .private))

    let chromeCapabilities = browserTargetCapabilities(for: chrome, targets: allThree)
    XCTAssertTrue(chromeCapabilities.supportsRoute(hasProfile: false, mode: .normal))
    XCTAssertTrue(chromeCapabilities.supportsRoute(hasProfile: false, mode: .private))
    XCTAssertTrue(chromeCapabilities.supportsRoute(hasProfile: true, mode: .normal))
    XCTAssertTrue(chromeCapabilities.supportsRoute(hasProfile: true, mode: .private))
    XCTAssertEqual(
      browserModes(capabilities: chromeCapabilities, hasProfile: true),
      [.normal, .private]
    )
    XCTAssertEqual(
      browserModes(capabilities: chromeCapabilities, hasProfile: false),
      [.normal, .private]
    )
    XCTAssertTrue(
      shouldShowBrowserModePicker(
        capabilities: chromeCapabilities,
        hasProfile: true,
        currentMode: .private
      )
    )
    XCTAssertTrue(
      shouldShowBrowserProfilePicker(
        capabilities: chromeCapabilities,
        hasProfile: true,
        mode: .private,
        profileCount: 2
      )
    )
    XCTAssertEqual(
      availableBrowsersForManualTargets([opera, duckDuckGo, chrome]).map(\.id),
      [opera.id, duckDuckGo.id, chrome.id]
    )
  }

  func testProfilePrivateOnlyPolicyOffersOnlyProfilePrivateControls() {
    let descriptor = BrowserDescriptor(
      bundleIdentifier: "com.example.settings-profile-private-only",
      family: .chromium,
      displayName: "Profile Private Only",
      profileStrategy: .chromium(root: "Synthetic Settings"),
      launchStrategy: .chromium(
        executableRelativePath: "Contents/MacOS/synthetic",
        profileArgument: "--profile="
      ),
      privateStrategy: .argument("--private"),
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .unsupported,
        browserPrivate: false,
        profile: false,
        profilePrivate: true
      )
    )
    let browser = RoutedApplication(
      id: descriptor.bundleIdentifier,
      family: descriptor.family,
      displayName: descriptor.displayName,
      bundleIdentifier: descriptor.bundleIdentifier,
      applicationURL: URL(fileURLWithPath: "/Applications/Profile Private Only.app"),
      executableURL: nil,
      isAvailable: true
    )
    let targets = [
      settingsTarget(browser: browser, profileIdentifier: "Profile 1", mode: .private)
    ]

    let capabilities = browserTargetCapabilities(
      for: browser,
      descriptor: descriptor,
      targets: targets
    )

    XCTAssertFalse(capabilities.supportsRoute(hasProfile: false, mode: .normal))
    XCTAssertFalse(capabilities.supportsRoute(hasProfile: false, mode: .private))
    XCTAssertFalse(capabilities.supportsRoute(hasProfile: true, mode: .normal))
    XCTAssertTrue(capabilities.supportsRoute(hasProfile: true, mode: .private))
    XCTAssertEqual(browserModes(capabilities: capabilities, hasProfile: false), [])
    XCTAssertEqual(browserModes(capabilities: capabilities, hasProfile: true), [.private])
    XCTAssertFalse(
      shouldShowBrowserModePicker(
        capabilities: capabilities,
        hasProfile: true,
        currentMode: .private
      )
    )
  }

  func testSafariEditionsExposeOnlyVerifiedProfileControlsAndRejectPrivateMode() throws {
    let safari = settingsBrowser(bundleIdentifier: "com.apple.Safari", persistedFamily: .safari)
    let invalidProfileTargets = [
      settingsTarget(browser: safari, mode: .normal),
      settingsTarget(browser: safari, profileIdentifier: "PickVia E2E", mode: .normal),
      settingsTarget(browser: safari, profileIdentifier: "PickVia E2E", mode: .private),
    ]
    let invalidCapabilities = browserTargetCapabilities(for: safari, targets: invalidProfileTargets)
    XCTAssertTrue(invalidCapabilities.supportsRoute(hasProfile: false, mode: .normal))
    XCTAssertFalse(invalidCapabilities.supportsRoute(hasProfile: true, mode: .normal))
    XCTAssertFalse(invalidCapabilities.supportsRoute(hasProfile: false, mode: .private))
    XCTAssertFalse(invalidCapabilities.supportsRoute(hasProfile: true, mode: .private))

    let validProfileTargets = [
      settingsTarget(browser: safari, mode: .normal),
      settingsTarget(browser: safari, profileIdentifier: "NewWorkWindow?isDefaultProfile=false", mode: .normal),
    ]
    let validCapabilities = browserTargetCapabilities(for: safari, targets: validProfileTargets)
    XCTAssertTrue(validCapabilities.supportsRoute(hasProfile: false, mode: .normal))
    XCTAssertTrue(validCapabilities.supportsRoute(hasProfile: true, mode: .normal))
    XCTAssertFalse(validCapabilities.supportsRoute(hasProfile: false, mode: .private))
    XCTAssertFalse(validCapabilities.supportsRoute(hasProfile: true, mode: .private))

    let preview = settingsBrowser(
      bundleIdentifier: "com.apple.SafariTechnologyPreview",
      persistedFamily: .safari
    )
    let previewTargets = [
      settingsTarget(browser: preview, mode: .normal),
      settingsTarget(browser: preview, profileIdentifier: "NewWorkWindow?isDefaultProfile=false", mode: .normal),
    ]
    let previewCapabilities = browserTargetCapabilities(for: preview, targets: previewTargets)
    XCTAssertTrue(previewCapabilities.supportsRoute(hasProfile: false, mode: .normal))
    XCTAssertFalse(previewCapabilities.supportsRoute(hasProfile: true, mode: .normal))
    XCTAssertFalse(previewCapabilities.supportsRoute(hasProfile: false, mode: .private))
    XCTAssertFalse(previewCapabilities.supportsRoute(hasProfile: true, mode: .private))
  }

  func testCollapsedBrowserSectionRequiresToggleableTargetsAndMasterOff() {
    XCTAssertTrue(
      isBrowserSectionCollapsed(hasToggleableTargets: true, isSectionEnabled: false)
    )
    XCTAssertFalse(
      isBrowserSectionCollapsed(hasToggleableTargets: true, isSectionEnabled: true)
    )
    // Missing browsers, empty browsers, or retired Safari targets keep status guidance visible.
    XCTAssertFalse(
      isBrowserSectionCollapsed(hasToggleableTargets: false, isSectionEnabled: false)
    )
    XCTAssertFalse(
      isBrowserSectionCollapsed(hasToggleableTargets: false, isSectionEnabled: true)
    )
  }

  func testBrowserReorderBoundsDisableEdgesAndSingleBrowser() {
    let safari = settingsBrowser(bundleIdentifier: "com.apple.Safari", persistedFamily: .safari)
    let chrome = settingsBrowser(bundleIdentifier: "com.google.Chrome", persistedFamily: .chromium)
    let firefox = settingsBrowser(bundleIdentifier: "org.mozilla.firefox", persistedFamily: .firefox)

    XCTAssertEqual(
      browserReorderBounds(for: safari.id, in: []),
      BrowserReorderBounds(canMoveUp: false, canMoveDown: false)
    )
    XCTAssertEqual(
      browserReorderBounds(for: safari.id, in: [safari]),
      BrowserReorderBounds(canMoveUp: false, canMoveDown: false)
    )
    XCTAssertEqual(
      browserReorderBounds(for: safari.id, in: [safari, chrome, firefox]),
      BrowserReorderBounds(canMoveUp: false, canMoveDown: true)
    )
    XCTAssertEqual(
      browserReorderBounds(for: chrome.id, in: [safari, chrome, firefox]),
      BrowserReorderBounds(canMoveUp: true, canMoveDown: true)
    )
    XCTAssertEqual(
      browserReorderBounds(for: firefox.id, in: [safari, chrome, firefox]),
      BrowserReorderBounds(canMoveUp: true, canMoveDown: false)
    )
    XCTAssertEqual(
      browserReorderBounds(for: "com.example.missing", in: [safari, chrome, firefox]),
      BrowserReorderBounds(canMoveUp: false, canMoveDown: false)
    )
  }

}

private func settingsBrowser(
  bundleIdentifier: String,
  persistedFamily: BrowserFamily
) -> RoutedApplication {
  let descriptor = BrowserDescriptor.descriptor(forBundleIdentifier: bundleIdentifier)!
  return RoutedApplication(
    id: bundleIdentifier,
    family: persistedFamily,
    displayName: descriptor.displayName,
    bundleIdentifier: bundleIdentifier,
    applicationURL: URL(fileURLWithPath: "/Applications/\(descriptor.displayName).app"),
    executableURL: nil,
    isAvailable: true
  )
}

private func settingsTarget(
  browser: RoutedApplication,
  profileIdentifier: String? = nil,
  mode: BrowserMode,
  availability: TargetAvailability = .available
) -> RouteTarget {
  RouteTarget(
    id: BrowserCatalog.targetID(
      bundleIdentifier: browser.bundleIdentifier,
      profileIdentifier: profileIdentifier,
      mode: mode
    ),
    browserID: browser.id,
    label: profileIdentifier ?? browser.displayName,
    profileIdentifier: profileIdentifier,
    profileDisplayName: profileIdentifier,
    profileIdentity: profileIdentifier,
    mode: mode,
    isEnabled: true,
    sortOrder: 0,
    origin: .detected,
    availability: availability
  )
}
