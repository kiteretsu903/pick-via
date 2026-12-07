import PickViaCore
import SwiftUI

public struct GeneralSettingsView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model
  @Environment(SettingsNavigation.self) private var navigation
  @Environment(\.openWindow) private var openWindow

  public init() {}

  public var body: some View {
    let _ = localizationSelection
    @Bindable var model = model
    let menuBar = navigation.menuBar
    Form {
      if !model.isOnboardingComplete {
        Section {
          HStack(spacing: 12) {
            Label(L10n.tr("Welcome to PickVia"), systemImage: "sparkles")
              .font(.subheadline.weight(.medium))
            Spacer()
            Button(L10n.tr("Continue Setup…")) { openWindow(id: "welcome") }
              .buttonStyle(.borderedProminent)
              .accessibilityIdentifier("continue-setup")
          }
        }
      }

      Section(L10n.tr("Default browser")) {
        LabeledContent("HTTP") {
          schemeStatusLabel(model.defaultStatus.http)
        }
        LabeledContent("HTTPS") {
          schemeStatusLabel(model.defaultStatus.https)
        }
        HStack(spacing: 10) {
          if model.defaultStatus.isDefaultBrowser {
            Button(L10n.tr("Make PickVia Default Again")) {
              Task { await model.requestDefaultBrowser() }
            }
            .buttonStyle(.bordered)
            .disabled(model.isRequestingDefault || !model.canRequestDefaultBrowser)
          } else {
            Button(L10n.tr("Make PickVia Default Again")) {
              Task { await model.requestDefaultBrowser() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isRequestingDefault || !model.canRequestDefaultBrowser)
          }
          Button(L10n.tr("Refresh Status")) {
            model.refreshDefaultStatus()
          }
          .buttonStyle(.bordered)
          Spacer(minLength: 0)
        }
      }

      Section {
        Picker(L10n.tr("Language"), selection: $model.languageSelection) {
          Text(L10n.tr("System Default")).tag(L10n.system)
          ForEach(L10n.languages) { language in
            Text(verbatim: language.name).tag(language.code)
          }
          if model.languageSelection != L10n.system && !L10n.languages.contains(where: { $0.code == model.languageSelection }) {
            Text(L10n.tr("Language code {0}", model.languageSelection)).tag(model.languageSelection)
          }
        }
        .accessibilityIdentifier("app-language-picker")

        Toggle(
          L10n.tr("Launch PickVia at login"),
          isOn: Binding(
            get: { model.loginItemStatus.isRegistered },
            set: { model.setLaunchAtLogin($0) }
          ))
          .disabled(model.loginItemStatus == .unavailable)
          .accessibilityIdentifier("login-item-setting")

        if model.loginItemStatus == .needsApproval {
          HStack(spacing: 10) {
            Text(L10n.tr("Waiting for approval in macOS Login Items."))
              .font(.callout)
              .foregroundStyle(.secondary)
              .accessibilityIdentifier("login-item-pending")
            Spacer()
            Button(L10n.tr("Open Login Items…")) { model.openLoginItems() }
              .buttonStyle(.bordered)
              .accessibilityIdentifier("login-item-system-settings")
          }
        } else if model.loginItemStatus == .unavailable {
          Text(L10n.tr("macOS can’t find this copy in Login Items."))
            .font(.callout)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("login-item-unavailable")
        }

        Toggle(L10n.tr("Show PickVia in the menu bar"), isOn: Binding(
          get: { menuBar.showsMenuBarItem }, set: { menuBar.setShown($0) }))
          .accessibilityIdentifier("menu-bar-visibility")
      } header: {
        Text(L10n.tr("General"))
      } footer: {
        if !menuBar.showsMenuBarItem {
          Text(L10n.tr("Open PickVia from Finder to get back to Settings."))
        }
      }

      Section(L10n.tr("Appearance & Chooser")) {
        if LiquidGlassAppearance.isSupported {
          Toggle(L10n.tr("Use Liquid Glass"), isOn: $model.usesLiquidGlass)
            .accessibilityIdentifier("liquid-glass-setting")
        }
        Picker(L10n.tr("Chooser size"), selection: $model.chooserDensity) {
          ForEach(ChooserDensity.allCases) { density in
            Text(density.title).tag(density)
          }
        }
        .pickerStyle(.segmented)
        Toggle(L10n.tr("Show URL in browser chooser"), isOn: $model.showsURLInChooser)
        Toggle(L10n.tr("Reduce picker animation"), isOn: $model.reducesPickerMotion)
      }

      Section {
        Toggle(
          L10n.tr("Automatically rescan and clean up missing profiles"),
          isOn: $model.autoRescanAndClean
        )
        .accessibilityIdentifier("auto-rescan-setting")
      } header: {
        Text(L10n.tr("Maintenance"))
      } footer: {
        Text(L10n.tr("Runs at startup and once a day for browsers and mail apps."))
      }

      if let errorMessage = model.errorMessage {
        Section {
          Label(L10n.tr(errorMessage), systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red)
        }
      }
    }
    .formStyle(.grouped)
    .pickViaSoftScrollEdge()
    .pickViaSettingsAppearance()
    .pickViaUnifiedToolbarPlaceholder()
    .onAppear { model.refreshLoginItemStatus() }
    .navigationTitle(L10n.tr("General"))
  }

  private func schemeStatusLabel(_ status: SchemeStatus) -> some View {
    HStack(spacing: 5) {
      Image(systemName: status == .isDefault ? "checkmark.circle.fill" : "exclamationmark.circle")
        .foregroundStyle(status == .isDefault ? .green : .secondary)
      Text(statusDescription(status))
        .foregroundStyle(status == .isDefault ? .primary : .secondary)
    }
  }

  private func statusDescription(_ status: SchemeStatus) -> String {
    switch status {
    case .isDefault: "PickVia"
    case .notDefault: L10n.tr("Another app")
    case .unknown: L10n.tr("Unknown")
    }
  }
}
