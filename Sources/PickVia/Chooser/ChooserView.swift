import AppKit
import PickViaCore
import SwiftUI

public struct ChooserView: View {
  private enum AccessibilityFocus: Hashable {
    case target(RouteTarget.ID)
    case control(ChooserControl)
  }
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @FocusState private var keyboardFocus: AccessibilityFocus?
  @AccessibilityFocusState private var accessibilityFocus: AccessibilityFocus?
  public let presentation: ChooserPresentation
  public let showsURL: Bool
  public let density: ChooserDensity
  public let maximumContentHeight: CGFloat?
  public let iconSize: PickerIconSize
  public let styles: [RouteTarget.ID: PickerTargetStyle]
  public let reducesMotion: Bool
  public let usesLiquidGlass: Bool
  public let showsDetails: Bool
  public let onSelection: (RouteTarget.ID) -> Void
  public let onCopyURL: () -> Void
  public let onOpenSettings: (RouteKind) -> Void
  public let onCancel: () -> Void
  public let onToggleDetails: () -> Void
  var highlightedControl: ChooserControl?

  public init(
    presentation: ChooserPresentation,
    showsURL: Bool = true,
    density: ChooserDensity = .compact,
    maximumContentHeight: CGFloat? = nil,
    iconSize: PickerIconSize = .small,
    styles: [RouteTarget.ID: PickerTargetStyle] = [:],
    reducesMotion: Bool = false,
    showsDetails: Bool = false,
    usesLiquidGlass: Bool = true,
    onSelection: @escaping (RouteTarget.ID) -> Void,
    onCopyURL: @escaping () -> Void,
    onOpenSettings: @escaping (RouteKind) -> Void,
    onCancel: @escaping () -> Void,
    onToggleDetails: @escaping () -> Void = {}
  ) {
    self.presentation = presentation
    self.showsURL = showsURL
    self.density = density
    self.maximumContentHeight = maximumContentHeight
    self.iconSize = iconSize
    self.styles = styles
    self.reducesMotion = reducesMotion
    self.usesLiquidGlass = usesLiquidGlass
    self.showsDetails = showsDetails
    self.onSelection = onSelection
    self.onCopyURL = onCopyURL
    self.onOpenSettings = onOpenSettings
    self.onCancel = onCancel
    self.onToggleDetails = onToggleDetails
  }

  private var showsInlineURLPill: Bool {
    !presentation.request.isPreview
      && !showsDetails
      && presentation.kind == .web
      && showsURL
      && presentation.displayURL != nil
  }

