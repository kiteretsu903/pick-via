import PickViaCore
import SwiftUI

struct TargetPresentationButton: View {
  @Environment(AppModel.self) private var model
  @State private var showingEditor = false
  let target: RouteTarget

  var body: some View {
    Button { showingEditor = true } label: { Image(systemName: "keyboard") }
      .buttonStyle(.borderless)
      .accessibilityLabel(L10n.tr("Customize {0} in the picker", target.label))
      .accessibilityIdentifier("customize-picker-\(target.id)")
      .sheet(isPresented: $showingEditor) {
        TargetPresentationEditor(target: target,
          key: model.routingPolicySettings.policies.pickerKeys?.assignments(for: target.routeKind)[target.id] ?? "",
          name: model.routingPolicySettings.policies.pickerStyles?[target.id]?.name ?? "")
      }
  }
}

private struct TargetPresentationEditor: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let target: RouteTarget
  @State var key: String
  @State var name: String
  @State private var message: String?
  @State private var hasConflict = false

  var body: some View {
    VStack(spacing: 0) {
      PickViaSheetHeader(title: target.label)
      Form {
        Section {
          if target.routeKind == .file {
            TextField(L10n.tr("Picker name"), text: $name, prompt: Text(L10n.tr("Use app name")))
              .accessibilityIdentifier("picker-name")
          }
          TextField(L10n.tr("Picker key"), text: $key, prompt: Text("A–Z, 0–9"))
            .accessibilityIdentifier("picker-key")
        } footer: {
          Text(L10n.tr("Leave blank to use the automatic key."))
        }

        if message != nil || hasConflict {
          Section {
            if let message {
              Text(L10n.tr(message))
                .foregroundStyle(.red)
            }
            if hasConflict {
              Button(L10n.tr("Reassign Key")) { save(replacing: true) }
                .accessibilityIdentifier("reassign-picker-key")
            }
          }
        }
      }
      .formStyle(.grouped)
      .pickViaSoftScrollEdge()

      PickViaSheetFooter {
        Spacer()
        Button(L10n.tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(L10n.tr("Save")) { save() }
          .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
          .keyboardShortcut(.defaultAction)
          .accessibilityIdentifier("save-picker-customization")
      }
    }
    .pickViaSettingsAppearance()
    .frame(width: 400, height: target.routeKind == .file ? 280 : 240)
    .onChange(of: key) { message = nil; hasConflict = false }
  }

  private func save(replacing: Bool = false) {
    do {
      let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
      try model.savePickerCustomization(key: key,
        style: .init(name: target.routeKind == .file && !value.isEmpty ? value : nil),
        for: target, replacingExistingKey: replacing)
      dismiss()
    } catch PickerKeys.AssignmentError.invalidKey {
      message = "Enter one letter from A to Z or digit from 0 to 9."
    } catch PickerKeys.AssignmentError.alreadyAssigned {
      message = "This key is assigned to another target in this picker."
      hasConflict = true
    } catch RoutingPolicyError.invalidPickerStyle {
      message = "Use a single-line picker name of up to 80 characters."
    } catch { message = "The picker appearance and key could not be saved." }
  }
}
