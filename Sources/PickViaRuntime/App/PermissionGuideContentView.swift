import AppKit
import PickViaCore

/// Pure AppKit floating companion HUD mirroring System Settings permission panes.
@MainActor
final class PermissionGuideContentView: NSView {
  static let cardWidth: CGFloat = 416
  static let cornerRadius: CGFloat = 22
  private static let outerPadding: CGFloat = 20
  private static let sectionSpacing: CGFloat = 14
  private static let estimatedRowHeight: CGFloat = 42

  private weak var coordinator: PermissionGuideCoordinator?
  private let controlPermissionEra: MacOSControlPermission.Era
  private var usesLiquidGlass: Bool
  private var reducesMotion: Bool
  private var maxChecklistHeight: CGFloat
  private var maxCardHeight: CGFloat?

  private var surfaceView: NSView?
  private var surfaceUsesGlass: Bool?
  private let bodyContainer = PermissionFlippedView()

  private let headerIconView = NSImageView()
  private let titleLabel = NSTextField(wrappingLabelWithString: "")
  private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
  private let closeButton = NSButton()

  private let preFramingLabel = NSTextField(wrappingLabelWithString: "")
  private let disclosureBox = PermissionBorderedBoxView(cornerRadius: 12, fillAlpha: 0.72, borderAlpha: 0.10, useControlBackground: true)
  private let disclosureSummaryLabel = NSTextField(wrappingLabelWithString: "")
  private var disclosureBulletLabels: [NSTextField] = []
  private let viewSourceButton = PermissionQuietLinkButton()

  private let checklistCaptionLabel = NSTextField(labelWithString: "")
  private var stepBadges: [PermissionStepBadgeView] = []
  private var stepLabels: [NSTextField] = []

  private let breadcrumbIcon = NSImageView()
  private let breadcrumbPrivacy = NSTextField(labelWithString: "")
  private let breadcrumbChevron = NSImageView()
  private let breadcrumbPane = NSTextField(labelWithString: "")

  private let statusCard = PermissionBorderedBoxView(cornerRadius: 14, fillAlpha: 0.82, borderAlpha: 0.10, useControlBackground: true)
  private let pickViaAppIcon = NSImageView()
  private let pickViaTitle = NSTextField(labelWithString: "PickVia")
  private let safari273PrimaryLabel = NSTextField(wrappingLabelWithString: "")
  private let safari273NoteLabel = NSTextField(wrappingLabelWithString: "")
  private var safariRowControlView: PermissionGuideToggleRowControlView?

  private let rowsScrollView = NSScrollView()
  private let rowsDocumentView = PermissionFlippedView()
  private var browserRowViews: [PermissionGuideChecklistRowView] = []
  private var toggleViews: [PermissionGuideToggleMockupView] = []

  private let completionBox = PermissionCompletionBoxView()
  private var completionLabels: [NSTextField] = []

  private let errorIcon = NSImageView()
  private let errorLabel = NSTextField(wrappingLabelWithString: "")

  private let waitingSpinner = NSProgressIndicator()
  private let waitingArrowIcon = NSImageView()
  private let waitingStatusLabel = NSTextField(labelWithString: "")

  private let primaryButton = PermissionCapsuleButton(prominent: true)
  private let secondaryButton = PermissionCapsuleButton(prominent: false)

  private var isChecklistScrollable = false
  private var activeSafariID: String?

  var hasToggleMockupForTesting: Bool { !toggleViews.isEmpty }
  var isDisclosureVisibleForTesting: Bool { !disclosureBox.isHidden }
  var titleTextForTesting: String { titleLabel.stringValue }
  var subtitleTextForTesting: String { subtitleLabel.isHidden ? "" : subtitleLabel.stringValue }
  var breadcrumbPaneTextForTesting: String { breadcrumbPane.isHidden ? "" : breadcrumbPane.stringValue }
  var disclosureTextsForTesting: [String] {
    guard !disclosureBox.isHidden else { return [] }
    return [preFramingLabel.stringValue, disclosureSummaryLabel.stringValue]
      + disclosureBulletLabels.map(\.stringValue)
      + [viewSourceButton.titleText]
  }
  var waitingGuidanceTextsForTesting: [String] {
    var result: [String] = []
    if !stepLabels.isEmpty {
      result.append(contentsOf: stepLabels.map { Self.plainGuidanceText($0.stringValue) })
    }
    if !checklistCaptionLabel.isHidden {
      result.append(checklistCaptionLabel.stringValue)
    }
    if !safari273PrimaryLabel.isHidden {
      result.append(Self.plainGuidanceText(safari273PrimaryLabel.stringValue))
    }
    if !safari273NoteLabel.isHidden {
      result.append(safari273NoteLabel.stringValue)
    }
    if !waitingStatusLabel.isHidden {
      result.append(waitingStatusLabel.stringValue)
    }
    return result
  }
  var checklistHasVerticalScrollerForTesting: Bool { rowsScrollView.hasVerticalScroller }
  var checklistVisibleWidthForTesting: CGFloat { rowsScrollView.contentView.bounds.width }
  var firstChecklistRowStatusRightEdgeForTesting: CGFloat? {
    browserRowViews.first?.statusColumnRightEdgeForTesting
  }
  var hasVisibleContinueButtonForTesting: Bool {
    !primaryButton.isHidden && primaryButton.accessibilityIdentifier() == "permission-guide-continue"
  }
  var hasVisibleCancelButtonForTesting: Bool {
    !secondaryButton.isHidden && secondaryButton.accessibilityIdentifier() == "permission-guide-cancel"
  }
  var hasVisibleCheckNowButtonForTesting: Bool {
    (!primaryButton.isHidden && primaryButton.accessibilityIdentifier() == "permission-guide-check-now")
      || (!secondaryButton.isHidden && secondaryButton.accessibilityIdentifier() == "permission-guide-check-now")
  }
  var hasVisibleOpenSettingsButtonForTesting: Bool {
    !secondaryButton.isHidden && secondaryButton.accessibilityIdentifier() == "permission-guide-open-settings"
  }
  var viewSourceButtonFrameForTesting: NSRect { viewSourceButton.frame }
  var breadcrumbPaneFrameForTesting: NSRect { breadcrumbPane.frame }
  var breadcrumbPrivacyFrameForTesting: NSRect { breadcrumbPrivacy.frame }

  override var isFlipped: Bool { true }

  init(
    coordinator: PermissionGuideCoordinator,
    usesLiquidGlass: Bool,
    reducesMotion: Bool,
    maxChecklistHeight: CGFloat,
    maxCardHeight: CGFloat? = nil,
    controlPermissionEra: MacOSControlPermission.Era = MacOSControlPermission.currentEra
  ) {
    self.coordinator = coordinator
    self.controlPermissionEra = controlPermissionEra
    self.usesLiquidGlass = usesLiquidGlass
    self.reducesMotion = reducesMotion
    self.maxChecklistHeight = maxChecklistHeight
    self.maxCardHeight = maxCardHeight
    super.init(frame: NSRect(x: 0, y: 0, width: Self.cardWidth, height: 320))
    setupViews()
    applyState()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func update(
    coordinator: PermissionGuideCoordinator,
    usesLiquidGlass: Bool,
    reducesMotion: Bool,
    maxChecklistHeight: CGFloat,
    maxCardHeight: CGFloat? = nil
  ) {
    self.coordinator = coordinator
    self.usesLiquidGlass = usesLiquidGlass
    self.reducesMotion = reducesMotion
    self.maxChecklistHeight = maxChecklistHeight
    self.maxCardHeight = maxCardHeight
    applyState()
  }

  func stopAnimations() {
    for toggle in toggleViews {
      toggle.stopAnimating()
    }
    waitingSpinner.stopAnimation(nil)
  }

  func requiredHeight(forWidth width: CGFloat) -> CGFloat {
    computeLayout(forWidth: width).totalHeight
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    layoutContent()
  }

  override func layout() {
    super.layout()
    layoutContent()
  }

  private func setupViews() {
    wantsLayer = true
    // Clip the root backing layer to the continuous card shape so NSGlassEffectView's
    // rectangular internal hosting layer cannot bleed past the rounded corners or
    // cause WindowServer to draw square key-window borders/shadows on macOS 26+.
    if let layer {
      layer.cornerRadius = Self.cornerRadius
      layer.cornerCurve = .continuous
      layer.masksToBounds = true
    }
    setAccessibilityIdentifier("permission-guide-card")

    headerIconView.imageScaling = .scaleProportionallyDown
    headerIconView.setAccessibilityElement(false)
    bodyContainer.addSubview(headerIconView)

    titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
    titleLabel.textColor = .labelColor
    titleLabel.maximumNumberOfLines = 0
    bodyContainer.addSubview(titleLabel)

    subtitleLabel.font = .systemFont(ofSize: 12)
    subtitleLabel.textColor = .secondaryLabelColor
    subtitleLabel.maximumNumberOfLines = 0
    bodyContainer.addSubview(subtitleLabel)

    checklistCaptionLabel.font = .systemFont(ofSize: 12, weight: .semibold)
    checklistCaptionLabel.textColor = .secondaryLabelColor
    checklistCaptionLabel.isHidden = true
    bodyContainer.addSubview(checklistCaptionLabel)

    closeButton.isBordered = false
    closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 17, weight: .regular))
    closeButton.contentTintColor = .secondaryLabelColor
    closeButton.target = self
    closeButton.action = #selector(closePressed)
    closeButton.setAccessibilityIdentifier("permission-guide-close")
    bodyContainer.addSubview(closeButton)

