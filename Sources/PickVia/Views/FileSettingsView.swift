import AppKit
import PickViaCore
import SwiftUI
import UniformTypeIdentifiers

struct FileSettingsView: View {
  @Environment(AppModel.self) private var model
  @Environment(SettingsNavigation.self) private var navigation
  @State private var addingType = false

  private var settings: RoutingPolicySettings { model.routingPolicySettings }

  private var navigationPath: Binding<[FileHandler.ID]> {
    Binding(
      get: {
        guard let selected = navigation.selectedFileHandler,
          settings.fileHandlers.contains(where: { $0.id == selected })
        else { return [] }
        return [selected]
      },
      set: { path in
        navigation.selectedFileHandler = path.last
      }
    )
  }

  var body: some View {
    NavigationStack(path: navigationPath) {
      Form {
        if settings.fileHandlers.isEmpty {
          Section {
            ContentUnavailableView(L10n.tr("Choose a file type"), systemImage: "doc.on.doc")
              .frame(maxWidth: .infinity)
              .padding(.vertical, 20)
          }
        } else {
          Section {
            ForEach(settings.fileHandlers) { handler in
              NavigationLink(value: handler.id) {
                HStack(spacing: 12) {
                  PickViaSettingsIconBadge(
                    systemImage: iconName(for: handler),
                    color: .orange,
                    size: 26
                  )
                  VStack(alignment: .leading, spacing: 2) {
                    Text(handler.name)
                      .fontWeight(.medium)
                    Text(handler.matches.map(\.title).joined(separator: " · "))
                      .font(.caption)
                      .foregroundStyle(.secondary)
                  }
                  Spacer()
                  Text(summaryAction(for: handler))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .padding(.vertical, 3)
              }
            }
          }
        }
      }
      .formStyle(.grouped)
      .pickViaSoftScrollEdge()
      .navigationTitle(L10n.tr("Files"))
      .toolbar {
        ToolbarItem {
          Button(L10n.tr("Add File Type…"), systemImage: "plus") { addingType = true }
            .pickViaToolbarButtonStyle(glass: model.usesLiquidGlass)
        }
      }
      .navigationDestination(for: FileHandler.ID.self) { id in
        if let handler = settings.fileHandlers.first(where: { $0.id == id }) {
          FileHandlerSettings(handler: handler) {
            navigation.selectedFileHandler = nil
          }
          .id(handler.id)
        } else {
          ContentUnavailableView(L10n.tr("Choose a file type"), systemImage: "doc.on.doc")
        }
      }
    }
    .pickViaSettingsAppearance()
    .sheet(isPresented: $addingType) {
      AddFileTypeView { navigation.selectedFileHandler = $0 }
    }
  }

  private func iconName(for handler: FileHandler) -> String {
    guard let first = handler.matches.first else { return "doc" }
    switch first {
    case .fileExtension(let ext):
      if ext == "pdf" { return "doc.richtext" }
      return "doc"
    case .contentType(let identifier):
      if identifier == UTType.pdf.identifier { return "doc.richtext" }
      if identifier == UTType.image.identifier { return "photo" }
      if identifier == UTType.audio.identifier { return "waveform" }
      if identifier == UTType.movie.identifier { return "film" }
      if identifier == UTType.plainText.identifier { return "doc.text" }
      return "doc"
    }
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
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var useCommonType = false
  @State private var suffix = ""
  @State private var contentType = UTType.pdf.identifier
  @State private var saveFailed = false
  let didSave: (FileHandler.ID) -> Void
  private let commonTypes: [UTType] = [.pdf, .plainText, .image, .audio, .movie]

  private var match: FileMatch? {
    useCommonType ? .contentType(contentType) : FileMatch(extension: suffix)
  }

  var body: some View {
    VStack(spacing: 0) {
      PickViaSheetHeader(title: L10n.tr("Add File Type"))
      Form {
        Section {
          Picker(L10n.tr("Match by"), selection: $useCommonType) {
            Text(L10n.tr("File extension")).tag(false)
            Text(L10n.tr("Common file type")).tag(true)
          }
          .pickerStyle(.segmented)
          if useCommonType {
            Picker(L10n.tr("File type"), selection: $contentType) {
              ForEach(commonTypes, id: \.identifier) { type in
                Text(type.localizedDescription ?? type.identifier).tag(type.identifier)
              }
            }
          } else {
            TextField(L10n.tr("Extension"), text: $suffix, prompt: Text("pdf, md, txt"))
          }
        } footer: {
          Text(L10n.tr("Extension rules take priority over common file types."))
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
        Spacer()
        Button(L10n.tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(L10n.tr("Add")) { add() }
          .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
          .keyboardShortcut(.defaultAction)
          .disabled(match == nil)
      }
    }
    .pickViaSettingsAppearance()
    .frame(width: 440, height: 290)
  }

  private func add() {
    guard let match else { return }
    let handler = FileHandler(name: match.title, matches: [match])
    do {
      try model.routingPolicySettings.saveFileHandler(handler)
      didSave(handler.id)
      dismiss()
    } catch { saveFailed = true }
  }
}

private struct FileHandlerSettings: View {
  @Environment(AppModel.self) private var model
  let handler: FileHandler
  let onRemoved: () -> Void
  @State private var pickingApp = false
  @State private var replacingAppID: String?
  @State private var confirmingRemoval = false
  @State private var saveFailed = false
  @State private var applicationFailed = false

  private var settings: RoutingPolicySettings { model.routingPolicySettings }
  private var apps: [RoutedApplication] {
    settings.fileCatalog.applications(matches: handler.matches, sample: nil,
      choices: handler.applications, pickerOrder: handler.pickerOrder)
  }
  private var defaultTarget: String {
    if case .open(let id) = handler.policy.usualAction { return id }
    return ""
  }

  var body: some View {
    Form {
      Section(handler.matches.map(\.title).joined(separator: " · ")) {
        Picker(L10n.tr("When opening a file"), selection: Binding(get: { defaultTarget }, set: setDefault)) {
          Text(L10n.tr("Ask every time")).tag("")
          ForEach(apps.filter { choice(for: $0).isIncluded }) { app in
            Text(app.displayName).tag(FileCatalog.targetID(handlerID: handler.id, appID: app.id))
          }
          if !defaultTarget.isEmpty, !apps.contains(where: { FileCatalog.targetID(handlerID: handler.id, appID: $0.id) == defaultTarget }) {
            Text(L10n.tr("Selected app unavailable")).tag(defaultTarget)
          }
        }
      }

      Section {
        ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
          let choice = choice(for: app)
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
              Image(nsImage: NSWorkspace.shared.icon(forFile: app.applicationURL.path))
                .resizable()
                .frame(width: 20, height: 20)
              Toggle(app.displayName, isOn: Binding(get: { choice.isIncluded }, set: { include in
                setChoice(FileApplicationChoice(bundleIdentifier: app.id,
                  applicationPath: choice.applicationPath, isIncluded: include))
              }))
              Spacer()
              if choice.isIncluded {
                TargetPresentationButton(target: FileCatalog.target(for: app, in: handler.id, choice: choice))
              }
              PickerApplicationOrderButtons(app: app, canMoveEarlier: index > 0, canMoveLater: index < apps.count - 1) { direction in
                update { current in
                  current.pickerOrder = PickerApplicationOrder.moving(app.id, direction, among: apps,
                    savedOrder: current.pickerOrder)
                }
              }
            }
            if choice.applicationPath != nil {
              HStack {
                Text(app.applicationURL.path)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                  .truncationMode(.middle)
                Spacer()
                Button(L10n.tr("Choose Location…")) { replacingAppID = app.id; pickingApp = true }
                  .controlSize(.small)
              }
              .padding(.leading, 30)
            }
          }
          .padding(.vertical, 2)
        }

        let visible = Set(apps.map(\.id))
        ForEach(handler.applications.filter { !visible.contains($0.id) }) { choice in
          HStack {
            Text(choice.id).foregroundStyle(.secondary)
            Spacer()
            Button(L10n.tr("Choose Location…")) { replacingAppID = choice.id; pickingApp = true }
              .controlSize(.small)
          }
        }

        if apps.isEmpty {
          Text(L10n.tr("Add an application to open this file type.")).foregroundStyle(.secondary)
        }

        HStack {
          Button(L10n.tr("Add Application…")) { replacingAppID = nil; pickingApp = true }
          if handler.pickerOrder != nil {
            Spacer()
            Button(L10n.tr("Reset App Order")) { update { $0.pickerOrder = nil } }
          }
        }

        if applicationFailed {
          Text(L10n.tr("Choose an available application.")).foregroundStyle(.red)
        }
      } header: {
        Text(L10n.tr("Apps"))
      }

      Section {
        Button(L10n.tr("Remove File Type…"), role: .destructive) { confirmingRemoval = true }
      } footer: {
        VStack(alignment: .leading, spacing: 4) {
          Text(L10n.tr("Use Finder’s Open With menu to open a file in PickVia. To make PickVia the default for this type, use Get Info → Open With → Change All in Finder."))
          if !settings.fileCatalog.isListedBySystem(matches: handler.matches) {
            Text(L10n.tr("If PickVia isn’t listed in Open With for this type, choose Other… → All Applications and select PickVia."))
          }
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
    .navigationTitle(handler.name)
    .fileImporter(isPresented: $pickingApp, allowedContentTypes: [.applicationBundle]) { result in
      guard case .success(let url) = result else { return }
      guard let app = settings.fileCatalog.application(at: url), replacingAppID == nil || replacingAppID == app.id else {
        applicationFailed = true
        return
      }
      let previous = handler.applications.first { $0.id == app.id }
      setChoice(FileApplicationChoice(bundleIdentifier: app.id, applicationPath: app.applicationURL.path,
        isIncluded: previous?.isIncluded ?? true))
      applicationFailed = false
    }
    .confirmationDialog(L10n.tr("Remove this file type?"), isPresented: $confirmingRemoval) {
      Button(L10n.tr("Remove"), role: .destructive) {
        do {
          try settings.saveFileHandlers(settings.fileHandlers.filter { $0.id != handler.id })
          onRemoved()
        } catch { saveFailed = true }
      }
    }
  }

  private func choice(for app: RoutedApplication) -> FileApplicationChoice {
    handler.applications.first { $0.id == app.id } ?? FileApplicationChoice(bundleIdentifier: app.id)
  }

  private func setChoice(_ choice: FileApplicationChoice) {
    update { current in
      if let index = current.applications.firstIndex(where: { $0.id == choice.id }) { current.applications[index] = choice }
      else { current.applications.append(choice) }
      if !choice.isIncluded, case .open(let id) = current.policy.usualAction,
        id == FileCatalog.targetID(handlerID: current.id, appID: choice.id) {
        current.policy.usualAction = .ask
      }
    }
  }

  private func setDefault(_ value: String) {
    update { current in
      let policy = RoutingPolicy(usualAction: value.isEmpty ? .ask : .open(value))
      current.applyPolicy(policy, pinning: apps)
    }
  }

  private func update(_ edit: (inout FileHandler) -> Void) {
    guard var current = settings.fileHandlers.first(where: { $0.id == handler.id }) else { return }
    edit(&current)
    do { try settings.saveFileHandler(current); saveFailed = false }
    catch { saveFailed = true }
  }
}
