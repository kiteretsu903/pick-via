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
    Form {
      if !model.isOnboardingComplete {
        Section {
          Button(L10n.tr("Continue Setup…")) { openWindow(id: "welcome") }
            .accessibilityIdentifier("continue-setup")
        }
      }
      Section(L10n.tr("Language")) {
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
      }
      Section(L10n.tr("Default browser")) {
        BrowserDefaultStatusRows(status: model.defaultStatus)
        Button(L10n.tr("Make PickVia Default Again")) {
          Task { await model.requestDefaultBrowser() }
        }
        .disabled(model.isRequestingDefault || !model.canRequestDefaultBrowser)
        Button(L10n.tr("Refresh Status")) {
          model.refreshDefaultStatus()
        }
      }

      Section(L10n.tr("Menu Bar")) {
        let menuBar = navigation.menuBar
        Toggle(L10n.tr("Show PickVia in the menu bar"), isOn: Binding(
          get: { menuBar.showsMenuBarItem }, set: { menuBar.setShown($0) }))
          .accessibilityIdentifier("menu-bar-visibility")
        if !menuBar.showsMenuBarItem {
          Text(L10n.tr("Open PickVia from Finder to get back to Settings."))
            .foregroundStyle(.secondary)
        }
      }

      Section(L10n.tr("Behavior")) {
        if LiquidGlassAppearance.isSupported {
          Toggle(L10n.tr("Use Liquid Glass"), isOn: $model.usesLiquidGlass)
            .accessibilityIdentifier("liquid-glass-setting")
        }
        Toggle(
          L10n.tr("Launch PickVia at login"),
          isOn: Binding(
            get: { model.loginItemStatus.isRegistered },
            set: { model.setLaunchAtLogin($0) }
          ))
          .disabled(model.loginItemStatus == .unavailable)
          .accessibilityIdentifier("login-item-setting")
        if model.loginItemStatus == .needsApproval {
          Text(L10n.tr("Waiting for approval in macOS Login Items."))
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("login-item-pending")
          Button(L10n.tr("Open Login Items…")) { model.openLoginItems() }
            .accessibilityIdentifier("login-item-system-settings")
        } else if model.loginItemStatus == .unavailable {
          Text(L10n.tr("macOS can’t find this copy in Login Items."))
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("login-item-unavailable")
        }
        Toggle(L10n.tr("Show URL in browser chooser"), isOn: $model.showsURLInChooser)
        Picker(L10n.tr("Chooser size"), selection: $model.chooserDensity) {
          ForEach(ChooserDensity.allCases) { density in
            Text(density.title).tag(density)
          }
        }
        .pickerStyle(.segmented)
        Toggle(L10n.tr("Reduce picker animation"), isOn: $model.reducesPickerMotion)
        Toggle(
          L10n.tr("Automatically rescan and clean up missing profiles"),
          isOn: $model.autoRescanAndClean
        )
        .accessibilityIdentifier("auto-rescan-setting")
        Text(L10n.tr("Runs at startup and once a day for browsers and mail apps."))
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      if let errorMessage = model.errorMessage {
        Section {
          Label(L10n.tr(errorMessage), systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red)
        }
      }
    }
    .formStyle(.grouped)
    .pickViaSettingsAppearance()
    .onAppear { model.refreshLoginItemStatus() }
    .navigationTitle(L10n.tr("General"))
  }
}
