import PickViaCore
import SwiftUI

/// Floating companion HUD that guides the user while granting macOS permissions in System Settings.
public struct PermissionGuideView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

  let coordinator: PermissionGuideCoordinator
  var usesLiquidGlass: Bool = true
  var reducesMotion: Bool = false
  var maxChecklistHeight: CGFloat = 200

  public init(
    coordinator: PermissionGuideCoordinator,
    usesLiquidGlass: Bool = true,
    reducesMotion: Bool = false,
    maxChecklistHeight: CGFloat = 200
  ) {
    self.coordinator = coordinator
    self.usesLiquidGlass = usesLiquidGlass
    self.reducesMotion = reducesMotion
    self.maxChecklistHeight = maxChecklistHeight
  }

  private var motionDisabled: Bool {
    reducesMotion || accessibilityReduceMotion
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
        PermissionToggleSchematicView(
          kind: session.kind,
          primaryItemTitle: session.items.first(where: { $0.status == .waiting })?.title
            ?? session.items.first?.title
        )
        stepsList(for: session.kind)
      }

      itemsChecklist(for: session.items)

      switch session.phase {
      case .waiting:
        EmptyView()
      case .completed:
        if let summary = session.completionSummary {
          completionCallout(summary)
        }
      case .failed(let message):
        Label(L10n.tr(message), systemImage: "exclamationmark.triangle.fill")
          .font(.caption)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("permission-guide-error")
      }

      footerButtons(for: session)
    }
    .padding(16)
    .frame(width: 336, alignment: .leading)
    .pickViaSurfaceCard(glass: usesLiquidGlass, cornerRadius: 18)
    .overlay(
      shape.strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
    )
    .accessibilityIdentifier("permission-guide-card")
  }

  private func header(for session: PermissionGuideSession) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: headerIconName(for: session.phase))
        .font(.title3.weight(.semibold))
        .foregroundStyle(headerIconColor(for: session.phase))
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 2) {
        Text(headerTitle(for: session))
          .font(.headline)
          .fixedSize(horizontal: false, vertical: true)
        if session.phase == .waiting {
          Text(L10n.tr("Follow these steps in System Settings"))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }

      Spacer(minLength: 8)

      Button {
        coordinator.dismiss()
      } label: {
        Image(systemName: "xmark.circle.fill")
          .font(.title3)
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
    VStack(alignment: .leading, spacing: 6) {
      ForEach(Array(stepStrings(for: kind).enumerated()), id: \.offset) { index, text in
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text("\(index + 1)")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 16, height: 16)
            .background(Circle().fill(Color.primary.opacity(0.08)))
          Text(text)
            .font(.caption)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }

  private func itemsChecklist(for items: [PermissionGuideItem]) -> some View {
    let stack = VStack(alignment: .leading, spacing: 6) {
      ForEach(items) { item in
        HStack(spacing: 8) {
          itemStatusIcon(for: item.status)
          Text(item.title)
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
          Spacer(minLength: 8)
          Text(itemStatusLabel(for: item.status))
            .font(.caption)
            .foregroundStyle(itemStatusColor(for: item.status))
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.primary.opacity(0.04))
        )
        .accessibilityIdentifier("permission-guide-item-\(item.id)")
      }
    }
    return ViewThatFits(in: .vertical) {
      stack.fixedSize(horizontal: false, vertical: true)
      ScrollView(.vertical) {
        stack
      }
      .frame(height: maxChecklistHeight)
    }
    .frame(maxHeight: maxChecklistHeight)
    .accessibilityIdentifier("permission-guide-status")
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
          .font(.caption)
          .foregroundStyle(.primary)
        }
        if removedCount > 0 {
          Text(RescanSummary(removedCount: removedCount).browserText)
            .font(.caption)
            .foregroundStyle(.secondary)
        } else if !recoveredBrowserNames.isEmpty && autoCleanEnabled {
          Text(L10n.tr("All browser profiles are up to date."))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        if !unreadableBrowserNames.isEmpty {
          Text(
            L10n.tr(
              "Could not read profile metadata for {0}. Existing targets were preserved.",
              unreadableBrowserNames.joined(separator: ", ")
            )
          )
          .font(.caption)
          .foregroundStyle(.orange)
        }
      case .safariAccessibility(let foundProfileCount):
        Text(safariCompletionText(foundProfileCount: foundProfileCount))
          .font(.caption)
          .foregroundStyle(.primary)
      }
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(Color.green.opacity(0.12))
    )
    .accessibilityIdentifier("permission-guide-completion")
  }

  private func footerButtons(for session: PermissionGuideSession) -> some View {
    PickViaGlassButtonGroup(glass: usesLiquidGlass, reducesMotion: motionDisabled) {
      switch session.phase {
      case .waiting:
        Button(L10n.tr("Open Settings")) {
          coordinator.reopenSystemSettings()
        }
        .pickViaSecondaryButtonStyle(glass: usesLiquidGlass)
        .accessibilityIdentifier("permission-guide-open-settings")

        Spacer(minLength: 4)

        Button {
          coordinator.checkNow()
        } label: {
          if session.isChecking {
            HStack(spacing: 6) {
              ProgressView().controlSize(.small)
              Text(L10n.tr("Checking…"))
            }
          } else {
            Text(L10n.tr("Check Now"))
          }
        }
        .pickViaProminentButtonStyle(glass: usesLiquidGlass)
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
            Text(L10n.tr("Check Now"))
          }
        }
        .pickViaSecondaryButtonStyle(glass: usesLiquidGlass)
        .disabled(session.isChecking)
        .accessibilityIdentifier("permission-guide-check-now")

        Spacer(minLength: 4)

        Button(L10n.tr("Return to PickVia")) {
          coordinator.returnToPickVia()
        }
        .pickViaProminentButtonStyle(glass: usesLiquidGlass)
        .accessibilityIdentifier("permission-guide-return")

      case .completed:
        Spacer()
        Button(L10n.tr("Return to PickVia")) {
          coordinator.returnToPickVia()
        }
        .pickViaProminentButtonStyle(glass: usesLiquidGlass)
        .accessibilityIdentifier("permission-guide-return")
      }
    }
  }

  private func headerIconName(for phase: PermissionGuidePhase) -> String {
    switch phase {
    case .waiting: "lock.shield"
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

  private func stepStrings(for kind: PermissionGuideKind) -> [String] {
    switch kind {
    case .filesAndFolders:
      return [
        L10n.tr("Find PickVia in Privacy & Security → Files & Folders."),
        L10n.tr("Expand PickVia and turn on access for each listed browser."),
        L10n.tr("Keep this guide open. PickVia checks automatically."),
      ]
    case .safariAccessibility:
      return [
        L10n.tr(
          "Find PickVia in Privacy & Security → {0}.",
          L10n.tr(MacOSControlPermission.name)
        ),
        L10n.tr("Turn on the switch next to PickVia."),
        L10n.tr("Keep this guide open. PickVia checks automatically."),
      ]
    }
  }

  @ViewBuilder
  private func itemStatusIcon(for status: PermissionGuideItemStatus) -> some View {
    switch status {
    case .waiting:
      Image(systemName: "clock.fill")
        .font(.caption)
        .foregroundStyle(.orange)
    case .granted:
      Image(systemName: "checkmark.circle.fill")
        .font(.caption)
        .foregroundStyle(.green)
    case .metadataUnreadable:
      Image(systemName: "exclamationmark.triangle.fill")
        .font(.caption)
        .foregroundStyle(.orange)
    }
  }

  private func itemStatusLabel(for status: PermissionGuideItemStatus) -> String {
    switch status {
    case .waiting: L10n.tr("Waiting…")
    case .granted: L10n.tr("Allowed")
    case .metadataUnreadable: L10n.tr("Unreadable")
    }
  }

  private func itemStatusColor(for status: PermissionGuideItemStatus) -> Color {
    switch status {
    case .waiting: .orange
    case .granted: .green
    case .metadataUnreadable: .orange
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

/// Compact vector schematic illustrating the macOS System Settings switch layout.
private struct PermissionToggleSchematicView: View {
  let kind: PermissionGuideKind
  let primaryItemTitle: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        if kind == .filesAndFolders {
          Image(systemName: "chevron.down")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        Image(systemName: "app.dashed")
          .font(.caption)
          .foregroundStyle(.secondary)
        Text("PickVia")
          .font(.caption.weight(.semibold))
        Spacer()
        if kind == .safariAccessibility {
          VectorTogglePill()
        }
      }

      if kind == .filesAndFolders {
        HStack(spacing: 8) {
          Image(systemName: "folder.fill")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.leading, 16)
          Text(primaryItemTitle ?? L10n.tr("Browser Profiles"))
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Spacer()
          VectorTogglePill()
        }
      }
    }
    .padding(10)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(Color.primary.opacity(0.05))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
    )
    .accessibilityHidden(true)
  }
}

private struct VectorTogglePill: View {
  var body: some View {
    ZStack(alignment: .trailing) {
      Capsule()
        .fill(Color.green)
        .frame(width: 28, height: 16)
      Circle()
        .fill(Color.white)
        .frame(width: 12, height: 12)
        .padding(.trailing, 2)
    }
  }
}
