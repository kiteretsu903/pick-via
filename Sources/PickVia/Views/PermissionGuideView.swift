import AppKit
import PickViaCore
import SwiftUI

/// Floating companion HUD mirroring System Settings to guide users through macOS permission grants.
public struct PermissionGuideView: View {
  private static let cardWidth: CGFloat = 392
  private static let estimatedRowHeight: CGFloat = 44

  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

  let coordinator: PermissionGuideCoordinator
  var usesLiquidGlass: Bool = true
  var reducesMotion: Bool = false
  var maxChecklistHeight: CGFloat = 220

  public init(
    coordinator: PermissionGuideCoordinator,
    usesLiquidGlass: Bool = true,
    reducesMotion: Bool = false,
    maxChecklistHeight: CGFloat = 220
  ) {
    self.coordinator = coordinator
    self.usesLiquidGlass = usesLiquidGlass
    self.reducesMotion = reducesMotion
    self.maxChecklistHeight = maxChecklistHeight
  }

  private var motionDisabled: Bool {
    reducesMotion || accessibilityReduceMotion
  }

  private var maxVisibleRows: Int {
    max(2, Int(maxChecklistHeight / Self.estimatedRowHeight))
  }

  public var body: some View {
    let _ = localizationSelection
    Group {
      if let session = coordinator.session {
        cardContent(for: session)
      }
    }
    .pickViaReducedMotion(motionDisabled)
  }

  private func cardContent(for session: PermissionGuideSession) -> some View {
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    return VStack(alignment: .leading, spacing: 14) {
      header(for: session)

      if session.phase == .waiting {
        stepsList(for: session.kind)
      }

      systemSettingsMockupCard(for: session)

      switch session.phase {
      case .waiting:
        EmptyView()
      case .completed:
        if let summary = session.completionSummary {
          completionCallout(summary)
        }
      case .failed(let message):
        Label(L10n.tr(message), systemImage: "exclamationmark.triangle.fill")
          .font(.callout)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("permission-guide-error")
      }

      footerButtons(for: session)
    }
    .padding(18)
    .frame(width: Self.cardWidth, alignment: .leading)
    .pickViaSurfaceCard(glass: usesLiquidGlass, cornerRadius: 18)
    .overlay(
      shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
    )
    .accessibilityIdentifier("permission-guide-card")
  }