    preFramingLabel.font = .systemFont(ofSize: 12)
    preFramingLabel.textColor = .secondaryLabelColor
    preFramingLabel.maximumNumberOfLines = 0
    bodyContainer.addSubview(preFramingLabel)

    disclosureBox.setAccessibilityIdentifier("permission-guide-safari-disclosure")
    bodyContainer.addSubview(disclosureBox)

    disclosureSummaryLabel.font = .systemFont(ofSize: 12)
    disclosureSummaryLabel.textColor = .labelColor
    disclosureSummaryLabel.maximumNumberOfLines = 0
    disclosureBox.addSubview(disclosureSummaryLabel)
    disclosureBox.addSubview(viewSourceButton)

    breadcrumbIcon.image = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: nil)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
    breadcrumbIcon.contentTintColor = .controlAccentColor
    bodyContainer.addSubview(breadcrumbIcon)

    breadcrumbPrivacy.font = .systemFont(ofSize: 12, weight: .medium)
    breadcrumbPrivacy.textColor = .secondaryLabelColor
    breadcrumbPrivacy.usesSingleLineMode = true
    breadcrumbPrivacy.lineBreakMode = .byTruncatingTail
    bodyContainer.addSubview(breadcrumbPrivacy)

    breadcrumbChevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
    breadcrumbChevron.contentTintColor = .tertiaryLabelColor
    bodyContainer.addSubview(breadcrumbChevron)

    breadcrumbPane.font = .systemFont(ofSize: 12, weight: .semibold)
    breadcrumbPane.textColor = .labelColor
    breadcrumbPane.usesSingleLineMode = true
    breadcrumbPane.lineBreakMode = .byTruncatingTail
    bodyContainer.addSubview(breadcrumbPane)

    statusCard.setAccessibilityIdentifier("permission-guide-status")
    bodyContainer.addSubview(statusCard)

    pickViaAppIcon.image = Self.pickViaIconImage()
    pickViaAppIcon.imageScaling = .scaleProportionallyUpOrDown
    pickViaAppIcon.setAccessibilityElement(false)
    statusCard.addSubview(pickViaAppIcon)

    pickViaTitle.font = .systemFont(ofSize: 13, weight: .semibold)
    pickViaTitle.textColor = .labelColor
    statusCard.addSubview(pickViaTitle)

    safari273PrimaryLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
    safari273PrimaryLabel.textColor = .labelColor
    safari273PrimaryLabel.maximumNumberOfLines = 0
    statusCard.addSubview(safari273PrimaryLabel)

    safari273NoteLabel.font = .systemFont(ofSize: 11.5)
    safari273NoteLabel.textColor = .secondaryLabelColor
    safari273NoteLabel.maximumNumberOfLines = 0
    statusCard.addSubview(safari273NoteLabel)

    rowsScrollView.drawsBackground = false
    rowsScrollView.borderType = .noBorder
    rowsScrollView.hasVerticalScroller = false
    rowsScrollView.hasHorizontalScroller = false
    rowsScrollView.autohidesScrollers = true
    rowsScrollView.scrollerStyle = .overlay
    rowsScrollView.documentView = rowsDocumentView
    statusCard.addSubview(rowsScrollView)

    completionBox.setAccessibilityIdentifier("permission-guide-completion")
    bodyContainer.addSubview(completionBox)

    errorIcon.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
    errorIcon.contentTintColor = .systemRed
    bodyContainer.addSubview(errorIcon)

    errorLabel.font = .systemFont(ofSize: 12)
    errorLabel.textColor = .systemRed
    errorLabel.maximumNumberOfLines = 0
    errorLabel.setAccessibilityIdentifier("permission-guide-error")
    bodyContainer.addSubview(errorLabel)

    waitingSpinner.style = .spinning
    waitingSpinner.controlSize = .small
    waitingSpinner.isDisplayedWhenStopped = false
    waitingSpinner.isHidden = true
    bodyContainer.addSubview(waitingSpinner)

    waitingArrowIcon.imageScaling = .scaleProportionallyDown
    waitingArrowIcon.contentTintColor = .controlAccentColor
    waitingArrowIcon.setAccessibilityElement(false)
    waitingArrowIcon.isHidden = true
    bodyContainer.addSubview(waitingArrowIcon)

    waitingStatusLabel.font = .systemFont(ofSize: 12, weight: .medium)
    waitingStatusLabel.textColor = .secondaryLabelColor
    waitingStatusLabel.lineBreakMode = .byTruncatingTail
    waitingStatusLabel.maximumNumberOfLines = 1
    waitingStatusLabel.setAccessibilityIdentifier("permission-guide-waiting-status")
    waitingStatusLabel.isHidden = true
    bodyContainer.addSubview(waitingStatusLabel)

    bodyContainer.addSubview(secondaryButton)
    bodyContainer.addSubview(primaryButton)
  }

  private func ensureSurfaceView() {
    let wantGlass: Bool
    if #available(macOS 26.0, *), usesLiquidGlass {
      wantGlass = true
    } else {
      wantGlass = false
    }
    if surfaceUsesGlass == wantGlass, surfaceView != nil { return }

    bodyContainer.removeFromSuperview()
    surfaceView?.removeFromSuperview()
    surfaceUsesGlass = wantGlass

    if #available(macOS 26.0, *), wantGlass {
      let glass = NSGlassEffectView(frame: bounds)
      glass.style = .regular
      glass.cornerRadius = Self.cornerRadius
      glass.contentView = bodyContainer
      addSubview(glass)
      surfaceView = glass
    } else {
      let backdrop = PermissionSurfaceVisualEffectView(cornerRadius: Self.cornerRadius)
      backdrop.frame = bounds
      backdrop.addSubview(bodyContainer)
      addSubview(backdrop)
      surfaceView = backdrop
    }
  }

  private func applyState() {
    ensureSurfaceView()
    stopAnimations()
    for view in stepBadges { view.removeFromSuperview() }
    for view in stepLabels { view.removeFromSuperview() }
    stepBadges.removeAll()
    stepLabels.removeAll()
    for view in browserRowViews { view.removeFromSuperview() }
    browserRowViews.removeAll()
    toggleViews.removeAll()
    safariRowControlView?.removeFromSuperview()
    safariRowControlView = nil
    for view in completionLabels { view.removeFromSuperview() }
    completionLabels.removeAll()
    for view in disclosureBulletLabels { view.removeFromSuperview() }
    disclosureBulletLabels.removeAll()

    guard let session = coordinator?.session else {
      bodyContainer.isHidden = true
      return
    }
    bodyContainer.isHidden = false

    let isRTL = L10n.isRightToLeft(L10n.currentCode)
    let direction: NSUserInterfaceLayoutDirection = isRTL ? .rightToLeft : .leftToRight
    userInterfaceLayoutDirection = direction
    bodyContainer.userInterfaceLayoutDirection = direction

    let isSafari = session.kind == .safariAccessibility
    let isFilesWaiting = session.kind == .filesAndFolders && session.phase == .waiting
    let isSafariExplaining = isSafari && session.phase == .explaining
    let isSafari273Waiting =
      isSafari && session.phase == .waiting && controlPermissionEra == .systemAndAppProtectionOverride
    let isSafariLegacyWaiting =
      isSafari && session.phase == .waiting && controlPermissionEra != .systemAndAppProtectionOverride
    let showsBreadcrumb =
      isFilesWaiting || isSafari273Waiting || isSafariLegacyWaiting
    let showsStatusCard = showsBreadcrumb

    let (iconName, iconColor): (String, NSColor) = switch session.phase {
    case .explaining: ("lock.shield.fill", .secondaryLabelColor)
    case .waiting: ("lock.shield.fill", isSafari ? .controlAccentColor : .systemOrange)
    case .completed: ("checkmark.circle.fill", .systemGreen)
    case .failed: ("exclamationmark.triangle.fill", .systemRed)
    }
    headerIconView.image = NSImage(systemSymbolName: iconName, accessibilityDescription: nil)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
    headerIconView.contentTintColor = iconColor

    titleLabel.stringValue = headerTitle(for: session)
    if isSafariExplaining {
      subtitleLabel.isHidden = false
      subtitleLabel.stringValue = L10n.tr("Requested only when Safari profiles are enabled.")
    } else if isFilesWaiting {
      subtitleLabel.isHidden = false
      subtitleLabel.stringValue = L10n.tr(
        "Reads only your profile list locally. No browsing history, cookies, or uploads."
      )
    } else if session.kind == .filesAndFolders && session.phase == .completed {
      if case .filesAndFolders(_, _, let unreadable, _) = session.completionSummary, unreadable.isEmpty {
        subtitleLabel.isHidden = false
        subtitleLabel.stringValue = L10n.tr("All browser profiles are now available in PickVia.")
      } else {
        subtitleLabel.isHidden = true
        subtitleLabel.stringValue = ""
      }
    } else if session.phase == .waiting {
      subtitleLabel.isHidden = false
      subtitleLabel.stringValue = L10n.tr("Follow these steps in System Settings")
    } else if isSafari && session.phase == .completed {
      subtitleLabel.isHidden = false
      subtitleLabel.stringValue = L10n.tr("Permission detected automatically.")
    } else {
      subtitleLabel.isHidden = true
      subtitleLabel.stringValue = ""
    }
    let closeTitle = L10n.tr("Close")
    closeButton.toolTip = closeTitle
    closeButton.setAccessibilityLabel(closeTitle)

    preFramingLabel.isHidden = !isSafariExplaining
    disclosureBox.isHidden = !isSafariExplaining
    if isSafariExplaining {
      preFramingLabel.stringValue = L10n.tr(
        "macOS shows a broad security warning because Safari has no direct API for opening a specific profile."
      )
      disclosureSummaryLabel.stringValue = L10n.tr(
        "PickVia opens a new window in the Safari profile you chose and enters the link you clicked."
      )
      let scopeLine = controlPermissionEra == .systemAndAppProtectionOverride
        ? L10n.tr("Only accesses Safari (you can limit access to Safari in macOS).")
        : L10n.tr("Only accesses Safari.")
      let bullets = [
        L10n.tr("Never reads existing tabs, page content, or browsing history."),
        scopeLine,
        L10n.tr("No link history or telemetry."),
      ]
      for text in bullets {
        let label = NSTextField(wrappingLabelWithString: "· " + text)
        label.font = .systemFont(ofSize: 11.5)
        label.textColor = .secondaryLabelColor
        label.maximumNumberOfLines = 0
        disclosureBox.addSubview(label)
        disclosureBulletLabels.append(label)
      }
      viewSourceButton.configure(
        title: L10n.tr("View source on GitHub"),
        identifier: "permission-guide-view-source",
        target: self,
        action: #selector(viewSourcePressed)
      )
    }

    checklistCaptionLabel.isHidden = !isFilesWaiting
    checklistCaptionLabel.stringValue = isFilesWaiting ? L10n.tr("Inside PickVia:") : ""

    if isFilesWaiting {
      let steps = filesAndFoldersStepStrings()
      let stepFont = NSFont.systemFont(ofSize: 13, weight: .regular)
      for (index, text) in steps.enumerated() {
        let badge = PermissionStepBadgeView(number: index + 1)
        let label = NSTextField(wrappingLabelWithString: "")
        label.font = stepFont
        label.textColor = .labelColor
        label.maximumNumberOfLines = 0
        if index == 0 {
          label.attributedStringValue = Self.attributedTextWithPickViaIcon(
            text,
            font: stepFont,
            color: .labelColor
          )
          label.setAccessibilityValue(text)
        } else {
          label.stringValue = text
        }
        bodyContainer.addSubview(badge)
        bodyContainer.addSubview(label)
        stepBadges.append(badge)
        stepLabels.append(label)
      }
    } else if isSafariLegacyWaiting {
      for (index, text) in legacySafariStepStrings().enumerated() {
        let badge = PermissionStepBadgeView(number: index + 1)
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .labelColor
        label.maximumNumberOfLines = 0
        bodyContainer.addSubview(badge)
        bodyContainer.addSubview(label)
        stepBadges.append(badge)
        stepLabels.append(label)
      }
    }

    breadcrumbIcon.isHidden = !showsBreadcrumb
    breadcrumbPrivacy.isHidden = !showsBreadcrumb
    breadcrumbChevron.isHidden = !showsBreadcrumb
    breadcrumbPane.isHidden = !showsBreadcrumb
    if showsBreadcrumb {
      breadcrumbPrivacy.stringValue = L10n.tr("Privacy & Security")
      breadcrumbPane.stringValue = systemSettingsPaneName(for: session.kind)
    } else {
      breadcrumbPrivacy.stringValue = ""
      breadcrumbPane.stringValue = ""
    }

    statusCard.isHidden = !showsStatusCard
    if !showsStatusCard {
      pickViaAppIcon.isHidden = true
      pickViaTitle.isHidden = true
      rowsScrollView.isHidden = true
      safari273PrimaryLabel.isHidden = true
      safari273NoteLabel.isHidden = true
      isChecklistScrollable = false
      activeSafariID = nil
    } else {
      switch session.kind {
      case .filesAndFolders:
        pickViaAppIcon.isHidden = true
        pickViaTitle.isHidden = true
        rowsScrollView.isHidden = false
        safari273PrimaryLabel.isHidden = true
        safari273NoteLabel.isHidden = true
        activeSafariID = nil
        for (index, item) in session.items.enumerated() {
          let row = PermissionGuideChecklistRowView(
            item: item,
            showsDivider: index < session.items.count - 1
          )
          rowsDocumentView.addSubview(row)
          browserRowViews.append(row)
        }
        let maxVisible = max(2, Int(maxChecklistHeight / Self.estimatedRowHeight))
        isChecklistScrollable = session.items.count > maxVisible
        rowsScrollView.hasVerticalScroller = isChecklistScrollable

      case .safariAccessibility:
        rowsScrollView.isHidden = true
        rowsScrollView.hasVerticalScroller = false
        isChecklistScrollable = false
        if isSafari273Waiting {
          pickViaAppIcon.isHidden = true
          pickViaTitle.isHidden = true
          safari273PrimaryLabel.isHidden = false
          safari273NoteLabel.isHidden = false
          let primaryFont = NSFont.systemFont(ofSize: 12.5, weight: .medium)
          let primaryText = L10n.tr(
            "In System & App Protection Override, click (i) next to PickVia, then choose Apps and allow Safari."
          )
          safari273PrimaryLabel.attributedStringValue = Self.attributedTextWithPickViaIcon(
            primaryText,
            font: primaryFont,
            color: .labelColor
          )
          safari273PrimaryLabel.setAccessibilityValue(primaryText)
          safari273NoteLabel.stringValue = L10n.tr(
            "You do not need to enable full Mac control. PickVia updates automatically once Safari is allowed."
          )
          activeSafariID = session.items.first?.id
        } else {
          pickViaAppIcon.isHidden = false
          pickViaTitle.isHidden = false
          safari273PrimaryLabel.isHidden = true
          safari273NoteLabel.isHidden = true
          if let safariItem = session.items.first {
            activeSafariID = safariItem.id
            let toggle = PermissionGuideToggleMockupView(
              status: safariItem.status,
              reducesMotion: reducesMotion
            )
            toggleViews.append(toggle)
            let controlCol = PermissionGuideToggleRowControlView(status: safariItem.status, toggleView: toggle)
            statusCard.setAccessibilityIdentifier("permission-guide-status")
            controlCol.setAccessibilityIdentifier("permission-guide-item-\(safariItem.id)")
            statusCard.addSubview(controlCol)
            safariRowControlView = controlCol
          } else {
            activeSafariID = nil
          }
        }
      }
    }

    if session.phase == .completed, let summary = session.completionSummary {
      completionBox.isHidden = false
      populateCompletionLabels(summary)
    } else {
      completionBox.isHidden = true
    }

    if case .failed(let message) = session.phase {
      errorIcon.isHidden = false
      errorLabel.isHidden = false
      errorLabel.stringValue = L10n.tr(message)
    } else {
      errorIcon.isHidden = true
      errorLabel.isHidden = true
      errorLabel.stringValue = ""
    }

    applyFooterButtons(for: session)
    needsLayout = true
    layoutContent()
  }

  private func populateCompletionLabels(_ summary: PermissionGuideCompletionSummary) {
    func add(_ text: String, font: NSFont, color: NSColor) {
      let label = NSTextField(wrappingLabelWithString: text)
      label.font = font
      label.textColor = color
      label.maximumNumberOfLines = 0
      completionBox.addSubview(label)
      completionLabels.append(label)
    }

    switch summary {
    case .filesAndFolders(let recovered, let removedCount, let unreadable, let autoClean):
      if !recovered.isEmpty {
        add(
          L10n.tr("Restored profile access for {0}.", recovered.joined(separator: ", ")),
          font: .systemFont(ofSize: 12, weight: .medium),
          color: .labelColor
        )
      }
      if removedCount > 0 {
        add(
          RescanSummary(removedCount: removedCount).browserText,
          font: .systemFont(ofSize: 11.5),
          color: .secondaryLabelColor
        )
      } else if !recovered.isEmpty && autoClean {
        add(
          L10n.tr("All browser profiles are up to date."),
          font: .systemFont(ofSize: 11.5),
          color: .secondaryLabelColor
        )
      }
      if !unreadable.isEmpty {
        add(
          L10n.tr(
            "Could not read profile metadata for {0}. Existing targets were preserved.",
            unreadable.joined(separator: ", ")
          ),
          font: .systemFont(ofSize: 11.5),
          color: .systemOrange
        )
      }
    case .safariAccessibility(let count):
      add(
        safariCompletionText(foundProfileCount: count),
        font: .systemFont(ofSize: 12, weight: .medium),
        color: .labelColor
      )
    }
  }

  private func applyFooterButtons(for session: PermissionGuideSession) {
    let isRTL = L10n.isRightToLeft(L10n.currentCode)
    switch session.phase {
    case .waiting:
      waitingStatusLabel.isHidden = false
      if session.isChecking {
        waitingStatusLabel.stringValue = L10n.tr("Checking…")
        waitingArrowIcon.isHidden = true
        waitingSpinner.isHidden = false
        waitingSpinner.startAnimation(nil)
      } else {
        if session.kind == .safariAccessibility {
          waitingStatusLabel.stringValue = controlPermissionEra == .systemAndAppProtectionOverride
            ? L10n.tr("Allow Safari in System Settings")
            : L10n.tr("Turn on PickVia in System Settings")
        } else {
          waitingStatusLabel.stringValue = L10n.tr("Turn on in System Settings")
        }
        waitingSpinner.stopAnimation(nil)
        waitingSpinner.isHidden = true
        waitingArrowIcon.image = NSImage(
          systemSymbolName: isRTL ? "arrow.right" : "arrow.left",
          accessibilityDescription: nil
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        waitingArrowIcon.isHidden = false
      }
      secondaryButton.isHidden = false
      secondaryButton.configure(
        title: L10n.tr("Open Settings"),
        systemImage: nil,
        trailingSystemImage: "arrow.up.right",
        isChecking: false,
        identifier: "permission-guide-open-settings",
        target: self,
        action: #selector(openSettingsPressed)
      )
      secondaryButton.isEnabled = true
      primaryButton.isHidden = true

    case .explaining:
      waitingSpinner.stopAnimation(nil)
      waitingSpinner.isHidden = true
      waitingArrowIcon.isHidden = true
      waitingStatusLabel.isHidden = true

      secondaryButton.isHidden = false
      secondaryButton.configure(
        title: L10n.tr("Cancel"),
        systemImage: nil,
        isChecking: false,
        identifier: "permission-guide-cancel",
        target: self,
        action: #selector(closePressed)
      )
      secondaryButton.isEnabled = true

      primaryButton.isHidden = false
      primaryButton.configure(
        title: L10n.tr("Continue"),
        systemImage: nil,
        isChecking: false,
        identifier: "permission-guide-continue",
        target: self,
        action: #selector(continuePressed)
      )
      primaryButton.isEnabled = true

    case .failed:
      waitingSpinner.stopAnimation(nil)
      waitingSpinner.isHidden = true
      waitingArrowIcon.isHidden = true
      waitingStatusLabel.isHidden = true

      secondaryButton.isHidden = false
      secondaryButton.configure(
        title: session.isChecking ? L10n.tr("Checking…") : L10n.tr("Check Now"),
        systemImage: session.isChecking ? nil : "arrow.clockwise",
        isChecking: session.isChecking,
        identifier: "permission-guide-check-now",
        target: self,
        action: #selector(checkNowPressed)
      )
      secondaryButton.isEnabled = !session.isChecking

      primaryButton.isHidden = false
      primaryButton.configure(
        title: L10n.tr("Return to PickVia"),
        systemImage: nil,
        isChecking: false,
        identifier: "permission-guide-return",
        target: self,
        action: #selector(returnPressed)
      )
      primaryButton.isEnabled = true

    case .completed:
      waitingSpinner.stopAnimation(nil)
      waitingSpinner.isHidden = true
      waitingArrowIcon.isHidden = true
      waitingStatusLabel.isHidden = true

      secondaryButton.isHidden = true
      primaryButton.isHidden = false
      primaryButton.configure(
        title: L10n.tr("Return to PickVia"),
        systemImage: nil,
        isChecking: false,
        identifier: "permission-guide-return",
        target: self,
        action: #selector(returnPressed)
      )
      primaryButton.isEnabled = true
    }
  }

  private struct ComputedLayout {
    let headerHeight: CGFloat
    let titleHeight: CGFloat
    let subtitleHeight: CGFloat
    let preFramingHeight: CGFloat
    let disclosureBoxHeight: CGFloat
    let disclosureSummaryHeight: CGFloat
    let disclosureBulletHeights: [CGFloat]
    let viewSourceHeight: CGFloat
    let stepHeights: [CGFloat]
    let breadcrumbHeight: CGFloat
    let checklistCaptionHeight: CGFloat
    let safari273PrimaryHeight: CGFloat
    let safari273NoteHeight: CGFloat
    let cardHeight: CGFloat
    let naturalListHeight: CGFloat
    let checklistHeight: CGFloat
    let completionHeight: CGFloat
    let errorHeight: CGFloat
    let footerHeight: CGFloat
    let totalHeight: CGFloat
  }

  private func computeLayout(forWidth width: CGFloat) -> ComputedLayout {
    guard let session = coordinator?.session else {
      return ComputedLayout(
        headerHeight: 24, titleHeight: 0, subtitleHeight: 0,
        preFramingHeight: 0, disclosureBoxHeight: 0, disclosureSummaryHeight: 0,
        disclosureBulletHeights: [], viewSourceHeight: 0,
        stepHeights: [], breadcrumbHeight: 0, checklistCaptionHeight: 0,
        safari273PrimaryHeight: 0, safari273NoteHeight: 0,
        cardHeight: 0, naturalListHeight: 0, checklistHeight: 0,
        completionHeight: 0, errorHeight: 0, footerHeight: 30, totalHeight: 120
      )
    }

    let pad = Self.outerPadding
    let gap = Self.sectionSpacing
    let innerW = max(1, width - pad * 2)

    let titleMaxW = max(1, innerW - 34 - 30)
    let titleH = measureTextHeight(titleLabel, width: titleMaxW)
    let subH = subtitleLabel.isHidden ? 0 : measureTextHeight(subtitleLabel, width: titleMaxW)
    let headerTextH = titleH + (subH > 0 ? 4 + subH : 0)
    let headerH = max(24, headerTextH)

    var fixedHeight = pad * 2 + headerH

    var preFramingH: CGFloat = 0
    var disclosureBoxH: CGFloat = 0
    var disclosureSummaryH: CGFloat = 0
    var disclosureBulletHeights: [CGFloat] = []
    var viewSourceH: CGFloat = 0
    if !disclosureBox.isHidden {
      preFramingH = measureTextHeight(preFramingLabel, width: innerW)
      let boxInnerW = max(1, innerW - 24)
      disclosureSummaryH = measureTextHeight(disclosureSummaryLabel, width: boxInnerW)
      var bulletsTotalH: CGFloat = 0
      for (idx, label) in disclosureBulletLabels.enumerated() {
        let h = measureTextHeight(label, width: boxInnerW)
        disclosureBulletHeights.append(h)
        bulletsTotalH += h + (idx > 0 ? 5 : 0)
      }
      viewSourceH = ceil(viewSourceButton.requiredSize.height)
      disclosureBoxH = 12 + disclosureSummaryH + 8 + bulletsTotalH + 6 + viewSourceH + 12
      fixedHeight += gap + preFramingH + 10 + disclosureBoxH
    }

    var crumbH: CGFloat = 0
    if !breadcrumbPane.isHidden {
      crumbH = max(16, ceil(breadcrumbPane.intrinsicContentSize.height))
      fixedHeight += gap + crumbH + (stepLabels.isEmpty ? 8 : 10)
    }

    var stepHeights: [CGFloat] = []
    if !stepLabels.isEmpty {
      let stepTextW = max(1, innerW - 29)
      var totalStepsH: CGFloat = 0
      for (idx, label) in stepLabels.enumerated() {
        let h = max(20, measureTextHeight(label, width: stepTextW))
        stepHeights.append(h)
        totalStepsH += h + (idx > 0 ? 8 : 0)
      }
      fixedHeight += totalStepsH + (breadcrumbPane.isHidden ? gap : 0)
    }

    var checklistCaptionH: CGFloat = 0
    if !checklistCaptionLabel.isHidden {
      checklistCaptionH = max(15, ceil(checklistCaptionLabel.intrinsicContentSize.height))
      fixedHeight += gap + checklistCaptionH + 6
    }

    var safari273PrimaryH: CGFloat = 0
    var safari273NoteH: CGFloat = 0
    let naturalListH = CGFloat(browserRowViews.count) * Self.estimatedRowHeight
    let baseCardChromeH: CGFloat
    if statusCard.isHidden {
      baseCardChromeH = 0
    } else if session.kind == .filesAndFolders {
      baseCardChromeH = 0
    } else if !safari273PrimaryLabel.isHidden {
      let cardInnerW = max(1, innerW - 24)
      safari273PrimaryH = measureTextHeight(safari273PrimaryLabel, width: cardInnerW)
      safari273NoteH = measureTextHeight(safari273NoteLabel, width: cardInnerW)
      baseCardChromeH = 12 + safari273PrimaryH + 6 + safari273NoteH + 12
    } else {
      baseCardChromeH = 44
    }

    if !statusCard.isHidden {
      if checklistCaptionLabel.isHidden && !stepLabels.isEmpty {
        fixedHeight += gap
      } else if checklistCaptionLabel.isHidden && breadcrumbPane.isHidden {
        fixedHeight += gap
      }
      fixedHeight += baseCardChromeH
    }

    var completionH: CGFloat = 0
    if !completionBox.isHidden {
      let compW = max(1, innerW - 24)
      var h: CGFloat = 24
      for (idx, label) in completionLabels.enumerated() {
        h += measureTextHeight(label, width: compW) + (idx > 0 ? 4 : 0)
      }
      completionH = h
      fixedHeight += gap + completionH
    }

    var errorH: CGFloat = 0
    if !errorLabel.isHidden {
      errorH = max(16, measureTextHeight(errorLabel, width: max(1, innerW - 20)))
      fixedHeight += gap + errorH
    }

    let footerH: CGFloat = 30
    fixedHeight += gap + footerH

    let checklistH: CGFloat
    if !statusCard.isHidden && session.kind == .filesAndFolders {
      let preferredMax = isChecklistScrollable ? maxChecklistHeight : naturalListH
      let clampedToPreferred = min(naturalListH, preferredMax)
      if let maxCardHeight {
        let remaining = max(44, maxCardHeight - fixedHeight)
        checklistH = min(clampedToPreferred, remaining)
      } else {
        checklistH = clampedToPreferred
      }
    } else {
      checklistH = 0
    }

    let cardH = statusCard.isHidden ? 0 : (baseCardChromeH + checklistH)
    let totalH = fixedHeight + checklistH
    return ComputedLayout(
      headerHeight: headerH,
      titleHeight: titleH,
      subtitleHeight: subH,
      preFramingHeight: preFramingH,
      disclosureBoxHeight: disclosureBoxH,
      disclosureSummaryHeight: disclosureSummaryH,
      disclosureBulletHeights: disclosureBulletHeights,
      viewSourceHeight: viewSourceH,
      stepHeights: stepHeights,
      breadcrumbHeight: crumbH,
      checklistCaptionHeight: checklistCaptionH,
      safari273PrimaryHeight: safari273PrimaryH,
      safari273NoteHeight: safari273NoteH,
      cardHeight: cardH,
      naturalListHeight: naturalListH,
      checklistHeight: checklistH,
      completionHeight: completionH,
      errorHeight: errorH,
      footerHeight: footerH,
      totalHeight: max(1, ceil(totalH))
    )
  }

  private func layoutContent() {
    surfaceView?.frame = bounds
    bodyContainer.frame = bounds
    if #available(macOS 26.0, *), let glass = surfaceView as? NSGlassEffectView {
      glass.contentView?.frame = glass.bounds
    }

    guard let session = coordinator?.session else { return }
    let layout = computeLayout(forWidth: bounds.width)
    let isRTL = L10n.isRightToLeft(L10n.currentCode)
    let pad = Self.outerPadding
    let gap = Self.sectionSpacing
    let innerW = max(1, bounds.width - pad * 2)
    var y = pad

    // Header
    let iconSize: CGFloat = 24
    let closeSize: CGFloat = 22
    let textX = isRTL ? pad + closeSize + 8 : pad + iconSize + 10
    let textW = max(1, innerW - iconSize - 10 - closeSize - 8)
    if isRTL {
      headerIconView.frame = NSRect(x: pad + innerW - iconSize, y: y, width: iconSize, height: iconSize)
      closeButton.frame = NSRect(x: pad, y: y, width: closeSize, height: closeSize)
    } else {
      headerIconView.frame = NSRect(x: pad, y: y, width: iconSize, height: iconSize)
      closeButton.frame = NSRect(x: pad + innerW - closeSize, y: y, width: closeSize, height: closeSize)
    }
    titleLabel.frame = NSRect(x: textX, y: y, width: textW, height: layout.titleHeight)
    if !subtitleLabel.isHidden {
      subtitleLabel.frame = NSRect(x: textX, y: y + layout.titleHeight + 4, width: textW, height: layout.subtitleHeight)
    }
    y += layout.headerHeight + gap

    // Safari pre-framing & quiet disclosure box
    if !disclosureBox.isHidden {
      preFramingLabel.frame = NSRect(x: pad, y: y, width: innerW, height: layout.preFramingHeight)
      y += layout.preFramingHeight + 10

      disclosureBox.frame = NSRect(x: pad, y: y, width: innerW, height: layout.disclosureBoxHeight)
      let boxInnerW = max(1, innerW - 24)
      var dy: CGFloat = 12
      disclosureSummaryLabel.frame = NSRect(x: 12, y: dy, width: boxInnerW, height: layout.disclosureSummaryHeight)
      dy += layout.disclosureSummaryHeight + 8
      for (idx, label) in disclosureBulletLabels.enumerated() {
        let h = layout.disclosureBulletHeights[idx]
        label.frame = NSRect(x: 12, y: dy, width: boxInnerW, height: h)
        dy += h + (idx < disclosureBulletLabels.count - 1 ? 5 : 0)
      }
      dy += 6
      let linkSize = viewSourceButton.requiredSize
      let linkW = min(boxInnerW, ceil(linkSize.width))
      let linkX = isRTL ? (innerW - 12 - linkW) : 12
      viewSourceButton.frame = NSRect(x: linkX, y: dy, width: linkW, height: layout.viewSourceHeight)
      y += layout.disclosureBoxHeight + gap
    }

    // Breadcrumb
    if !breadcrumbPane.isHidden {
      let privacyW = measureSingleLineWidth(breadcrumbPrivacy)
      let paneW = measureSingleLineWidth(breadcrumbPane)
      if isRTL {
        var x = pad + innerW
        x -= 15; breadcrumbIcon.frame = NSRect(x: x, y: y, width: 15, height: layout.breadcrumbHeight)
        x -= 4 + privacyW; breadcrumbPrivacy.frame = NSRect(x: x, y: y, width: privacyW, height: layout.breadcrumbHeight)
        x -= 4 + 10; breadcrumbChevron.frame = NSRect(x: x, y: y, width: 10, height: layout.breadcrumbHeight)
        x -= 4 + paneW; breadcrumbPane.frame = NSRect(x: max(pad, x), y: y, width: min(paneW, max(1, (x + paneW) - pad)), height: layout.breadcrumbHeight)
      } else {
        var x = pad
        breadcrumbIcon.frame = NSRect(x: x, y: y, width: 15, height: layout.breadcrumbHeight); x += 19
        breadcrumbPrivacy.frame = NSRect(x: x, y: y, width: privacyW, height: layout.breadcrumbHeight); x += privacyW + 4
        breadcrumbChevron.frame = NSRect(x: x, y: y, width: 10, height: layout.breadcrumbHeight); x += 14
        breadcrumbPane.frame = NSRect(x: x, y: y, width: min(paneW, max(1, pad + innerW - x)), height: layout.breadcrumbHeight)
      }
      y += layout.breadcrumbHeight + (stepLabels.isEmpty ? 8 : 10)
    }

    // Steps
    if !stepLabels.isEmpty {
      let stepTextW = max(1, innerW - 29)
      for idx in stepLabels.indices {
        let h = layout.stepHeights[idx]
        if isRTL {
          stepBadges[idx].frame = NSRect(x: pad + innerW - 20, y: y, width: 20, height: 20)
          stepLabels[idx].frame = NSRect(x: pad, y: y + 1, width: stepTextW, height: h)
        } else {
          stepBadges[idx].frame = NSRect(x: pad, y: y, width: 20, height: 20)
          stepLabels[idx].frame = NSRect(x: pad + 29, y: y + 1, width: stepTextW, height: h)
        }
        y += h + (idx < stepLabels.count - 1 ? 8 : 0)
      }
      y += gap
    }

    // Checklist section caption ("Inside PickVia:")
    if !checklistCaptionLabel.isHidden {
      checklistCaptionLabel.frame = NSRect(x: pad, y: y, width: innerW, height: layout.checklistCaptionHeight)
      y += layout.checklistCaptionHeight + 6
    }

    // Status Card
    if !statusCard.isHidden {
      statusCard.frame = NSRect(x: pad, y: y, width: innerW, height: layout.cardHeight)
      if session.kind == .filesAndFolders {
        rowsScrollView.hasVerticalScroller = isChecklistScrollable
        rowsScrollView.frame = NSRect(x: 0, y: 0, width: innerW, height: layout.checklistHeight)
        let rowW = max(1, rowsScrollView.contentSize.width)
        var ry: CGFloat = 0
        for row in browserRowViews {
          row.frame = NSRect(x: 0, y: ry, width: rowW, height: Self.estimatedRowHeight)
          ry += Self.estimatedRowHeight
        }
        rowsDocumentView.frame = NSRect(x: 0, y: 0, width: rowW, height: max(layout.naturalListHeight, layout.checklistHeight))
      } else if !safari273PrimaryLabel.isHidden {
        let cardInnerW = max(1, innerW - 24)
        safari273PrimaryLabel.frame = NSRect(x: 12, y: 12, width: cardInnerW, height: layout.safari273PrimaryHeight)
        safari273NoteLabel.frame = NSRect(
          x: 12,
          y: 12 + layout.safari273PrimaryHeight + 6,
          width: cardInnerW,
          height: layout.safari273NoteHeight
        )
      } else {
        let topRowH: CGFloat = 44
        if isRTL {
          pickViaAppIcon.frame = NSRect(x: innerW - 12 - 22, y: 11, width: 22, height: 22)
          if let controlCol = safariRowControlView {
            let cw = controlCol.requiredWidth
            controlCol.frame = NSRect(x: 12, y: 0, width: cw, height: topRowH)
            pickViaTitle.frame = NSRect(x: 20 + cw, y: 13, width: max(1, innerW - cw - 64), height: 18)
          }
        } else {
          pickViaAppIcon.frame = NSRect(x: 12, y: 11, width: 22, height: 22)
          if let controlCol = safariRowControlView {
            let cw = controlCol.requiredWidth
            controlCol.frame = NSRect(x: innerW - 12 - cw, y: 0, width: cw, height: topRowH)
            pickViaTitle.frame = NSRect(x: 44, y: 13, width: max(1, innerW - cw - 64), height: 18)
          }
        }
      }
      y += layout.cardHeight + gap
    }

    // Completion Box
    if !completionBox.isHidden {
      completionBox.frame = NSRect(x: pad, y: y, width: innerW, height: layout.completionHeight)
      var cy: CGFloat = 12
      let compW = max(1, innerW - 24)
      for (idx, label) in completionLabels.enumerated() {
        let h = measureTextHeight(label, width: compW)
        label.frame = NSRect(x: 12, y: cy, width: compW, height: h)
        cy += h + (idx < completionLabels.count - 1 ? 4 : 0)
      }
      y += layout.completionHeight + gap
    }

    // Error Banner
    if !errorLabel.isHidden {
      let iconY = y + max(0, floor((layout.errorHeight - 14) * 0.5))
      if isRTL {
        errorIcon.frame = NSRect(x: pad + innerW - 14, y: iconY, width: 14, height: 14)
        errorLabel.frame = NSRect(x: pad, y: y, width: max(1, innerW - 20), height: layout.errorHeight)
      } else {
        errorIcon.frame = NSRect(x: pad, y: iconY, width: 14, height: 14)
        errorLabel.frame = NSRect(x: pad + 20, y: y, width: max(1, innerW - 20), height: layout.errorHeight)
      }
      y += layout.errorHeight + gap
    }

    // Footer
    if !waitingStatusLabel.isHidden {
      let secW = ceil(secondaryButton.requiredWidth)
      let statusH = ceil(waitingStatusLabel.intrinsicContentSize.height)
      let statusY = y + floor((layout.footerHeight - statusH) * 0.5)
      let leadingSize: CGFloat = 15
      let hasLeading = !waitingSpinner.isHidden || !waitingArrowIcon.isHidden
      let leadingGap: CGFloat = hasLeading ? (leadingSize + 6) : 0
      let statusMaxW = max(1, innerW - secW - 12 - leadingGap)
      let leadingY = y + floor((layout.footerHeight - leadingSize) * 0.5)
      if isRTL {
        secondaryButton.frame = NSRect(x: pad, y: y, width: secW, height: layout.footerHeight)
        let leadingX = pad + innerW - leadingSize
        if !waitingSpinner.isHidden {
          waitingSpinner.frame = NSRect(x: leadingX, y: leadingY, width: leadingSize, height: leadingSize)
        } else if !waitingArrowIcon.isHidden {
          waitingArrowIcon.frame = NSRect(x: leadingX, y: leadingY, width: leadingSize, height: leadingSize)
        }
        waitingStatusLabel.frame = NSRect(
          x: pad + secW + 12,
          y: statusY,
          width: statusMaxW,
          height: statusH
        )
      } else {
        if !waitingSpinner.isHidden {
          waitingSpinner.frame = NSRect(x: pad, y: leadingY, width: leadingSize, height: leadingSize)
        } else if !waitingArrowIcon.isHidden {
          waitingArrowIcon.frame = NSRect(x: pad, y: leadingY, width: leadingSize, height: leadingSize)
        }
        waitingStatusLabel.frame = NSRect(
          x: pad + leadingGap,
          y: statusY,
          width: statusMaxW,
          height: statusH
        )
        secondaryButton.frame = NSRect(x: pad + innerW - secW, y: y, width: secW, height: layout.footerHeight)
      }
    } else {
      let priW = ceil(primaryButton.requiredWidth)
      if secondaryButton.isHidden {
        let x = isRTL ? pad : pad + innerW - priW
        primaryButton.frame = NSRect(x: x, y: y, width: priW, height: layout.footerHeight)
      } else {
        let secW = ceil(secondaryButton.requiredWidth)
        if isRTL {
          secondaryButton.frame = NSRect(x: pad + innerW - secW, y: y, width: secW, height: layout.footerHeight)
          primaryButton.frame = NSRect(x: pad, y: y, width: priW, height: layout.footerHeight)
        } else {
          secondaryButton.frame = NSRect(x: pad, y: y, width: secW, height: layout.footerHeight)
          primaryButton.frame = NSRect(x: pad + innerW - priW, y: y, width: priW, height: layout.footerHeight)
        }
      }
    }
  }

  private func headerTitle(for session: PermissionGuideSession) -> String {
    switch (session.kind, session.phase) {
    case (.filesAndFolders, .explaining), (.filesAndFolders, .waiting), (.filesAndFolders, .failed):
      L10n.tr("Allow Profile Access")
    case (.filesAndFolders, .completed):
      L10n.tr("Profile Access Allowed")
    case (.safariAccessibility, .explaining), (.safariAccessibility, .waiting):
      L10n.tr("Allow Safari Profile Access")
    case (.safariAccessibility, .completed):
      L10n.tr("Safari Profiles Ready")
    case (.safariAccessibility, .failed):
      L10n.tr("{0} Needs Attention", L10n.tr(MacOSControlPermission.name(for: controlPermissionEra)))
    }
  }

  private func systemSettingsPaneName(for kind: PermissionGuideKind) -> String {
    switch kind {
    case .filesAndFolders: L10n.tr("Files & Folders")
    case .safariAccessibility: L10n.tr(MacOSControlPermission.name(for: controlPermissionEra))
    }
  }

  private func filesAndFoldersStepStrings() -> [String] {
    if controlPermissionEra == .systemAndAppProtectionOverride {
      return [
        L10n.tr("Find PickVia in the list and click (i)."),
        L10n.tr("Turn on each browser below, then click Done."),
      ]
    }
    return [
      L10n.tr("Find PickVia in the list and expand it (>)."),
      L10n.tr("Turn on each browser below."),
    ]
  }

  private func legacySafariStepStrings() -> [String] {
    [
      L10n.tr("In System Settings, turn on the switch next to PickVia."),
      L10n.tr("Keep this guide open. PickVia refreshes Safari automatically."),
    ]
  }

  private func safariCompletionText(foundProfileCount: Int) -> String {
    switch foundProfileCount {
    case 0: L10n.tr("Permission granted. No Safari profiles were found.")
    case 1: L10n.tr("Permission granted and discovered 1 Safari profile.")
    default: L10n.tr("Permission granted and discovered {0} Safari profiles.", String(foundProfileCount))
    }
  }

  private func measureTextHeight(_ field: NSTextField, width: CGFloat) -> CGFloat {
    guard let cell = field.cell else { return 0 }
    return ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: max(1, width), height: .greatestFiniteMagnitude)).height)
  }

  private func measureSingleLineWidth(_ field: NSTextField) -> CGFloat {
    let font = field.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
    let textWidth = ceil((field.stringValue as NSString).size(withAttributes: [.font: font]).width)
    let cellWidth = field.cell.map {
      ceil($0.cellSize(forBounds: NSRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)).width)
    } ?? 0
    return max(textWidth + 6, cellWidth + 2)
  }

  private static func pickViaIconImage() -> NSImage? {
    if let app = NSApp, let icon = app.applicationIconImage {
      return icon
    }
    return NSImage(systemSymbolName: "app.badge.checkmark.fill", accessibilityDescription: nil)
  }

  private static func plainGuidanceText(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{FFFC}\u{2009}", with: "")
  }

  private static func attributedTextWithPickViaIcon(
    _ text: String,
    font: NSFont,
    color: NSColor
  ) -> NSAttributedString {
    let baseAttributes: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: color,
    ]
    let result = NSMutableAttributedString(string: text, attributes: baseAttributes)
    let nsText = text as NSString
    let range = nsText.range(of: "PickVia")
    guard range.location != NSNotFound else { return result }

    let boldFont = NSFont.systemFont(ofSize: font.pointSize, weight: .semibold)
    result.addAttribute(.font, value: boldFont, range: range)

    if let rawIcon = pickViaIconImage() {
      let iconSize: CGFloat = 15
      let attachment = NSTextAttachment()
      let resized = NSImage(size: NSSize(width: iconSize, height: iconSize))
      resized.lockFocus()
      rawIcon.draw(in: NSRect(x: 0, y: 0, width: iconSize, height: iconSize))
      resized.unlockFocus()
      attachment.image = resized
      let yOffset = round((font.capHeight - iconSize) * 0.5)
      attachment.bounds = NSRect(x: 0, y: yOffset, width: iconSize, height: iconSize)
      let prefix = NSMutableAttributedString(attachment: attachment)
      prefix.append(NSAttributedString(string: "\u{2009}", attributes: baseAttributes))
      result.insert(prefix, at: range.location)
    }
    return result
  }

  @objc private func closePressed() { coordinator?.dismiss() }
  @objc private func continuePressed() { coordinator?.continueFromExplanation() }
  @objc private func viewSourcePressed() { coordinator?.openSourceRepository() }
  @objc private func openSettingsPressed() { coordinator?.reopenSystemSettings() }
  @objc private func checkNowPressed() { coordinator?.checkNow() }
  @objc private func returnPressed() { coordinator?.returnToPickVia() }
}

