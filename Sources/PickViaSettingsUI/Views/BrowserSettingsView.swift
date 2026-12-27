import AppKit
import PickViaCore
import PickViaRuntime
import SwiftUI

public struct BrowserSettingsView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model
  @State private var showsAddTarget = false
  @State private var permissionRequest: ProfilePermissionRequest?

  public init() {}

  public var body: some View {
    let _ = localizationSelection
    Form {
      Section {
        RoutingPolicySummary(kind: .web)

        if !model.browserSettingsIssueSummary.segments.isEmpty {
          Text(model.browserSettingsIssueSummary.segments.map(\.text).joined(separator: " · "))
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }

        if model.isRescanningBrowsers {
          HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(L10n.tr("Rescanning browsers…"))
          }
          .font(.callout)
          .foregroundStyle(.secondary)
        } else if let summary = model.browserRescanSummary,
          summary.removedCount > 0 || !model.hasBrowserScanIssues
        {
          Text(summary.browserText)
            .font(.callout)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("browsers-rescan-summary")
        }

        if ProfileFolderRecovery.current != .chooseFolder, model.accessDeniedBrowsers.count > 1 {
          let names = model.accessDeniedBrowsers.map(\.displayName).joined(separator: ", ")
          VStack(alignment: .leading, spacing: 8) {
            Label(L10n.tr("Browsers needing access: {0}", names), systemImage: "lock.shield")
              .font(.callout)
              .foregroundStyle(.orange)
            if ProfileFolderRecovery.current == .info {
              Text(L10n.tr("macOS asks about each browser’s data folder. We find profiles on your Mac without reading browsing history, saved passwords, or website cookies."))
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Button {
              model.openFilesAndFoldersSettings()
            } label: {
              Label(L10n.tr("Open Settings"), systemImage: "lock.shield")
            }
            .labelStyle(.titleAndIcon)
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("open-files-and-folders-settings")
          }
          .padding(.vertical, 2)
          .accessibilityIdentifier("browsers-access-denied-guidance")
        }

        if !model.damagedMetadataBrowsers.isEmpty {
          let names = model.damagedMetadataBrowsers.map(\.displayName).joined(separator: ", ")
          Label(
            L10n.tr("Couldn’t read profiles for {0}.", names),
            systemImage: "exclamationmark.triangle.fill"
          )
          .font(.callout)
          .foregroundStyle(.red)
          .accessibilityIdentifier("browsers-damaged-metadata-message")
        }

        if let errorMessage = model.errorMessage,
          model.damagedMetadataBrowsers.isEmpty
            || errorMessage != "Couldn’t read your browser profiles."
        {
          Label(L10n.tr(errorMessage), systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.red)
            .accessibilityIdentifier("browsers-error-message")
        }

        if let message = model.configurationRecoveryMessage {
          Label(L10n.tr(message), systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.red)
        }
      }

      if model.browsers.contains(where: { $0.bundleIdentifier == "com.apple.Safari" }) {
        Section {
          SafariProfileSettings(request: $permissionRequest)
        }
      }

      if model.browsers.isEmpty {
        Section {
          ContentUnavailableView(
            L10n.tr("No Supported Browsers"),
            systemImage: "globe",
            description: Text(L10n.tr("Install a supported browser, then rescan."))
          )
          .frame(maxWidth: .infinity)
          .padding(.vertical, 16)
        }
      } else {
        let browsers = model.browsers
        ForEach(browsers) { browser in
          let hasToggleableTargets = model.hasToggleableBrowserTargets(for: browser.id)
          let isSectionEnabled = model.isBrowserSectionEnabled(for: browser.id)
          let isCollapsed = isBrowserSectionCollapsed(
            hasToggleableTargets: hasToggleableTargets,
            isSectionEnabled: isSectionEnabled
          )
          let reorderBounds = browserReorderBounds(for: browser.id, in: browsers)
          Section {
            let metadataStatus = model.metadataStatus(for: browser.id)
            if metadataStatus == .notRequested {
              ProfileFolderButton(request: $permissionRequest, id: browser.id, name: browser.displayName, url: browser.applicationURL)
                .accessibilityIdentifier("find-profiles-" + browser.id)
            } else if metadataStatus == .accessDenied {
              VStack(alignment: .leading, spacing: 8) {
                Text(
                  L10n.tr(
                    "Allow access to find profiles in {0}.",
                    browser.displayName
                  )
                )
                .font(.callout)
                .foregroundStyle(.orange)
                ProfileFolderButton(request: $permissionRequest, id: browser.id, name: browser.displayName, url: browser.applicationURL)
              }
              .padding(.vertical, 2)
            } else if browser.id != MacOSControlPermission.safariBundleIdentifier,
              let result = model.profileDiscoverySummary(for: browser.id)
            {
              Text(result).font(.callout).foregroundStyle(.secondary)
            }
            if model.hasSavedProfileFolder(for: browser.id) {
              Button(L10n.tr("Forget Folder")) { Task { await model.forgetProfileFolder(for: browser.id) } }
                .pickViaSecondaryButtonStyle(glass: model.usesLiquidGlass)
                .disabled(model.isRescanningBrowsers)
            }
            if isCollapsed {
              Text(L10n.tr("Hidden in chooser"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .disabled(true)
                .opacity(0.6)
                .accessibilityIdentifier("browser-section-collapsed-\(browser.id)")
            } else {
              let targets = browserSettingsTargets(browserID: browser.id, targets: model.targets)
              if targets.isEmpty {
                Text(L10n.tr(browser.isAvailable ? "No profiles discovered" : "Browser is missing"))
                  .foregroundStyle(.secondary)
              }
              ForEach(targets) { target in
                TargetSettingsRow(target: target, browser: browser, metadataStatus: metadataStatus)
              }
              .onMove { offsets, destination in
                try? model.moveBrowserTargets(
                  browserID: browser.id,
                  fromOffsets: offsets,
                  toOffset: destination
                )
              }
            }
          } header: {
            HStack(spacing: 8) {
              Image(nsImage: NSWorkspace.shared.icon(forFile: browser.applicationURL.path))
                .resizable()
                .frame(width: 18, height: 18)
                .saturation(isCollapsed ? 0 : 1)
                .opacity(isCollapsed ? 0.55 : 1)
              Text(browser.displayName)
                .foregroundStyle(isCollapsed ? .secondary : .primary)
              if !browser.isAvailable {
                Text(L10n.tr("Browser is missing"))
                  .font(.caption)
                  .foregroundStyle(.red)
              }
              Spacer()
              BrowserOrderButtons(
                browser: browser,
                bounds: reorderBounds
              ) { direction in
                try? model.moveBrowser(id: browser.id, direction: direction)
              }
              Toggle(
                L10n.tr("Show {0} in the chooser", browser.displayName),
                isOn: Binding(
                  get: { isSectionEnabled },
                  set: { try? model.setBrowserTargetsEnabled(browserID: browser.id, isEnabled: $0) }
                )
              )
              .toggleStyle(.switch)
              .controlSize(.small)
              .labelsHidden()
              .disabled(!hasToggleableTargets)
              .accessibilityIdentifier("browser-section-toggle-\(browser.id)")
            }
          }
        }
      }
    }
    .formStyle(.grouped)
    .pickViaSoftScrollEdge()
    .pickViaSettingsAppearance()
    .toolbar {
      ToolbarItemGroup(placement: .primaryAction) {
        Button {
          showsAddTarget = true
        } label: {
          HStack(spacing: 5) {
            Image(systemName: "plus")
            Text(L10n.tr("Add"))
          }
        }
        .disabled(availableBrowsers.isEmpty)
        .accessibilityLabel(L10n.tr("Add"))
        .accessibilityIdentifier("browsers-add-target")

        Button(action: rescan) {
          if model.isRescanningBrowsers {
            HStack(spacing: 6) {
              ProgressView().controlSize(.small)
              Text(L10n.tr("Rescan"))
            }
          } else {
            HStack(spacing: 5) {
              Image(systemName: "arrow.clockwise")
              Text(L10n.tr("Rescan"))
            }
          }
        }
        .disabled(model.isRescanningBrowsers)
        .accessibilityLabel(L10n.tr("Rescan"))
        .accessibilityIdentifier("browsers-rescan")
      }
    }
    .navigationTitle(L10n.tr("Browsers"))
    .modifier(ProfilePermissionSheet(request: $permissionRequest))
    .sheet(isPresented: $showsAddTarget) { AddTargetView(browsers: availableBrowsers) }
  }

  private var availableBrowsers: [RoutedApplication] { availableBrowsersForManualTargets(model.browsers) }

  private func rescan() {
    Task { _ = try? await model.userRequestedRescan() }
  }
}

private struct BrowserOrderButtons: View {
  let browser: RoutedApplication
  let bounds: BrowserReorderBounds
  let move: (PickerApplicationOrder.Direction) -> Void

  var body: some View {
    HStack(spacing: 6) {
      button(
        .earlier,
        icon: "arrow.up",
        label: L10n.tr("Move {0} up", browser.displayName),
        enabled: bounds.canMoveUp,
        identifierSuffix: "up"
      )
      button(
        .later,
        icon: "arrow.down",
        label: L10n.tr("Move {0} down", browser.displayName),
        enabled: bounds.canMoveDown,
        identifierSuffix: "down"
      )
    }
    .controlSize(.small)
  }

  private func button(
    _ direction: PickerApplicationOrder.Direction,
    icon: String,
    label: String,
    enabled: Bool,
    identifierSuffix: String
  ) -> some View {
    Button { move(direction) } label: { Image(systemName: icon) }
      .buttonStyle(.borderless)
      .disabled(!enabled)
      .help(label)
      .accessibilityLabel(label)
      .accessibilityIdentifier("browser-move-\(identifierSuffix)-\(browser.id)")
  }
}

private struct TargetSettingsRow: View {
  @Environment(AppModel.self) private var model
  let target: RouteTarget
  let browser: RoutedApplication
  let metadataStatus: ProfileMetadataStatus?
  @State private var errorMessage: String?

  private var hasProfile: Bool {
    target.profileIdentity != nil || target.profileIdentifier != nil || target.profileDisplayName != nil
      || target.profileLaunchPath != nil
  }

  private var retiredSafariTarget: Bool {
    browser.browserFamily == .safari
      && !(BrowserDescriptor.descriptor(forBundleIdentifier: browser.bundleIdentifier)?
        .supportsRoute(hasProfile: hasProfile, mode: target.mode) ?? false)
  }

  private var capabilities: BrowserTargetCapabilities {
    browserTargetCapabilities(for: browser, targets: model.targets)
  }

  private var profileChoices: [BrowserProfileChoice] {
    availableProfileChoices(browserID: browser.id, targets: model.targets)
  }

  private var availableModes: [BrowserMode] {
    browserModes(capabilities: capabilities, hasProfile: hasProfile)
  }

  private var showsNewWindowToggle: Bool {
    BrowserDescriptor.descriptor(forBundleIdentifier: browser.bundleIdentifier)?
      .supportsNewWindow(hasProfile: hasProfile, mode: target.mode) == true
  }

  private var showsProfilePicker: Bool {
    target.origin == .manual
      && shouldShowBrowserProfilePicker(
        capabilities: capabilities,
        hasProfile: hasProfile,
        mode: target.mode,
        profileCount: profileChoices.count
      )
  }

  private var showsModePicker: Bool {
    target.origin == .manual
      && shouldShowBrowserModePicker(
        capabilities: capabilities,
        hasProfile: hasProfile,
        currentMode: target.mode
      )
  }

  private var safariProfileUnavailable: Bool {
    browser.bundleIdentifier == MacOSControlPermission.safariBundleIdentifier && hasProfile
      && (!model.safariProfilesEnabled || !model.hasSafariAccessibilityAccess || target.availability == .unavailable)
  }

  private var isRowDimmed: Bool { !target.isEnabled || safariProfileUnavailable }

  private var canEditSelection: Bool {
    if safariProfileUnavailable {
      return model.safariProfilesEnabled && model.hasSafariAccessibilityAccess
    }
    return target.isEnabled
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Toggle(L10n.tr("Show {0} in the chooser", target.label), isOn: Binding(
          get: { target.isEnabled }, set: { try? model.setTargetEnabled(id: target.id, isEnabled: $0) }))
          .labelsHidden()
          .accessibilityIdentifier("browser-show-target-\(target.id)")
          .disabled(retiredSafariTarget || safariProfileUnavailable)

        TextField(L10n.tr("Label"), text: Binding(
          get: { target.label }, set: { try? model.renameTarget(id: target.id, label: $0) }))
          .labelsHidden()
          .textFieldStyle(.plain)
          .fontWeight(.medium)
          .foregroundStyle(isRowDimmed ? .secondary : .primary)
          .disabled(isRowDimmed)
          .opacity(isRowDimmed ? 0.55 : 1)
          .accessibilityLabel(L10n.tr("Label"))

        Spacer(minLength: 8)

        Group {
          if target.origin != .manual {
            if let profileName = target.profileDisplayName,
              profileName.caseInsensitiveCompare(target.label) != .orderedSame
            {
              Text(profileName)
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            if target.mode == .private {
              Label(L10n.tr("Private"), systemImage: "eye.slash")
                .font(.callout)
                .foregroundStyle(.secondary)
            }
          } else {
            if !showsProfilePicker, let profileName = target.profileDisplayName,
              profileName.caseInsensitiveCompare(target.label) != .orderedSame
            {
              Text(profileName)
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            if !showsModePicker, target.mode == .private {
              Label(L10n.tr("Private"), systemImage: "eye.slash")
                .font(.callout)
                .foregroundStyle(.secondary)
            }
          }

          TargetPresentationButton(target: target)
        }
        .disabled(isRowDimmed)
        .opacity(isRowDimmed ? 0.55 : 1)

        if target.origin == .manual {
          Button(L10n.tr("Remove"), systemImage: "trash", role: .destructive) {
            try? model.removeManualTarget(id: target.id)
          }
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
        }
      }

      if showsProfilePicker || showsModePicker {
        HStack(spacing: 12) {
          if showsProfilePicker {
            Picker(
              L10n.tr("Profile"),
              selection: Binding(
                get: { target.profileIdentity ?? target.profileIdentifier ?? "" },
                set: { newValue in
                  do {
                    try model.setTargetProfile(
                      id: target.id,
                      profileIdentifier: newValue.isEmpty ? nil : newValue
                    )
                    errorMessage = nil
                  } catch {
                    errorMessage = "Could not save the browser target setting."
                  }
                }
              )
            ) {
              if capabilities.supportsRoute(hasProfile: false, mode: target.mode) {
                Text(L10n.tr("Browser Default")).tag("")
              }
              if safariProfileUnavailable, let id = target.profileIdentity ?? target.profileIdentifier,
                !profileChoices.contains(where: { $0.identifier == id })
              {
                Text(L10n.tr("{0} (Unavailable)", target.profileDisplayName ?? target.label))
                  .tag(id)
                  .disabled(true)
              }
              if capabilities.supportsRoute(hasProfile: true, mode: target.mode) {
                ForEach(profileChoices) { profile in
                  Text(profile.displayName).tag(profile.identifier)
                }
              }
            }
            .labelsHidden()
            .frame(maxWidth: 200)
            .accessibilityIdentifier("manual-target-profile-\(target.id)")
          }

          if showsModePicker {
            Picker(
              L10n.tr("Mode"),
              selection: Binding(
                get: { target.mode },
                set: { newValue in
                  do {
                    try model.setTargetMode(id: target.id, mode: newValue)
                    errorMessage = nil
                  } catch {
                    errorMessage = "Could not save the browser target setting."
                  }
                }
              )
            ) {
              ForEach(availableModes, id: \.rawValue) { mode in
                Text(L10n.tr(mode == .private ? "Private" : "Normal")).tag(mode)
              }
            }
            .labelsHidden()
            .frame(maxWidth: 130)
            .accessibilityIdentifier("manual-target-mode-\(target.id)")
          }

          Spacer()
        }
        .controlSize(.small)
        .padding(.leading, 48)
        .disabled(!canEditSelection)
        .opacity(canEditSelection ? 1 : 0.55)
      }

      if retiredSafariTarget {
        Text(L10n.tr("Safari Private automation is no longer supported. Choose another browser target."))
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .padding(.leading, 48)
      } else if !browser.isAvailable {
        Text(L10n.tr("Browser missing"))
          .font(.subheadline)
          .foregroundStyle(.red)
          .padding(.leading, 48)
      } else if target.availability == .unavailable,
        browser.bundleIdentifier != MacOSControlPermission.safariBundleIdentifier || model.safariProfilesVerified
      {
        Group {
          if hasProfile && metadataStatus == .notRequested {
            Text(L10n.tr("Profiles haven’t been checked yet.")).foregroundStyle(.secondary)
          } else if hasProfile && metadataStatus == .accessDenied {
            Text(L10n.tr("Profile access needed")).foregroundStyle(.orange)
          } else if hasProfile && metadataStatus == .metadataDamaged {
            Text(L10n.tr("Couldn’t read this profile.")).foregroundStyle(.red)
          } else {
            Text(L10n.tr("Profile missing")).foregroundStyle(.red)
          }
        }
        .font(.subheadline)
        .padding(.leading, 48)
      }

      if showsNewWindowToggle {
        Toggle(L10n.tr("Open links in a new window"), isOn: Binding(
          get: { target.opensInNewWindow }, set: { value in
            do { try model.setTargetOpensInNewWindow(id: target.id, enabled: value) }
            catch { errorMessage = "Could not save the browser target setting." }
          }))
          .toggleStyle(.checkbox)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .padding(.leading, 48)
          .disabled(isRowDimmed)
          .opacity(isRowDimmed ? 0.55 : 1)
          .accessibilityLabel(L10n.tr("Open links in a new window for {0}", target.label))
      }

      if let errorMessage {
        Text(L10n.tr(errorMessage))
          .font(.subheadline)
          .foregroundStyle(.red)
          .padding(.leading, 48)
      }
    }
    .padding(.vertical, 2)
  }
}

private struct AddTargetView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let browsers: [RoutedApplication]
  @State private var browserID = ""
  @State private var profileIdentifier = ""
  @State private var label = ""
  @State private var mode: BrowserMode = .normal
  @State private var errorMessage: String?

  private var browser: RoutedApplication? { browsers.first { $0.id == browserID } }
  private var profiles: [BrowserProfileChoice] { availableProfileChoices(browserID: browserID, targets: model.targets) }
  private var capabilities: BrowserTargetCapabilities {
    browser.map { browserTargetCapabilities(for: $0, targets: model.targets) } ?? .unavailable
  }
  private var modes: [BrowserMode] { browserModes(capabilities: capabilities, hasProfile: !profileIdentifier.isEmpty) }

  var body: some View {
    VStack(spacing: 0) {
      PickViaSheetHeader(title: L10n.tr("Add Browser Target"))
      Form {
        Section {
          Picker(L10n.tr("Browser"), selection: $browserID) {
            ForEach(browsers) { Text($0.displayName).tag($0.id) }
          }
          Picker(L10n.tr("Profile"), selection: $profileIdentifier) {
            if capabilities.supportsRoute(hasProfile: false, mode: mode) {
              Text(L10n.tr("Browser Default")).tag("")
            }
            if capabilities.supportsRoute(hasProfile: true, mode: mode) {
              ForEach(profiles) { Text($0.displayName).tag($0.identifier) }
            }
          }
          TextField(L10n.tr("Label"), text: $label)
          Picker(L10n.tr("Mode"), selection: $mode) {
            ForEach(modes, id: \.rawValue) { Text(L10n.tr($0 == .private ? "Private" : "Normal")).tag($0) }
          }
        }
      }
      .formStyle(.grouped)
      .pickViaSoftScrollEdge()

      PickViaSheetFooter {
        if let errorMessage {
          Text(L10n.tr(errorMessage))
            .font(.callout)
            .foregroundStyle(.red)
        }
        Spacer()
        Button(L10n.tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(L10n.tr("Add"), action: add)
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
          .disabled(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || browser == nil || modes.isEmpty)
      }
    }
    .pickViaSettingsAppearance()
    .frame(width: 440, height: 320)
    .onAppear { browserID = browsers.first?.id ?? ""; selectProfile() }
    .onChange(of: browserID) { selectProfile() }
    .onChange(of: profileIdentifier) { if !modes.contains(mode), let first = modes.first { mode = first } }
  }

  private func selectProfile() {
    let candidates: [(String?, BrowserMode)] = [(profiles.first?.identifier, .normal), (nil, .normal),
      (profiles.first?.identifier, .private), (nil, .private)]
    if let choice = candidates.first(where: { capabilities.supportsRoute(hasProfile: $0.0 != nil, mode: $0.1) }) {
      profileIdentifier = choice.0 ?? ""; mode = choice.1
    } else { profileIdentifier = ""; mode = .normal }
    label = browser?.displayName ?? ""
  }

  private func add() {
    do {
      try model.addManualTarget(browserID: browserID,
        profileIdentifier: profileIdentifier.isEmpty ? nil : profileIdentifier, label: label, mode: mode)
      dismiss()
    } catch { errorMessage = "The target could not be added. Check the browser, profile, label, and mode." }
  }
}

struct BrowserProfileChoice: Equatable, Identifiable {
  let identifier: String
  let displayName: String

  var id: String { identifier }
}

struct BrowserTargetCapabilities: Equatable {
  let descriptor: BrowserDescriptor?
  let hasDetectedProfiles: Bool
  let browserPrivateModeIsAvailable: Bool

  static let unavailable = BrowserTargetCapabilities(
    descriptor: nil,
    hasDetectedProfiles: false,
    browserPrivateModeIsAvailable: false
  )

  func supportsRoute(hasProfile: Bool, mode: BrowserMode) -> Bool {
    guard
      let descriptor,
      descriptor.supportsRoute(hasProfile: hasProfile, mode: mode)
    else { return false }
    if hasProfile, !hasDetectedProfiles { return false }
    if !hasProfile, mode == .private { return browserPrivateModeIsAvailable }
    return true
  }
}

func browserModes(
  capabilities: BrowserTargetCapabilities,
  hasProfile: Bool
) -> [BrowserMode] {
  [BrowserMode.normal, .private].filter {
    capabilities.supportsRoute(hasProfile: hasProfile, mode: $0)
  }
}

func shouldShowBrowserModePicker(
  capabilities: BrowserTargetCapabilities,
  hasProfile: Bool,
  currentMode: BrowserMode
) -> Bool {
  let modes = browserModes(capabilities: capabilities, hasProfile: hasProfile)
  return modes.count > 1 || (!modes.isEmpty && !modes.contains(currentMode))
}

func shouldShowBrowserProfilePicker(
  capabilities: BrowserTargetCapabilities,
  hasProfile: Bool,
  mode: BrowserMode,
  profileCount: Int
) -> Bool {
  let supportsDefault = capabilities.supportsRoute(hasProfile: false, mode: mode)
  let supportedProfileCount =
    capabilities.supportsRoute(hasProfile: true, mode: mode)
    ? profileCount : 0
  let optionCount = (supportsDefault ? 1 : 0) + supportedProfileCount
  let currentRouteIsSupported = capabilities.supportsRoute(
    hasProfile: hasProfile,
    mode: mode
  )
  return optionCount > 1 || (optionCount > 0 && !currentRouteIsSupported)
}

func availableBrowsersForManualTargets(
  _ browsers: [RoutedApplication]
) -> [RoutedApplication] {
  browsers.filter { browser in
    browser.isAvailable
      && BrowserDescriptor.descriptor(forBundleIdentifier: browser.bundleIdentifier) != nil
  }
}

func browserTargetCapabilities(
  for browser: RoutedApplication,
  targets: [RouteTarget]
) -> BrowserTargetCapabilities {
  guard
    let descriptor = BrowserDescriptor.descriptor(
      forBundleIdentifier: browser.bundleIdentifier
    )
  else { return .unavailable }
  return browserTargetCapabilities(
    for: browser,
    descriptor: descriptor,
    targets: targets
  )
}

func browserTargetCapabilities(
  for browser: RoutedApplication,
  descriptor: BrowserDescriptor,
  targets: [RouteTarget]
) -> BrowserTargetCapabilities {
  let detectedAvailableTargets = targets.filter {
    $0.routeKind == .web
      && $0.applicationID == browser.id
      && $0.origin == .detected
      && $0.availability == .available
  }
  return BrowserTargetCapabilities(
    descriptor: descriptor,
    hasDetectedProfiles: detectedAvailableTargets.contains {
      if descriptor.profileStrategy == .safariAccessibility {
        return SafariProfileMenuItem(identifier: $0.profileIdentifier ?? "") != nil
      }
      return $0.profileIdentity != nil || $0.profileIdentifier != nil
    },
    browserPrivateModeIsAvailable: BrowserPrivateCapabilityResolver.isAvailable(
      descriptor: descriptor,
      applicationID: browser.id,
      targets: targets
    )
  )
}

func availableProfileChoices(
  browserID: RoutedApplication.ID,
  targets: [RouteTarget]
) -> [BrowserProfileChoice] {
  var seen = Set<String>()
  return targets.compactMap { target in
    guard
      target.routeKind == .web,
      target.applicationID == browserID,
      target.origin == .detected,
      target.availability == .available,
      let identifier = target.profileIdentity ?? target.profileIdentifier,
      seen.insert(identifier).inserted
    else { return nil }
    return BrowserProfileChoice(
      identifier: identifier,
      displayName: target.profileDisplayName ?? identifier
    )
  }
}

struct BrowserReorderBounds: Equatable {
  let canMoveUp: Bool
  let canMoveDown: Bool
}

func isBrowserSectionCollapsed(
  hasToggleableTargets: Bool,
  isSectionEnabled: Bool
) -> Bool {
  hasToggleableTargets && !isSectionEnabled
}

func browserReorderBounds(
  for browserID: RoutedApplication.ID,
  in browsers: [RoutedApplication]
) -> BrowserReorderBounds {
  guard let index = browsers.firstIndex(where: { $0.id == browserID }) else {
    return BrowserReorderBounds(canMoveUp: false, canMoveDown: false)
  }
  return BrowserReorderBounds(
    canMoveUp: index > 0,
    canMoveDown: index < browsers.count - 1
  )
}

func browserSettingsTargets(
  browserID: RoutedApplication.ID,
  targets: [RouteTarget]
) -> [RouteTarget] {
  targets.filter {
    $0.routeKind == .web && $0.applicationID == browserID
  }.sorted {
    if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
    return $0.id < $1.id
  }
}

struct SafariProfileButton: View {
  @Binding var request: ProfilePermissionRequest?
  @Environment(AppModel.self) private var model

  var body: some View {
    Button(L10n.tr(model.safariProfilesEnabled ? "Allow Access…" : "Find Profiles…")) {
      if !model.hasSafariAccessibilityAccess {
        model.openSafariPermissionSettings()
        if !model.hasSafariAccessibilityAccess {
          request = .safari
          return
        }
      }
      model.setSafariProfilesEnabled(true)
      Task { _ = try? await model.refreshSafariProfiles() }
    }
    .pickViaSecondaryButtonStyle(glass: model.usesLiquidGlass)
    .disabled(model.isRescanningBrowsers)
    .accessibilityIdentifier("safari-find-profiles")
  }
}

private struct SafariProfileSettings: View {
  @Binding var request: ProfilePermissionRequest?
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model

  var body: some View {
    let _ = localizationSelection
    if model.safariProfilesEnabled {
      Toggle(L10n.tr("Safari profiles"), isOn: Binding(
        get: { model.safariProfilesEnabled },
        set: { model.setSafariProfilesEnabled($0) }
      ))
      .accessibilityIdentifier("safari-profiles-toggle")
      .task {
        // Observe only while this setting is shown. The guide owns its own recovery.
        while !Task.isCancelled {
          if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences" {
            await model.checkSafariPermissionChange()
          }
          do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
        }
      }
    } else {
      LabeledContent(L10n.tr("Safari profiles")) {
        SafariProfileButton(request: $request)
      }
    }

    if model.safariProfilesEnabled {
      Text(
        L10n.tr(
          "Uses {0} permission. Each link opens in a new window in the selected profile.",
          L10n.systemLabel(MacOSControlPermission.name))
      )
      .font(.callout)
      .foregroundStyle(.secondary)

      HStack(spacing: 12) {
        if model.hasSafariAccessibilityAccess {
          HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
              .foregroundStyle(.green)
            Text(L10n.tr("Allowed"))
              .font(.callout)
              .foregroundStyle(.primary)
          }
          .accessibilityIdentifier("safari-permission-status")
          Spacer()
          Button {
            model.openSafariPermissionSettings()
            if !model.hasSafariAccessibilityAccess { request = .safari }
          } label: {
            Label(L10n.tr("Open Settings"), systemImage: "gearshape")
          }
          .labelStyle(.titleAndIcon)
          .buttonStyle(.bordered)
          .accessibilityIdentifier("safari-permission-settings")
        } else {
          HStack(spacing: 5) {
            Image(systemName: "exclamationmark.circle.fill")
              .foregroundStyle(.orange)
            Text(L10n.tr("Permission needed"))
              .font(.callout)
              .foregroundStyle(.orange)
          }
          .accessibilityIdentifier("safari-permission-status")
          Spacer()
          SafariProfileButton(request: $request)
        }
      }

      if let result = model.profileDiscoverySummary(for: MacOSControlPermission.safariBundleIdentifier) {
        Text(result)
          .font(.callout)
          .accessibilityIdentifier("safari-profiles-count")
      }

      if let message = model.safariRefreshErrorMessage {
        Text(L10n.tr(message))
          .font(.callout)
          .foregroundStyle(.red)
          .textSelection(.enabled)
          .accessibilityIdentifier("safari-profiles-message")
      }
    }
  }
}
