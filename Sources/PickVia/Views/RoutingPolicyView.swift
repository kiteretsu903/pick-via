import PickViaCore
import SwiftUI

struct RoutingPolicySummary: View {
  @Environment(AppModel.self) private var model
  @State private var isEditing = false
  let kind: RouteKind

  var body: some View {
    let policy = model.routingPolicySettings.policies[kind]
    HStack {
      VStack(alignment: .leading, spacing: 3) {
        Text(L10n.tr(kind == .web ? "Open links with" : "Open email links with"))
          .fontWeight(.medium)
        Text(routingActionLabel(policy.usualAction, targets: routingTargetChoices(model: model, kind: kind)))
          .foregroundStyle(.secondary)
      }
      Spacer()
      Button(L10n.tr("Routing & Test…")) { isEditing = true }
      .accessibilityIdentifier("edit-routing-policy")
    }
    .sheet(isPresented: $isEditing) {
      RoutingPolicyEditor(kind: kind, policy: model.routingPolicySettings.policies[kind])
        .environment(model)
    }

  }
}

struct RoutingTargetChoice: Identifiable {
  let id: RouteTarget.ID
  let label: String
  let available: Bool
}

func routingTargetNames(_ snapshot: RoutingTargetSnapshot) -> [RouteTarget.ID: String] {
  let apps = Dictionary(uniqueKeysWithValues: snapshot.applications.map { ($0.id, $0.displayName) })
  return Dictionary(uniqueKeysWithValues: snapshot.targets.map { target in
    let appName = apps[target.applicationID] ?? ""
    let name = appName.isEmpty || target.label == appName ? target.label : "\(appName) · \(target.label)"
    return (target.id, name)
  })
}

@MainActor
private func routingTargetChoices(model: AppModel, kind: RouteKind) -> [RoutingTargetChoice] {
  let snapshot = model.routingSnapshot(for: kind)
  let names = routingTargetNames(snapshot)
  return snapshot.targets.sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }.map { target in
    RoutingTargetChoice(id: target.id, label: names[target.id] ?? target.label,
      available: target.isEnabled && target.availability == .available)
  }
}

private func routingActionLabel(_ action: RoutingAction, targets: [RoutingTargetChoice]) -> String {
  switch action {
  case .ask: return L10n.tr("Ask every time")
  case .open(let id):
    guard let target = targets.first(where: { $0.id == id }), target.available else {
      return L10n.tr("Configured app unavailable")
    }
    return L10n.tr("Open in {0}", target.label)
  }
}