private final class PermissionFlippedView: NSView {
  override var isFlipped: Bool { true }
}

private final class PermissionSurfaceVisualEffectView: NSVisualEffectView {
  private let cornerRadiusValue: CGFloat

  init(cornerRadius: CGFloat) {
    self.cornerRadiusValue = cornerRadius
    super.init(frame: .zero)
    material = .hudWindow
    blendingMode = .behindWindow
    state = .active
    wantsLayer = true
    updateColors()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateColors()
  }

  private func updateColors() {
    guard let layer else { return }
    layer.cornerRadius = cornerRadiusValue
    layer.cornerCurve = .continuous
    layer.masksToBounds = true
    layer.borderWidth = 1
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer.borderColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
    }
  }
}

private final class PermissionBorderedBoxView: NSView {
  private let cornerRadiusValue: CGFloat
  private let fillAlpha: CGFloat
  private let borderAlpha: CGFloat
  private let useControlBackground: Bool

  override var isFlipped: Bool { true }

  init(cornerRadius: CGFloat, fillAlpha: CGFloat, borderAlpha: CGFloat, useControlBackground: Bool) {
    self.cornerRadiusValue = cornerRadius
    self.fillAlpha = fillAlpha
    self.borderAlpha = borderAlpha
    self.useControlBackground = useControlBackground
    super.init(frame: .zero)
    wantsLayer = true
    updateColors()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateColors()
  }