  public var body: some View {
    let _ = localizationSelection
    VStack(alignment: .leading, spacing: metrics.mainSpacing) {
      Text(presentation.heading)
        .font(.title3.weight(.semibold))
        .accessibilityIdentifier("chooser-heading")

      if presentation.request.isPreview {
        Text(L10n.tr("Pick a target to close the preview."))
          .font(.subheadline)
          .foregroundStyle(.secondary)
      } else if showsInlineURLPill, let displayURL = presentation.displayURL {
        HStack(spacing: 6) {
          Text(displayURL)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .environment(\.layoutDirection, .leftToRight)
          Spacer(minLength: 4)
          if presentation.showsPayloadActions(showingDetails: showsDetails) {
            control(.copy) {
              Button(action: onCopyURL) {
                Image(systemName: "doc.on.doc")
                  .font(.caption.weight(.medium))
              }
              .buttonStyle(.borderless)
              .help(copyHelp)
              .accessibilityLabel(L10n.tr("Copy"))
              .accessibilityHint(copyDescription)
            }
            .accessibilityIdentifier("chooser-copy")
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
        )
      }

      if presentation.kind == .file {
        Text((try? presentation.request.url.resourceValues(forKeys: [.localizedTypeDescriptionKey]))?
          .localizedTypeDescription ?? presentation.request.url.pathExtension.uppercased())
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      if let errorMessage = presentation.errorMessage {
        Label(L10n.tr(errorMessage), systemImage: "exclamationmark.triangle.fill")
          .font(.callout)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
      }

      if showsDetails {
        details
      } else if presentation.rows.isEmpty {
        if presentation.kind != .file || presentation.errorMessage == nil {
          Text(presentation.emptyStateMessage)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      } else {
        ViewThatFits(in: .vertical) {
          groupStack.fixedSize(horizontal: false, vertical: true)
          ScrollViewReader { proxy in
            ScrollView(.vertical) {
              groupStack
            }
            .pickViaSoftScrollEdge()
            .task(id: selectedTargetID) {
              if let selectedTargetID {
                withAnimation(reducesMotion ? nil : .easeOut(duration: 0.13)) {
                  proxy.scrollTo(selectedTargetID, anchor: .center)
                }
              }
            }
          }
        }
      }

      PickViaGlassButtonGroup(glass: usesLiquidGlass, spacing: 6, reducesMotion: reducesMotion) {
        if presentation.allowsDetails {
          control(.details) {
            Button(
              L10n.tr(
                showsDetails
                  ? "Back to Apps" : presentation.kind == .mail ? "Show Email Link" : "Details"),
              systemImage: showsDetails ? "chevron.backward" : "info.circle",
              action: onToggleDetails
            )
            .keyboardShortcut("i", modifiers: .command)
          }
        }
        if presentation.showsPayloadActions(showingDetails: showsDetails) && !showsInlineURLPill {
          control(.copy) {
            Button(L10n.tr("Copy"), systemImage: "doc.on.doc", action: onCopyURL)
              .help(copyHelp)
              .accessibilityHint(copyDescription)
          }
          .accessibilityIdentifier("chooser-copy")
        }
        if !presentation.request.isPreview {
          control(.settings) {
            Button(L10n.tr("Settings"), systemImage: "gearshape") {
              onOpenSettings(presentation.kind)
            }
          }
        }
        Spacer(minLength: 4)
        control(.cancel) {
          Button(L10n.tr("Cancel"), action: onCancel)
            .keyboardShortcut(.cancelAction)
        }
      }
      .pickViaSecondaryButtonStyle(glass: usesLiquidGlass)
      .controlSize(.small)
      .padding(.top, 2)
    }
    .padding(metrics.outerPadding)
    .frame(width: density.localizedContentWidth)
    .frame(maxHeight: maximumContentHeight)
    .transaction { if reducesMotion { $0.disablesAnimations = true } }
    .pickViaLocalization()
    .pickViaSurfaceCard(glass: usesLiquidGlass, cornerRadius: 22)
    .overlay {
      if !LiquidGlassAppearance.isActive(preference: usesLiquidGlass) {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
          .strokeBorder(.primary.opacity(0.10), lineWidth: 0.5)
          .allowsHitTesting(false)
      }
    }
    .onChange(of: highlightedItem, initial: true) {
      if let highlightedItem {
        keyboardFocus = highlightedItem
        accessibilityFocus = highlightedItem
      }
    }
  }

  private var metrics: ChooserMetrics { density.metrics }

  private var copyDescription: String {
    L10n.tr("Copy the original link")
  }

  private var copyHelp: String { showsDetails ? copyDescription : "\(copyDescription) (⌘C)" }

  private var details: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 9) {
        if let trace = presentation.request.trace {
          Text(trace.exceptionSummary).font(.callout)
          if let issue = trace.issueSummary {
            Text(issue).font(.callout).foregroundStyle(.secondary)
          }
        }
        detailURL(presentation.request.url, title: L10n.tr(presentation.kind == .file ? "File Path" : "Original link"))
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .pickViaSoftScrollEdge()
    .frame(height: max(44, min(150, (maximumContentHeight ?? 400) - 175)))
  }

  private func control<Content: View>(
    _ control: ChooserControl, @ViewBuilder content: () -> Content
  ) -> some View {
    content()
      .overlay {
        if highlightedControl == control {
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Color.accentColor, lineWidth: 2)
            .padding(-2)
            .allowsHitTesting(false)
        }
      }
      .accessibilityAddTraits(highlightedControl == control ? .isSelected : [])
      .modifier(PickerInputFocus(keyboard: $keyboardFocus, accessibility: $accessibilityFocus,
        item: .control(control)))
  }

  private var highlightedItem: AccessibilityFocus? {
    if let highlightedControl { return .control(highlightedControl) }
    return showsDetails ? nil : selectedTargetID.map(AccessibilityFocus.target)
  }

  private func detailURL(_ url: URL, title: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title).fontWeight(.medium)
      Text(presentation.previewURL(url))
        .font(.caption.monospaced())
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.layoutDirection, .leftToRight)
    }
  }

  private var selectedTargetID: RouteTarget.ID? {
    guard let selectedIndex = presentation.selectedIndex,
      presentation.rows.indices.contains(selectedIndex)
    else { return nil }
    return presentation.rows[selectedIndex].targetID
  }

  private var groupStack: some View {
    let labels = presentation.distinctLabels(styles: styles)
    return VStack(spacing: metrics.groupSpacing) {
      ForEach(presentation.groups) { group in
        groupView(group, labels: labels)
      }
    }
  }

  @ViewBuilder
  private func groupView(_ group: ChooserGroup, labels: [RouteTarget.ID: String]) -> some View {
    switch group {
    case .direct(_, let row):
      rowView(row, indented: false, label: labels[row.targetID])
        .id(row.targetID)
    case .group(let applicationID, let rows):
      if let application = presentation.application(for: applicationID) {
        HStack(spacing: 8) {
          PickerTargetIcon(
            applicationURL: application.applicationURL, size: iconSize.points)
          Text(application.displayName)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
          Spacer()
        }
        .padding(.horizontal, metrics.headerHorizontalPadding)
        .padding(.vertical, metrics.headerVerticalPadding)
      }
      ForEach(rows) { row in
        rowView(row, indented: true, label: labels[row.targetID])
          .id(row.targetID)
      }
    }
  }

  @ViewBuilder
  private func rowView(_ row: ChooserRow, indented: Bool, label: String? = nil) -> some View {
    if let target = presentation.target(for: row),
      let application = presentation.application(for: target.applicationID)
    {
      let selected =
        presentation.selectedIndex.flatMap {
          presentation.rows.indices.contains($0) ? presentation.rows[$0].id : nil
        } == row.id

      let button = ChooserTargetRow(
        label: label ?? ChooserPresentation.label(for: target, applicationName: application.displayName,
          style: styles[target.id]),
        shortcut: row.shortcut,
        applicationURL: indented && styles[target.id] == nil ? nil : application.applicationURL,
        iconSize: iconSize.points,
        isIndented: indented,
        isSelected: selected,
        metrics: metrics,
        usesLiquidGlass: LiquidGlassAppearance.isActive(preference: usesLiquidGlass),
        action: { onSelection(row.targetID) }
      )
      .accessibilityIdentifier("picker-target-\(target.id)")
      .modifier(PickerInputFocus(keyboard: $keyboardFocus, accessibility: $accessibilityFocus,
        item: .target(row.targetID)))
      button
    }
  }

  private struct PickerInputFocus: ViewModifier {
    let keyboard: FocusState<AccessibilityFocus?>.Binding
    let accessibility: AccessibilityFocusState<AccessibilityFocus?>.Binding
    let item: AccessibilityFocus

    func body(content: Content) -> some View {
      content
        .focusable(interactions: .edit)
        .focused(keyboard, equals: item)
        .focusEffectDisabled()
        .accessibilityFocused(accessibility, equals: item)
    }
  }
}