struct RoutingPolicyEditor: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var policy: RoutingPolicy
  @State private var ruleToEdit: RoutingRule?
  @State private var sample = ""
  @State private var decision: RoutingDecision?
  @State private var previewTask: Task<Void, Never>?
  @State private var previewFailed = false
  @State private var saveFailed = false
  let kind: RouteKind

  init(kind: RouteKind, policy: RoutingPolicy) {
    self.kind = kind
    _policy = State(initialValue: policy)
  }

  var body: some View {
    let targets = routingTargetChoices(model: model, kind: kind)
    VStack(spacing: 0) {
      PickViaSheetHeader(title: L10n.tr(kind == .web ? "Browser Routing" : "Mail Routing"))
      Form {
        Section(L10n.tr("When no exception matches")) {
          RoutingActionPicker(action: $policy.usualAction, targets: targets)
        }
        Section {
          if policy.rules.isEmpty {
            Text(L10n.tr("No exceptions. All requests use the usual action."))
              .foregroundStyle(.secondary)
          }
          ForEach(Array(policy.rules.enumerated()), id: \.element.id) { index, rule in
            ruleRow(rule, index: index)
          }
          Button { ruleToEdit = RoutingRule(name: "") } label: {
            Label(L10n.tr("Add Exception…"), systemImage: "plus")
          }
        } header: {
          Text(L10n.tr("Exceptions"))
        } footer: {
          Text(L10n.tr("The first matching enabled exception decides where the link goes."))
        }
        Section {
          TextField(L10n.tr("Test URL"), text: $sample)
            .accessibilityIdentifier("routing-preview-sample")
          HStack {
            Button(L10n.tr("Test Routing"), action: testRouting)
              .disabled(sample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || previewTask != nil)
              .accessibilityIdentifier("run-routing-preview")
            if previewTask != nil {
              ProgressView().controlSize(.small)
            }
          }
          if previewFailed {
            Label(L10n.tr("Enter a valid link for this handler."), systemImage: "exclamationmark.circle")
              .foregroundStyle(.red)
          }
          if let decision {
            RoutingDecisionSummary(decision: decision, names: Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0.label) }))
              .accessibilityIdentifier("routing-preview-result")
          }
        } header: {
          Text(L10n.tr("Try a link"))
        } footer: {
          Text(L10n.tr("The test uses your draft and never opens the link."))
        }
      }
      .formStyle(.grouped)
      .pickViaSoftScrollEdge()

      PickViaSheetFooter {
        if model.routingPolicySettings.couldNotLoad {
          Text(L10n.tr("Routing settings could not be read. The saved file is unchanged."))
            .font(.callout)
            .foregroundStyle(.red)
        } else if saveFailed {
          Text(L10n.tr("Routing settings could not be saved. Check the exception fields and try again."))
            .font(.callout)
            .foregroundStyle(.red)
        }
        Spacer()
        Button(L10n.tr("Cancel")) { dismiss() }
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("cancel-routing-policy")
        Button(L10n.tr("Save"), action: save)
          .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
          .keyboardShortcut(.defaultAction)
          .accessibilityIdentifier("save-routing-policy")
      }
    }
    .pickViaSettingsAppearance()
    .frame(width: 570, height: 560)
    .onChange(of: policy) { clearPreview() }
    .onChange(of: sample) { clearPreview() }
    .onDisappear { clearPreview() }
    .sheet(item: $ruleToEdit) { rule in
      RoutingRuleEditor(rule: rule, targets: targets, routeKind: kind) { updated in
        if let index = policy.rules.firstIndex(where: { $0.id == updated.id }) { policy.rules[index] = updated }
        else { policy.rules.append(updated) }
      }
    }
  }

  private func ruleRow(_ rule: RoutingRule, index: Int) -> some View {
    HStack {
      Toggle(rule.name, isOn: Binding(
        get: { rule.isEnabled },
        set: { value in
          if let index = policy.rules.firstIndex(where: { $0.id == rule.id }) { policy.rules[index].isEnabled = value }
        }))
      Spacer()
      Button { moveRule(index, by: -1) } label: { Image(systemName: "arrow.up") }
        .disabled(index == 0)
        .accessibilityLabel(L10n.tr("Move {0} up", rule.name))
      Button { moveRule(index, by: 1) } label: { Image(systemName: "arrow.down") }
        .disabled(index + 1 == policy.rules.count)
        .accessibilityLabel(L10n.tr("Move {0} down", rule.name))
      Button(L10n.tr("Edit…")) { ruleToEdit = rule }
      Button(role: .destructive) { policy.rules.removeAll { $0.id == rule.id } } label: {
        Image(systemName: "minus.circle")
          .accessibilityLabel(L10n.tr("Remove {0}", rule.name))
      }
    }
    .buttonStyle(.borderless)
  }

  private func moveRule(_ index: Int, by offset: Int) {
    policy.rules.swapAt(index, index + offset)
  }

  private func testRouting() {
    clearPreview()
    guard let input = URL(string: sample.trimmingCharacters(in: .whitespacesAndNewlines), encodingInvalidCharacters: false) else {
      previewFailed = true
      return
    }
    let draft = policy
    previewTask = Task { @MainActor in
      let result = await model.previewRoutingPolicy(draft, url: input, kind: kind, context: .init(modifiers: []))
      guard !Task.isCancelled else { return }
      switch result {
      case .success(let value): decision = value
      case .failure: previewFailed = true
      }
      previewTask = nil
    }
  }

  private func clearPreview() {
    previewTask?.cancel()
    previewTask = nil
    decision = nil
    previewFailed = false
  }

  private func save() {
    do {
      try model.routingPolicySettings.save(policy, for: kind)
      dismiss()
    } catch { saveFailed = true }
  }
}

struct RoutingActionPicker: View {
  @Binding var action: RoutingAction
  let targets: [RoutingTargetChoice]

  private var opensDirectly: Binding<Bool> {
    Binding {
      if case .open = action { return true }
      return false
    } set: { enabled in
      if enabled, let target = targets.first(where: \.available) { action = .open(target.id) }
      else { action = .ask }
    }
  }

  var body: some View {
    Picker(L10n.tr("Action"), selection: opensDirectly) {
      Text(L10n.tr("Ask every time")).tag(false)
      if !targets.isEmpty || opensDirectly.wrappedValue {
        Text(L10n.tr("Open directly in an app")).tag(true)
      }
    }
    if case .open(let id) = action {
      Picker(L10n.tr("Destination"), selection: Binding(get: { id }, set: { action = .open($0) })) {
        if !targets.contains(where: { $0.id == id }) { Text(L10n.tr("Configured app unavailable")).tag(id) }
        ForEach(targets) { target in
          Text(target.available ? target.label : L10n.tr("{0} (unavailable)", target.label)).tag(target.id)
            .disabled(!target.available)
        }
      }
    }
  }
}

