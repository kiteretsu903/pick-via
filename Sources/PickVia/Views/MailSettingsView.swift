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
    Form {
      Section {
        RoutingPolicySummary(kind: .mail)

        ViewThatFits(in: .horizontal) {
          HStack(spacing: 12) {
            MailDefaultStatusBadge(status: model.defaultStatus.mailto)
            Spacer(minLength: 12)
            mailDefaultButtons
          }
          VStack(alignment: .leading, spacing: 10) {
            MailDefaultStatusBadge(status: model.defaultStatus.mailto)
            mailDefaultButtons
          }
        }
        .padding(.vertical, 2)

        if model.isRescanningMail {
          HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(L10n.tr("Rescanning mail apps…"))
          }
          .font(.callout)
          .foregroundStyle(.secondary)
        } else if let summary = model.mailRescanSummary {
          Text(summary.mailText)
            .font(.callout)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("mail-rescan-summary")
        }
      }

      if let errorMessage = model.mailErrorMessage {
        Section {
          Label(L10n.tr(errorMessage), systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red)
        }
      }

      Section {
        if model.mailApplications.isEmpty {
          ContentUnavailableView(
            L10n.tr("No Mail Applications"),
            systemImage: "envelope.badge",
            description: Text(L10n.tr("Install a mail application, then rescan."))
          )
          .frame(maxWidth: .infinity)
          .padding(.vertical, 16)
        } else {
          ForEach(rows) { row in
            MailTargetSettingsRow(row: row)
          }
          .onMove { offsets, destination in
            try? model.moveMailTargets(fromOffsets: offsets, toOffset: destination)
          }
        }
      }

      if !model.webmailDestinations.isEmpty {
        WebmailSettingsSection()
      }
    }
    .formStyle(.grouped)
    .pickViaSoftScrollEdge()
    .pickViaSettingsAppearance()
    .toolbar {
      ToolbarItemGroup {
        Button(L10n.tr("Add Webmail…"), systemImage: "plus") { showingWebmailEditor = true }
          .pickViaToolbarButtonStyle(glass: model.usesLiquidGlass)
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
        .pickViaToolbarButtonStyle(glass: model.usesLiquidGlass)
      }
    }
    .navigationTitle(L10n.tr("Mail"))
    .sheet(isPresented: $showingWebmailEditor) { WebmailTargetEditor() }
  }

  private var mailDefaultButtons: some View {
    PickViaGlassButtonGroup(glass: model.usesLiquidGlass, spacing: 8, reducesMotion: model.reducesPickerMotion) {
      if model.defaultStatus.mailto == .isDefault {
        Button(L10n.tr("Make PickVia Default")) {
          Task { await model.requestDefaultMail() }
        }
        .disabled(model.isRequestingDefault || !model.canContinueMailReview)
      } else {
        Button(L10n.tr("Make PickVia Default")) {
          Task { await model.requestDefaultMail() }
        }
        .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
        .disabled(model.isRequestingDefault || !model.canContinueMailReview)
      }
      Button(L10n.tr("Refresh Status")) {
        model.refreshDefaultStatus()
      }
    }
    .controlSize(.small)
  }

  private var rows: [MailSettingsRow] {
    makeMailSettingsRows(applications: model.mailApplications, targets: model.mailTargets)
  }

  private func rescan() {
    _ = try? model.userRequestedMailRescan()
  }
}

private struct MailDefaultStatusBadge: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  let status: SchemeStatus

  var body: some View {
    let _ = localizationSelection
    PickViaStatusBadge(
      text: statusText,
      prefix: "MAILTO",
      systemImage: status == .isDefault ? "checkmark.circle.fill" : "exclamationmark.circle",
      tone: status == .isDefault ? .positive : .neutral
    )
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
      .labelsHidden()
      .textFieldStyle(.plain)
      .fontWeight(.medium)
      .accessibilityLabel(L10n.tr("Label"))
      Spacer(minLength: 8)
      if !row.isAvailable {
        PickViaStatusBadge(text: L10n.tr("Missing"), tone: .danger)
      }
      TargetPresentationButton(target: row.target)
    }
    .padding(.vertical, 2)
  }

  private var applicationIcon: some View {
    Image(nsImage: NSWorkspace.shared.icon(forFile: row.application.applicationURL.path)).resizable()
      .frame(width: 22, height: 22)
  }
}
