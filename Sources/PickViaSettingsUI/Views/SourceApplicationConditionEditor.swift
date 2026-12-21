import AppKit
import PickViaCore
import PickViaRuntime
import SwiftUI
import UniformTypeIdentifiers

struct SourceApplicationConditionEditor: View {
  @Binding var value: String
  @State private var picksApplications = false
  @State private var names: [String: String] = [:]
  @State private var feedback: SourceApplicationChoice.SelectionError?

  var body: some View {
    let identifiers = SourceApplicationChoice.identifiers(in: value)
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(identifiers.prefix(RoutingCondition.maximumSourceApplications)), id: \.self) { identifier in
        HStack {
          let name = names[identifier] ?? installedName(for: identifier)
          VStack(alignment: .leading, spacing: 2) {
            if let name { Text(verbatim: name) }
            Text(verbatim: identifier)
              .font(.caption).foregroundStyle(.secondary)
              .textSelection(.enabled)
          }
          Spacer()
          Button(role: .destructive) {
            value = identifiers.filter { $0 != identifier }.joined(separator: "\n")
            feedback = nil
          } label: {
            Image(systemName: "minus.circle")
              .accessibilityLabel(L10n.tr("Remove {0}", name ?? identifier))
          }
          .buttonStyle(.borderless)
        }
      }
      Button(L10n.tr("Add Applications…")) {
        feedback = nil
        picksApplications = true
      }
      .accessibilityIdentifier("choose-source-applications")
      Text(L10n.tr("Matches any listed app when macOS identifies the sender."))
        .font(.caption).foregroundStyle(.secondary)
      DisclosureGroup(L10n.tr("Bundle Identifiers")) {
        TextEditor(text: $value)
          .font(.system(.body, design: .monospaced))
          .frame(minHeight: 52, maxHeight: 96)
          .accessibilityLabel(L10n.tr("Source bundle identifiers"))
          .accessibilityIdentifier("source-application-identifiers")
        Text(L10n.tr("Enter one bundle identifier per line."))
          .font(.caption).foregroundStyle(.secondary)
      }
      if let feedback {
        Text(feedback.message).font(.caption).foregroundStyle(.red)
      }
    }
    .fileImporter(isPresented: $picksApplications, allowedContentTypes: [.applicationBundle],
      allowsMultipleSelection: true) { result in
      do {
        let selected = try result.get().map(SourceApplicationChoice.init)
        value = try SourceApplicationChoice.adding(selected, to: value)
        for app in selected { names[app.identifier] = app.name }
      } catch let error as SourceApplicationChoice.SelectionError {
        feedback = error
      } catch {
        feedback = .invalidApplication
      }
    }
    .onChange(of: value) { _, _ in
      feedback = nil
    }
  }

  private func installedName(for identifier: String) -> String? {
    guard RoutingCondition.acceptsSourceApplicationIdentifier(identifier),
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier),
      let app = try? SourceApplicationChoice(url), app.identifier == identifier else { return nil }
    return app.name
  }
}

struct SourceApplicationChoice: Equatable {
  enum SelectionError: Error {
    case invalidApplication, tooManyApplications

    var message: String {
      switch self {
      case .invalidApplication: L10n.tr("Choose an available application.")
      case .tooManyApplications: L10n.tr("Choose up to 32 source apps per condition.")
      }
    }
  }

  let identifier: String
  let name: String

  init(_ selection: URL) throws {
    let accessesSelection = selection.startAccessingSecurityScopedResource()
    defer { if accessesSelection { selection.stopAccessingSecurityScopedResource() } }
    guard selection.isFileURL,
      selection.pathExtension.lowercased() == "app",
      let info = ApplicationInfoPlist.read(at: selection),
      let identifier = info["CFBundleIdentifier"] as? String,
      RoutingCondition.acceptsSourceApplicationIdentifier(identifier),
      let executable = info["CFBundleExecutable"] as? String,
      !executable.isEmpty, executable != ".", executable != "..", !executable.contains("/")
    else { throw SelectionError.invalidApplication }
    let binary = selection.appending(path: "Contents/MacOS/" + executable).resolvingSymlinksInPath()
    guard
      (try? binary.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
      FileManager.default.isExecutableFile(atPath: binary.path)
    else { throw SelectionError.invalidApplication }
    let declaredType = info["CFBundlePackageType"]
    guard declaredType == nil || declaredType as? String == "APPL" else { throw SelectionError.invalidApplication }
    self.identifier = identifier
    name = info["CFBundleDisplayName"] as? String
      ?? info["CFBundleName"] as? String
      ?? selection.deletingPathExtension().lastPathComponent
  }

  static func identifiers(in value: String) -> [String] {
    var seen: Set<String> = []
    return value.components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  static func condition(in value: String) -> RoutingCondition? {
    let ids = identifiers(in: value)
    guard let first = ids.first, ids.count <= RoutingCondition.maximumSourceApplications,
      ids.allSatisfy(RoutingCondition.acceptsSourceApplicationIdentifier) else { return nil }
    return ids.count == 1 ? .sourceApp(first) : .sourceApps(ids)
  }

  static func adding(_ selections: [Self], to text: String) throws -> String {
    guard !selections.isEmpty else { return text }
    let merged = identifiers(in: ([text] + selections.map(\.identifier)).joined(separator: "\n"))
    guard merged.count <= RoutingCondition.maximumSourceApplications else { throw SelectionError.tooManyApplications }
    return merged.joined(separator: "\n")
  }
}