  private func updateColors() {
    guard let layer else { return }
    layer.cornerRadius = cornerRadiusValue
    layer.cornerCurve = .continuous
    layer.masksToBounds = true
    layer.borderWidth = 0.5
    effectiveAppearance.performAsCurrentDrawingAppearance {
      let base = useControlBackground ? NSColor.controlBackgroundColor : NSColor.labelColor
      layer.backgroundColor = base.withAlphaComponent(fillAlpha).cgColor
      layer.borderColor = NSColor.labelColor.withAlphaComponent(borderAlpha).cgColor
    }
  }
}

private final class PermissionCompletionBoxView: NSView {
  override var isFlipped: Bool { true }

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    updateColors()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateColors()
  }

  private func updateColors() {
    guard let layer else { return }
    layer.cornerRadius = 12
    layer.cornerCurve = .continuous
    layer.borderWidth = 1
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.14).cgColor
      layer.borderColor = NSColor.systemGreen.withAlphaComponent(0.28).cgColor
    }
  }
}

private final class PermissionDividerView: NSView {
  init() {
    super.init(frame: .zero)
    wantsLayer = true
    updateColor()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateColor()
  }

  private func updateColor() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = NSColor.separatorColor.cgColor
    }
  }
}

private final class PermissionStepBadgeView: NSView {
  private let numberLabel = NSTextField(labelWithString: "")

