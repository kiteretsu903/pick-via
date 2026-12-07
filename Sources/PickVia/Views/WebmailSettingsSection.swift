import PickViaCore
import SwiftUI

struct WebmailSettingsSection: View {
  @Environment(AppModel.self) private var model
  @State private var couldNotSave = false

  var body: some View {
    Section(L10n.tr("Webmail")) {
      let availableIDs = Set(model.routingSnapshot(for: .mail).targets.map(\.id))
      ForEach(model.webmailDestinations) { destination in
        HStack(spacing: 10) {
          Toggle(isOn: Binding(
            get: { destination.isEnabled },
            set: { enabled in
              save { try model.setWebmailTargetEnabled(id: destination.id, enabled: enabled) }
            }
          )) {
            VStack(alignment: .leading, spacing: 2) {
              Text(L10n.tr(destination.provider.name))
                .fontWeight(.medium)
              Text(model.webmailBrowserLabel(for: destination.browserTargetID) ?? L10n.tr("Browser or profile unavailable"))
                .font(.caption)
                .foregroundStyle(.secondary)
              if destination.isEnabled && !availableIDs.contains(destination.id) {
                Text(L10n.tr("This target needs an available browser or profile."))
                  .font(.caption)
                  .foregroundStyle(.orange)
              }
            }
          }
          Spacer()
          Button(L10n.tr("Remove"), systemImage: "trash", role: .destructive) {
            save { try model.removeWebmailTarget(id: destination.id) }
          }
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
          .accessibilityLabel(L10n.tr("Remove {0}", L10n.tr(destination.provider.name)))
        }
        .padding(.vertical, 2)
      }
      if couldNotSave {
        Text(L10n.tr("Webmail settings could not be saved.")).foregroundStyle(.red)
      }
    }
  }

  private func save(_ operation: () throws -> Void) {
    do {
      try operation()
      couldNotSave = false
    } catch {
      couldNotSave = true
    }
  }
}

struct WebmailTargetEditor: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var provider: WebmailProvider = .gmail
  @State private var browserTargetID: RouteTarget.ID?
  @State private var couldNotSave = false

  var body: some View {
    let choices = browserChoices
    VStack(spacing: 0) {
      PickViaSheetHeader(title: L10n.tr("Open email links in webmail"))
      Form {
        Section {
          Picker(L10n.tr("Provider"), selection: $provider) {
            ForEach(WebmailProvider.allCases) { provider in
              Text(L10n.tr(provider.name)).tag(provider)
            }
          }
          Picker(L10n.tr("Browser or profile"), selection: $browserTargetID) {
            Text(L10n.tr("Choose a browser or profile")).tag(nil as RouteTarget.ID?)
            ForEach(choices) { target in
              Text(model.webmailBrowserLabel(for: target.id) ?? target.label).tag(Optional(target.id))
            }
          }
          if choices.isEmpty {
            Text(L10n.tr("Enable another browser or profile in Browsers to add this provider."))
              .foregroundStyle(.secondary)
          }
        }
        Section {
          Text(L10n.tr("Webmail opens a draft in the selected profile. Recipients and message text may appear in the browser’s history."))
            .font(.callout)
            .foregroundStyle(.secondary)
          if !provider.supportsCopies {
            Text(L10n.tr("Email links with Cc or Bcc need another mail target."))
              .font(.callout)
              .foregroundStyle(.secondary)
          }
          DisclosureGroup(L10n.tr("Preview a sample draft URL")) {
            if let url = sampleURL {
              Text(url.absoluteString)
                .font(.caption.monospaced())
                .textSelection(.enabled)
            }
          }
        }
        if couldNotSave {
          Section {
            Text(L10n.tr("Webmail settings could not be saved.")).foregroundStyle(.red)
          }
        }
      }
      .formStyle(.grouped)
      .pickViaSoftScrollEdge()

      PickViaSheetFooter {
        Spacer()
        Button(L10n.tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(L10n.tr("Add"), action: add)
          .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
          .keyboardShortcut(.defaultAction)
          .disabled(!choices.contains { $0.id == browserTargetID })
      }
    }
    .pickViaSettingsAppearance()
    .frame(width: 530, height: 400)
    .onChange(of: provider) { browserTargetID = nil }
  }

  private var browserChoices: [RouteTarget] {
    let alreadyAdded = Set(model.webmailDestinations.filter { $0.provider == provider }.map(\.browserTargetID))
    return model.webmailBrowserChoices(for: provider).filter { !alreadyAdded.contains($0.id) }
  }

  private var sampleURL: URL? {
    let sample = URL(string: "mailto:team%2Bexample@example.invalid?subject=Sample%20draft&body=Hello%21")!
    return try? provider.composeURL(for: sample)
  }

  private func add() {
    guard let browserTargetID else { return }
    do {
      try model.addWebmailTarget(provider: provider, browserTargetID: browserTargetID)
      dismiss()
    } catch {
      couldNotSave = true
    }
  }
}
