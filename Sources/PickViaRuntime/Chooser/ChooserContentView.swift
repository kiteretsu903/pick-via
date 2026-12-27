import AppKit
import PickViaCore

/// Pure AppKit root view rendered inside `ChooserPanelController`.
@MainActor
package final class ChooserContentView: NSView {
  package struct Callbacks {
    @MainActor package static let illustration = Self(
      onSelection: { _ in }, onCopyURL: {}, onOpenSettings: { _ in }, onCancel: {}, onToggleDetails: {},
      isIllustration: true
    )

    let onSelection: (RouteTarget.ID) -> Void
    let onCopyURL: () -> Void
    let onOpenSettings: (RouteKind) -> Void
    let onCancel: () -> Void
    let onToggleDetails: () -> Void
    var isIllustration = false
  }

  private static let iconSize: CGFloat = 22
  static let surfaceCornerRadius: CGFloat = 22

  private(set) var usesLiquidGlassForTesting = false
  private(set) var callbacksForTesting: Callbacks

  private var presentation: ChooserPresentation
  private var showsURL: Bool
  private var density: ChooserDensity
  private var maximumContentHeight: CGFloat?
  private var styles: [RouteTarget.ID: PickerTargetStyle]
  private var showsDetails: Bool
  private var usesLiquidGlass: Bool
  private var highlightedControl: ChooserControl?

  private var surfaceView: NSView?
  private var surfaceUsesGlass: Bool?
  private let bodyContainer = ChooserFlippedView()

  private let headingLabel = NSTextField(wrappingLabelWithString: "")
  private let previewSubtitleLabel = NSTextField(wrappingLabelWithString: "")
  private let urlPillView = ChooserRoundedBoxView(cornerRadius: 10, fillAlpha: 0.06, borderAlpha: 0.08)
  private let urlTextLabel = NSTextField(labelWithString: "")
  private let inlineCopyButton = ChooserButton()
  private let fileTypeLabel = NSTextField(wrappingLabelWithString: "")
  private let errorIconView = NSImageView()
  private let errorLabel = NSTextField(wrappingLabelWithString: "")
  private let emptyLabel = NSTextField(wrappingLabelWithString: "")

  private let detailsScrollView = NSScrollView()
  private let detailsDocumentView = ChooserFlippedView()
  private let detailsTraceLabel = NSTextField(wrappingLabelWithString: "")
  private let detailsIssueLabel = NSTextField(wrappingLabelWithString: "")
  private let detailsTitleLabel = NSTextField(wrappingLabelWithString: "")
  private let detailsURLLabel = NSTextField(wrappingLabelWithString: "")

  private let listScrollView = NSScrollView()
  private let listDocumentView = ChooserFlippedView()
  private var listItems: [NSView] = []
  private var selectedRowView: ChooserTargetRowView?

  private let detailsButton = ChooserButton()
  private let footerCopyButton = ChooserButton()
  private let settingsButton = ChooserButton()
  private let cancelButton = ChooserButton()

  private var currentContentSize = NSSize(width: 340, height: 200)

  package override var isFlipped: Bool { true }

  package var firstTargetFrame: NSRect? {
    guard let row = listItems.first(where: { $0 is ChooserTargetRowView }) else { return nil }
    return row.convert(row.bounds, to: self)
  }

  package init(
    presentation: ChooserPresentation,
    showsURL: Bool,
    density: ChooserDensity,
    maximumContentHeight: CGFloat?,
    styles: [RouteTarget.ID: PickerTargetStyle],
    showsDetails: Bool,
    usesLiquidGlass: Bool,
    highlightedControl: ChooserControl?,
    callbacks: Callbacks
  ) {
    self.presentation = presentation
    self.showsURL = showsURL
    self.density = density
    self.maximumContentHeight = maximumContentHeight
    self.styles = styles
    self.showsDetails = showsDetails
    self.usesLiquidGlass = usesLiquidGlass
    self.highlightedControl = highlightedControl
    self.callbacksForTesting = callbacks
    super.init(frame: NSRect(x: 0, y: 0, width: density.localizedContentWidth, height: 200))
    setupViews()
    applyState()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  package func update(
    presentation: ChooserPresentation,
    showsURL: Bool,
    density: ChooserDensity,
    maximumContentHeight: CGFloat?,
    styles: [RouteTarget.ID: PickerTargetStyle],
    showsDetails: Bool,
    usesLiquidGlass: Bool,
    highlightedControl: ChooserControl?,
    callbacks: Callbacks
  ) {
    self.presentation = presentation
    self.showsURL = showsURL
    self.density = density
    self.maximumContentHeight = maximumContentHeight
    self.styles = styles
    self.showsDetails = showsDetails
    self.usesLiquidGlass = usesLiquidGlass
    self.highlightedControl = highlightedControl
    self.callbacksForTesting = callbacks
    applyState()
  }

  package func requiredHeight(forWidth width: CGFloat, maximumHeight: CGFloat?) -> CGFloat {
    let layout = computeLayout(forWidth: width, maximumHeight: maximumHeight)
    return layout.totalHeight
  }

  package override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    currentContentSize = newSize
    layoutContent()
  }

  package override func layout() {
    super.layout()
    layoutContent()
  }

  func layoutContent() {
    let width = max(1, bounds.width)
    let layout = computeLayout(forWidth: width, maximumHeight: maximumContentHeight)
    let size = NSSize(width: width, height: max(bounds.height, layout.totalHeight))
    surfaceView?.frame = bounds
    bodyContainer.frame = bounds
    if #available(macOS 26.0, *), let glass = surfaceView as? NSGlassEffectView {
      glass.contentView?.frame = glass.bounds
    }

    let isRTL = L10n.isRightToLeft(L10n.currentCode)
    let outerPadding = density.metrics.outerPadding
    let innerWidth = max(1, size.width - outerPadding * 2)
    let spacing = density.metrics.mainSpacing
    var y = outerPadding

    func placeFullWidth(_ view: NSView, height: CGFloat) {
      view.frame = NSRect(x: outerPadding, y: y, width: innerWidth, height: height)
      y += height + spacing
    }

    placeFullWidth(headingLabel, height: layout.headingHeight)

    if !previewSubtitleLabel.isHidden {
      placeFullWidth(previewSubtitleLabel, height: layout.previewSubtitleHeight)
    }

    if !urlPillView.isHidden {
      let pillH = layout.pillHeight
      urlPillView.frame = NSRect(x: outerPadding, y: y, width: innerWidth, height: pillH)
      let buttonW: CGFloat = inlineCopyButton.isHidden ? 0 : 20
      let gap: CGFloat = inlineCopyButton.isHidden ? 0 : 4
      let textW = max(1, innerWidth - 20 - buttonW - gap)
      let labelH = layout.pillTextHeight
      let textY = floor((pillH - labelH) * 0.5)
      let btnY = floor((pillH - 18) * 0.5)
      if isRTL {
        if !inlineCopyButton.isHidden {
          inlineCopyButton.frame = NSRect(x: 10, y: btnY, width: buttonW, height: 18)
        }
        urlTextLabel.frame = NSRect(x: 10 + buttonW + gap, y: textY, width: textW, height: labelH)
      } else {
        urlTextLabel.frame = NSRect(x: 10, y: textY, width: textW, height: labelH)
        if !inlineCopyButton.isHidden {
          inlineCopyButton.frame = NSRect(x: innerWidth - 10 - buttonW, y: btnY, width: buttonW, height: 18)
        }
      }
      y += pillH + spacing
    }

    if !fileTypeLabel.isHidden {
      placeFullWidth(fileTypeLabel, height: layout.fileTypeHeight)
    }

    if !errorLabel.isHidden {
      let iconSize: CGFloat = 14
      let iconY = y + max(0, floor((layout.errorHeight - iconSize) * 0.5))
      if isRTL {
        errorIconView.frame = NSRect(x: outerPadding + innerWidth - iconSize, y: iconY, width: iconSize, height: iconSize)
        errorLabel.frame = NSRect(x: outerPadding, y: y, width: max(1, innerWidth - iconSize - 6), height: layout.errorHeight)
      } else {
        errorIconView.frame = NSRect(x: outerPadding, y: iconY, width: iconSize, height: iconSize)
        errorLabel.frame = NSRect(x: outerPadding + iconSize + 6, y: y, width: max(1, innerWidth - iconSize - 6), height: layout.errorHeight)
      }
      y += layout.errorHeight + spacing
    }

    if !detailsScrollView.isHidden {
      let scrollH = layout.detailsHeight
      detailsScrollView.frame = NSRect(x: outerPadding, y: y, width: innerWidth, height: scrollH)
      layoutDetailsDocument(width: innerWidth)
      y += scrollH + spacing
    } else if !emptyLabel.isHidden {
      placeFullWidth(emptyLabel, height: layout.emptyHeight)
    } else if !listScrollView.isHidden {
      let scrollH = layout.listScrollHeight
      listScrollView.frame = NSRect(x: outerPadding, y: y, width: innerWidth, height: scrollH)
      layoutListDocument(width: innerWidth, totalNaturalHeight: layout.naturalListHeight, scrollHeight: scrollH)
      y += scrollH + spacing
    }

    if !cancelButton.isHidden {
      y += 2  // footer top padding
      layoutFooterButtons(y: y, outerPadding: outerPadding, innerWidth: innerWidth, height: layout.footerHeight, isRTL: isRTL)
    }

    if let selectedRowView, !listScrollView.isHidden {
      selectedRowView.scrollToVisible(selectedRowView.bounds)
    }
  }

  private func setupViews() {
    wantsLayer = true
    // Clip the root backing layer to the continuous card shape so NSGlassEffectView's
    // rectangular internal hosting layer cannot bleed past the rounded corners or
    // cause WindowServer to draw square key-window borders/shadows on macOS 26+.
    if let layer {
      layer.cornerRadius = Self.surfaceCornerRadius
      layer.cornerCurve = .continuous
      layer.masksToBounds = true
    }

    headingLabel.font = .systemFont(ofSize: 15, weight: .semibold)
    headingLabel.textColor = .labelColor
    headingLabel.lineBreakMode = .byWordWrapping
    headingLabel.maximumNumberOfLines = 0
    headingLabel.setAccessibilityIdentifier("chooser-heading")
    bodyContainer.addSubview(headingLabel)

    previewSubtitleLabel.font = .systemFont(ofSize: 12)
    previewSubtitleLabel.textColor = .secondaryLabelColor
    previewSubtitleLabel.lineBreakMode = .byWordWrapping
    previewSubtitleLabel.maximumNumberOfLines = 0
    bodyContainer.addSubview(previewSubtitleLabel)

    urlTextLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
    urlTextLabel.textColor = .secondaryLabelColor
    urlTextLabel.lineBreakMode = .byTruncatingMiddle
    urlTextLabel.maximumNumberOfLines = 1
    urlTextLabel.usesSingleLineMode = true
    urlTextLabel.isSelectable = !callbacksForTesting.isIllustration
    urlTextLabel.focusRingType = .none
    urlTextLabel.userInterfaceLayoutDirection = .leftToRight
    urlPillView.addSubview(urlTextLabel)

    inlineCopyButton.isBordered = false
    inlineCopyButton.focusRingType = .none
    inlineCopyButton.refusesFirstResponder = true
    inlineCopyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
    inlineCopyButton.contentTintColor = .secondaryLabelColor
    inlineCopyButton.imagePosition = .imageOnly
    inlineCopyButton.target = self
    inlineCopyButton.action = #selector(copyButtonPressed)
    inlineCopyButton.wantsLayer = true
    inlineCopyButton.layer?.cornerRadius = 4
    inlineCopyButton.setAccessibilityIdentifier("chooser-copy")
    urlPillView.addSubview(inlineCopyButton)
    bodyContainer.addSubview(urlPillView)

    fileTypeLabel.font = .systemFont(ofSize: 11)
    fileTypeLabel.textColor = .secondaryLabelColor
    fileTypeLabel.lineBreakMode = .byWordWrapping
    fileTypeLabel.maximumNumberOfLines = 0
    bodyContainer.addSubview(fileTypeLabel)

    errorIconView.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
    errorIconView.contentTintColor = .systemRed
    errorIconView.imageScaling = .scaleProportionallyDown
    bodyContainer.addSubview(errorIconView)

    errorLabel.font = .systemFont(ofSize: 12)
    errorLabel.textColor = .systemRed
    errorLabel.lineBreakMode = .byWordWrapping
    errorLabel.maximumNumberOfLines = 0
    bodyContainer.addSubview(errorLabel)

    emptyLabel.font = .systemFont(ofSize: 12)
    emptyLabel.textColor = .secondaryLabelColor
    emptyLabel.lineBreakMode = .byWordWrapping
    emptyLabel.maximumNumberOfLines = 0
    bodyContainer.addSubview(emptyLabel)

    configureScrollView(detailsScrollView, documentView: detailsDocumentView)
    detailsTraceLabel.font = .systemFont(ofSize: 12)
    detailsTraceLabel.textColor = .labelColor
    detailsTraceLabel.maximumNumberOfLines = 0
    detailsDocumentView.addSubview(detailsTraceLabel)

    detailsIssueLabel.font = .systemFont(ofSize: 12)
    detailsIssueLabel.textColor = .secondaryLabelColor
    detailsIssueLabel.maximumNumberOfLines = 0
    detailsDocumentView.addSubview(detailsIssueLabel)

    detailsTitleLabel.font = .systemFont(ofSize: 12, weight: .medium)
    detailsTitleLabel.textColor = .labelColor
    detailsTitleLabel.maximumNumberOfLines = 0
    detailsDocumentView.addSubview(detailsTitleLabel)

    detailsURLLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
    detailsURLLabel.textColor = .labelColor
    detailsURLLabel.maximumNumberOfLines = 0
    detailsURLLabel.isSelectable = true
    detailsURLLabel.focusRingType = .none
    detailsURLLabel.userInterfaceLayoutDirection = .leftToRight
    detailsDocumentView.addSubview(detailsURLLabel)
    bodyContainer.addSubview(detailsScrollView)

    configureScrollView(listScrollView, documentView: listDocumentView)
    if callbacksForTesting.isIllustration { listScrollView.hasVerticalScroller = false }
    bodyContainer.addSubview(listScrollView)

    configureFooterButton(detailsButton, action: #selector(detailsButtonPressed))
    configureFooterButton(footerCopyButton, action: #selector(copyButtonPressed))
    footerCopyButton.setAccessibilityIdentifier("chooser-copy")
    configureFooterButton(settingsButton, action: #selector(settingsButtonPressed))
    configureFooterButton(cancelButton, action: #selector(cancelButtonPressed))
  }

  private func configureScrollView(_ scrollView: NSScrollView, documentView: NSView) {
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.scrollerStyle = .overlay
    scrollView.documentView = documentView
  }

  private func configureFooterButton(_ button: NSButton, action: Selector) {
    button.controlSize = .small
    button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    button.imagePosition = .imageLeading
    button.focusRingType = .none
    button.refusesFirstResponder = true
    button.target = self
    button.action = action
    button.wantsLayer = true
    if #available(macOS 26, *) {
      button.borderShape = .capsule
    } else {
      button.layer?.cornerRadius = 6
    }
    bodyContainer.addSubview(button)
  }

  private func applyState() {
    usesLiquidGlassForTesting = usesLiquidGlass
    ensureSurfaceView()

    let isRTL = L10n.isRightToLeft(L10n.currentCode)
    let direction: NSUserInterfaceLayoutDirection = isRTL ? .rightToLeft : .leftToRight
    userInterfaceLayoutDirection = direction
    bodyContainer.userInterfaceLayoutDirection = direction
    urlPillView.userInterfaceLayoutDirection = direction
    detailsDocumentView.userInterfaceLayoutDirection = direction
    listDocumentView.userInterfaceLayoutDirection = direction

    headingLabel.stringValue = presentation.heading

    let showsPreview = presentation.request.isPreview
    previewSubtitleLabel.isHidden = !showsPreview
    if showsPreview {
      previewSubtitleLabel.stringValue = L10n.tr("Pick a target to close the preview.")
    }

    let showsInlineURLPill = !showsPreview && !showsDetails && presentation.kind == .web && showsURL
      && presentation.displayURL != nil
    urlPillView.isHidden = !showsInlineURLPill
    if showsInlineURLPill, let displayURL = presentation.displayURL {
      urlTextLabel.stringValue = displayURL
      let showsCopy = !callbacksForTesting.isIllustration && presentation.showsPayloadActions(showingDetails: showsDetails)
      inlineCopyButton.isHidden = !showsCopy
      let copyDesc = L10n.tr("Copy the original link")
      let copyHelp = showsDetails ? copyDesc : "\(copyDesc) (⌘C)"
      inlineCopyButton.toolTip = copyHelp
      inlineCopyButton.setAccessibilityLabel(L10n.tr("Copy"))
      inlineCopyButton.setAccessibilityHelp(copyDesc)
      applyHighlight(to: inlineCopyButton, active: highlightedControl == .copy)
    } else {
      urlTextLabel.stringValue = ""
      inlineCopyButton.isHidden = true
    }

    fileTypeLabel.isHidden = presentation.kind != .file
    if presentation.kind == .file {
      fileTypeLabel.stringValue =
        (try? presentation.request.url.resourceValues(forKeys: [.localizedTypeDescriptionKey]))?
        .localizedTypeDescription ?? presentation.request.url.pathExtension.uppercased()
    }

    let hasError = presentation.errorMessage != nil
    errorIconView.isHidden = !hasError
    errorLabel.isHidden = !hasError
    if let msg = presentation.errorMessage {
      errorLabel.stringValue = L10n.tr(msg)
    } else {
      errorLabel.stringValue = ""
    }

    detailsScrollView.isHidden = !showsDetails
    if showsDetails {
      if let trace = presentation.request.trace {
        detailsTraceLabel.isHidden = false
        detailsTraceLabel.stringValue = trace.exceptionSummary
        if let issue = trace.issueSummary {
          detailsIssueLabel.isHidden = false
          detailsIssueLabel.stringValue = issue
        } else {
          detailsIssueLabel.isHidden = true
          detailsIssueLabel.stringValue = ""
        }
      } else {
        detailsTraceLabel.isHidden = true
        detailsTraceLabel.stringValue = ""
        detailsIssueLabel.isHidden = true
        detailsIssueLabel.stringValue = ""
      }
      detailsTitleLabel.stringValue = L10n.tr(
        presentation.kind == .file ? "File Path" : "Original link"
      )
      detailsURLLabel.stringValue = presentation.previewURL(presentation.request.url)
    } else {
      detailsTraceLabel.isHidden = true
      detailsTraceLabel.stringValue = ""
      detailsIssueLabel.isHidden = true
      detailsIssueLabel.stringValue = ""
      detailsTitleLabel.stringValue = ""
      detailsURLLabel.stringValue = ""
    }

    let showEmpty = !showsDetails && presentation.rows.isEmpty
      && (presentation.kind != .file || presentation.errorMessage == nil)
    emptyLabel.isHidden = !showEmpty
    if showEmpty {
      emptyLabel.stringValue = presentation.emptyStateMessage
    }

    let showList = !showsDetails && !presentation.rows.isEmpty
    listScrollView.isHidden = !showList
    if showList {
      rebuildListRows()
    } else {
      for item in listItems { item.removeFromSuperview() }
      listItems.removeAll()
      selectedRowView = nil
    }

    applyFooterState(showsInlineURLPill: showsInlineURLPill)
    needsLayout = true
    layoutContent()
  }

  private func ensureSurfaceView() {
    let wantGlass: Bool
    if #available(macOS 26.0, *), usesLiquidGlass {
      wantGlass = true
    } else {
      wantGlass = false
    }

    if surfaceUsesGlass == wantGlass, surfaceView != nil {
      return
    }
    bodyContainer.removeFromSuperview()
    surfaceView?.removeFromSuperview()
    surfaceUsesGlass = wantGlass

    if #available(macOS 26.0, *), wantGlass {
      let glass = NSGlassEffectView(frame: bounds)
      glass.style = .regular
      glass.cornerRadius = Self.surfaceCornerRadius
      glass.contentView = bodyContainer
      addSubview(glass)
      surfaceView = glass
    } else {
      let backdrop = ChooserSurfaceVisualEffectView(cornerRadius: Self.surfaceCornerRadius)
      backdrop.frame = bounds
      backdrop.addSubview(bodyContainer)
      addSubview(backdrop)
      surfaceView = backdrop
    }
  }

  private func applyFooterState(showsInlineURLPill: Bool) {
    cancelButton.isHidden = callbacksForTesting.isIllustration
    if cancelButton.isHidden {
      detailsButton.isHidden = true
      footerCopyButton.isHidden = true
      settingsButton.isHidden = true
      return
    }
    let glassStyle: Bool
    if #available(macOS 26.0, *), usesLiquidGlass {
      glassStyle = true
    } else {
      glassStyle = false
    }
    let bezel: NSButton.BezelStyle
    if #available(macOS 26.0, *), glassStyle {
      bezel = .glass
    } else {
      bezel = .push
    }

    detailsButton.isHidden = !presentation.allowsDetails
    if presentation.allowsDetails {
      detailsButton.bezelStyle = bezel
      detailsButton.title = L10n.tr(
        showsDetails ? "Back to Apps" : presentation.kind == .mail ? "Show Email Link" : "Details"
      )
      detailsButton.image = NSImage(
        systemSymbolName: showsDetails ? "chevron.backward" : "info.circle",
        accessibilityDescription: nil
      )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .regular))
      applyHighlight(to: detailsButton, active: highlightedControl == .details)
    }

    let showFooterCopy = presentation.showsPayloadActions(showingDetails: showsDetails) && !showsInlineURLPill
    footerCopyButton.isHidden = !showFooterCopy
    if showFooterCopy {
      footerCopyButton.bezelStyle = bezel
      footerCopyButton.title = L10n.tr("Copy")
      footerCopyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .regular))
      let copyDesc = L10n.tr("Copy the original link")
      footerCopyButton.toolTip = showsDetails ? copyDesc : "\(copyDesc) (\u{2318}C)"
      footerCopyButton.setAccessibilityHelp(copyDesc)
      applyHighlight(to: footerCopyButton, active: highlightedControl == .copy)
    }

    let showSettings = !presentation.request.isPreview
    settingsButton.isHidden = !showSettings
    if showSettings {
      settingsButton.bezelStyle = bezel
      settingsButton.title = L10n.tr("Settings")
      settingsButton.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .regular))
      applyHighlight(to: settingsButton, active: highlightedControl == .settings)
    }

    cancelButton.bezelStyle = bezel
    cancelButton.title = L10n.tr("Cancel")
    cancelButton.image = nil
    applyHighlight(to: cancelButton, active: highlightedControl == .cancel)
  }

  private func applyHighlight(to control: NSButton, active: Bool) {
    control.setAccessibilitySelected(active)
    guard let layer = control.layer else { return }
    layer.borderWidth = active ? 2 : 0
    layer.borderColor = active ? NSColor.controlAccentColor.cgColor : nil
  }

  private func rebuildListRows() {
    for item in listItems { item.removeFromSuperview() }
    listItems.removeAll()
    selectedRowView = nil

    let labels = presentation.distinctLabels(styles: styles)
    let selectedID = presentation.selectedIndex.flatMap {
      presentation.rows.indices.contains($0) ? presentation.rows[$0].targetID : nil
    }
    let metrics = density.metrics
    let isGlass = usesLiquidGlass

    for group in presentation.groups {
      switch group {
      case .direct(_, let row):
        if let rowView = makeRowView(
          row, indented: false, label: labels[row.targetID],
          selectedID: selectedID, metrics: metrics, isGlass: isGlass
        ) {
          listDocumentView.addSubview(rowView)
          listItems.append(rowView)
          if row.targetID == selectedID { selectedRowView = rowView }
        }
      case .group(let applicationID, let rows):
        if let application = presentation.application(for: applicationID) {
          let header = ChooserGroupHeaderView(
            icon: AppIconCache.shared.icon(forFile: application.applicationURL.path, size: Self.iconSize),
            title: application.displayName,
            iconSize: Self.iconSize,
            metrics: metrics
          )
          listDocumentView.addSubview(header)
          listItems.append(header)
        }
        for row in rows {
          if let rowView = makeRowView(
            row, indented: true, label: labels[row.targetID],
            selectedID: selectedID, metrics: metrics, isGlass: isGlass
          ) {
            listDocumentView.addSubview(rowView)
            listItems.append(rowView)
            if row.targetID == selectedID { selectedRowView = rowView }
          }
        }
      }
    }
  }

  private func makeRowView(
    _ row: ChooserRow,
    indented: Bool,
    label: String?,
    selectedID: RouteTarget.ID?,
    metrics: ChooserMetrics,
    isGlass: Bool
  ) -> ChooserTargetRowView? {
    guard let target = presentation.target(for: row),
      let application = presentation.application(for: target.applicationID)
    else { return nil }
    let resolvedLabel = label
      ?? ChooserPresentation.label(for: target, applicationName: application.displayName, style: styles[target.id])
    let showIcon = !(indented && styles[target.id] == nil)
    let icon = showIcon
      ? AppIconCache.shared.icon(forFile: application.applicationURL.path, size: Self.iconSize)
      : nil
    let selected = target.id == selectedID
    let targetID = row.targetID
    let onSelection = callbacksForTesting.onSelection
    return ChooserTargetRowView(
      targetID: targetID,
      label: resolvedLabel,
      shortcut: row.shortcut,
      icon: icon,
      iconSize: Self.iconSize,
      isIndented: indented,
      isSelected: selected,
      metrics: metrics,
      usesLiquidGlass: isGlass,
      onSelect: callbacksForTesting.isIllustration ? nil : { onSelection(targetID) }
    )
  }

  var listScrollHeightForTesting: CGFloat { listScrollView.frame.height }

  private struct ComputedLayout {
    let headingHeight: CGFloat
    let previewSubtitleHeight: CGFloat
    let pillHeight: CGFloat
    let pillTextHeight: CGFloat
    let fileTypeHeight: CGFloat
    let errorHeight: CGFloat
    let detailsHeight: CGFloat
    let emptyHeight: CGFloat
    let naturalListHeight: CGFloat
    let listScrollHeight: CGFloat
    let footerHeight: CGFloat
    let totalHeight: CGFloat
  }

  private func computeLayout(forWidth width: CGFloat, maximumHeight: CGFloat?) -> ComputedLayout {
    let metrics = density.metrics
    let outerPadding = metrics.outerPadding
    let innerWidth = max(1, width - outerPadding * 2)
    let spacing = metrics.mainSpacing

    let headingH = measureTextHeight(headingLabel, width: innerWidth)
    var fixedHeight = outerPadding * 2 + headingH

    var subtitleH: CGFloat = 0
    if !previewSubtitleLabel.isHidden {
      subtitleH = measureTextHeight(previewSubtitleLabel, width: innerWidth)
      fixedHeight += spacing + subtitleH
    }

    var pillH: CGFloat = 0
    var pillTextH: CGFloat = 0
    if !urlPillView.isHidden {
      pillTextH = ceil(urlTextLabel.intrinsicContentSize.height)
      pillH = max(24, pillTextH + 12)
      fixedHeight += spacing + pillH
    }

    var fileTypeH: CGFloat = 0
    if !fileTypeLabel.isHidden {
      fileTypeH = measureTextHeight(fileTypeLabel, width: innerWidth)
      fixedHeight += spacing + fileTypeH
    }

    let footerH = cancelButton.isHidden ? 0 : max(22, ceil(cancelButton.intrinsicContentSize.height))
    if !cancelButton.isHidden { fixedHeight += spacing + 2 + footerH }

    var detailsH: CGFloat = 0
    if !detailsScrollView.isHidden {
      detailsH = max(44, min(150, (maximumHeight ?? 400) - 175))
      fixedHeight += spacing + detailsH
    }

    var emptyH: CGFloat = 0
    if !emptyLabel.isHidden {
      emptyH = measureTextHeight(emptyLabel, width: innerWidth)
      fixedHeight += spacing + emptyH
    }

    var naturalListH: CGFloat = 0
    var minimumListH: CGFloat = 0
    var foundFirstTargetRow = false
    if !listScrollView.isHidden && !listItems.isEmpty {
      let groupSpacing = metrics.groupSpacing
      for (index, item) in listItems.enumerated() {
        if index > 0 { naturalListH += groupSpacing }
        let itemHeight: CGFloat
        if let header = item as? ChooserGroupHeaderView {
          itemHeight = header.requiredHeight(forWidth: innerWidth)
        } else if let rowView = item as? ChooserTargetRowView {
          itemHeight = rowView.requiredHeight(forWidth: innerWidth)
        } else {
          itemHeight = 0
        }
        naturalListH += itemHeight
        if !foundFirstTargetRow {
          minimumListH = naturalListH
          if item is ChooserTargetRowView {
            foundFirstTargetRow = true
          }
        }
      }
    }

    var errorH: CGFloat = 0
    if !errorLabel.isHidden {
      let textW = max(1, innerWidth - 20)
      let measuredErrorH = max(16, measureTextHeight(errorLabel, width: textW))
      if let maxH = maximumHeight, !listScrollView.isHidden, minimumListH > 0 {
        let maxErrorH = max(16, maxH - fixedHeight - spacing - (spacing + minimumListH))
        errorH = min(measuredErrorH, maxErrorH)
      } else {
        errorH = measuredErrorH
      }
      fixedHeight += spacing + errorH
    }

    let listScrollH: CGFloat
    if !listScrollView.isHidden {
      if let maxH = maximumHeight {
        let availableForList = max(0, maxH - (fixedHeight + spacing))
        listScrollH = min(naturalListH, availableForList)
      } else {
        listScrollH = naturalListH
      }
      fixedHeight += spacing + listScrollH
    } else {
      listScrollH = 0
    }

    let total = maximumHeight.map { min($0, fixedHeight) } ?? fixedHeight
    return ComputedLayout(
      headingHeight: headingH,
      previewSubtitleHeight: subtitleH,
      pillHeight: pillH,
      pillTextHeight: pillTextH,
      fileTypeHeight: fileTypeH,
      errorHeight: errorH,
      detailsHeight: detailsH,
      emptyHeight: emptyH,
      naturalListHeight: naturalListH,
      listScrollHeight: listScrollH,
      footerHeight: footerH,
      totalHeight: max(1, ceil(total))
    )
  }

  private func layoutDetailsDocument(width: CGFloat) {
    let scrollerInset: CGFloat = detailsScrollView.hasVerticalScroller ? 6 : 0
    let contentW = max(1, width - scrollerInset)
    var y: CGFloat = 0
    let spacing: CGFloat = 9

    if !detailsTraceLabel.isHidden {
      let h = measureTextHeight(detailsTraceLabel, width: contentW)
      detailsTraceLabel.frame = NSRect(x: 0, y: y, width: contentW, height: h)
      y += h + spacing
    }
    if !detailsIssueLabel.isHidden {
      let h = measureTextHeight(detailsIssueLabel, width: contentW)
      detailsIssueLabel.frame = NSRect(x: 0, y: y, width: contentW, height: h)
      y += h + spacing
    }
    let titleH = measureTextHeight(detailsTitleLabel, width: contentW)
    detailsTitleLabel.frame = NSRect(x: 0, y: y, width: contentW, height: titleH)
    y += titleH + 3

    let urlH = measureTextHeight(detailsURLLabel, width: contentW)
    detailsURLLabel.frame = NSRect(x: 0, y: y, width: contentW, height: urlH)
    y += urlH

    detailsDocumentView.frame = NSRect(x: 0, y: 0, width: width, height: max(y, detailsScrollView.bounds.height))
  }

  private func layoutListDocument(width: CGFloat, totalNaturalHeight: CGFloat, scrollHeight: CGFloat) {
    let groupSpacing = density.metrics.groupSpacing
    var y: CGFloat = 0
    for (index, item) in listItems.enumerated() {
      if index > 0 { y += groupSpacing }
      let h: CGFloat
      if let header = item as? ChooserGroupHeaderView {
        h = header.requiredHeight(forWidth: width)
      } else if let rowView = item as? ChooserTargetRowView {
        h = rowView.requiredHeight(forWidth: width)
      } else {
        h = 0
      }
      item.frame = NSRect(x: 0, y: y, width: width, height: h)
      y += h
    }
    listDocumentView.frame = NSRect(x: 0, y: 0, width: width, height: max(totalNaturalHeight, scrollHeight))
  }

  private func layoutFooterButtons(
    y: CGFloat,
    outerPadding: CGFloat,
    innerWidth: CGFloat,
    height: CGFloat,
    isRTL: Bool
  ) {
    let spacing: CGFloat = 6
    let leadingButtons = [detailsButton, footerCopyButton, settingsButton].filter { !$0.isHidden }
    if #available(macOS 26, *) {
      for button in leadingButtons + [cancelButton] { button.layer?.cornerRadius = height / 2 }
    }
    let cancelSize = cancelButton.fittingSize
    let cancelW = ceil(cancelSize.width)

    if isRTL {
      cancelButton.frame = NSRect(x: outerPadding, y: y, width: cancelW, height: height)
      var cursorX = outerPadding + innerWidth
      for button in leadingButtons {
        let w = ceil(button.fittingSize.width)
        cursorX -= w
        button.frame = NSRect(x: cursorX, y: y, width: w, height: height)
        cursorX -= spacing
      }
    } else {
      var cursorX = outerPadding
      for button in leadingButtons {
        let w = ceil(button.fittingSize.width)
        button.frame = NSRect(x: cursorX, y: y, width: w, height: height)
        cursorX += w + spacing
      }
      cancelButton.frame = NSRect(
        x: max(cursorX + 4, outerPadding + innerWidth - cancelW),
        y: y,
        width: cancelW,
        height: height
      )
    }
  }

  private func measureTextHeight(_ field: NSTextField, width: CGFloat) -> CGFloat {
    guard let cell = field.cell else { return 0 }
    let measured = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: max(1, width), height: .greatestFiniteMagnitude))
    return ceil(measured.height)
  }

  @objc private func detailsButtonPressed() { callbacksForTesting.onToggleDetails() }
  @objc private func copyButtonPressed() { callbacksForTesting.onCopyURL() }
  @objc private func settingsButtonPressed() { callbacksForTesting.onOpenSettings(presentation.kind) }
  @objc private func cancelButtonPressed() { callbacksForTesting.onCancel() }
}