  override var isFlipped: Bool { true }

  init(number: Int) {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerRadius = 10
    numberLabel.stringValue = String(number)
    numberLabel.font = .systemFont(ofSize: 11, weight: .bold)
    numberLabel.textColor = .white
    numberLabel.alignment = .center
    addSubview(numberLabel)
    updateColor()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateColor()
  }

  override func layout() {
    super.layout()
    let th = ceil(numberLabel.intrinsicContentSize.height)
    numberLabel.frame = NSRect(x: 0, y: floor((bounds.height - th) * 0.5), width: bounds.width, height: th)
  }

  private func updateColor() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = NSColor.controlAccentColor.cgColor
    }
  }
}

private final class PermissionGuideChecklistRowView: NSView {
  private let iconView = NSImageView()
  private let titleLabel = NSTextField(labelWithString: "")
  private let statusColumn: PermissionGuideStatusBadgeView
  private let divider: PermissionDividerView?

  override var isFlipped: Bool { true }

  init(item: PermissionGuideItem, showsDivider: Bool) {
    self.statusColumn = PermissionGuideStatusBadgeView(status: item.status)
    self.divider = showsDivider ? PermissionDividerView() : nil
    super.init(frame: .zero)

    setAccessibilityIdentifier("permission-guide-item-\(item.id)")

    if let url = item.applicationURL {
      iconView.image = AppIconCache.shared.icon(forFile: url.path, size: 20)
    } else {
      iconView.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
      iconView.contentTintColor = .secondaryLabelColor
    }
    iconView.imageScaling = .scaleProportionallyUpOrDown
    iconView.setAccessibilityElement(false)
    addSubview(iconView)

    titleLabel.stringValue = item.title
    titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
    titleLabel.textColor = .labelColor
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.maximumNumberOfLines = 1
    addSubview(titleLabel)

    addSubview(statusColumn)
    if let divider { addSubview(divider) }
  }

