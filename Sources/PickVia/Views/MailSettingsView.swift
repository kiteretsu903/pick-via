import AppKit
import PickViaCore
import SwiftUI

struct MailSettingsRow: Identifiable {
  let target: RouteTarget
  let application: RoutedApplication

  var id: RouteTarget.ID { target.id }
  var targetID: RouteTarget.ID { target.id }
  var isAvailable: Bool {
    target.availability == .available && application.isAvailable(for: .mail)
  }
}

func makeMailSettingsRows(
  applications: [RoutedApplication],
  targets: [RouteTarget]
) -> [MailSettingsRow] {
  let applicationsByID = Dictionary(uniqueKeysWithValues: applications.map { ($0.id, $0) })
  return
    targets
    .filter { $0.routeKind == .mail }
    .sorted {
      if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
      return $0.id < $1.id
    }
    .compactMap { target in
      guard let discovered = applicationsByID[target.applicationID] else { return nil }
      return MailSettingsRow(target: target, application: discovered)
    }
}

public struct MailSettingsView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model
  @State private var showingWebmailEditor = false

  public init() {}

  public var body: some View {
    let _ = localizationSelection
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 8) {
        RoutingPolicySummary(kind: .mail)
        PickViaGlassButtonGroup(glass: model.usesLiquidGlass, spacing: 10, reducesMotion: model.reducesPickerMotion) {
          Button(L10n.tr("Make PickVia Default")) {
            Task { await model.requestDefaultMail() }
          }
          .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
          .disabled(model.isRequestingDefault || !model.canContinueMailReview)
          Button(L10n.tr("Refresh Status")) {
            model.refreshDefaultStatus()
          }
          Spacer()
        }
        .labelStyle(.titleAndIcon)
        .controlSize(.regular)

        MailDefaultStatusRow(status: model.defaultStatus.mailto)
        if model.isRescanningMail {
          HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(L10n.tr("Rescanning mail apps…"))
          }
          .font(.caption)
          .foregroundStyle(.secondary)
        } else if let summary = model.mailRescanSummary {
          Text(summary.mailText)
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("mail-rescan-summary")
        }
      }
      .padding(16)
      .pickViaSurfaceCard(glass: model.usesLiquidGlass)
      .padding(12)

      List {
        if let errorMessage = model.mailErrorMessage {
          Section {
            Label(L10n.tr(errorMessage), systemImage: "exclamationmark.triangle.fill")
              .foregroundStyle(.red)
          }
        }


        if model.mailApplications.isEmpty {
          ContentUnavailableView(
            L10n.tr("No Mail Applications"),
            systemImage: "envelope.badge",
            description: Text(L10n.tr("Install a mail application, then rescan.")))
        } else {
          ForEach(rows) { row in
            MailTargetSettingsRow(row: row)
          }
          .onMove { offsets, destination in
            try? model.moveMailTargets(fromOffsets: offsets, toOffset: destination)
          }
        }
        if !model.webmailDestinations.isEmpty { WebmailSettingsSection() }
      }
    }
    .pickViaSettingsAppearance()
    .toolbar {
      ToolbarItemGroup {
        Group {
          Button(L10n.tr("Add Webmail…"), systemImage: "plus") { showingWebmailEditor = true }
          Button(action: rescan) {
            if model.isRescanningMail {
              HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L10n.tr("Rescan"))
              }
            } else {
              Label(L10n.tr("Rescan"), systemImage: "arrow.clockwise")
            }
          }
          .disabled(model.isRescanningMail)
          .accessibilityIdentifier("mail-rescan")
        }
        .labelStyle(.titleAndIcon)
        .pickViaSecondaryButtonStyle(glass: model.usesLiquidGlass)
      }
    }
    .navigationTitle(L10n.tr("Mail"))
    .sheet(isPresented: $showingWebmailEditor) { WebmailTargetEditor() }
  }

  private var rows: [MailSettingsRow] {
    makeMailSettingsRows(applications: model.mailApplications, targets: model.mailTargets)
  }

  private func rescan() {
    _ = try? model.userRequestedMailRescan()
  }
}

private struct MailDefaultStatusRow: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  let status: SchemeStatus

  var body: some View {
    let _ = localizationSelection
    HStack(spacing: 16) {
      Text("MAILTO").fontWeight(.medium)
      Label(
        statusText,
        systemImage: status == .isDefault ? "checkmark.circle.fill" : "exclamationmark.circle"
      )
      .foregroundStyle(status == .isDefault ? .green : .secondary)
      Spacer()
    }
    .font(.caption)
  }

  private var statusText: String {
    switch status {
    case .isDefault: "PickVia"
    case .notDefault: L10n.tr("Another app")
    case .unknown: L10n.tr("Unknown")
    }
  }
}

private struct MailTargetSettingsRow: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model

  let row: MailSettingsRow

  var body: some View {
    let _ = localizationSelection
    HStack(spacing: 10) {
      applicationIcon
      Toggle(
        "",
        isOn: Binding(
          get: { row.target.isEnabled },
          set: { try? model.setMailTargetEnabled(id: row.targetID, isEnabled: $0) }
        )
      )
      .labelsHidden()
      TextField(
        L10n.tr("Label"),
        text: Binding(
          get: { row.target.label },
          set: { try? model.renameTarget(id: row.targetID, label: $0) }
        )
      )
      TargetPresentationButton(target: row.target)
      if !row.isAvailable {
        Text(L10n.tr("Missing"))
          .foregroundStyle(.red)
      }
    }
    .padding(.vertical, 4)
  }

  private var applicationIcon: some View {
    Image(nsImage: NSWorkspace.shared.icon(forFile: row.application.applicationURL.path)).resizable()
    .frame(width: 22, height: 22)
  }
}
