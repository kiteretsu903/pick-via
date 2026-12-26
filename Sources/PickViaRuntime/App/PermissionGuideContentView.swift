import AppKit
import PickViaCore

/// Instructions advance independently of the access checks. Only a coordinator result
/// can mark access as granted, even if the user has visited every page.
@MainActor
final class PermissionGuideContentView: NSView {
  static let cardWidth: CGFloat = 312
  static let cornerRadius: CGFloat = 22
  private static let inset: CGFloat = 20
  private static let headerHeight: CGFloat = 66

  private weak var coordinator: PermissionGuideCoordinator?
  private let controlPermissionEra: MacOSControlPermission.Era
  private var usesLiquidGlass: Bool
  private var reducesMotion: Bool
  private var maxChecklistHeight: CGFloat
  private var maxCardHeight: CGFloat?
  private var step = 0

  var isSettingsFrontmost = false {
    didSet { if oldValue != isSettingsFrontmost { applyState() } }
  }
  var onSizeChange: (() -> Void)?

  private var surfaceView: NSView?
  private var surfaceUsesGlass: Bool?
  private let bodyContainer = PermissionFlippedView()
  private let icon = NSImageView()
  private let brand = NSTextField(labelWithString: "PickVia")
  private let category = NSTextField(labelWithString: "")
  private let closeButton = NSButton()
  private let progress = NSProgressIndicator()
  private let scroll = NSScrollView()
  private let document = PermissionFlippedView()
  private let title = NSTextField(wrappingLabelWithString: "")
  private let detail = NSTextField(wrappingLabelWithString: "")
  private let resultIcon = NSImageView()
  private var rows: [PermissionBrowserRow] = []
  private let divider = NSBox()
  private let primary = NSButton()
  private let secondary = NSButton()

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
    super.init(frame: NSRect(x: 0, y: 0, width: Self.cardWidth, height: 300))
    setupViews()
    applyState()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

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

  func resetSteps() {
    step = 0
    document.scroll(.zero)
  }

  func stopAnimations() {
    document.layer?.removeAnimation(forKey: "step")
  }