  var statusColumnRightEdgeForTesting: CGFloat { statusColumn.frame.maxX }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layout() {
    super.layout()
    let isRTL = L10n.isRightToLeft(L10n.currentCode)
    let h = bounds.height
    let cw = statusColumn.requiredWidth
    let iconSize: CGFloat = 20
    let textH = ceil(titleLabel.intrinsicContentSize.height)
    let textY = floor((h - textH) * 0.5)
    let iconY = floor((h - iconSize) * 0.5)

    if isRTL {
      iconView.frame = NSRect(x: bounds.width - 14 - iconSize, y: iconY, width: iconSize, height: iconSize)
      statusColumn.frame = NSRect(x: 14, y: 0, width: cw, height: h)
      titleLabel.frame = NSRect(x: 24 + cw, y: textY, width: max(1, bounds.width - 14 - iconSize - 10 - cw - 24), height: textH)
    } else {
      iconView.frame = NSRect(x: 14, y: iconY, width: iconSize, height: iconSize)
      statusColumn.frame = NSRect(x: bounds.width - 14 - cw, y: 0, width: cw, height: h)
      titleLabel.frame = NSRect(x: 44, y: textY, width: max(1, bounds.width - 44 - cw - 24), height: textH)
    }
    divider?.frame = NSRect(x: 14, y: h - 0.5, width: max(1, bounds.width - 28), height: 0.5)
  }
}