  private func header(for session: PermissionGuideSession) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: headerIconName(for: session.phase))
        .font(.title2.weight(.semibold))
        .foregroundStyle(headerIconColor(for: session.phase))
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 3) {
        Text(headerTitle(for: session))
          .font(.title3.weight(.semibold))
          .fixedSize(horizontal: false, vertical: true)
        if session.phase == .waiting {
          Text(L10n.tr("Follow these steps in System Settings"))
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
      }

      Spacer(minLength: 8)

      Button {
        coordinator.dismiss()
      } label: {
        Image(systemName: "xmark.circle.fill")
          .font(.title2)
          .foregroundStyle(.secondary)
      }
      .buttonStyle(.plain)
      .keyboardShortcut(.escape, modifiers: [])
      .help(L10n.tr("Close"))
      .accessibilityLabel(L10n.tr("Close"))
      .accessibilityIdentifier("permission-guide-close")
    }
  }

  private func stepsList(for kind: PermissionGuideKind) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(stepStrings(for: kind).enumerated()), id: \.offset) { index, text in
        HStack(alignment: .firstTextBaseline, spacing: 9) {
          Text("\(index + 1)")
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(Circle().fill(Color.accentColor))
          Text(text)
            .font(.callout)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }

  private func systemSettingsMockupCard(for session: PermissionGuideSession) -> some View {
    let containerShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: "lock.shield.fill")
          .font(.subheadline)
          .foregroundStyle(Color.accentColor)
        Text(L10n.tr("Privacy & Security"))
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.secondary)
        Image(systemName: "chevron.right")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.tertiary)
        Text(systemSettingsPaneName(for: session.kind))
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)
      }

      VStack(spacing: 0) {
        switch session.kind {
        case .filesAndFolders:
          HStack(spacing: 10) {
            Image(systemName: "chevron.down")
              .font(.caption.weight(.bold))
              .foregroundStyle(.secondary)
              .frame(width: 12)
            PickViaAppIconView(size: 20)
            Text("PickVia")
              .font(.body.weight(.semibold))
            Spacer(minLength: 8)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)

          Divider()
            .padding(.leading, 12)

          browserRows(for: session.items)

        case .safariAccessibility:
          if let safariItem = session.items.first {
            HStack(spacing: 10) {
              PickViaAppIconView(size: 22)
              Text("PickVia")
                .font(.body.weight(.semibold))
              Spacer(minLength: 8)
              itemControlColumn(for: safariItem)
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .accessibilityIdentifier("permission-guide-item-\(safariItem.id)")
          }
        }
      }
      .background(
        containerShape.fill(Color(nsColor: .controlBackgroundColor).opacity(0.9))
      )
      .overlay(
        containerShape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
      )
      .clipShape(containerShape)
      .accessibilityIdentifier("permission-guide-status")
    }
  }

  @ViewBuilder
  private func browserRows(for items: [PermissionGuideItem]) -> some View {
    let stack = VStack(spacing: 0) {
      ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
        HStack(spacing: 10) {
          browserIcon(for: item)
          Text(item.title)
            .font(.body.weight(.medium))
            .lineLimit(1)
          Spacer(minLength: 8)
          itemControlColumn(for: item)
        }
        .frame(minHeight: 42)
        .padding(.leading, 30)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
        .accessibilityIdentifier("permission-guide-item-\(item.id)")

        if index < items.count - 1 {
          Divider()
            .padding(.leading, 30)
        }
      }
    }

    if items.count > maxVisibleRows {
      ScrollView(.vertical) {
        stack
      }
      .frame(height: maxChecklistHeight)
    } else {
      stack
    }
  }

  @ViewBuilder
  private func browserIcon(for item: PermissionGuideItem) -> some View {
    if let applicationURL = item.applicationURL {
      PickerTargetIcon(applicationURL: applicationURL, size: 20)
    } else {
      Image(systemName: "globe")
        .font(.body)
        .foregroundStyle(.secondary)
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
  }

  @ViewBuilder
  private func itemControlColumn(for item: PermissionGuideItem) -> some View {
    HStack(spacing: 8) {
      switch item.status {
      case .waiting:
        Text(L10n.tr("Turn on"))
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.orange)
        SystemToggleMockup(
          state: .animatedWaiting(animate: !motionDisabled),
          reducesMotion: motionDisabled
        )
      case .granted:
        HStack(spacing: 4) {
          Image(systemName: "checkmark.circle.fill")
            .font(.subheadline)
          Text(L10n.tr("Allowed"))
            .font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(.green)
        SystemToggleMockup(state: .on, reducesMotion: motionDisabled)
      case .metadataUnreadable:
        HStack(spacing: 4) {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(.subheadline)
          Text(L10n.tr("Unreadable"))
            .font(.subheadline.weight(.medium))
        }
        .foregroundStyle(.orange)
      }
    }
  }

  @ViewBuilder
  private func completionCallout(_ summary: PermissionGuideCompletionSummary) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      switch summary {
      case .filesAndFolders(
        let recoveredBrowserNames,
        let removedCount,
        let unreadableBrowserNames,
        let autoCleanEnabled
      ):
        if !recoveredBrowserNames.isEmpty {
          Text(
            L10n.tr(
              "Restored profile access for {0}.",
              recoveredBrowserNames.joined(separator: ", ")
            )
          )
          .font(.callout.weight(.medium))
          .foregroundStyle(.primary)
        }
        if removedCount > 0 {
          Text(RescanSummary(removedCount: removedCount).browserText)
            .font(.subheadline)
            .foregroundStyle(.secondary)
        } else if !recoveredBrowserNames.isEmpty && autoCleanEnabled {
          Text(L10n.tr("All browser profiles are up to date."))
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        if !unreadableBrowserNames.isEmpty {
          Text(
            L10n.tr(
              "Could not read profile metadata for {0}. Existing targets were preserved.",
              unreadableBrowserNames.joined(separator: ", ")
            )
          )
          .font(.subheadline)
          .foregroundStyle(.orange)
        }
      case .safariAccessibility(let foundProfileCount):
        Text(safariCompletionText(foundProfileCount: foundProfileCount))
          .font(.callout.weight(.medium))
          .foregroundStyle(.primary)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(Color.green.opacity(0.14))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(Color.green.opacity(0.28), lineWidth: 1)
    )
    .accessibilityIdentifier("permission-guide-completion")
  }

  private func footerButtons(for session: PermissionGuideSession) -> some View {
    HStack(spacing: 10) {
      switch session.phase {
      case .waiting:
        Button {
          coordinator.reopenSystemSettings()
        } label: {
          Label(L10n.tr("Open Settings"), systemImage: "gearshape")
        }
        .buttonStyle(PermissionGuideActionButtonStyle(prominent: false))
        .accessibilityIdentifier("permission-guide-open-settings")

        Spacer(minLength: 8)

        Button {
          coordinator.checkNow()
        } label: {
          if session.isChecking {
            HStack(spacing: 6) {
              ProgressView().controlSize(.small)
              Text(L10n.tr("Checking…"))
            }
          } else {
            Label(L10n.tr("Check Now"), systemImage: "arrow.clockwise")
          }
        }
        .buttonStyle(PermissionGuideActionButtonStyle(prominent: true))
        .disabled(session.isChecking)
        .accessibilityIdentifier("permission-guide-check-now")

      case .failed:
        Button {
          coordinator.checkNow()
        } label: {
          if session.isChecking {
            HStack(spacing: 6) {
              ProgressView().controlSize(.small)
              Text(L10n.tr("Checking…"))
            }
          } else {
            Label(L10n.tr("Check Now"), systemImage: "arrow.clockwise")
          }
        }
        .buttonStyle(PermissionGuideActionButtonStyle(prominent: false))
        .disabled(session.isChecking)
        .accessibilityIdentifier("permission-guide-check-now")

        Spacer(minLength: 8)

        Button {
          coordinator.returnToPickVia()
        } label: {
          Text(L10n.tr("Return to PickVia"))
        }
        .buttonStyle(PermissionGuideActionButtonStyle(prominent: true))
        .accessibilityIdentifier("permission-guide-return")

      case .completed:
        Spacer()
        Button {
          coordinator.returnToPickVia()
        } label: {
          Text(L10n.tr("Return to PickVia"))
        }
        .buttonStyle(PermissionGuideActionButtonStyle(prominent: true))
        .accessibilityIdentifier("permission-guide-return")
      }
    }
  }

  private func headerIconName(for phase: PermissionGuidePhase) -> String {
    switch phase {
    case .waiting: "lock.shield.fill"
    case .completed: "checkmark.circle.fill"
    case .failed: "exclamationmark.triangle.fill"
    }
  }

  private func headerIconColor(for phase: PermissionGuidePhase) -> Color {
    switch phase {
    case .waiting: .orange
    case .completed: .green
    case .failed: .red
    }
  }

  private func headerTitle(for session: PermissionGuideSession) -> String {
    switch (session.kind, session.phase) {
    case (.filesAndFolders, .waiting), (.filesAndFolders, .failed):
      L10n.tr("Allow Profile Access")
    case (.filesAndFolders, .completed):
      L10n.tr("Profile Access Allowed")
    case (.safariAccessibility, .waiting):
      L10n.tr("Allow {0}", L10n.tr(MacOSControlPermission.name))
    case (.safariAccessibility, .completed):
      L10n.tr("Safari Profiles Ready")
    case (.safariAccessibility, .failed):
      L10n.tr("{0} Needs Attention", L10n.tr(MacOSControlPermission.name))
    }
  }

  private func systemSettingsPaneName(for kind: PermissionGuideKind) -> String {
    switch kind {
    case .filesAndFolders:
      L10n.tr("Files & Folders")
    case .safariAccessibility:
      L10n.tr(MacOSControlPermission.name)
    }
  }

  private func stepStrings(for kind: PermissionGuideKind) -> [String] {
    switch kind {
    case .filesAndFolders:
      return [
        L10n.tr("In System Settings, expand PickVia and turn on each browser below."),
        L10n.tr("Keep this guide open. PickVia updates automatically."),
      ]
    case .safariAccessibility:
      return [
        L10n.tr("In System Settings, turn on the switch next to PickVia."),
        L10n.tr("Keep this guide open. PickVia refreshes Safari automatically."),
      ]
    }
  }

  private func safariCompletionText(foundProfileCount: Int) -> String {
    switch foundProfileCount {
    case 0:
      L10n.tr("Permission granted. No Safari profiles were found.")
    case 1:
      L10n.tr("Permission granted and discovered 1 Safari profile.")
    default:
      L10n.tr("Permission granted and discovered {0} Safari profiles.", String(foundProfileCount))
    }
  }
}