private final class ChooserButton: NSButton {
  override var acceptsFirstResponder: Bool { false }
  override func becomeFirstResponder() -> Bool { false }
}

private final class ChooserFlippedView: NSView {
  override var isFlipped: Bool { true }
}

private final class ChooserSurfaceVisualEffectView: NSVisualEffectView {
  private let cornerRadiusValue: CGFloat

  init(cornerRadius: CGFloat) {
    self.cornerRadiusValue = cornerRadius
    super.init(frame: .zero)
    material = .hudWindow
    blendingMode = .behindWindow
    state = .active
    wantsLayer = true
    updateLayerStyle()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateLayerStyle()
  }

  private func updateLayerStyle() {
    guard let layer else { return }
    layer.cornerRadius = cornerRadiusValue
    layer.cornerCurve = .continuous
    layer.masksToBounds = true
    layer.borderWidth = 0.5
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer.borderColor = NSColor.labelColor.withAlphaComponent(0.10).cgColor
    }
  }
}

private final class ChooserRoundedBoxView: NSView {
  private let cornerRadiusValue: CGFloat
  private let fillAlpha: CGFloat
  private let borderAlpha: CGFloat

  init(cornerRadius: CGFloat, fillAlpha: CGFloat, borderAlpha: CGFloat) {
    self.cornerRadiusValue = cornerRadius
    self.fillAlpha = fillAlpha
    self.borderAlpha = borderAlpha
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
    layer.borderWidth = 0.5
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer.backgroundColor = NSColor.labelColor.withAlphaComponent(fillAlpha).cgColor
      layer.borderColor = NSColor.labelColor.withAlphaComponent(borderAlpha).cgColor
    }
  }
}