private final class PermissionGuideStatusBadgeView: NSView {
  private let iconView = NSImageView()
  private let statusLabel = NSTextField(labelWithString: "")

  override var isFlipped: Bool { true }

  init(status: PermissionGuideItemStatus) {
    super.init(frame: .zero)
    iconView.imageScaling = .scaleProportionallyDown
    iconView.setAccessibilityElement(false)
    addSubview(iconView)

    switch status {
    case .waiting:
      iconView.image = NSImage(systemSymbolName: "circle", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular))
      iconView.contentTintColor = .tertiaryLabelColor
      statusLabel.stringValue = L10n.tr("Pending")
      statusLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
      statusLabel.textColor = .secondaryLabelColor
    case .granted:
      iconView.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular))
      iconView.contentTintColor = .systemGreen
      statusLabel.stringValue = L10n.tr("Allowed")
      statusLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
      statusLabel.textColor = .systemGreen
    case .metadataUnreadable:
      iconView.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular))
      iconView.contentTintColor = .systemOrange
      statusLabel.stringValue = L10n.tr("Unreadable")
      statusLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
      statusLabel.textColor = .systemOrange
    }
    addSubview(statusLabel)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  var requiredWidth: CGFloat {
    let textW = measuredTextWidth
    return 14 + 6 + textW
  }

  private var measuredTextWidth: CGFloat {
    let font = statusLabel.font ?? NSFont.systemFont(ofSize: 12.5)
    let stringW = ceil((statusLabel.stringValue as NSString).size(withAttributes: [.font: font]).width)
    let intrinsicW = ceil(statusLabel.intrinsicContentSize.width)
    return max(stringW + 6, intrinsicW + 2)
  }

  override func layout() {
    super.layout()
    let isRTL = L10n.isRightToLeft(L10n.currentCode)
    let h = bounds.height
    let textSize = statusLabel.intrinsicContentSize
    let textW = measuredTextWidth
    let textH = ceil(textSize.height)
    let textY = floor((h - textH) * 0.5)
    let iconY = floor((h - 14) * 0.5)
    if isRTL {
      statusLabel.frame = NSRect(x: 0, y: textY, width: textW, height: textH)
      iconView.frame = NSRect(x: textW + 6, y: iconY, width: 14, height: 14)
    } else {
      iconView.frame = NSRect(x: 0, y: iconY, width: 14, height: 14)
      statusLabel.frame = NSRect(x: 20, y: textY, width: textW, height: textH)
    }
  }
}

private final class PermissionGuideToggleRowControlView: NSView {
  private let status: PermissionGuideItemStatus
  private var iconView: NSImageView?
  private let statusLabel = NSTextField(labelWithString: "")
  private var toggleView: PermissionGuideToggleMockupView?

  override var isFlipped: Bool { true }

  init(status: PermissionGuideItemStatus, toggleView: PermissionGuideToggleMockupView) {
    self.status = status
    super.init(frame: .zero)

    switch status {
    case .waiting:
      statusLabel.stringValue = L10n.tr("Turn on")
      statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
      statusLabel.textColor = .systemOrange
      addSubview(statusLabel)
      addSubview(toggleView)
      self.toggleView = toggleView
    case .granted:
      let check = NSImageView()
      check.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
      check.contentTintColor = .systemGreen
      addSubview(check)
      self.iconView = check
      statusLabel.stringValue = L10n.tr("Allowed")
      statusLabel.font = .systemFont(ofSize: 12, weight: .semibold)
      statusLabel.textColor = .systemGreen
      addSubview(statusLabel)
      addSubview(toggleView)
      self.toggleView = toggleView
    case .metadataUnreadable:
      let warn = NSImageView()
      warn.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
      warn.contentTintColor = .systemOrange
      addSubview(warn)
      self.iconView = warn
      statusLabel.stringValue = L10n.tr("Unreadable")
      statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
      statusLabel.textColor = .systemOrange
      addSubview(statusLabel)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  var requiredWidth: CGFloat {
    let textW = ceil(statusLabel.intrinsicContentSize.width)
    let iconW: CGFloat = iconView == nil ? 0 : 18
    let toggleW: CGFloat = toggleView == nil ? 0 : 42
    return iconW + textW + toggleW
  }

  override func layout() {
    super.layout()
    let h = bounds.height
    let textSize = statusLabel.intrinsicContentSize
    let textW = ceil(textSize.width)
    let textH = ceil(textSize.height)
    let textY = floor((h - textH) * 0.5)
    var x: CGFloat = 0
    if let iconView {
      iconView.frame = NSRect(x: x, y: floor((h - 14) * 0.5), width: 14, height: 14)
      x += 18
    }
    statusLabel.frame = NSRect(x: x, y: textY, width: textW, height: textH)
    x += textW + 8
    if let toggleView {
      toggleView.frame = NSRect(x: x, y: floor((h - 20) * 0.5), width: 34, height: 20)
    }
  }
}

@MainActor
private final class PermissionGuideToggleMockupView: NSView {
  private let isStaticOn: Bool
  private let shouldAnimate: Bool
  private var pulseOn: Bool
  private let thumbLayer = CALayer()
  nonisolated(unsafe) private var timer: Timer?

  init(status: PermissionGuideItemStatus, reducesMotion: Bool) {
    switch status {
    case .granted:
      self.isStaticOn = true
      self.shouldAnimate = false
      self.pulseOn = true
    case .waiting:
      self.isStaticOn = false
      self.shouldAnimate = !reducesMotion
      self.pulseOn = reducesMotion
    case .metadataUnreadable:
      self.isStaticOn = false
      self.shouldAnimate = false
      self.pulseOn = false
    }
    super.init(frame: NSRect(x: 0, y: 0, width: 34, height: 20))
    wantsLayer = true
    setAccessibilityElement(false)
    layer?.cornerRadius = 10
    thumbLayer.cornerRadius = 8
    thumbLayer.backgroundColor = NSColor.white.cgColor
    thumbLayer.shadowColor = NSColor.black.cgColor
    thumbLayer.shadowOpacity = 0.18
    thumbLayer.shadowRadius = 1.5
    thumbLayer.shadowOffset = NSSize(width: 0, height: -1)
    layer?.addSublayer(thumbLayer)
    updateVisualState(animated: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  deinit {
    timer?.invalidate()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil && shouldAnimate {
      startAnimating()
    } else {
      stopAnimating()
    }
  }

  override func layout() {
    super.layout()
    updateVisualState(animated: false)
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateVisualState(animated: false)
  }

  func stopAnimating() {
    timer?.invalidate()
    timer = nil
  }

  private func startAnimating() {
    guard shouldAnimate, timer == nil else { return }
    let t = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.window != nil else { return }
        self.pulseOn.toggle()
        self.updateVisualState(animated: true)
      }
    }
    t.tolerance = 0.15
    timer = t
  }

  private func updateVisualState(animated: Bool) {
    let isOn = isStaticOn || pulseOn
    let thumbX: CGFloat = isOn ? 16 : 2
    let apply = {
      self.effectiveAppearance.performAsCurrentDrawingAppearance {
        self.layer?.backgroundColor =
          (isOn ? NSColor.controlAccentColor : NSColor.secondaryLabelColor.withAlphaComponent(0.28)).cgColor
        self.layer?.borderWidth = self.isStaticOn ? 0 : 1
        self.layer?.borderColor =
          self.isStaticOn ? nil : NSColor.controlAccentColor.withAlphaComponent(0.45).cgColor
      }
      self.thumbLayer.frame = NSRect(x: thumbX, y: 2, width: 16, height: 16)
    }
    if animated {
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0.32
        apply()
      }
    } else {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      apply()
      CATransaction.commit()
    }
  }
}

private final class PermissionCapsuleButton: NSControl {
  private let prominent: Bool
  private var isHovered = false
  private var isPressed = false
  private var trackingAreaRef: NSTrackingArea?