private struct PickViaAppIconView: View {
  let size: CGFloat

  var body: some View {
    Group {
      if let app = NSApp, let icon = app.applicationIconImage {
        Image(nsImage: icon)
          .resizable()
          .scaledToFit()
      } else {
        Image(systemName: "app.badge.checkmark.fill")
          .resizable()
          .scaledToFit()
          .symbolRenderingMode(.hierarchical)
          .foregroundStyle(Color.accentColor)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

private enum SystemToggleState: Equatable {
  case animatedWaiting(animate: Bool)
  case on
}

private struct SystemToggleMockup: View {
  let state: SystemToggleState
  let reducesMotion: Bool
  @State private var pulseOn = false

  private var isOn: Bool {
    switch state {
    case .on:
      true
    case .animatedWaiting(let animate):
      animate ? pulseOn : true
    }
  }

  var body: some View {
    ZStack(alignment: isOn ? .trailing : .leading) {
      Capsule()
        .fill(isOn ? Color.accentColor : Color.secondary.opacity(0.28))
        .frame(width: 34, height: 20)
      Circle()
        .fill(Color.white)
        .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
        .frame(width: 16, height: 16)
        .padding(.horizontal, 2)
    }
    .overlay(
      Capsule()
        .strokeBorder(
          state == .on ? Color.clear : Color.accentColor.opacity(0.45),
          lineWidth: state == .on ? 0 : 1
        )
    )
    .task(id: state) {
      guard case .animatedWaiting(let animate) = state, animate, !reducesMotion else {
        pulseOn = true
        return
      }
      pulseOn = false
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(650))
        guard !Task.isCancelled else { break }
        withAnimation(.easeInOut(duration: 0.35)) {
          pulseOn = true
        }
        try? await Task.sleep(for: .milliseconds(1200))
        guard !Task.isCancelled else { break }
        withAnimation(.easeInOut(duration: 0.35)) {
          pulseOn = false
        }
      }
    }
    .accessibilityHidden(true)
  }
}

/// High-contrast button styling that does not dim when the panel is non-activating.
private struct PermissionGuideActionButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled
  let prominent: Bool
  @State private var isHovered = false

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    let backgroundColor: Color =
      if prominent {
        Color.accentColor.opacity(configuration.isPressed ? 0.8 : (isHovered ? 0.92 : 1))
      } else {
        Color.primary.opacity(configuration.isPressed ? 0.16 : (isHovered ? 0.12 : 0.08))
      }

    configuration.label
      .font(.callout.weight(prominent ? .semibold : .medium))
      .foregroundStyle(prominent ? Color.white : Color.primary)
      .padding(.horizontal, 14)
      .padding(.vertical, 7)
      .background(shape.fill(backgroundColor))
      .overlay(
        shape.strokeBorder(
          prominent ? Color.clear : Color.primary.opacity(0.22),
          lineWidth: 1
        )
      )
      .contentShape(shape)
      .opacity(isEnabled ? 1 : 0.55)
      .onHover { hovering in
        isHovered = hovering
      }
  }
}
