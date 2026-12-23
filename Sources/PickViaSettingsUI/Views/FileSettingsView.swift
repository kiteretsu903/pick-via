import AppKit
import PickViaCore
import PickViaRuntime
import SwiftUI
import UniformTypeIdentifiers

struct FileSettingsView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model
  @Environment(SettingsNavigation.self) private var navigation
  @State private var addingType = false
  @State private var handlerPendingRemoval: FileHandler?
  @State private var removalDefaultStatus: FileDefaultStatus = .unknown
  @State private var removalSiblingNames: [String] = []
  @State private var removalErrorMessage: String?
  @State private var failedDefaultMatchesNotice: [FileMatch] = []
  @State private var failedDefaultNoticeFromAdd = false
  @State private var batchSaveErrorMessage: String?
  @State private var defaultStatusByHandlerID: [FileHandler.ID: FileDefaultStatus] = [:]

  private var settings: RoutingPolicySettings { model.routingPolicySettings }

  private var selectedHandler: FileHandler? {
    guard let selectedID = navigation.selectedFileHandler else { return nil }
    return settings.fileHandlers.first { $0.id == selectedID }
  }

  private var nonDefaultHandlers: [FileHandler] {
    settings.fileHandlers.filter { defaultStatus(for: $0) != .isPickVia }
  }

  var body: some View {
    let _ = localizationSelection
    @Bindable var navigation = navigation
    let nonDefaultCount = nonDefaultHandlers.count
    HStack(spacing: 0) {
      VStack(spacing: 0) {
        if nonDefaultCount > 0 {
          HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
              .font(.caption)
              .foregroundStyle(.orange)
            Text(
              nonDefaultCount == 1
                ? L10n.tr("1 not default")
                : L10n.tr("{0} not default", String(nonDefaultCount))
            )
            .font(.caption)
            .fontWeight(.medium)
            .lineLimit(1)
            Spacer(minLength: 4)
            if settings.isUpdatingFileDefault {
              ProgressView()
                .controlSize(.small)
            }
            Button(L10n.tr("Set All")) {
              Task { await setAllAsDefault() }
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
            .disabled(settings.isUpdatingFileDefault)
            .accessibilityIdentifier("files-set-all-default")
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(Color.orange.opacity(0.12))

          Divider()
        }

        List(settings.fileHandlers, selection: $navigation.selectedFileHandler) { handler in
          let status = defaultStatus(for: handler)
          let isSelected = navigation.selectedFileHandler == handler.id
          HStack(spacing: 10) {
            Image(systemName: iconName(for: handler))
              .font(.title3)
              .foregroundStyle(.secondary)
              .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
              Text(handler.name)
                .fontWeight(.medium)
                .lineLimit(1)
              let matchSummary = handler.matches.map(\.title).joined(separator: " · ")
              if matchSummary != handler.name {
                Text(matchSummary)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              Text(summaryAction(for: handler))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            if status != .isPickVia {
              let tooltip = notDefaultTooltip(for: handler, status: status)
              Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(isSelected ? Color.white.opacity(0.95) : .orange)
                .help(tooltip)
                .accessibilityLabel(tooltip)
                .accessibilityIdentifier("file-type-warning-\(handler.id)")
            }
          }
          .padding(.vertical, 3)
          .contentShape(Rectangle())
          .tag(handler.id)
          .contextMenu {
            Button(L10n.tr("Remove…"), role: .destructive) {
              beginRemoval(of: handler)
            }
          }
        }
        .pickViaSoftScrollEdge()
        .onDeleteCommand {
          if let selected = selectedHandler {
            beginRemoval(of: selected)
          }
        }

        Divider()

        HStack(spacing: 0) {
          Button {
            addingType = true
          } label: {
            Image(systemName: "plus")
              .frame(width: 28, height: 24)
              .contentShape(Rectangle())
          }
          .buttonStyle(.borderless)
          .help(L10n.tr("Add File Type…"))
          .accessibilityLabel(L10n.tr("Add File Type…"))
          .accessibilityIdentifier("files-add-type")

          Divider()
            .frame(height: 14)

          Button {
            if let selected = selectedHandler {
              beginRemoval(of: selected)
            }
          } label: {
            Image(systemName: "minus")
              .frame(width: 28, height: 24)
              .contentShape(Rectangle())
          }
          .buttonStyle(.borderless)
          .disabled(selectedHandler == nil)
          .help(L10n.tr("Remove File Type…"))
          .accessibilityLabel(L10n.tr("Remove File Type…"))
          .accessibilityIdentifier("files-remove-type")

          Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .frame(height: 28)
      }
      .frame(width: 210)

      Divider()

      VStack(spacing: 0) {
        if !failedDefaultMatchesNotice.isEmpty || batchSaveErrorMessage != nil {
          HStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
              .foregroundStyle(.orange)
            Text(noticeBannerMessage)
              .font(.callout)
            Spacer(minLength: 8)
            Button {
              failedDefaultMatchesNotice = []
              batchSaveErrorMessage = nil
            } label: {
              Image(systemName: "xmark")
                .font(.caption)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L10n.tr("Close"))
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 8)
          .background(Color.orange.opacity(0.12))
          Divider()
        }

        if let handler = selectedHandler {
          FileHandlerSettings(handler: handler).id(handler.id)
        } else if settings.fileHandlers.isEmpty {
          ContentUnavailableView(
            L10n.tr("No File Types"),
            systemImage: "doc.on.doc",
            description: Text(L10n.tr("Click + to add a file extension."))
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ContentUnavailableView(L10n.tr("Choose a file type"), systemImage: "doc.on.doc")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
    }
    .pickViaSettingsAppearance()
    .pickViaUnifiedToolbarPlaceholder()
    .onAppear {
      selectFirstHandlerIfNeeded()
      refreshDefaultStatuses()
    }
    .onChange(of: settings.fileHandlers) { _, _ in
      selectFirstHandlerIfNeeded()
      refreshDefaultStatuses()
      pruneFailedDefaultNotice()
    }
    .onChange(of: settings.fileDefaultStatusRevision) { _, _ in
      refreshDefaultStatuses()
      pruneFailedDefaultNotice()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      refreshDefaultStatuses()
      pruneFailedDefaultNotice()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
      refreshDefaultStatuses()
      pruneFailedDefaultNotice()
    }
    .navigationTitle(L10n.tr("Files"))
    .sheet(isPresented: $addingType) {
      AddFileTypeView { result in
        failedDefaultMatchesNotice = result.failedDefaultMatches
        failedDefaultNoticeFromAdd = true
        batchSaveErrorMessage = nil
        let failedSet = Set(result.failedDefaultMatches)
        let preferredHandler =
          result.addedHandlers.first { handler in
            handler.matches.contains { failedSet.contains($0) }
          } ?? result.addedHandlers.first
        if let preferredHandler {
          navigation.selectedFileHandler = preferredHandler.id
        }
      }
    }
    .alert(
      handlerPendingRemoval.map { L10n.tr("Remove {0}?", $0.name) } ?? "",
      isPresented: Binding(
        get: { handlerPendingRemoval != nil },
        set: { if !$0 { handlerPendingRemoval = nil } }
      ),
      presenting: handlerPendingRemoval
    ) { handler in
      if removalDefaultStatus == .isPickVia,
        let previous = handler.previousDefaultApplication,
        settings.resolvedApplicationURL(for: previous) != nil
      {
        Button(L10n.tr("Remove and Restore {0}", previous.displayName), role: .destructive) {
          performRemoval(handler, restorePreviousDefault: true)
        }
        Button(L10n.tr("Remove Only")) {
          performRemoval(handler, restorePreviousDefault: false)
        }
        Button(L10n.tr("Cancel"), role: .cancel) {}
      } else {
        Button(L10n.tr("Remove"), role: .destructive) {
          performRemoval(handler, restorePreviousDefault: false)
        }
        Button(L10n.tr("Cancel"), role: .cancel) {}
      }
    } message: { handler in
      if removalDefaultStatus == .isPickVia,
        let previous = handler.previousDefaultApplication,
        settings.resolvedApplicationURL(for: previous) != nil
      {
        if !removalSiblingNames.isEmpty {
          Text(
            L10n.tr(
              "PickVia is currently the default app for {0}, which shares a macOS file type with {2}. Restoring {1} as the system default will also affect {2}.",
              handler.name,
              previous.displayName,
              removalSiblingNames.joined(separator: ", ")
            )
          )
        } else {
          Text(
            L10n.tr(
              "PickVia is currently the default app for {0}. You can restore {1} as the system default before removing this file type.",
              handler.name,
              previous.displayName
            )
          )
        }
      } else if removalDefaultStatus == .isPickVia {
        if !removalSiblingNames.isEmpty {
          Text(
            L10n.tr(
              "PickVia is still the system default app for {0}, which shares a macOS file type with {1}. To change it later, use Get Info → Open With → Change All in Finder.",
              handler.name,
              removalSiblingNames.joined(separator: ", ")
            )
          )
        } else {
          Text(
            L10n.tr(
              "PickVia is still the system default app for {0}. To change it later, use Get Info → Open With → Change All in Finder.",
              handler.name
            )
          )
        }
      } else {
        Text(L10n.tr("This removes PickVia’s routing rule for {0}.", handler.name))
      }
    }
    .alert(
      L10n.tr("Unable to Remove File Type"),
      isPresented: Binding(
        get: { removalErrorMessage != nil },
        set: { if !$0 { removalErrorMessage = nil } }
      )
    ) {
      Button(L10n.tr("OK"), role: .cancel) {}
    } message: {
      Text(removalErrorMessage ?? "")
    }
  }

  private var noticeBannerMessage: String {
    if let batchSaveErrorMessage {
      return batchSaveErrorMessage
    }
    let formattedMatches = failedDefaultMatchesNotice.map(\.title).joined(separator: ", ")
    if failedDefaultNoticeFromAdd {
      return L10n.tr("Added, but could not set PickVia as the default app for {0}.", formattedMatches)
    }
    return L10n.tr("Could not set PickVia as the default app for {0}.", formattedMatches)
  }

  private func defaultStatus(for handler: FileHandler) -> FileDefaultStatus {
    if let cached = defaultStatusByHandlerID[handler.id] {
      return cached
    }
    guard let match = handler.matches.first else { return .unknown }
    return settings.fileDefaultHandler.status(for: match)
  }

  private func refreshDefaultStatuses() {
    var statuses: [FileHandler.ID: FileDefaultStatus] = [:]
    statuses.reserveCapacity(settings.fileHandlers.count)
    for handler in settings.fileHandlers {
      if let match = handler.matches.first {
        statuses[handler.id] = settings.fileDefaultHandler.status(for: match)
      } else {
        statuses[handler.id] = .unknown
      }
    }
    defaultStatusByHandlerID = statuses
  }

  private func notDefaultTooltip(for handler: FileHandler, status: FileDefaultStatus) -> String {
    let matchTitle = handler.matches.map(\.title).joined(separator: " · ")
    let displayTitle = matchTitle.isEmpty ? handler.name : matchTitle
    switch status {
    case .otherApp(let current):
      return L10n.tr("PickVia is not the default app for {0} (currently {1})", displayTitle, current.displayName)
    case .isPickVia, .unknown:
      return L10n.tr("PickVia is not the default app for {0}", displayTitle)
    }
  }

  private func setAllAsDefault() async {
    failedDefaultMatchesNotice = []
    failedDefaultNoticeFromAdd = false
    batchSaveErrorMessage = nil
    defer {
      refreshDefaultStatuses()
      pruneFailedDefaultNotice()
    }
    do {
      let failed = try await settings.setPickViaAsDefaultForAllNonDefaultHandlers()
      failedDefaultMatchesNotice = failed
      failedDefaultNoticeFromAdd = false
      if let firstFailed = failed.first,
        let failedHandler = settings.fileHandlers.first(where: { $0.matches.contains(firstFailed) })
      {
        navigation.selectedFileHandler = failedHandler.id
      }
    } catch {
      batchSaveErrorMessage = L10n.tr("File routing settings could not be saved.")
    }
  }

  private func beginRemoval(of handler: FileHandler) {
    if let match = handler.matches.first {
      removalDefaultStatus = settings.fileDefaultHandler.status(for: match)
    } else {
      removalDefaultStatus = .unknown
    }
    removalSiblingNames = settings.siblingFileHandlers(sharingContentTypeWith: handler).map(\.name)
    handlerPendingRemoval = handler
  }

  private func pruneFailedDefaultNotice() {
    guard !failedDefaultMatchesNotice.isEmpty else { return }
    let configured = Set(settings.fileHandlers.flatMap(\.matches))
    failedDefaultMatchesNotice.removeAll { match in
      !configured.contains(match) || settings.fileDefaultHandler.status(for: match) == .isPickVia
    }
  }

  private func performRemoval(_ handler: FileHandler, restorePreviousDefault: Bool) {
    Task { @MainActor in
      do {
        try await settings.removeFileHandler(id: handler.id, restorePreviousDefault: restorePreviousDefault)
      } catch {
        if restorePreviousDefault, let previous = handler.previousDefaultApplication {
          removalErrorMessage = L10n.tr(
            "Could not restore {0} as the system default app. Use Get Info → Open With → Change All in Finder.",
            previous.displayName
          )
        } else {
          removalErrorMessage = L10n.tr("File routing settings could not be saved.")
        }
      }
    }
  }

  private func selectFirstHandlerIfNeeded() {
    let handlers = settings.fileHandlers
    if let selected = navigation.selectedFileHandler,
      handlers.contains(where: { $0.id == selected })
    {
      return
    }
    navigation.selectedFileHandler = handlers.first?.id
  }

  private func iconName(for handler: FileHandler) -> String {
    guard let first = handler.matches.first else { return "doc" }
    if let category = FileTypeCategory.category(for: first) {
      return category.systemImage
    }
    return "doc"
  }

  private func summaryAction(for handler: FileHandler) -> String {
    guard case .open(let targetID) = handler.policy.usualAction else {
      return L10n.tr("Ask every time")
    }
    let apps = settings.fileCatalog.applications(
      matches: handler.matches, sample: nil,
      choices: handler.applications, pickerOrder: handler.pickerOrder
    )
    if let app = apps.first(where: { FileCatalog.targetID(handlerID: handler.id, appID: $0.id) == targetID }) {
      return app.displayName
    }
    return L10n.tr("Selected app unavailable")
  }
}

private struct AddFileTypeView: View {
  private enum Mode: Hashable {
    case quickPick
    case custom
  }

  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var mode: Mode = .quickPick
  @State private var extensionInput = ""
  @State private var selectedCategory: FileTypeCategory = .documents
  @State private var selectedCategoryMatches: Set<FileMatch> = []
  @State private var setAsSystemDefault = true
  @State private var isAdding = false
  @State private var saveFailed = false
  @FocusState private var isExtensionInputFocused: Bool
  let didSave: (AddFileHandlersResult) -> Void

  private var settings: RoutingPolicySettings { model.routingPolicySettings }

  private var existingMatches: Set<FileMatch> {
    Set(settings.fileHandlers.flatMap(\.matches))
  }

  private var parsedInput: FileMatch.ExtensionParseResult {
    FileMatch.parseExtensionInput(extensionInput)
  }

  private var alreadyConfiguredFromInput: [FileMatch] {
    parsedInput.matches.filter { existingMatches.contains($0) }
  }

  private var orderedNewMatches: [FileMatch] {
    var result: [FileMatch] = []
    var seen: Set<FileMatch> = []
    switch mode {
    case .custom:
      for match in parsedInput.matches where !existingMatches.contains(match) {
        if seen.insert(match).inserted { result.append(match) }
      }
    case .quickPick:
      for category in FileTypeCategory.allCases {
        for match in category.matches where selectedCategoryMatches.contains(match) && !existingMatches.contains(match) {
          if seen.insert(match).inserted { result.append(match) }
        }
      }
    }
    return result
  }

  private var hasInvalidInput: Bool {
    mode == .custom && !parsedInput.invalidTokens.isEmpty
  }

  var body: some View {
    let _ = localizationSelection
    VStack(spacing: 0) {
      PickViaSheetHeader(title: L10n.tr("Add File Type"))
      Picker(L10n.tr("Add File Type"), selection: $mode) {
        Text(L10n.tr("Quick Pick")).tag(Mode.quickPick)
        Text(L10n.tr("Custom")).tag(Mode.custom)
      }
      .labelsHidden()
      .pickerStyle(.segmented)
      .accessibilityIdentifier("add-file-type-mode")
      .padding(.horizontal, 20)
      .padding(.bottom, 6)

      Form {
        switch mode {
        case .quickPick:
          Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 6)], spacing: 6) {
              ForEach(FileTypeCategory.allCases) { category in
                let isSelected = selectedCategory == category
                Button {
                  selectedCategory = category
                } label: {
                  HStack(spacing: 5) {
                    Image(systemName: category.systemImage)
                      .font(.caption)
                    Text(L10n.tr(category.titleKey))
                      .font(.callout)
                      .lineLimit(1)
                  }
                  .frame(maxWidth: .infinity)
                  .padding(.vertical, 5)
                  .padding(.horizontal, 8)
                  .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                      .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08))
                  )
                  .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                      .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1)
                  )
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? Color.accentColor : .primary)
              }
            }
            .padding(.vertical, 2)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 6)], spacing: 6) {
              ForEach(selectedCategory.matches) { match in
                let isConfigured = existingMatches.contains(match)
                let isSelected = selectedCategoryMatches.contains(match)
                Button {
                  toggleCategoryMatch(match)
                } label: {
                  HStack(spacing: 4) {
                    if isConfigured {
                      Image(systemName: "checkmark")
                        .font(.caption2)
                    } else if isSelected {
                      Image(systemName: "checkmark.circle.fill")
                        .font(.caption2)
                    }
                    Text(match.title)
                      .font(.callout.monospaced())
                      .lineLimit(1)
                  }
                  .frame(maxWidth: .infinity)
                  .padding(.vertical, 5)
                  .padding(.horizontal, 6)
                  .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                      .fill(
                        isConfigured
                          ? Color.secondary.opacity(0.08)
                          : (isSelected ? Color.accentColor : Color.secondary.opacity(0.12))
                      )
                  )
                  .foregroundStyle(
                    isConfigured
                      ? Color.secondary
                      : (isSelected ? Color.white : Color.primary)
                  )
                }
                .buttonStyle(.plain)
                .disabled(isConfigured)
                .help(isConfigured ? L10n.tr("{0} (already added)", match.title) : match.title)
                .accessibilityLabel(isConfigured ? L10n.tr("{0} (already added)", match.title) : match.title)
              }
            }
            .padding(.vertical, 4)

            if !orderedNewMatches.isEmpty {
              Text(L10n.tr("Selected: {0}", orderedNewMatches.map(\.title).joined(separator: ", ")))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }

        case .custom:
          Section {
            TextField(L10n.tr("Extensions"), text: $extensionInput, prompt: Text("pdf, md, txt"))
              .focused($isExtensionInputFocused)
              .accessibilityIdentifier("add-file-type-extension-input")
            if !parsedInput.invalidTokens.isEmpty {
              Text(L10n.tr("Invalid extension: {0}", parsedInput.invalidTokens.joined(separator: ", ")))
                .font(.caption)
                .foregroundStyle(.red)
            }
            if !alreadyConfiguredFromInput.isEmpty {
              Text(L10n.tr("Already configured: {0}", alreadyConfiguredFromInput.map(\.title).joined(separator: ", ")))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
        }

        Section {
          Toggle(L10n.tr("Set PickVia as the default app for added file types"), isOn: $setAsSystemDefault)
            .accessibilityIdentifier("add-file-type-set-default")
        }

        if saveFailed {
          Section {
            Text(L10n.tr("This file type is already configured or could not be saved."))
              .foregroundStyle(.red)
          }
        }
      }
      .formStyle(.grouped)
      .pickViaSoftScrollEdge()

      PickViaSheetFooter {
        if isAdding {
          ProgressView().controlSize(.small)
        }
        Spacer()
        Button(L10n.tr("Cancel")) { dismiss() }
          .keyboardShortcut(.cancelAction)
          .disabled(isAdding)
        Button(L10n.tr("Add")) {
          Task { await add() }
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        .disabled(orderedNewMatches.isEmpty || hasInvalidInput || isAdding)
        .accessibilityIdentifier("add-file-type-confirm")
      }
    }
    .onChange(of: mode) { _, newMode in
      saveFailed = false
      isExtensionInputFocused = newMode == .custom
    }
    .pickViaSettingsAppearance()
    .frame(width: 500, height: 420)
  }

  private func toggleCategoryMatch(_ match: FileMatch) {
    if selectedCategoryMatches.contains(match) {
      selectedCategoryMatches.remove(match)
    } else {
      selectedCategoryMatches.insert(match)
    }
  }

  private func add() async {
    let matches = orderedNewMatches
    guard !matches.isEmpty else { return }
    isAdding = true
    saveFailed = false
    defer { isAdding = false }
    do {
      let result = try await settings.addFileHandlers(
        for: matches,
        setPickViaAsDefault: setAsSystemDefault
      )
      didSave(result)
      dismiss()
    } catch {
      saveFailed = true
    }
  }
}

