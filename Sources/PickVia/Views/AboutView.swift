import PickViaCore
import SwiftUI

public struct AboutView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(SettingsNavigation.self) private var navigation
  @Environment(AppModel.self) private var model
  public init() {}

  public var body: some View {
    let _ = localizationSelection
    let version =
      Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
      ?? L10n.tr("Unknown")
    let build =
      Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? L10n.tr("Unknown")

    let updates = navigation.releaseUpdates
    Form {
      Section {
        LabeledContent {
          Text(L10n.tr("Version {0} ({1})", version, build)).foregroundStyle(.secondary)
        } label: {
          Label("PickVia", systemImage: "arrow.triangle.branch")
        }
      }
      Section(L10n.tr("Updates")) {
        Button(L10n.tr("Check for Updates")) {
          guard navigation.canShowReleaseControls(model: model) else { return }
          Task { await updates.check() }
        }
        .disabled(updates.status == .checking || updates.installed == nil)
        .accessibilityIdentifier("release-check")
        updateResult(updates.status, installed: updates.installed)
      }
      Section(L10n.tr("Release Notes")) {
        if let notes = updates.installedNotes {
          Link(L10n.tr("What's New in {0}", version), destination: notes)
            .accessibilityIdentifier("installed-release-notes")
        }
        if updates.hasUnreadNotes {
          Button(L10n.tr("Mark Release Notes as Read")) { updates.markNotesRead() }
            .accessibilityIdentifier("release-notes-mark-read")
        }
        Link(L10n.tr("All Releases"), destination: PickViaRelease.releasesPage)
      }
      Section(L10n.tr("Support")) {
        Link(L10n.tr("PickVia Help"), destination: URL(string: "https://github.com/kiteretsu903/pick-via#readme")!)
        Link(L10n.tr("Report an Issue"), destination: URL(string: "https://github.com/kiteretsu903/pick-via/issues")!)
      }
    }
    .formStyle(.grouped)
    .pickViaSettingsAppearance()
    .disabled(!navigation.canShowReleaseControls(model: model))
    .navigationTitle(L10n.tr("About"))
  }

  @ViewBuilder
  private func updateResult(_ status: ReleaseUpdates.Status, installed: PickViaReleaseVersion?) -> some View {
    switch status {
    case .idle:
      if installed == nil {
        resultText(L10n.tr("This build has no comparable release version."))
      }
    case .checking:
      ProgressView(L10n.tr("Checking for Updates…"))
        .accessibilityIdentifier("release-check-progress")
    case .upToDate:
      resultText(L10n.tr("PickVia is up to date."))
    case .available(let release):
      resultText(L10n.tr("PickVia {0} is available.", release.versionLabel))
      Link(L10n.tr("View Release"), destination: release.page)
        .accessibilityIdentifier("available-release-link")
    case .failed(.busy):
      resultText(L10n.tr("The release service is busy. Try again later."))
    case .failed(.connection):
      resultText(L10n.tr("Could not connect to GitHub. Check your connection and try again."))
    case .failed(.unavailable):
      resultText(L10n.tr("PickVia could not read release information. Try again later."))
    }
  }

  private func resultText(_ text: String) -> some View {
    Text(text).foregroundStyle(.secondary).accessibilityIdentifier("release-check-result")
  }
}

struct ReleaseMenuItems: View {
  let action: SettingsNavigationAction

  var body: some View {
    if action.navigation.releaseUpdates.hasUnreadNotes {
      Button(L10n.tr("What's New…")) { action.open(.about) }
        .disabled(!action.canOpenAbout)
    }
    Button(L10n.tr("Check for Updates…")) {
      guard action.open(.about) else { return }
      Task { await action.navigation.releaseUpdates.check() }
    }
    .disabled(!action.canOpenAbout || action.navigation.releaseUpdates.installed == nil)
  }
}
