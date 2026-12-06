import AppKit
import PickViaCore
import SwiftUI

public struct BrowserSettingsView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model
  @Environment(\.profileAccessPresenter) private var profileAccessPresenter
  @State private var showsAddTarget = false

  public init() {}

  public var body: some View {
    let _ = localizationSelection
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 8) {
        RoutingPolicySummary(kind: .web)
        HStack {
          Button(L10n.tr("Add Target"), systemImage: "plus") { showsAddTarget = true }
            .disabled(availableBrowsers.isEmpty)
          Button(L10n.tr("Profile Access"), systemImage: "folder.badge.key") {
            model.openProfileAccessManager()
            profileAccessPresenter.request(model: model)
          }
          Button(L10n.tr("Rescan"), systemImage: "arrow.clockwise", action: rescan)
          Spacer()
        }
        if !model.browserSettingsIssueSummary.segments.isEmpty {
          Text(model.browserSettingsIssueSummary.segments.map(\.text).joined(separator: " · "))
            .font(.caption).foregroundStyle(.secondary)
        }
      }
      .padding(16)
      Divider()
      List {
        if let message = model.configurationRecoveryMessage {
          Label(L10n.tr(message), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
        ForEach(model.browsers) { browser in
          Section(browser.displayName) {
            let targets = browserSettingsTargets(browserID: browser.id, targets: model.targets)
            if targets.isEmpty {
              Text(L10n.tr(browser.isAvailable ? "No profiles discovered" : "Browser is missing"))
                .foregroundStyle(.secondary)
            }
            ForEach(targets) { target in
              TargetSettingsRow(target: target, browser: browser)
            }
            .onMove { offsets, destination in move(targets, offsets, destination) }
          }
        }
        if model.browsers.isEmpty {
          ContentUnavailableView(L10n.tr("No Supported Browsers"), systemImage: "globe",
            description: Text(L10n.tr("Install a supported browser, then rescan.")))
        }
      }
    }
    .navigationTitle(L10n.tr("Browsers"))
    .sheet(isPresented: $showsAddTarget) { AddTargetView(browsers: availableBrowsers) }
    .onChange(of: showsAddTarget) { _, shown in if !shown { profileAccessPresenter.environmentDidChange() } }
  }

  private var availableBrowsers: [RoutedApplication] { availableBrowsersForManualTargets(model.browsers) }

  private func rescan() {
    try? model.userRequestedRescan()
    profileAccessPresenter.requestIfPending(model: model)
  }

  private func move(_ targets: [RouteTarget], _ offsets: IndexSet, _ destination: Int) {
    let all = model.targets.filter { $0.routeKind == .web }.sorted {
      $0.sortOrder == $1.sortOrder ? $0.id < $1.id : $0.sortOrder < $1.sortOrder
    }
    let globalOffsets = IndexSet(offsets.compactMap { index in all.firstIndex { $0.id == targets[index].id } })
    let globalDestination = destination < targets.count
      ? all.firstIndex { $0.id == targets[destination].id } ?? all.count
      : (targets.last.flatMap { last in all.firstIndex { $0.id == last.id } } ?? (all.count - 1)) + 1
    try? model.moveTargets(fromOffsets: globalOffsets, toOffset: globalDestination)
  }
}

private struct TargetSettingsRow: View {
  @Environment(AppModel.self) private var model
  let target: RouteTarget
  let browser: RoutedApplication
  @State private var errorMessage: String?

  private var hasProfile: Bool {
    target.profileIdentity != nil || target.profileIdentifier != nil || target.profileDisplayName != nil
      || target.profileLaunchPath != nil
  }

  private var retiredSafariTarget: Bool { browser.browserFamily == .safari && (hasProfile || target.mode == .private) }

  private var binding: String? {
    guard hasProfile, target.availability == .available,
      browser.browserFamily == .chromium || browser.browserFamily == .firefox else { return nil }
    return model.currentBrowserProfileBinding(for: target)
  }

