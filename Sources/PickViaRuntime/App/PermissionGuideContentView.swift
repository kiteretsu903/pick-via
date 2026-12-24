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
  private static let waitingCueAnimationKey = "pickvia.permissionGuide.waitingCue"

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
  private let disclosureBox = PermissionBorderedBoxView(cornerRadius: 14, fillAlpha: 0.82, borderAlpha: 0.10, useControlBackground: true)
  private let disclosureDoesTitleLabel = NSTextField(wrappingLabelWithString: "")
  private let disclosureDoesBodyLabel = NSTextField(wrappingLabelWithString: "")
  private let disclosureDivider = PermissionDividerView()
  private let disclosureNeverTitleLabel = NSTextField(wrappingLabelWithString: "")
  private let disclosureNeverBodyLabel = NSTextField(wrappingLabelWithString: "")
  private let viewSourceButton = PermissionQuietLinkButton()

  private let step1HeadingLabel = NSTextField(wrappingLabelWithString: "")
  private let findPickViaStrip = PermissionReferenceStripView()
  private let step2HeadingLabel = NSTextField(wrappingLabelWithString: "")
  private let privacyNoteLabel = NSTextField(wrappingLabelWithString: "")
  private var stepBadges: [PermissionStepBadgeView] = []
  private var stepLabels: [NSTextField] = []

  private let breadcrumbIcon = NSImageView()
  private let breadcrumbPrivacy = NSTextField(labelWithString: "")
  private let breadcrumbChevron = NSImageView()
  private let breadcrumbPane = NSTextField(labelWithString: "")

  private let statusCard = PermissionBorderedBoxView(cornerRadius: 14, fillAlpha: 0.82, borderAlpha: 0.10, useControlBackground: true)
  private let pickViaAppIcon = NSImageView()
  private let pickViaTitle = NSTextField(labelWithString: "PickVia")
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
  private var isWaitingCueStopped = false

  var hasToggleMockupForTesting: Bool { !toggleViews.isEmpty }
  var isDisclosureVisibleForTesting: Bool { !disclosureBox.isHidden }
  var titleTextForTesting: String { titleLabel.stringValue }
  var subtitleTextForTesting: String { subtitleLabel.isHidden ? "" : subtitleLabel.stringValue }
  var breadcrumbPaneTextForTesting: String { breadcrumbPane.isHidden ? "" : breadcrumbPane.stringValue }
  var disclosureTextsForTesting: [String] {
    guard !disclosureBox.isHidden else { return [] }
    return [
      preFramingLabel.stringValue,
      disclosureDoesTitleLabel.stringValue,
      disclosureDoesBodyLabel.stringValue,
      disclosureNeverTitleLabel.stringValue,
      disclosureNeverBodyLabel.stringValue,
      viewSourceButton.titleText,
    ]
  }
  var waitingGuidanceTextsForTesting: [String] {
    var result: [String] = []
    if !step1HeadingLabel.isHidden {
      result.append(step1HeadingLabel.stringValue)
    }
    if !findPickViaStrip.isHidden {
      result.append(findPickViaStrip.actionSummaryForTesting)
    }
    if !step2HeadingLabel.isHidden {
      result.append(step2HeadingLabel.stringValue)
    }
    if !stepLabels.isEmpty {
      result.append(contentsOf: stepLabels.map(\.stringValue))
    }
    if !safari273NoteLabel.isHidden {
      result.append(safari273NoteLabel.stringValue)
    }
    if !privacyNoteLabel.isHidden {
      result.append(privacyNoteLabel.stringValue)
    }
    if !waitingStatusLabel.isHidden {
      result.append(waitingStatusLabel.stringValue)
    }
    return result
  }
  var checklistHasVerticalScrollerForTesting: Bool { rowsScrollView.hasVerticalScroller }
  var firstChecklistRowStatusLabelWidthForTesting: CGFloat? {
    browserRowViews.first?.statusLabelWidthForTesting
  }
  var firstChecklistRowStatusLabelTextForTesting: String? {
    browserRowViews.first?.statusLabelTextForTesting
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
  var hasAnyWaitingCueAnimationForTesting: Bool {
    waitingArrowIcon.layer?.animation(forKey: Self.waitingCueAnimationKey) != nil
      || waitingStatusLabel.layer?.animation(forKey: Self.waitingCueAnimationKey) != nil
  }
  var isWaitingCueAnimatingForTesting: Bool {
    guard
      let arrowGroup = waitingArrowIcon.layer?.animation(forKey: Self.waitingCueAnimationKey) as? CAAnimationGroup,
      let labelGroup = waitingStatusLabel.layer?.animation(forKey: Self.waitingCueAnimationKey) as? CAAnimationGroup
    else { return false }
    let isValid: (CAAnimationGroup) -> Bool = { group in
      guard group.duration > 0, group.autoreverses, group.repeatCount == .infinity,
        let children = group.animations, !children.isEmpty
      else { return false }
      return children.allSatisfy { $0.duration == group.duration }
    }
    return isValid(arrowGroup) && isValid(labelGroup)
  }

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
    isWaitingCueStopped = true
    stopWaitingCueAnimation()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil {
      syncWaitingCueAppearanceAndAnimation()
    } else {
      stopWaitingCueAnimation()
    }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    syncWaitingCueAppearanceAndAnimation()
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

    step1HeadingLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
    step1HeadingLabel.textColor = .secondaryLabelColor
    step1HeadingLabel.maximumNumberOfLines = 0
    step1HeadingLabel.isHidden = true
    bodyContainer.addSubview(step1HeadingLabel)

    findPickViaStrip.isHidden = true
    bodyContainer.addSubview(findPickViaStrip)

    step2HeadingLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
    step2HeadingLabel.textColor = .secondaryLabelColor
    step2HeadingLabel.maximumNumberOfLines = 0
    step2HeadingLabel.isHidden = true
    bodyContainer.addSubview(step2HeadingLabel)

    privacyNoteLabel.font = .systemFont(ofSize: 12)
    privacyNoteLabel.textColor = .secondaryLabelColor
    privacyNoteLabel.maximumNumberOfLines = 0
    privacyNoteLabel.isHidden = true
    bodyContainer.addSubview(privacyNoteLabel)

    closeButton.isBordered = false
    closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 17, weight: .regular))
    closeButton.contentTintColor = .secondaryLabelColor
    closeButton.target = self
    closeButton.action = #selector(closePressed)
    closeButton.setAccessibilityIdentifier("permission-guide-close")
    bodyContainer.addSubview(closeButton)

    preFramingLabel.font = .systemFont(ofSize: 12.5)
    preFramingLabel.textColor = .secondaryLabelColor
    preFramingLabel.maximumNumberOfLines = 0
    bodyContainer.addSubview(preFramingLabel)

    disclosureBox.setAccessibilityIdentifier("permission-guide-safari-disclosure")
    bodyContainer.addSubview(disclosureBox)

    disclosureDoesTitleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
    disclosureDoesTitleLabel.textColor = .labelColor
    disclosureDoesTitleLabel.maximumNumberOfLines = 0
    disclosureBox.addSubview(disclosureDoesTitleLabel)

    disclosureDoesBodyLabel.font = .systemFont(ofSize: 12.5)
    disclosureDoesBodyLabel.textColor = .secondaryLabelColor
    disclosureDoesBodyLabel.maximumNumberOfLines = 0
    disclosureBox.addSubview(disclosureDoesBodyLabel)

    disclosureBox.addSubview(disclosureDivider)

    disclosureNeverTitleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
    disclosureNeverTitleLabel.textColor = .labelColor
    disclosureNeverTitleLabel.maximumNumberOfLines = 0
    disclosureBox.addSubview(disclosureNeverTitleLabel)

    disclosureNeverBodyLabel.font = .systemFont(ofSize: 12.5)
    disclosureNeverBodyLabel.textColor = .secondaryLabelColor
    disclosureNeverBodyLabel.maximumNumberOfLines = 0
    disclosureBox.addSubview(disclosureNeverBodyLabel)

    viewSourceButton.isHidden = true
    bodyContainer.addSubview(viewSourceButton)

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

    safari273NoteLabel.font = .systemFont(ofSize: 12)
    safari273NoteLabel.textColor = .secondaryLabelColor
    safari273NoteLabel.maximumNumberOfLines = 0
    safari273NoteLabel.isHidden = true
    bodyContainer.addSubview(safari273NoteLabel)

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

    waitingArrowIcon.wantsLayer = true
    waitingArrowIcon.clipsToBounds = false
    waitingArrowIcon.layer?.masksToBounds = false
    waitingArrowIcon.imageScaling = .scaleProportionallyDown
    waitingArrowIcon.contentTintColor = .systemBlue
    waitingArrowIcon.setAccessibilityElement(false)
    waitingArrowIcon.isHidden = true
    bodyContainer.addSubview(waitingArrowIcon)

    waitingStatusLabel.wantsLayer = true
    waitingStatusLabel.clipsToBounds = false
    waitingStatusLabel.layer?.masksToBounds = false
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
    let usesTwoStepWaiting = isFilesWaiting || isSafari273Waiting
    let showsBreadcrumb = isSafariLegacyWaiting
    let showsStatusCard = isFilesWaiting || isSafariLegacyWaiting

    let hidesHeaderIcon = usesTwoStepWaiting || isSafariExplaining
    headerIconView.isHidden = hidesHeaderIcon
    if !hidesHeaderIcon {
      let (iconName, iconColor): (String, NSColor) = switch session.phase {
      case .explaining: ("lock.shield.fill", .secondaryLabelColor)
      case .waiting: ("lock.shield.fill", .controlAccentColor)
      case .completed: ("checkmark.circle.fill", .systemGreen)
      case .failed: ("exclamationmark.triangle.fill", .systemRed)
      }
      headerIconView.image = NSImage(systemSymbolName: iconName, accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
      headerIconView.contentTintColor = iconColor
    }

    titleLabel.stringValue = headerTitle(for: session)
    if isSafariExplaining || usesTwoStepWaiting {
      subtitleLabel.isHidden = true
      subtitleLabel.stringValue = ""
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
    viewSourceButton.isHidden = !isSafariExplaining
    if isSafariExplaining {
      preFramingLabel.stringValue = L10n.tr(
        "Safari has no profile API, so macOS shows a broad control warning."
      )
      disclosureDoesTitleLabel.stringValue = L10n.tr("What PickVia does")
      disclosureDoesBodyLabel.stringValue = L10n.tr(
        "Opens your link in a new window in the Safari profile you chose."
      )
      disclosureNeverTitleLabel.stringValue = L10n.tr("What PickVia never does")
      disclosureNeverBodyLabel.stringValue = L10n.tr(
        "Never reads open tabs, page content, or history. No link logs or telemetry."
      )
      viewSourceButton.configure(
        title: L10n.tr("View source"),
        identifier: "permission-guide-view-source",
        target: self,
        action: #selector(viewSourcePressed)
      )
    }

    step1HeadingLabel.isHidden = !usesTwoStepWaiting
    findPickViaStrip.isHidden = !usesTwoStepWaiting
    step2HeadingLabel.isHidden = !usesTwoStepWaiting
    privacyNoteLabel.isHidden = !isFilesWaiting
    safari273NoteLabel.isHidden = !isSafari273Waiting

    if isFilesWaiting {
      let is273 = controlPermissionEra == .systemAndAppProtectionOverride
      step1HeadingLabel.stringValue = L10n.tr("1. Find PickVia in Files & Folders")
      findPickViaStrip.configure(
        icon: Self.pickViaIconImage(),
        actionText: is273 ? L10n.tr("Click") : L10n.tr("Expand"),
        actionSymbol: is273 ? "info.circle" : "chevron.right"
      )
      step2HeadingLabel.stringValue = is273
        ? L10n.tr("2. Turn on these browsers, then click Done")
        : L10n.tr("2. Turn on these browsers")
      privacyNoteLabel.stringValue = L10n.tr(
        "Reads only your profile list locally. No history, cookies, or uploads."
      )
    } else if isSafari273Waiting {
      step1HeadingLabel.stringValue = L10n.tr("1. Find PickVia in System & App Protection Override")
      findPickViaStrip.configure(
        icon: Self.pickViaIconImage(),
        actionText: L10n.tr("Click"),
        actionSymbol: "info.circle"
      )
      step2HeadingLabel.stringValue = L10n.tr("2. Choose Apps, allow Safari, then click Done")
      safari273NoteLabel.stringValue = L10n.tr(
        "You do not need full Mac control. PickVia updates automatically once Safari is allowed."
      )
    } else {
      step1HeadingLabel.stringValue = ""
      step2HeadingLabel.stringValue = ""
      privacyNoteLabel.stringValue = ""
      safari273NoteLabel.stringValue = ""
    }

    if isSafariLegacyWaiting {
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
      rowsScrollView.hasVerticalScroller = false
      isChecklistScrollable = false
      activeSafariID = isSafari273Waiting ? session.items.first?.id : nil
    } else {
      switch session.kind {
      case .filesAndFolders:
        pickViaAppIcon.isHidden = true
        pickViaTitle.isHidden = true
        rowsScrollView.isHidden = false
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

      case .safariAccessibility:
        rowsScrollView.isHidden = true
        rowsScrollView.hasVerticalScroller = false
        isChecklistScrollable = false
        pickViaAppIcon.isHidden = false
        pickViaTitle.isHidden = false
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
        let usesTwoStepWaiting =
          session.kind == .filesAndFolders
          || controlPermissionEra == .systemAndAppProtectionOverride
        waitingStatusLabel.stringValue = usesTwoStepWaiting
          ? L10n.tr("Change in System Settings")
          : L10n.tr("Turn on PickVia in System Settings")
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
    isWaitingCueStopped = false
    syncWaitingCueAppearanceAndAnimation()
  }

  private func stopWaitingCueAnimation() {
    waitingArrowIcon.layer?.removeAnimation(forKey: Self.waitingCueAnimationKey)
    waitingStatusLabel.layer?.removeAnimation(forKey: Self.waitingCueAnimationKey)
  }

  private func syncWaitingCueAppearanceAndAnimation() {
    let isShowingDirectionalCue = !waitingStatusLabel.isHidden && !waitingArrowIcon.isHidden
    let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

    guard isShowingDirectionalCue else {
      stopWaitingCueAnimation()
      waitingStatusLabel.textColor = .secondaryLabelColor
      clearWaitingCueGlow(on: waitingArrowIcon.layer)
      clearWaitingCueGlow(on: waitingStatusLabel.layer)
      return
    }

    let tint = NSColor.systemBlue
    waitingArrowIcon.contentTintColor = tint
    waitingStatusLabel.textColor = tint.withAlphaComponent(isDark ? 0.96 : 0.90)

    let glowMinOpacity: Float = isDark ? 0.24 : 0.16
    let glowMaxOpacity: Float = isDark ? 0.56 : 0.44
    let glowStaticOpacity: Float = isDark ? 0.34 : 0.24
    let glowMinRadius: CGFloat = isDark ? 4.0 : 3.5
    let glowMaxRadius: CGFloat = isDark ? 9.0 : 8.0
    let glowStaticRadius: CGFloat = isDark ? 5.0 : 4.5

    var glowCGColor = tint.cgColor
    effectiveAppearance.performAsCurrentDrawingAppearance {
      glowCGColor = tint.cgColor
    }

    applyWaitingCueGlow(
      to: waitingArrowIcon.layer,
      color: glowCGColor,
      radius: reducesMotion ? glowStaticRadius : glowMinRadius,
      opacity: reducesMotion ? glowStaticOpacity : glowMinOpacity
    )
    applyWaitingCueGlow(
      to: waitingStatusLabel.layer,
      color: glowCGColor,
      radius: reducesMotion ? glowStaticRadius : glowMinRadius,
      opacity: reducesMotion ? glowStaticOpacity : glowMinOpacity
    )

    guard !reducesMotion, !isWaitingCueStopped, window != nil else {
      stopWaitingCueAnimation()
      return
    }

    let direction: CGFloat = L10n.isRightToLeft(L10n.currentCode) ? 1 : -1
    let arrowGroup = makeWaitingCueAnimationGroup(
      driftX: direction * 4.5,
      minOpacity: 0.82,
      minRadius: glowMinRadius,
      maxRadius: glowMaxRadius,
      minShadowOpacity: glowMinOpacity,
      maxShadowOpacity: glowMaxOpacity
    )
    let labelGroup = makeWaitingCueAnimationGroup(
      driftX: direction * 2.5,
      minOpacity: 0.88,
      minRadius: glowMinRadius,
      maxRadius: glowMaxRadius,
      minShadowOpacity: glowMinOpacity,
      maxShadowOpacity: glowMaxOpacity
    )
    waitingArrowIcon.layer?.add(arrowGroup, forKey: Self.waitingCueAnimationKey)
    waitingStatusLabel.layer?.add(labelGroup, forKey: Self.waitingCueAnimationKey)
  }

  private func applyWaitingCueGlow(
    to layer: CALayer?,
    color: CGColor,
    radius: CGFloat,
    opacity: Float
  ) {
    guard let layer else { return }
    layer.masksToBounds = false
    layer.shadowColor = color
    layer.shadowOffset = .zero
    layer.shadowRadius = radius
    layer.shadowOpacity = opacity
  }

  private func clearWaitingCueGlow(on layer: CALayer?) {
    guard let layer else { return }
    layer.shadowColor = nil
    layer.shadowOffset = .zero
    layer.shadowRadius = 0
    layer.shadowOpacity = 0
  }

  private func makeWaitingCueAnimationGroup(
    driftX: CGFloat,
    minOpacity: Float,
    minRadius: CGFloat,
    maxRadius: CGFloat,
    minShadowOpacity: Float,
    maxShadowOpacity: Float
  ) -> CAAnimationGroup {
    let cycleDuration: CFTimeInterval = 1.85
    let timing = CAMediaTimingFunction(name: .easeInEaseOut)

    let floatAnimation = CABasicAnimation(keyPath: "transform.translation.x")
    floatAnimation.fromValue = 0.0
    floatAnimation.toValue = driftX
    floatAnimation.duration = cycleDuration
    floatAnimation.timingFunction = timing

    let radiusAnimation = CABasicAnimation(keyPath: "shadowRadius")
    radiusAnimation.fromValue = minRadius
    radiusAnimation.toValue = maxRadius
    radiusAnimation.duration = cycleDuration
    radiusAnimation.timingFunction = timing

    let glowOpacityAnimation = CABasicAnimation(keyPath: "shadowOpacity")
    glowOpacityAnimation.fromValue = minShadowOpacity
    glowOpacityAnimation.toValue = maxShadowOpacity
    glowOpacityAnimation.duration = cycleDuration
    glowOpacityAnimation.timingFunction = timing

    let opacityAnimation = CABasicAnimation(keyPath: "opacity")
    opacityAnimation.fromValue = minOpacity
    opacityAnimation.toValue = 1.0
    opacityAnimation.duration = cycleDuration
    opacityAnimation.timingFunction = timing

    let group = CAAnimationGroup()
    group.animations = [floatAnimation, radiusAnimation, glowOpacityAnimation, opacityAnimation]
    group.duration = cycleDuration
    group.autoreverses = true
    group.repeatCount = .infinity
    group.isRemovedOnCompletion = false
    return group
  }

  private struct ComputedLayout {
    let headerHeight: CGFloat
    let titleHeight: CGFloat
    let subtitleHeight: CGFloat
    let preFramingHeight: CGFloat
    let disclosureBoxHeight: CGFloat
    let disclosureDoesTitleHeight: CGFloat
    let disclosureDoesBodyHeight: CGFloat
    let disclosureNeverTitleHeight: CGFloat
    let disclosureNeverBodyHeight: CGFloat
    let step1HeadingHeight: CGFloat
    let findStripHeight: CGFloat
    let step2HeadingHeight: CGFloat
    let stepHeights: [CGFloat]
    let breadcrumbHeight: CGFloat
    let safari273NoteHeight: CGFloat
    let privacyNoteHeight: CGFloat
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
        preFramingHeight: 0, disclosureBoxHeight: 0,
        disclosureDoesTitleHeight: 0, disclosureDoesBodyHeight: 0,
        disclosureNeverTitleHeight: 0, disclosureNeverBodyHeight: 0,
        step1HeadingHeight: 0, findStripHeight: 0, step2HeadingHeight: 0,
        stepHeights: [], breadcrumbHeight: 0,
        safari273NoteHeight: 0, privacyNoteHeight: 0,
        cardHeight: 0, naturalListHeight: 0, checklistHeight: 0,
        completionHeight: 0, errorHeight: 0, footerHeight: 30, totalHeight: 120
      )
    }

    let pad = Self.outerPadding
    let gap = Self.sectionSpacing
    let innerW = max(1, width - pad * 2)

    let leadingIconAllowance: CGFloat = headerIconView.isHidden ? 0 : 34
    let titleMaxW = max(1, innerW - leadingIconAllowance - 30)
    let titleH = measureTextHeight(titleLabel, width: titleMaxW)
    let subH = subtitleLabel.isHidden ? 0 : measureTextHeight(subtitleLabel, width: titleMaxW)
    let headerTextH = titleH + (subH > 0 ? 4 + subH : 0)
    let headerH = max(headerIconView.isHidden ? 22 : 24, headerTextH)

    var fixedHeight = pad * 2 + headerH

    var preFramingH: CGFloat = 0
    var disclosureBoxH: CGFloat = 0
    var disclosureDoesTitleH: CGFloat = 0
    var disclosureDoesBodyH: CGFloat = 0
    var disclosureNeverTitleH: CGFloat = 0
    var disclosureNeverBodyH: CGFloat = 0
    if !disclosureBox.isHidden {
      preFramingH = measureTextHeight(preFramingLabel, width: innerW)
      let boxInnerW = max(1, innerW - 28)
      disclosureDoesTitleH = measureTextHeight(disclosureDoesTitleLabel, width: boxInnerW)
      disclosureDoesBodyH = measureTextHeight(disclosureDoesBodyLabel, width: boxInnerW)
      disclosureNeverTitleH = measureTextHeight(disclosureNeverTitleLabel, width: boxInnerW)
      disclosureNeverBodyH = measureTextHeight(disclosureNeverBodyLabel, width: boxInnerW)
      let row1H = 12 + disclosureDoesTitleH + 3 + disclosureDoesBodyH + 12
      let row2H = 12 + disclosureNeverTitleH + 3 + disclosureNeverBodyH + 12
      disclosureBoxH = row1H + 0.5 + row2H
      fixedHeight += gap + preFramingH + gap + disclosureBoxH
    }

    var step1HeadingH: CGFloat = 0
    var findStripH: CGFloat = 0
    var step2HeadingH: CGFloat = 0
    if !step1HeadingLabel.isHidden {
      step1HeadingH = measureTextHeight(step1HeadingLabel, width: innerW)
      findStripH = 40
      step2HeadingH = measureTextHeight(step2HeadingLabel, width: innerW)
      fixedHeight += gap + step1HeadingH + 6 + findStripH + gap + step2HeadingH + 6
    }

    var crumbH: CGFloat = 0
    if !breadcrumbPane.isHidden {
      crumbH = max(16, ceil(breadcrumbPane.intrinsicContentSize.height))
      fixedHeight += gap + crumbH + 10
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
      fixedHeight += totalStepsH + gap
    }

    var safari273NoteH: CGFloat = 0
    if !safari273NoteLabel.isHidden {
      safari273NoteH = measureTextHeight(safari273NoteLabel, width: innerW)
      fixedHeight += safari273NoteH
    }

    let naturalListH = CGFloat(browserRowViews.count) * Self.estimatedRowHeight
    let baseCardChromeH: CGFloat
    if statusCard.isHidden {
      baseCardChromeH = 0
    } else if session.kind == .filesAndFolders {
      baseCardChromeH = 0
    } else {
      baseCardChromeH = 44
    }

    if !statusCard.isHidden {
      fixedHeight += baseCardChromeH
    }

    var privacyNoteH: CGFloat = 0
    if !privacyNoteLabel.isHidden {
      privacyNoteH = measureTextHeight(privacyNoteLabel, width: innerW)
      fixedHeight += gap + privacyNoteH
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
      disclosureDoesTitleHeight: disclosureDoesTitleH,
      disclosureDoesBodyHeight: disclosureDoesBodyH,
      disclosureNeverTitleHeight: disclosureNeverTitleH,
      disclosureNeverBodyHeight: disclosureNeverBodyH,
      step1HeadingHeight: step1HeadingH,
      findStripHeight: findStripH,
      step2HeadingHeight: step2HeadingH,
      stepHeights: stepHeights,
      breadcrumbHeight: crumbH,
      safari273NoteHeight: safari273NoteH,
      privacyNoteHeight: privacyNoteH,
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
    let leadingAllowance: CGFloat = headerIconView.isHidden ? 0 : (iconSize + 10)
    let textX = isRTL ? pad + closeSize + 8 : pad + leadingAllowance
    let textW = max(1, innerW - leadingAllowance - closeSize - 8)
    if isRTL {
      if !headerIconView.isHidden {
        headerIconView.frame = NSRect(x: pad + innerW - iconSize, y: y, width: iconSize, height: iconSize)
      }
      closeButton.frame = NSRect(x: pad, y: y, width: closeSize, height: closeSize)
    } else {
      if !headerIconView.isHidden {
        headerIconView.frame = NSRect(x: pad, y: y, width: iconSize, height: iconSize)
      }
      closeButton.frame = NSRect(x: pad + innerW - closeSize, y: y, width: closeSize, height: closeSize)
    }
    titleLabel.frame = NSRect(x: textX, y: y, width: textW, height: layout.titleHeight)
    if !subtitleLabel.isHidden {
      subtitleLabel.frame = NSRect(x: textX, y: y + layout.titleHeight + 4, width: textW, height: layout.subtitleHeight)
    }
    y += layout.headerHeight + gap

    // Safari pre-framing & 2-row grouped disclosure card
    if !disclosureBox.isHidden {
      preFramingLabel.frame = NSRect(x: pad, y: y, width: innerW, height: layout.preFramingHeight)
      y += layout.preFramingHeight + gap

      disclosureBox.frame = NSRect(x: pad, y: y, width: innerW, height: layout.disclosureBoxHeight)
      let boxInnerW = max(1, innerW - 28)
      var dy: CGFloat = 12
      disclosureDoesTitleLabel.frame = NSRect(x: 14, y: dy, width: boxInnerW, height: layout.disclosureDoesTitleHeight)
      dy += layout.disclosureDoesTitleHeight + 3
      disclosureDoesBodyLabel.frame = NSRect(x: 14, y: dy, width: boxInnerW, height: layout.disclosureDoesBodyHeight)
      dy += layout.disclosureDoesBodyHeight + 12
      disclosureDivider.frame = NSRect(x: 0, y: dy, width: innerW, height: 0.5)
      dy += 0.5 + 12
      disclosureNeverTitleLabel.frame = NSRect(x: 14, y: dy, width: boxInnerW, height: layout.disclosureNeverTitleHeight)
      dy += layout.disclosureNeverTitleHeight + 3
      disclosureNeverBodyLabel.frame = NSRect(x: 14, y: dy, width: boxInnerW, height: layout.disclosureNeverBodyHeight)
      y += layout.disclosureBoxHeight + gap
    }

    // Quiet 2-step guidance (Files & Folders + macOS 27.3 Safari)
    if !step1HeadingLabel.isHidden {
      step1HeadingLabel.frame = NSRect(x: pad, y: y, width: innerW, height: layout.step1HeadingHeight)
      y += layout.step1HeadingHeight + 6

      findPickViaStrip.frame = NSRect(x: pad, y: y, width: innerW, height: layout.findStripHeight)
      y += layout.findStripHeight + gap

      step2HeadingLabel.frame = NSRect(x: pad, y: y, width: innerW, height: layout.step2HeadingHeight)
      y += layout.step2HeadingHeight + 6
    }

    // Legacy Safari breadcrumb & steps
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
      y += layout.breadcrumbHeight + 10
    }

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

    // Safari 27.3 note under Step 2
    if !safari273NoteLabel.isHidden {
      safari273NoteLabel.frame = NSRect(x: pad, y: y, width: innerW, height: layout.safari273NoteHeight)
      y += layout.safari273NoteHeight + gap
    }

    // Status Card
    if !statusCard.isHidden {
      statusCard.frame = NSRect(x: pad, y: y, width: innerW, height: layout.cardHeight)
      if session.kind == .filesAndFolders {
        rowsScrollView.hasVerticalScroller = layout.naturalListHeight > layout.checklistHeight
        rowsScrollView.frame = NSRect(x: 0, y: 0, width: innerW, height: layout.checklistHeight)
        let rowW = max(1, rowsScrollView.contentSize.width)
        var ry: CGFloat = 0
        for row in browserRowViews {
          row.frame = NSRect(x: 0, y: ry, width: rowW, height: Self.estimatedRowHeight)
          ry += Self.estimatedRowHeight
        }
        rowsDocumentView.frame = NSRect(x: 0, y: 0, width: rowW, height: max(layout.naturalListHeight, layout.checklistHeight))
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

    // Quiet privacy note under browser status card
    if !privacyNoteLabel.isHidden {
      privacyNoteLabel.frame = NSRect(x: pad, y: y, width: innerW, height: layout.privacyNoteHeight)
      y += layout.privacyNoteHeight + gap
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
    } else if !viewSourceButton.isHidden {
      let priW = ceil(primaryButton.requiredWidth)
      let secW = ceil(secondaryButton.requiredWidth)
      let linkSize = viewSourceButton.requiredSize
      let actionsW = priW + secW + 8
      let maxLinkW = max(1, innerW - actionsW - 12)
      let linkW = min(maxLinkW, ceil(linkSize.width))
      let linkH = ceil(linkSize.height)
      let linkY = y + floor((layout.footerHeight - linkH) * 0.5)
      if isRTL {
        primaryButton.frame = NSRect(x: pad, y: y, width: priW, height: layout.footerHeight)
        secondaryButton.frame = NSRect(x: pad + priW + 8, y: y, width: secW, height: layout.footerHeight)
        viewSourceButton.frame = NSRect(x: pad + innerW - linkW, y: linkY, width: linkW, height: linkH)
      } else {
        viewSourceButton.frame = NSRect(x: pad, y: linkY, width: linkW, height: linkH)
        primaryButton.frame = NSRect(x: pad + innerW - priW, y: y, width: priW, height: layout.footerHeight)
        secondaryButton.frame = NSRect(x: pad + innerW - priW - 8 - secW, y: y, width: secW, height: layout.footerHeight)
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

  @objc private func closePressed() { coordinator?.dismiss() }
  @objc private func continuePressed() { coordinator?.continueFromExplanation() }
  @objc private func viewSourcePressed() { coordinator?.openSourceRepository() }
  @objc private func openSettingsPressed() { coordinator?.reopenSystemSettings() }
  @objc private func checkNowPressed() { coordinator?.checkNow() }
  @objc private func returnPressed() { coordinator?.returnToPickVia() }
}

private final class PermissionReferenceStripView: NSView {
  private let iconView = NSImageView()
  private let titleLabel = NSTextField(labelWithString: "PickVia")
  private let actionLabel = NSTextField(labelWithString: "")
  private let actionIconView = NSImageView()
  private let borderLayer = CAShapeLayer()

  override var isFlipped: Bool { true }

  var actionSummaryForTesting: String { actionLabel.stringValue }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.cornerRadius = 12
    layer?.cornerCurve = .continuous
    layer?.masksToBounds = true

    borderLayer.fillColor = nil
    borderLayer.lineWidth = 0.75
    borderLayer.lineDashPattern = [3.5, 3]
    layer?.addSublayer(borderLayer)

    iconView.imageScaling = .scaleProportionallyUpOrDown
    iconView.setAccessibilityElement(false)
    addSubview(iconView)

    titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
    titleLabel.textColor = .labelColor
    addSubview(titleLabel)

    actionLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
    actionLabel.textColor = .secondaryLabelColor
    addSubview(actionLabel)

    actionIconView.imageScaling = .scaleProportionallyDown
    actionIconView.contentTintColor = .secondaryLabelColor
    actionIconView.setAccessibilityElement(false)
    addSubview(actionIconView)

    updateColors()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func configure(icon: NSImage?, actionText: String, actionSymbol: String) {
    iconView.image = icon
    actionLabel.stringValue = actionText
    actionIconView.image = NSImage(systemSymbolName: actionSymbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
    needsLayout = true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateColors()
  }

  override func layout() {
    super.layout()
    let isRTL = L10n.isRightToLeft(L10n.currentCode)
    let h = bounds.height
    let iconSize: CGFloat = 20
    let titleSize = titleLabel.intrinsicContentSize
    let titleW = ceil(titleSize.width)
    let titleH = ceil(titleSize.height)
    let actionSize = actionLabel.intrinsicContentSize
    let actionW = ceil(actionSize.width)
    let actionH = ceil(actionSize.height)
    let symbolSize: CGFloat = 15

    let borderPath = CGPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
      cornerWidth: 11.5,
      cornerHeight: 11.5,
      transform: nil
    )
    borderLayer.path = borderPath
    borderLayer.frame = bounds

    let iconY = floor((h - iconSize) * 0.5)
    let titleY = floor((h - titleH) * 0.5)
    let actionY = floor((h - actionH) * 0.5)
    let symbolY = floor((h - symbolSize) * 0.5)

    if isRTL {
      iconView.frame = NSRect(x: bounds.width - 13 - iconSize, y: iconY, width: iconSize, height: iconSize)
      titleLabel.frame = NSRect(x: bounds.width - 13 - iconSize - 9 - titleW, y: titleY, width: titleW, height: titleH)
      actionIconView.frame = NSRect(x: 13, y: symbolY, width: symbolSize, height: symbolSize)
      actionLabel.frame = NSRect(x: 13 + symbolSize + 5, y: actionY, width: actionW, height: actionH)
    } else {
      iconView.frame = NSRect(x: 13, y: iconY, width: iconSize, height: iconSize)
      titleLabel.frame = NSRect(x: 13 + iconSize + 9, y: titleY, width: titleW, height: titleH)
      actionIconView.frame = NSRect(x: bounds.width - 13 - symbolSize, y: symbolY, width: symbolSize, height: symbolSize)
      actionLabel.frame = NSRect(x: bounds.width - 13 - symbolSize - 5 - actionW, y: actionY, width: actionW, height: actionH)
    }
  }

  private func updateColors() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.045).cgColor
      borderLayer.strokeColor = NSColor.labelColor.withAlphaComponent(0.18).cgColor
    }
  }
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

  var statusLabelWidthForTesting: CGFloat { statusColumn.statusLabelWidthForTesting }
  var statusLabelTextForTesting: String { statusColumn.statusLabelTextForTesting }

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

  var statusLabelWidthForTesting: CGFloat { statusLabel.frame.width }
  var statusLabelTextForTesting: String { statusLabel.stringValue }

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
  private let arrowIconView = NSImageView()
  private var rawTitle = ""
  private var isHovered = false
  private var trackingAreaRef: NSTrackingArea?

  var titleText: String { rawTitle }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    setAccessibilityElement(true)
    setAccessibilityRole(.link)
    setAccessibilityEnabled(true)
    titleField.font = .systemFont(ofSize: 12, weight: .medium)
    titleField.usesSingleLineMode = true
    titleField.cell?.wraps = false
    titleField.cell?.isScrollable = false
    titleField.lineBreakMode = .byTruncatingTail
    titleField.maximumNumberOfLines = 1
    addSubview(titleField)

    arrowIconView.image = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
    arrowIconView.imageScaling = .scaleProportionallyDown
    arrowIconView.setAccessibilityElement(false)
    addSubview(arrowIconView)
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
    let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    let measuredText = ceil((rawTitle as NSString).size(withAttributes: [.font: font]).width)
    let measuredCell = titleField.cell?.cellSize(
      forBounds: NSRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    ) ?? titleField.intrinsicContentSize
    let textW = max(measuredText + 2, ceil(measuredCell.width))
    return NSSize(width: textW + 4 + 11 + 2, height: max(18, ceil(measuredCell.height)))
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
    let isRTL = L10n.isRightToLeft(L10n.currentCode)
    let iconSize: CGFloat = 11
    let textW = max(1, bounds.width - iconSize - 4)
    let textH = min(bounds.height, ceil(titleField.intrinsicContentSize.height))
    let textY = floor((bounds.height - textH) * 0.5)
    let iconY = floor((bounds.height - iconSize) * 0.5)
    if isRTL {
      arrowIconView.frame = NSRect(x: 0, y: iconY, width: iconSize, height: iconSize)
      titleField.frame = NSRect(x: iconSize + 4, y: textY, width: textW, height: textH)
    } else {
      titleField.frame = NSRect(x: 0, y: textY, width: textW, height: textH)
      arrowIconView.frame = NSRect(x: bounds.width - iconSize, y: iconY, width: iconSize, height: iconSize)
    }
  }

  private func updateAttributedTitle() {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail
    let color: NSColor = isHovered ? .labelColor : .secondaryLabelColor
    var attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12, weight: .medium),
      .foregroundColor: color,
      .paragraphStyle: paragraph,
    ]
    if isHovered {
      attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
    }
    titleField.attributedStringValue = NSAttributedString(string: rawTitle, attributes: attrs)
    arrowIconView.contentTintColor = color
  }
}