private struct RoutingRuleEditor: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var rule: RoutingRule
  @State private var fields: [RoutingConditionField]
  @State private var hasError = false
  let targets: [RoutingTargetChoice]
  let routeKind: RouteKind
  let onSave: (RoutingRule) -> Void

  init(rule: RoutingRule, targets: [RoutingTargetChoice], routeKind: RouteKind, onSave: @escaping (RoutingRule) -> Void) {
    _rule = State(initialValue: rule)
    _fields = State(initialValue: rule.conditions.map(RoutingConditionField.init))
    self.targets = targets
    self.routeKind = routeKind
    self.onSave = onSave
  }

  var body: some View {
    VStack(spacing: 0) {
      PickViaSheetHeader(title: L10n.tr("Exception"))
      Form {
        Section {
          TextField(L10n.tr("Name"), text: $rule.name)
          Toggle(L10n.tr("Enabled"), isOn: $rule.isEnabled)
        }
        Section(L10n.tr("When these conditions match")) {
          if fields.isEmpty {
            Text(L10n.tr("With no conditions, this exception matches every request."))
              .foregroundStyle(.secondary)
          }
          ForEach($fields) { $field in
            VStack(alignment: .leading, spacing: 8) {
              Text(field.kind.label).fontWeight(.medium)
              conditionEditor($field)
              Button(L10n.tr("Remove Condition"), role: .destructive) { fields.removeAll { $0.id == field.id } }
            }
            .padding(.vertical, 2)
          }
          Menu(L10n.tr("Add Condition")) {
            ForEach(RoutingConditionKind.allCases.filter { routeKind == .web || $0 != .path }, id: \.self) { kind in
              Button(kind.label) { fields.append(RoutingConditionField(kind: kind)) }
            }
          }
        }
        Section(L10n.tr("Then")) { RoutingActionPicker(action: $rule.action, targets: targets) }
      }
      .formStyle(.grouped)
      .pickViaSoftScrollEdge()

      PickViaSheetFooter {
        if hasError {
          Text(L10n.tr("Enter a name and complete all condition fields."))
            .font(.callout)
            .foregroundStyle(.red)
        }
        Spacer()
        Button(L10n.tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(L10n.tr("Done"), action: save)
          .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
          .keyboardShortcut(.defaultAction)
      }
    }
    .pickViaSettingsAppearance()
    .frame(width: 520, height: 520)
  }

  @ViewBuilder private func conditionEditor(_ field: Binding<RoutingConditionField>) -> some View {
    switch field.wrappedValue.kind {
    case .host:
      TextField(L10n.tr("Domain"), text: field.value, prompt: Text("example.org"))
      Toggle(L10n.tr("Include subdomains"), isOn: field.flag)
      Text(L10n.tr("Any listed domain can match. Other conditions must all match."))
        .font(.caption).foregroundStyle(.secondary)
    case .path:
      TextField(L10n.tr("URL path pattern"), text: field.value, prompt: Text("/docs/**"))
      Text(L10n.tr("Use * within one path segment and ** across segments. Match escaped paths as written."))
        .font(.caption).foregroundStyle(.secondary)
    case .sourceApp:
      SourceApplicationConditionEditor(value: field.value)
    case .modifiers:
      RoutingModifierPicker(keys: field.keys)
    }
  }

  private func save() {
    let conditions = fields.compactMap(\.condition)
    guard !rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      conditions.count == fields.count else { hasError = true; return }
    rule.name = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
    rule.conditions = conditions
    onSave(rule)
    dismiss()
  }
}

struct RoutingModifierPicker: View {
  @Binding var keys: Set<RoutingModifier>
  var body: some View {
    HStack {
      ForEach(RoutingModifier.allCases, id: \.self) { key in
        Toggle(key.label, isOn: Binding(
          get: { keys.contains(key) },
          set: { value in
            if value { keys.insert(key) }
            else { keys.remove(key) }
          }))
          .toggleStyle(.button)
          .accessibilityLabel(key.label)
      }
    }
  }
}

enum RoutingConditionKind: CaseIterable {
  case host, path, sourceApp, modifiers
  var label: String {
    switch self {
    case .host: L10n.tr("Domain")
    case .path: L10n.tr("URL path")
    case .sourceApp: L10n.tr("Source app")
    case .modifiers: L10n.tr("Modifier keys")
    }
  }
}

struct RoutingConditionField: Identifiable {
  let id = UUID()
  let kind: RoutingConditionKind
  var value = ""
  var flag = false
  var keys: Set<RoutingModifier> = []

  init(kind: RoutingConditionKind) { self.kind = kind }

  init(_ condition: RoutingCondition) {
    switch condition {
    case .host(let host, let subdomains): kind = .host; value = host; flag = subdomains
    case .path(let pattern): kind = .path; value = pattern
    case .sourceApp(let identifier): kind = .sourceApp; value = identifier
    case .sourceApps(let identifiers): kind = .sourceApp; value = identifiers.joined(separator: "\n")
    case .modifiers(let modifiers): kind = .modifiers; keys = modifiers
    }
  }

  var condition: RoutingCondition? {
    let condition: RoutingCondition
    switch kind {
    case .host: condition = .host(value.trimmingCharacters(in: .whitespacesAndNewlines), includeSubdomains: flag)
    case .path: condition = .path(value.trimmingCharacters(in: .whitespacesAndNewlines))
    case .sourceApp: return SourceApplicationChoice.condition(in: value)
    case .modifiers: condition = .modifiers(keys)
    }
    return condition.isValid ? condition : nil
  }
}

extension RoutingModifier {
  var label: String {
    switch self {
    case .command: L10n.tr("Command")
    case .option: L10n.tr("Option")
    case .shift: L10n.tr("Shift")
    case .control: L10n.tr("Control")
    case .function: "Fn"
    }
  }
}