  private var needsProfileReview: Bool {
    hasProfile && target.availability == .available
      && (browser.browserFamily == .chromium || browser.browserFamily == .firefox)
      && (binding == nil || binding != target.profileDirectoryBinding)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Toggle(L10n.tr("Show {0} in the chooser", target.label), isOn: Binding(
          get: { target.isEnabled }, set: { try? model.setTargetEnabled(id: target.id, isEnabled: $0) }))
          .labelsHidden().disabled(retiredSafariTarget)
        TextField(L10n.tr("Label"), text: Binding(
          get: { target.label }, set: { try? model.renameTarget(id: target.id, label: $0) }))
        TargetPresentationButton(target: target)
        Text(target.profileDisplayName ?? L10n.tr("Default")).foregroundStyle(.secondary)
        Text(L10n.tr(target.mode == .private ? "Private" : "Normal")).foregroundStyle(.secondary)
        if target.origin == .manual {
          Button(L10n.tr("Remove"), systemImage: "trash", role: .destructive) {
            try? model.removeManualTarget(id: target.id)
          }.labelStyle(.iconOnly)
        }
      }
      if retiredSafariTarget {
        Text(L10n.tr("Safari profile and Private automation is no longer supported. Choose another browser target."))
          .font(.caption).foregroundStyle(.secondary)
      } else if !browser.isAvailable || target.availability == .unavailable {
        Text(L10n.tr(browser.isAvailable ? "Profile missing" : "Browser missing"))
          .font(.caption).foregroundStyle(.red)
      } else if needsProfileReview {
        Text(L10n.tr("Profile needs confirmation")).font(.caption).foregroundStyle(.secondary)
        if let path = target.profileLaunchPath, let binding {
          Text(path).font(.caption).textSelection(.enabled)
          Button(L10n.tr("Use Current Profile")) {
            do { try model.confirmCurrentBrowserProfile(id: target.id, expectedPath: path, expectedBinding: binding) }
            catch { errorMessage = "The profile could not be saved. Review the current location again." }
          }
        }
      }
      if BrowserDescriptor.descriptor(forBundleIdentifier: browser.bundleIdentifier)?
        .supportsNewWindow(hasProfile: hasProfile, mode: target.mode) == true {
        Toggle(L10n.tr("Open links in a new window"), isOn: Binding(
          get: { target.opensInNewWindow }, set: { value in
            do { try model.setTargetOpensInNewWindow(id: target.id, enabled: value) }
            catch { errorMessage = "Could not save the browser target setting." }
          }))
          .toggleStyle(.checkbox).disabled(needsProfileReview)
          .accessibilityLabel(L10n.tr("Open links in a new window for {0}", target.label))
      }
      if let errorMessage { Text(L10n.tr(errorMessage)).font(.caption).foregroundStyle(.red) }
    }.padding(.vertical, 4)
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
    VStack(alignment: .leading, spacing: 16) {
      Text(L10n.tr("Add Browser Target")).font(.title2.bold())
      Form {
        Picker(L10n.tr("Browser"), selection: $browserID) {
          ForEach(browsers) { Text($0.displayName).tag($0.id) }
        }
        Picker(L10n.tr("Profile"), selection: $profileIdentifier) {
          if capabilities.supportsRoute(hasProfile: false, mode: mode) {
            Text(L10n.tr("Browser Default")).tag("")
          }
          ForEach(profiles) { Text($0.displayName).tag($0.identifier) }
        }
        TextField(L10n.tr("Label"), text: $label)
        Picker(L10n.tr("Mode"), selection: $mode) {
          ForEach(modes, id: \.rawValue) { Text(L10n.tr($0 == .private ? "Private" : "Normal")).tag($0) }
        }
      }
      if let errorMessage { Text(L10n.tr(errorMessage)).foregroundStyle(.red) }
      HStack {
        Spacer()
        Button(L10n.tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(L10n.tr("Add"), action: add).keyboardShortcut(.defaultAction)
          .disabled(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || browser == nil || modes.isEmpty)
      }
    }
    .padding(24).frame(width: 440)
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