private struct FileHandlerSettings: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model
  let handler: FileHandler
  @State private var pickingApp = false
  @State private var replacingAppID: String?
  @State private var saveFailed = false
  @State private var applicationFailed = false
  @State private var defaultStatus: FileDefaultStatus = .unknown
  @State private var isUpdatingDefault = false
  @State private var defaultActionError: String?
  @State private var otherAppsExpanded = false
  @State private var hasInitializedDisclosure = false

  private var settings: RoutingPolicySettings { model.routingPolicySettings }

  private var primaryMatch: FileMatch? { handler.matches.first }
  private var matchTitle: String { handler.matches.map(\.title).joined(separator: " · ") }

  private var apps: [RoutedApplication] {
    settings.fileCatalog.applications(
      matches: handler.matches, sample: nil,
      choices: handler.applications, pickerOrder: handler.pickerOrder
    )
  }

  private var enabledApps: [RoutedApplication] {
    apps.filter { choice(for: $0).isIncluded }
  }

  private var otherApps: [RoutedApplication] {
    apps.filter { !choice(for: $0).isIncluded }
  }

  private var defaultTarget: String {
    if case .open(let id) = handler.policy.usualAction { return id }
    return ""
  }

  private var pickerModifiersBinding: Binding<Set<RoutingModifier>> {
    Binding(
      get: { handler.policy.pickerModifiers ?? [] },
      set: { modifiers in
        update { current in
          current.policy.pickerModifiers = modifiers.isEmpty ? nil : modifiers
        }
      }
    )
  }

  var body: some View {
    let _ = localizationSelection
    Form {
      systemDefaultSection

      Section(matchTitle) {
        Picker(L10n.tr("When opening a file"), selection: Binding(get: { defaultTarget }, set: setDefault)) {
          Text(L10n.tr("Ask every time")).tag("")
          ForEach(enabledApps) { app in
            Text(app.displayName).tag(FileCatalog.targetID(handlerID: handler.id, appID: app.id))
          }
          if !defaultTarget.isEmpty,
            !enabledApps.contains(where: { FileCatalog.targetID(handlerID: handler.id, appID: $0.id) == defaultTarget })
          {
            Text(L10n.tr("Selected app unavailable")).tag(defaultTarget)
          }
        }

        if !defaultTarget.isEmpty {
          VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr("Hold modifier keys to show picker instead"))
            RoutingModifierPicker(keys: pickerModifiersBinding)
            Text(
              L10n.tr(
                "Leave all unselected to disable. Some Finder shortcuts (such as Option-double-click) also trigger Finder actions."
              )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
          .padding(.vertical, 2)
        }
      }

      Section {
        if enabledApps.isEmpty {
          Text(L10n.tr("No apps selected. Enable compatible apps below or add an application."))
            .foregroundStyle(.secondary)
        } else {
          ForEach(Array(enabledApps.enumerated()), id: \.element.id) { index, app in
            let currentChoice = choice(for: app)
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.applicationURL.path))
                  .resizable()
                  .frame(width: 20, height: 20)
                Toggle(
                  app.displayName,
                  isOn: Binding(
                    get: { currentChoice.isIncluded },
                    set: { include in
                      setChoice(
                        FileApplicationChoice(
                          bundleIdentifier: app.id,
                          applicationPath: currentChoice.applicationPath,
                          isIncluded: include
                        )
                      )
                    }
                  )
                )
                Spacer()
                TargetPresentationButton(target: FileCatalog.target(for: app, in: handler.id, choice: currentChoice))
                PickerApplicationOrderButtons(
                  app: app,
                  canMoveEarlier: index > 0,
                  canMoveLater: index < enabledApps.count - 1
                ) { direction in
                  update { current in
                    if let updated = PickerApplicationOrder.moving(
                      app.id, direction, among: enabledApps, savedOrder: current.pickerOrder
                    ) {
                      current.pickerOrder = updated
                    }
                  }
                }
              }
              if currentChoice.applicationPath != nil {
                HStack {
                  Text(app.applicationURL.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                  Spacer()
                  Button(L10n.tr("Choose Location…")) {
                    replacingAppID = app.id
                    pickingApp = true
                  }
                  .controlSize(.small)
                }
                .padding(.leading, 30)
              }
            }
            .padding(.vertical, 2)
          }
        }

        let visible = Set(apps.map(\.id))
        ForEach(handler.applications.filter { $0.isIncluded && !visible.contains($0.id) }) { missing in
          HStack {
            Text(missing.id).foregroundStyle(.secondary)
            Spacer()
            Button(L10n.tr("Choose Location…")) {
              replacingAppID = missing.id
              pickingApp = true
            }
            .controlSize(.small)
            Button(role: .destructive) {
              setChoice(
                FileApplicationChoice(
                  bundleIdentifier: missing.id,
                  applicationPath: missing.applicationPath,
                  isIncluded: false
                )
              )
            } label: {
              Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
          }
        }

        if handler.pickerOrder != nil {
          Button(L10n.tr("Reset App Order")) {
            update { $0.pickerOrder = nil }
          }
        }
      } header: {
        HStack(spacing: 6) {
          Text(L10n.tr("Shown in Picker"))
          Spacer()
          if !apps.isEmpty {
            Button(L10n.tr("Enable All")) { enableAllApps() }
              .buttonStyle(.borderless)
              .font(.caption)
              .disabled(otherApps.isEmpty)
              .accessibilityIdentifier("files-enable-all-apps")
            Text("·")
              .font(.caption)
              .foregroundStyle(.tertiary)
            Button(L10n.tr("Disable All")) { disableAllApps() }
              .buttonStyle(.borderless)
              .font(.caption)
              .disabled(enabledApps.isEmpty)
              .accessibilityIdentifier("files-disable-all-apps")
          }
        }
      }

      Section {
        let visible = Set(apps.map(\.id))
        let missingDisabled = handler.applications.filter { !$0.isIncluded && !visible.contains($0.id) }
        let otherCount = otherApps.count + missingDisabled.count

        if otherCount > 0 {
          DisclosureGroup(isExpanded: $otherAppsExpanded) {
            ForEach(otherApps) { app in
              let currentChoice = choice(for: app)
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                  Image(nsImage: NSWorkspace.shared.icon(forFile: app.applicationURL.path))
                    .resizable()
                    .frame(width: 20, height: 20)
                  Toggle(
                    app.displayName,
                    isOn: Binding(
                      get: { currentChoice.isIncluded },
                      set: { include in
                        setChoice(
                          FileApplicationChoice(
                            bundleIdentifier: app.id,
                            applicationPath: currentChoice.applicationPath,
                            isIncluded: include
                          )
                        )
                      }
                    )
                  )
                  Spacer()
                }
                if currentChoice.applicationPath != nil {
                  HStack {
                    Text(app.applicationURL.path)
                      .font(.caption)
                      .foregroundStyle(.secondary)
                      .lineLimit(1)
                      .truncationMode(.middle)
                    Spacer()
                    Button(L10n.tr("Choose Location…")) {
                      replacingAppID = app.id
                      pickingApp = true
                    }
                    .controlSize(.small)
                  }
                  .padding(.leading, 30)
                }
              }
              .padding(.vertical, 2)
            }

            ForEach(missingDisabled) { missing in
              HStack {
                Text(missing.id).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.tr("Choose Location…")) {
                  replacingAppID = missing.id
                  pickingApp = true
                }
                .controlSize(.small)
              }
            }
          } label: {
            Text(L10n.tr("Other Compatible Apps ({0})", String(otherCount)))
          }
        } else {
          Text(L10n.tr("Other Compatible Apps"))
            .foregroundStyle(.secondary)
        }

        Button(L10n.tr("Add Application…")) {
          replacingAppID = nil
          pickingApp = true
        }

        if applicationFailed {
          Text(L10n.tr("Choose an available application.")).foregroundStyle(.red)
        }
      }

      if saveFailed {
        Section {
          Text(L10n.tr("File routing settings could not be saved.")).foregroundStyle(.red)
        }
      }
    }
    .formStyle(.grouped)
    .pickViaSoftScrollEdge()
    .onAppear {
      refreshDefaultStatus()
      if !hasInitializedDisclosure {
        otherAppsExpanded = enabledApps.count < 2
        hasInitializedDisclosure = true
      }
    }
    .onChange(of: settings.fileDefaultStatusRevision) { _, _ in
      refreshDefaultStatus()
    }
    .onChange(of: handler.previousDefaultApplication) { _, _ in
      refreshDefaultStatus()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      refreshDefaultStatus()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
      refreshDefaultStatus()
    }
    .fileImporter(isPresented: $pickingApp, allowedContentTypes: [.applicationBundle]) { result in
      guard case .success(let url) = result else { return }
      guard let app = settings.fileCatalog.application(at: url), replacingAppID == nil || replacingAppID == app.id else {
        applicationFailed = true
        return
      }
      let previous = handler.applications.first { $0.id == app.id }
      setChoice(
        FileApplicationChoice(
          bundleIdentifier: app.id,
          applicationPath: app.applicationURL.path,
          isIncluded: replacingAppID == nil ? true : (previous?.isIncluded ?? true)
        )
      )
      applicationFailed = false
    }
  }

  @ViewBuilder
  private var systemDefaultSection: some View {
    Section(L10n.tr("System Default")) {
      VStack(alignment: .leading, spacing: 10) {
        if defaultStatus == .isPickVia {
          HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
              .foregroundStyle(.green)
            Text(L10n.tr("PickVia is the default app for {0}", matchTitle))
              .fontWeight(.medium)
          }

          let updatingDefault = isUpdatingDefault || settings.isUpdatingFileDefault
          HStack(spacing: 8) {
            if let previous = handler.previousDefaultApplication,
              settings.resolvedApplicationURL(for: previous) != nil
            {
              Button(L10n.tr("Restore {0}", previous.displayName)) {
                Task { await restorePreviousDefault() }
              }
              .buttonStyle(.bordered)
              .disabled(updatingDefault)
            }

            if !apps.isEmpty {
              Menu(L10n.tr("Change Default…")) {
                ForEach(apps) { app in
                  Button(app.displayName) {
                    Task { await switchSystemDefault(to: app) }
                  }
                }
              }
              .menuStyle(.borderedButton)
              .fixedSize()
              .disabled(updatingDefault)
            }

            if updatingDefault {
              ProgressView().controlSize(.small)
            }
          }
        } else {
          let updatingDefault = isUpdatingDefault || settings.isUpdatingFileDefault
          HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
              .foregroundStyle(.orange)
            Text(notDefaultMessage)
              .fontWeight(.medium)
          }

          HStack(spacing: 8) {
            Button(L10n.tr("Set PickVia as Default")) {
              Task { await setPickViaAsDefault() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(updatingDefault || primaryMatch?.contentType == nil)

            if updatingDefault {
              ProgressView().controlSize(.small)
            }
          }
        }

        if let defaultActionError {
          Label(defaultActionError, systemImage: "exclamationmark.circle")
            .font(.caption)
            .foregroundStyle(.red)
        } else if primaryMatch?.contentType == nil {
          Text(
            L10n.tr(
              "Could not change the system default app automatically. Use Get Info → Open With → Change All in Finder."
            )
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }
      }
      .padding(.vertical, 2)
    }
  }

  private var notDefaultMessage: String {
    switch defaultStatus {
    case .otherApp(let current):
      return L10n.tr("PickVia is not the default app for {0} (currently {1})", matchTitle, current.displayName)
    case .isPickVia, .unknown:
      return L10n.tr("PickVia is not the default app for {0}", matchTitle)
    }
  }

  private func refreshDefaultStatus() {
    guard let match = primaryMatch else {
      defaultStatus = .unknown
      return
    }
    defaultStatus = settings.fileDefaultHandler.status(for: match)
  }

  private func setPickViaAsDefault() async {
    isUpdatingDefault = true
    defaultActionError = nil
    defer {
      isUpdatingDefault = false
      refreshDefaultStatus()
    }
    do {
      try await settings.setPickViaAsDefault(for: handler.id)
    } catch {
      defaultActionError = L10n.tr(
        "Could not change the system default app automatically. Use Get Info → Open With → Change All in Finder."
      )
    }
  }

  private func restorePreviousDefault() async {
    isUpdatingDefault = true
    defaultActionError = nil
    defer {
      isUpdatingDefault = false
      refreshDefaultStatus()
    }
    do {
      try await settings.restorePreviousDefault(for: handler.id)
    } catch {
      defaultActionError = L10n.tr(
        "Could not change the system default app automatically. Use Get Info → Open With → Change All in Finder."
      )
    }
  }

  private func switchSystemDefault(to app: RoutedApplication) async {
    isUpdatingDefault = true
    defaultActionError = nil
    defer {
      isUpdatingDefault = false
      refreshDefaultStatus()
    }
    do {
      try await settings.setSystemDefaultApplication(app, for: handler.id)
    } catch {
      defaultActionError = L10n.tr(
        "Could not change the system default app automatically. Use Get Info → Open With → Change All in Finder."
      )
    }
  }

  private func choice(for app: RoutedApplication) -> FileApplicationChoice {
    handler.applications.first { $0.id == app.id }
      ?? FileApplicationChoice(bundleIdentifier: app.id, isIncluded: false)
  }

  private func setChoice(_ choice: FileApplicationChoice) {
    update { current in
      if let index = current.applications.firstIndex(where: { $0.id == choice.id }) {
        if !choice.isIncluded && choice.applicationPath == nil {
          current.applications.remove(at: index)
        } else {
          current.applications[index] = choice
        }
      } else if choice.isIncluded || choice.applicationPath != nil {
        current.applications.append(choice)
      }
      if !choice.isIncluded, case .open(let id) = current.policy.usualAction,
        id == FileCatalog.targetID(handlerID: current.id, appID: choice.id)
      {
        current.policy.usualAction = .ask
        current.policy.pickerModifiers = nil
      }
    }
  }

  private func enableAllApps() {
    let allApps = apps
    update { current in
      for app in allApps {
        if let index = current.applications.firstIndex(where: { $0.id == app.id }) {
          current.applications[index].isIncluded = true
        } else {
          current.applications.append(FileApplicationChoice(bundleIdentifier: app.id, isIncluded: true))
        }
      }
    }
  }

  private func disableAllApps() {
    update { current in
      current.applications = current.applications.compactMap { choice in
        guard choice.applicationPath != nil else { return nil }
        return FileApplicationChoice(
          bundleIdentifier: choice.bundleIdentifier,
          applicationPath: choice.applicationPath,
          isIncluded: false
        )
      }
      current.policy.usualAction = .ask
      current.policy.pickerModifiers = nil
    }
  }

  private func setDefault(_ value: String) {
    update { current in
      let preservedModifiers = value.isEmpty ? nil : current.policy.pickerModifiers
      let policy = RoutingPolicy(
        usualAction: value.isEmpty ? .ask : .open(value),
        pickerModifiers: preservedModifiers
      )
      current.applyPolicy(policy, pinning: apps)
    }
  }

  private func update(_ edit: (inout FileHandler) -> Void) {
    guard var current = settings.fileHandlers.first(where: { $0.id == handler.id }) else { return }
    edit(&current)
    do {
      try settings.saveFileHandler(current)
      saveFailed = false
    } catch {
      saveFailed = true
    }
  }
}