  private func setupViews() {
    wantsLayer = true
    // NSGlassEffectView hosts rectangular layers. Clip them to the panel's continuous contour.
    layer?.cornerRadius = Self.cornerRadius
    layer?.cornerCurve = .continuous
    layer?.masksToBounds = true
    setAccessibilityIdentifier("permission-guide-card")

    icon.image = NSApp?.applicationIconImage
    icon.imageScaling = .scaleProportionallyUpOrDown
    icon.setAccessibilityElement(false)
    brand.font = .systemFont(ofSize: 14, weight: .semibold)
    category.font = .systemFont(ofSize: 12, weight: .medium)
    category.textColor = .secondaryLabelColor
    closeButton.isBordered = false
    closeButton.keyEquivalent = "\u{1b}"
    closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 16, weight: .regular))
    closeButton.contentTintColor = .secondaryLabelColor
    closeButton.target = self
    closeButton.action = #selector(closePressed)
    closeButton.setAccessibilityIdentifier("permission-guide-close")
    progress.style = .bar
    progress.isIndeterminate = false
    progress.controlSize = .small
    scroll.drawsBackground = false
    scroll.documentView = document
    document.wantsLayer = true
    resultIcon.setAccessibilityElement(false)
    title.font = .systemFont(ofSize: 19, weight: .semibold)
    title.setAccessibilityIdentifier("permission-guide-title")
    detail.font = .systemFont(ofSize: 13)
    detail.textColor = .secondaryLabelColor
    for field in [title, detail] {
      field.maximumNumberOfLines = 0
      document.addSubview(field)
    }
    document.addSubview(resultIcon)
    divider.boxType = .separator
    for control in [icon, brand, category, closeButton, progress, scroll, divider, primary, secondary] {
      bodyContainer.addSubview(control)
    }
  }

  private struct Step {
    let title: String
    let instruction: String
  }

  private func steps(for kind: PermissionGuideKind) -> [Step] {
    let modern = controlPermissionEra == .systemAndAppProtectionOverride
    switch kind {
    case .filesAndFolders:
      let items = coordinator?.session?.items ?? []
      var instruction = items.count == 1
        ? L10n.tr("Turn on {0}.", items[0].title)
        : L10n.tr("Turn on the browsers below.")
      if coordinator?.session?.offersOtherBrowsers == true {
        instruction += "\n\n" + L10n.tr("Want to use profiles from other browsers? You can turn those on here too.")
      }
      if modern {
        instruction += "\n\n" + L10n.tr("Click {0} when you’re finished.", L10n.systemLabel("Done"))
      }
      return [
        Step(
          title: L10n.tr("Find PickVia"),
          instruction: modern
            ? L10n.tr("In {0}, click the info button next to PickVia.", L10n.systemLabel("Files & Folders"))
            : L10n.tr("In Files & Folders, expand PickVia.")),
        Step(
          title: L10n.tr("Allow folder access"),
          instruction: instruction),
      ]
    case .safariAccessibility where modern:
      return [
        Step(
          title: L10n.tr("Add PickVia"),
          instruction: L10n.tr("Click + below the list and select PickVia. If it’s already listed, click its info button.")),
        Step(
          title: L10n.systemLabel("Choose Apps"),
          instruction: L10n.tr("Select “{0}” to limit access to Safari.", L10n.systemLabel("Choose Apps"))),
        Step(
          title: L10n.tr("Add Safari"),
          instruction: L10n.tr("Click + below the app list, select Safari, then click {0}.", L10n.systemLabel("Add"))),
        Step(
          title: L10n.tr("Open links automatically"),
          instruction: L10n.tr(
            "Choose {0} next to Safari so PickVia can open links in your selected profile without asking each time. Confirm if asked, then click {1}.",
            L10n.systemLabel("Always"), L10n.systemLabel("Done"))),
      ]
    case .safariAccessibility:
      return [
        Step(
          title: L10n.tr("Turn on PickVia in {0}", L10n.systemLabel(MacOSControlPermission.name(for: controlPermissionEra))),
          instruction: L10n.tr("Not listed? Click + at the bottom to add it.")),
      ]
    }
  }

  private func applyState() {
    ensureSurfaceView()
    guard let session = coordinator?.session else { return }
    if reducesMotion { stopAnimations() }
    let rtl = L10n.isRightToLeft(L10n.currentCode)
    userInterfaceLayoutDirection = rtl ? .rightToLeft : .leftToRight
    bodyContainer.userInterfaceLayoutDirection = userInterfaceLayoutDirection
    progress.userInterfaceLayoutDirection = userInterfaceLayoutDirection
    category.alignment = rtl ? .left : .right
    for field in [title, detail] { field.alignment = rtl ? .right : .left }
    category.stringValue = session.kind == .filesAndFolders ? L10n.tr("Folder access") : L10n.tr("Safari profiles")
    closeButton.toolTip = L10n.tr("Close")
    closeButton.setAccessibilityLabel(closeButton.toolTip)
    secondary.isHidden = true
    primary.isHidden = true
    progress.isHidden = true
    resultIcon.isHidden = true
    detail.stringValue = ""

    let previousTitle = title.stringValue
    switch session.phase {
    case .explaining, .waiting:
      if session.kind == .safariAccessibility, session.items.first?.status == .granted {
        title.stringValue = L10n.tr("Safari access granted")
        detail.stringValue = L10n.tr("Reading Safari profiles…")
      } else {
        showInstructions(for: session.kind)
      }
    case .completed:
      if let summary = session.completionSummary { showCompletion(summary) }
      configure(primary, L10n.tr("Continue"), "return", #selector(returnPressed), prominent: true)
    case .failed(let message):
      title.stringValue = L10n.tr("Safari access granted")
      detail.stringValue = L10n.tr(message)
      showResultIcon(success: false)
      configure(secondary, L10n.tr("Back"), "return", #selector(returnPressed))
      configure(primary, session.isChecking ? L10n.tr("Checking…") : L10n.tr("Try Again"),
        "check-now", #selector(retryPressed), prominent: true)
      primary.isEnabled = !session.isChecking
    }
    if previousTitle != title.stringValue { document.scroll(.zero) }
    divider.isHidden = primary.isHidden && secondary.isHidden
    let items = session.kind == .filesAndFolders ? session.items : []
    if items != rows.map(\.item) {
      for row in rows { row.removeFromSuperview() }
      rows = items.map { item in
        let row = PermissionBrowserRow(item: item) { [weak coordinator] in
          Task { await coordinator?.chooseProfileFolder(for: item.id) }
        }
        document.addSubview(row)
        return row
      }
    }
    needsLayout = true
  }

  private func showInstructions(for kind: PermissionGuideKind) {
    let pages = steps(for: kind)
    title.stringValue = pages[step].title
    detail.stringValue = pages[step].instruction
    progress.isHidden = pages.count == 1
    progress.maxValue = Double(pages.count)
    progress.doubleValue = Double(step + 1)
    progress.setAccessibilityLabel(L10n.tr("{0} of {1}", String(step + 1), String(pages.count)))
    if step > 0 {
      configure(secondary, L10n.tr("Back"), "back", #selector(backPressed))
    }
    if !isSettingsFrontmost {
      configure(primary, L10n.tr("Open Settings"), "open-settings", #selector(openSettingsPressed), prominent: true)
    } else if step + 1 < pages.count {
      configure(primary, L10n.tr("Next"), "next", #selector(nextPressed), prominent: true)
    } else {
      configure(primary, L10n.tr("Set Up Later"), "later", #selector(returnPressed))
    }
  }

  private func showResultIcon(success: Bool) {
    let symbol = success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
    resultIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 19, weight: .medium))
    resultIcon.contentTintColor = success ? .systemGreen : .systemOrange
    resultIcon.isHidden = false
  }

  private func showCompletion(_ summary: PermissionGuideCompletionSummary) {
    switch summary {
    case .filesAndFolders(_, let removed, let unreadable, _):
      showResultIcon(success: unreadable.isEmpty)
      title.stringValue = L10n.tr(unreadable.isEmpty ? "Profile settings loaded" : "Couldn’t load profiles")
      var notes: [String] = []
      if !unreadable.isEmpty {
        notes.append(L10n.tr("Couldn’t read profiles for {0}.", unreadable.joined(separator: ", ")))
      }
      if removed > 0 { notes.append(RescanSummary(removedCount: removed).browserText) }
      detail.stringValue = notes.joined(separator: "\n")
    case .safariAccessibility(let count):
      showResultIcon(success: true)
      title.stringValue = L10n.tr("Safari access granted")
      detail.stringValue = switch count {
      case 0: L10n.tr("No Safari profiles found")
      case 1: L10n.tr("1 Safari profile found")
      default: L10n.tr("{0} Safari profiles found", String(count))
      }
    }
  }

  private func configure(
    _ button: NSButton, _ name: String, _ id: String, _ action: Selector, prominent: Bool = false
  ) {
    if #available(macOS 26, *), usesLiquidGlass {
      button.bezelStyle = .glass
    } else {
      button.bezelStyle = .push
    }
    button.controlSize = .large
    button.keyEquivalent = prominent ? "\r" : ""
    if #available(macOS 26, *) {
      button.tintProminence = prominent ? .primary : .none
    }
    button.title = name
    button.target = self
    button.action = action
    button.setAccessibilityIdentifier("permission-guide-\(id)")
    button.isHidden = false
    button.isEnabled = true
  }

  private func changeStep(by offset: Int) {
    step += offset
    applyState()
    if !reducesMotion {
      let fade = CATransition()
      fade.type = .fade
      fade.duration = 0.18
      document.layer?.add(fade, forKey: "step")
    }
    onSizeChange?()
  }

  @objc private func backPressed() { changeStep(by: -1) }
  @objc private func nextPressed() { changeStep(by: 1) }
  @objc private func closePressed() { coordinator?.dismiss() }
  @objc private func openSettingsPressed() { coordinator?.reopenSystemSettings() }
  @objc private func retryPressed() { coordinator?.checkNow() }
  @objc private func returnPressed() { coordinator?.returnToPickVia() }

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

  private var footerHeight: CGFloat {
    guard !divider.isHidden else { return 8 }
    let primarySize = primary.intrinsicContentSize
    let secondarySize = secondary.intrinsicContentSize
    let stacked = !secondary.isHidden && secondarySize.width + primarySize.width + 10 > Self.cardWidth - 2 * Self.inset
    return 30 + primarySize.height + (stacked ? secondarySize.height + 8 : 0)
  }

  func requiredHeight(forWidth width: CGFloat) -> CGFloat {
    let innerWidth = width - Self.inset * 2
    let rowsHeight = rows.reduce(0) { $0 + $1.requiredHeight(width: innerWidth) }
    let measured = Self.headerHeight + textHeight(width: innerWidth)
      + min(rowsHeight, maxChecklistHeight) + footerHeight
    return min(measured, maxCardHeight ?? measured)
  }

  private func textHeight(width: CGFloat) -> CGFloat {
    let titleWidth = width - (resultIcon.isHidden ? 0 : 30)
    let bodyHeight = detail.stringValue.isEmpty ? 0 : 8 + detail.height(forGuideWidth: width)
    return 10 + title.height(forGuideWidth: titleWidth) + bodyHeight + 14
  }

  override func layout() {
    super.layout()
    let rtl = userInterfaceLayoutDirection == .rightToLeft
    let inset = Self.inset
    let width = bounds.width - 2 * inset
    surfaceView?.frame = bounds
    bodyContainer.frame = bounds
    let brandWidth = ceil(brand.intrinsicContentSize.width)
    icon.frame = NSRect(x: rtl ? bounds.width - inset - 30 : inset, y: 15, width: 30, height: 30)
    brand.frame = NSRect(
      x: rtl ? icon.frame.minX - 6 - brandWidth : icon.frame.maxX + 6, y: 21, width: brandWidth, height: 20)
    category.frame = NSRect(
      x: rtl ? inset + 29 : brand.frame.maxX + 8, y: 22, width: width - brandWidth - 73, height: 18)
    closeButton.frame = NSRect(x: rtl ? inset - 2 : bounds.width - inset - 21, y: 18, width: 23, height: 24)
    progress.frame = NSRect(x: inset, y: 51, width: width, height: 12)

    let footerTop = bounds.height - footerHeight
    divider.frame = NSRect(x: inset, y: footerTop, width: width, height: 1)
    let main = primary.intrinsicContentSize
    let other = secondary.intrinsicContentSize
    let stacked = !secondary.isHidden && main.width + other.width + 10 > width
    let primaryWidth = min(width, main.width)
    let secondaryWidth = min(width, other.width)
    primary.frame = NSRect(
      x: rtl ? inset : bounds.width - inset - primaryWidth,
      y: bounds.height - main.height - 16, width: primaryWidth, height: main.height)
    secondary.frame = NSRect(
      x: rtl ? bounds.width - inset - secondaryWidth : inset,
      y: stacked ? primary.frame.minY - other.height - 8 : primary.frame.minY,
      width: secondaryWidth, height: other.height)

    let viewportHeight = max(1, footerTop - Self.headerHeight)
    scroll.frame = NSRect(x: inset, y: Self.headerHeight, width: width, height: viewportHeight)
    let needsScroll = textHeight(width: width) + rows.reduce(0) { $0 + $1.requiredHeight(width: width) } > viewportHeight
    scroll.hasVerticalScroller = needsScroll
    let docWidth = scroll.contentSize.width
    let gutter: CGFloat = needsScroll && scroll.scrollerStyle == .overlay ? 14 : 0
    let textWidth = docWidth - gutter
    let x = rtl ? gutter : 0
    let offset: CGFloat = resultIcon.isHidden ? 0 : 30
    resultIcon.frame = NSRect(x: rtl ? x + textWidth - 24 : x, y: 10, width: 24, height: 24)
    title.frame = NSRect(
      x: rtl ? x : x + offset, y: 10, width: textWidth - offset, height: title.height(forGuideWidth: textWidth - offset))
    detail.isHidden = detail.stringValue.isEmpty
    detail.frame = NSRect(
      x: x, y: title.frame.maxY + 8, width: textWidth, height: detail.height(forGuideWidth: textWidth))
    var y = textHeight(width: textWidth)
    for row in rows {
      row.frame = NSRect(x: x, y: y, width: textWidth, height: row.requiredHeight(width: textWidth))
      y = row.frame.maxY
    }
    document.frame.size = NSSize(width: docWidth, height: max(y, viewportHeight))
  }
}

private extension NSTextField {
  func height(forGuideWidth width: CGFloat) -> CGFloat {
    ceil(cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height)
  }
}

private final class PermissionBrowserRow: NSView {
  let item: PermissionGuideItem
  private let icon = NSImageView()
  private let name = NSTextField(wrappingLabelWithString: "")
  private let status = NSTextField(labelWithString: "")

  private let choose = NSButton()
  private let onChoose: () -> Void

  init(item: PermissionGuideItem, onChoose: @escaping () -> Void) {
    self.onChoose = onChoose
    self.item = item
    super.init(frame: .zero)
    setAccessibilityIdentifier("permission-guide-item-\(item.id)")
    icon.image = item.applicationURL.map { AppIconCache.shared.icon(forFile: $0.path, size: 22) }
    icon.imageScaling = .scaleProportionallyUpOrDown
    icon.setAccessibilityElement(false)
    name.stringValue = item.title
    name.font = .systemFont(ofSize: 13, weight: .medium)
    name.maximumNumberOfLines = 0
    name.alignment = L10n.isRightToLeft(L10n.currentCode) ? .right : .left
    status.font = .systemFont(ofSize: 12, weight: .medium)
    switch item.status {
    case .waiting:
      status.stringValue = L10n.tr("Not allowed")
      status.textColor = .secondaryLabelColor
    case .granted:
      status.stringValue = L10n.tr("Allowed")
      status.textColor = .systemGreen
    case .metadataUnreadable:
      status.stringValue = L10n.tr("Unreadable")
      status.textColor = .systemOrange
    }
    addSubview(icon)
    addSubview(name)
    addSubview(status)
    if item.status == .waiting {
      choose.title = L10n.tr("Choose Folder…")
      choose.bezelStyle = .inline
      choose.controlSize = .small
      choose.target = self
      choose.action = #selector(choosePressed)
      choose.setAccessibilityLabel(L10n.tr("Choose a folder for {0}", item.title))
      choose.setAccessibilityIdentifier("permission-guide-folder-" + item.id)
      addSubview(choose)
    }
  }

  @objc private func choosePressed() { onChoose() }

  private var actionHeight: CGFloat {
    item.status == .waiting ? ceil(choose.intrinsicContentSize.height) + 3 : 0
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  private var statusWidth: CGFloat { ceil(status.intrinsicContentSize.width) }

  func requiredHeight(width: CGFloat) -> CGFloat {
    max(40, name.height(forGuideWidth: width - statusWidth - 40) + 14) + actionHeight
  }

  override func layout() {
    super.layout()
    let rtl = L10n.isRightToLeft(L10n.currentCode)
    let centerY = bounds.midY + actionHeight / 2
    if item.status == .waiting {
      let size = choose.intrinsicContentSize
      choose.frame = NSRect(x: rtl ? bounds.width - 30 - size.width : 30, y: 5, width: size.width, height: size.height)
    }
    icon.frame = NSRect(x: rtl ? bounds.width - 22 : 0, y: floor(centerY - 11), width: 22, height: 22)
    let nameWidth = bounds.width - statusWidth - 40
    let height = name.height(forGuideWidth: nameWidth)
    name.frame = NSRect(
      x: rtl ? statusWidth + 10 : 30, y: floor(centerY - height / 2), width: nameWidth, height: height)
    let statusHeight = ceil(status.intrinsicContentSize.height)
    status.frame = NSRect(
      x: rtl ? 0 : bounds.width - statusWidth, y: floor(centerY - statusHeight / 2),
      width: statusWidth, height: statusHeight)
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