private final class ChooserGroupHeaderView: NSView {
  private let iconView = NSImageView()
  private let titleLabel = NSTextField(labelWithString: "")
  private let iconSize: CGFloat
  private let metrics: ChooserMetrics

  override var isFlipped: Bool { true }

  init(icon: NSImage, title: String, iconSize: CGFloat, metrics: ChooserMetrics) {
    self.iconSize = iconSize
    self.metrics = metrics
    super.init(frame: .zero)
    iconView.image = icon
    iconView.imageScaling = .scaleProportionallyUpOrDown
    addSubview(iconView)

    titleLabel.stringValue = title
    titleLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
    titleLabel.textColor = .secondaryLabelColor
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.maximumNumberOfLines = 1
    addSubview(titleLabel)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func requiredHeight(forWidth width: CGFloat) -> CGFloat {
    let textH = ceil(titleLabel.intrinsicContentSize.height)
    return max(iconSize, textH) + metrics.headerVerticalPadding * 2
  }

  override func layout() {
    super.layout()
    let isRTL = L10n.isRightToLeft(L10n.currentCode)
    let h = bounds.height
    let padH = metrics.headerHorizontalPadding
    let iconY = floor((h - iconSize) * 0.5)
    let textH = ceil(titleLabel.intrinsicContentSize.height)
    let textY = floor((h - textH) * 0.5)
    let textW = max(1, bounds.width - padH * 2 - iconSize - 8)
    if isRTL {
      iconView.frame = NSRect(x: bounds.width - padH - iconSize, y: iconY, width: iconSize, height: iconSize)
      titleLabel.frame = NSRect(x: padH, y: textY, width: textW, height: textH)
    } else {
      iconView.frame = NSRect(x: padH, y: iconY, width: iconSize, height: iconSize)
      titleLabel.frame = NSRect(x: padH + iconSize + 8, y: textY, width: textW, height: textH)
    }
  }
}

private final class ChooserTargetRowView: NSView {
  private let targetID: RouteTarget.ID
  private let labelText: String
  private let shortcut: ChooserShortcut?
  private let iconSize: CGFloat
  private let hasIconSlot: Bool
  private let isSelected: Bool
  private let metrics: ChooserMetrics
  private let usesLiquidGlass: Bool
  private let onSelect: (@MainActor () -> Void)?

