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
        VStack(spacing: 10) {
          PickViaAppIconImage(size: 72)
            .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
          VStack(spacing: 4) {
            Text("PickVia")
              .font(.title2.bold())
            Text(L10n.tr("Version {0} ({1})", version, build))
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
      }
      .listRowBackground(Color.clear)

      Section(L10n.tr("Updates")) {
        HStack(spacing: 12) {
          Button(L10n.tr("Check for Updates")) {
            guard navigation.canShowReleaseControls(model: model) else { return }
            Task { await updates.check() }
          }
          .disabled(updates.status == .checking || updates.installed == nil)
          .accessibilityIdentifier("release-check")
          Spacer()
          updateResult(updates.status, installed: updates.installed)
        }
      }

      Section(L10n.tr("Release Notes")) {
        if let notes = updates.installedNotes {
          Link(destination: notes) {
            externalLinkRow(L10n.tr("What's New in {0}", version), systemImage: "sparkles")
          }
          .accessibilityIdentifier("installed-release-notes")
        }
        if updates.hasUnreadNotes {
          Button(L10n.tr("Mark Release Notes as Read")) { updates.markNotesRead() }
            .accessibilityIdentifier("release-notes-mark-read")
        }
        Link(destination: PickViaRelease.releasesPage) {
          externalLinkRow(L10n.tr("All Releases"), systemImage: "tag")
        }
      }

      Section(L10n.tr("Support")) {
        Link(destination: URL(string: "https://github.com/kiteretsu903/pick-via#readme")!) {
          externalLinkRow(L10n.tr("PickVia Help"), systemImage: "book")
        }
        Link(destination: URL(string: "https://github.com/kiteretsu903/pick-via/issues")!) {
          externalLinkRow(L10n.tr("Report an Issue"), systemImage: "ladybug")
        }
      }
    }
    .formStyle(.grouped)
    .pickViaSoftScrollEdge()
    .pickViaSettingsAppearance()
    .pickViaUnifiedToolbarPlaceholder()
    .disabled(!navigation.canShowReleaseControls(model: model))
    .navigationTitle(L10n.tr("About"))
  }

  private func externalLinkRow(_ title: String, systemImage: String) -> some View {
    HStack {
      Label(title, systemImage: systemImage)
      Spacer()
      Image(systemName: "arrow.up.right")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.tertiary)
    }
  }

  @ViewBuilder
  private func updateResult(_ status: ReleaseUpdates.Status, installed: PickViaReleaseVersion?) -> some View {
    switch status {
    case .idle:
      if installed == nil {
        resultText(L10n.tr("This build has no comparable release version."))
      }
    case .checking:
      HStack(spacing: 6) {
        ProgressView().controlSize(.small)
        Text(L10n.tr("Checking for Updates…"))
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      .accessibilityIdentifier("release-check-progress")
    case .upToDate:
      resultText(L10n.tr("PickVia is up to date."))
    case .available(let release):
      HStack(spacing: 8) {
        resultText(L10n.tr("PickVia {0} is available.", release.versionLabel))
        Link(L10n.tr("View Release"), destination: release.page)
          .accessibilityIdentifier("available-release-link")
      }
    case .failed(.busy):
      resultText(L10n.tr("The release service is busy. Try again later."))
    case .failed(.connection):
      resultText(L10n.tr("Could not connect to GitHub. Check your connection and try again."))
    case .failed(.unavailable):
      resultText(L10n.tr("PickVia could not read release information. Try again later."))
    }
  }

  private func resultText(_ text: String) -> some View {
    Text(text)
      .font(.callout)
      .foregroundStyle(.secondary)
      .accessibilityIdentifier("release-check-result")
  }
}

struct ReleaseMenuItems: View {
  let action: SettingsNavigationAction

  var body: some View {
    if action.navigation.releaseUpdates.hasUnreadNotes {
      Button { action.open(.about) } label: {
        Label(L10n.tr("What's New…"), systemImage: "sparkles")
      }
      .disabled(!action.canOpenAbout)
    }
    Button {
      guard action.open(.about) else { return }
      Task { await action.navigation.releaseUpdates.check() }
    } label: {
      Label(L10n.tr("Check for Updates…"), systemImage: "arrow.down.circle")
    }
    .disabled(!action.canOpenAbout || action.navigation.releaseUpdates.installed == nil)
  }
}