  private let iconView = NSImageView()
  private let trailingIconView = NSImageView()
  private let spinner = NSProgressIndicator()
  private let titleField = NSTextField(labelWithString: "")

  override var isEnabled: Bool {
    didSet {
      alphaValue = isEnabled ? 1.0 : 0.55
      setAccessibilityEnabled(isEnabled)
    }
  }

  init(prominent: Bool) {
    self.prominent = prominent
    super.init(frame: .zero)
    wantsLayer = true
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityEnabled(true)

    iconView.imageScaling = .scaleProportionallyDown
    addSubview(iconView)

    trailingIconView.imageScaling = .scaleProportionallyDown
    trailingIconView.isHidden = true
    addSubview(trailingIconView)

    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.isDisplayedWhenStopped = false
    addSubview(spinner)

    titleField.font = .systemFont(ofSize: 12.5, weight: prominent ? .semibold : .medium)
    titleField.textColor = prominent ? .white : .labelColor
    addSubview(titleField)

    updateAppearance()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func configure(
    title: String,
    systemImage: String?,
    trailingSystemImage: String? = nil,
    isChecking: Bool,
    identifier: String,
    target: AnyObject?,
    action: Selector?
  ) {
    titleField.stringValue = title
    setAccessibilityIdentifier(identifier)
    setAccessibilityTitle(title)
    setAccessibilityLabel(title)
    self.target = target
    self.action = action

    if isChecking {
      iconView.isHidden = true
      trailingIconView.isHidden = true
      spinner.isHidden = false
      spinner.startAnimation(nil)
    } else {
      spinner.stopAnimation(nil)
      spinner.isHidden = true
      if let systemImage {
        iconView.isHidden = false
        iconView.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil)?
          .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: prominent ? .semibold : .medium))
        iconView.contentTintColor = prominent ? .white : .labelColor
      } else {
        iconView.isHidden = true
      }
      if let trailingSystemImage {
        trailingIconView.isHidden = false
        trailingIconView.image = NSImage(systemSymbolName: trailingSystemImage, accessibilityDescription: nil)?
          .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        trailingIconView.contentTintColor = prominent ? .white : .labelColor
      } else {
        trailingIconView.isHidden = true
      }
    }
    needsLayout = true
  }

  var requiredWidth: CGFloat {
    let textW = ceil(titleField.intrinsicContentSize.width)
    let leadingW: CGFloat = (!spinner.isHidden || !iconView.isHidden) ? 18 : 0
    let trailingW: CGFloat = !trailingIconView.isHidden ? 17 : 0
    return textW + leadingW + trailingW + 28
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingAreaRef = area
  }

  override func mouseEntered(with event: NSEvent) {
    isHovered = true
    updateAppearance()
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    updateAppearance()
  }

  override func mouseDown(with event: NSEvent) {
    guard isEnabled else { return }
    isPressed = true
    updateAppearance()
  }

  override func mouseUp(with event: NSEvent) {
    guard isEnabled else { return }
    isPressed = false
    updateAppearance()
    let point = convert(event.locationInWindow, from: nil)
    if bounds.contains(point), let action {
      sendAction(action, to: target)
    }
  }

  override func accessibilityPerformPress() -> Bool {
    guard isEnabled, let action else { return false }
    return sendAction(action, to: target)
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateAppearance()
  }

  override func layout() {
    super.layout()
    layer?.cornerRadius = bounds.height * 0.5
    let textSize = titleField.intrinsicContentSize
    let textW = ceil(textSize.width)
    let textH = ceil(textSize.height)
    let hasLeading = !spinner.isHidden || !iconView.isHidden
    let hasTrailing = !trailingIconView.isHidden
    let contentW = textW + (hasLeading ? 18 : 0) + (hasTrailing ? 17 : 0)
    var x = floor((bounds.width - contentW) * 0.5)
    if !spinner.isHidden {
      spinner.frame = NSRect(x: x, y: floor((bounds.height - 14) * 0.5), width: 14, height: 14)
      x += 18
    } else if !iconView.isHidden {
      iconView.frame = NSRect(x: x, y: floor((bounds.height - 14) * 0.5), width: 14, height: 14)
      x += 18
    }
    titleField.frame = NSRect(x: x, y: floor((bounds.height - textH) * 0.5), width: textW, height: textH)
    x += textW + 5
    if !trailingIconView.isHidden {
      trailingIconView.frame = NSRect(x: x, y: floor((bounds.height - 12) * 0.5), width: 12, height: 12)
    }
  }

  private func updateAppearance() {
    guard let layer else { return }
    effectiveAppearance.performAsCurrentDrawingAppearance {
      if prominent {
        let alpha: CGFloat = isPressed ? 0.80 : (isHovered ? 0.92 : 1.0)
        layer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(alpha).cgColor
        layer.borderWidth = 0
        layer.borderColor = nil
      } else {
        let alpha: CGFloat = isPressed ? 0.16 : (isHovered ? 0.12 : 0.08)
        layer.backgroundColor = NSColor.labelColor.withAlphaComponent(alpha).cgColor
        layer.borderWidth = 0.5
        layer.borderColor = NSColor.labelColor.withAlphaComponent(0.18).cgColor
      }
    }
  }
}

private final class PermissionQuietLinkButton: NSControl {
  private let titleField = NSTextField(labelWithString: "")
  private var rawTitle = ""
  private var isHovered = false
  private var trackingAreaRef: NSTrackingArea?

  var titleText: String { rawTitle }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    setAccessibilityElement(true)
    setAccessibilityRole(.link)
    setAccessibilityEnabled(true)
    titleField.font = .systemFont(ofSize: 11.5)
    titleField.usesSingleLineMode = true
    titleField.cell?.wraps = false
    titleField.cell?.isScrollable = false
    titleField.lineBreakMode = .byTruncatingTail
    titleField.maximumNumberOfLines = 1
    addSubview(titleField)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func configure(title: String, identifier: String, target: AnyObject?, action: Selector?) {
    rawTitle = title
    self.target = target
    self.action = action
    setAccessibilityIdentifier(identifier)
    setAccessibilityTitle(title)
    setAccessibilityLabel(title)
    updateAttributedTitle()
    needsLayout = true
  }

  var requiredSize: NSSize {
    let measured = titleField.cell?.cellSize(
      forBounds: NSRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    ) ?? titleField.intrinsicContentSize
    return NSSize(width: ceil(measured.width) + 2, height: max(16, ceil(measured.height)))
  }

  override func resetCursorRects() {
    super.resetCursorRects()
    addCursorRect(bounds, cursor: .pointingHand)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingAreaRef = area
  }

  override func mouseEntered(with event: NSEvent) {
    isHovered = true
    updateAttributedTitle()
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    updateAttributedTitle()
  }

  override func mouseUp(with event: NSEvent) {
    guard isEnabled else { return }
    let point = convert(event.locationInWindow, from: nil)
    if bounds.contains(point), let action {
      sendAction(action, to: target)
    }
  }

  override func accessibilityPerformPress() -> Bool {
    guard isEnabled, let action else { return false }
    return sendAction(action, to: target)
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateAttributedTitle()
  }

  override func layout() {
    super.layout()
    titleField.frame = bounds
  }

  private func updateAttributedTitle() {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail
    let color: NSColor = isHovered ? .labelColor : .secondaryLabelColor
    titleField.attributedStringValue = NSAttributedString(
      string: rawTitle,
      attributes: [
        .font: NSFont.systemFont(ofSize: 11.5),
        .foregroundColor: color,
        .underlineStyle: NSUnderlineStyle.single.rawValue,
        .paragraphStyle: paragraph,
      ]
    )
  }
}