  private var iconView: NSImageView?
  private let labelField = NSTextField(labelWithString: "")
  private var shortcutContainer: NSView?
  private var shortcutLabel: NSTextField?
  private var isHovering = false
  private var trackingAreaRef: NSTrackingArea?

  override var isFlipped: Bool { true }

  init(
    targetID: RouteTarget.ID,
    label: String,
    shortcut: ChooserShortcut?,
    icon: NSImage?,
    iconSize: CGFloat,
    isIndented: Bool,
    isSelected: Bool,
    metrics: ChooserMetrics,
    usesLiquidGlass: Bool,
    onSelect: (@MainActor () -> Void)?
  ) {
    self.targetID = targetID
    self.labelText = label
    self.shortcut = shortcut
    self.iconSize = iconSize
    self.hasIconSlot = icon != nil || isIndented
    self.isSelected = isSelected
    self.metrics = metrics
    self.usesLiquidGlass = usesLiquidGlass
    self.onSelect = onSelect
    super.init(frame: .zero)

    wantsLayer = true
    setAccessibilityElement(onSelect != nil)
    setAccessibilityEnabled(onSelect != nil)
    setAccessibilityRole(.button)
    setAccessibilityIdentifier("picker-target-\(targetID)")
    setAccessibilityTitle(label)
    setAccessibilityLabel(label)
    setAccessibilitySelected(isSelected)

    if let icon {
      let iv = NSImageView()
      iv.image = icon
      iv.imageScaling = .scaleProportionallyUpOrDown
      addSubview(iv)
      self.iconView = iv
    }

    labelField.stringValue = label
    labelField.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    labelField.textColor = .labelColor
    labelField.lineBreakMode = .byTruncatingTail
    labelField.maximumNumberOfLines = 1
    addSubview(labelField)

    if let shortcut {
      let pill = NSView()
      pill.wantsLayer = true
      let scLabel = NSTextField(labelWithString: shortcut.label)
      scLabel.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
      scLabel.textColor = isSelected ? .labelColor : .secondaryLabelColor
      scLabel.alignment = .center
      pill.addSubview(scLabel)
      addSubview(pill)
      self.shortcutContainer = pill
      self.shortcutLabel = scLabel
    }

    updateColors()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func requiredHeight(forWidth width: CGFloat) -> CGFloat {
    let textH = ceil(labelField.intrinsicContentSize.height)
    let shortcutH = shortcutLabel.map { ceil($0.intrinsicContentSize.height) + 5 } ?? 0
    let contentH = max(hasIconSlot ? iconSize : 0, max(textH, shortcutH))
    return contentH + metrics.rowVerticalPadding * 2
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    guard onSelect != nil else { return }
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
    isHovering = true
    updateColors()
  }

  override func mouseExited(with event: NSEvent) {
    isHovering = false
    updateColors()
  }

  override func mouseUp(with event: NSEvent) {
    guard superview != nil else { return }
    let point = convert(event.locationInWindow, from: nil)
    if bounds.contains(point) {
      onSelect?()
    }
  }

  override func isAccessibilityEnabled() -> Bool { onSelect != nil }

  override func accessibilityPerformPress() -> Bool {
    guard superview != nil, let onSelect else { return false }
    onSelect()
    return true
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    updateColors()
  }

  override func layout() {
    super.layout()
    let isRTL = L10n.isRightToLeft(L10n.currentCode)
    let h = bounds.height
    let padH = metrics.rowHorizontalPadding

    var leadingOffset: CGFloat = padH
    if hasIconSlot {
      if let iconView {
        let iconY = floor((h - iconSize) * 0.5)
        let iconX = isRTL ? bounds.width - padH - iconSize : padH
        iconView.frame = NSRect(x: iconX, y: iconY, width: iconSize, height: iconSize)
      }
      leadingOffset += iconSize + 10
    }

    var trailingOffset: CGFloat = padH
    if let shortcutContainer, let shortcutLabel {
      let scSize = shortcutLabel.intrinsicContentSize
      let scW = max(16, ceil(scSize.width))
      let scH = ceil(scSize.height)
      let pillW = scW + 12
      let pillH = scH + 5
      let pillY = floor((h - pillH) * 0.5)
      let pillX = isRTL ? padH : bounds.width - padH - pillW
      shortcutContainer.frame = NSRect(x: pillX, y: pillY, width: pillW, height: pillH)
      shortcutLabel.frame = NSRect(x: 6, y: 2.5, width: scW, height: scH)
      trailingOffset += pillW + 8
    }

    let textH = ceil(labelField.intrinsicContentSize.height)
    let textY = floor((h - textH) * 0.5)
    let textW = max(1, bounds.width - leadingOffset - trailingOffset)
    let textX = isRTL ? trailingOffset : leadingOffset
    labelField.frame = NSRect(x: textX, y: textY, width: textW, height: textH)
  }

  private func updateColors() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      if let layer {
        layer.cornerRadius = usesLiquidGlass ? 11 : 8
        layer.cornerCurve = .continuous
        if isSelected {
          layer.backgroundColor = NSColor.controlAccentColor
            .withAlphaComponent(usesLiquidGlass ? 0.20 : 0.15).cgColor
          layer.borderWidth = 1
          layer.borderColor = NSColor.controlAccentColor
            .withAlphaComponent(usesLiquidGlass ? 0.48 : 0.40).cgColor
        } else if isHovering {
          layer.backgroundColor = NSColor.labelColor
            .withAlphaComponent(usesLiquidGlass ? 0.08 : 0.06).cgColor
          layer.borderWidth = 0
          layer.borderColor = nil
        } else {
          layer.backgroundColor = nil
          layer.borderWidth = 0
          layer.borderColor = nil
        }
      }
      if let shortcutLayer = shortcutContainer?.layer {
        shortcutLayer.cornerRadius = usesLiquidGlass ? 7 : 5
        shortcutLayer.cornerCurve = .continuous
        shortcutLayer.backgroundColor = NSColor.labelColor
          .withAlphaComponent(isSelected ? 0.12 : 0.07).cgColor
        shortcutLayer.borderWidth = 0.5
        shortcutLayer.borderColor = NSColor.labelColor.withAlphaComponent(0.10).cgColor
      }
    }
  }
}
