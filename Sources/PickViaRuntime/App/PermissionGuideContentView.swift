import AppKit
import PickViaCore

/// Instructions advance independently of the access checks. Only a coordinator result
/// can mark access as granted, even if the user has visited every page.
@MainActor
final class PermissionGuideContentView: NSView {
  static let cardWidth: CGFloat = 330
  static let cornerRadius: CGFloat = 22
  private static let inset: CGFloat = 18
  private static let headerHeight: CGFloat = 49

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
  private let subject = NSImageView()
  private let instruction = NSTextField(wrappingLabelWithString: "")
  private let spinner = NSProgressIndicator()
  private let list = PermissionList()
  private var profiles: [PermissionProfileRow] = []
  private let closeButton = NSButton()
  private let progress = NSProgressIndicator()
  private let scroll = NSScrollView()
  private let document = PermissionFlippedView()
  private let title = NSTextField(wrappingLabelWithString: "")
  private let detail = NSTextField(wrappingLabelWithString: "")
  private let resultIcon = NSImageView()
  private var rows: [PermissionBrowserRow] = []
  private var scrollAnchor: (id: String, offset: CGFloat)?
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
    scrollAnchor = nil
    document.scroll(.zero)
  }

  func stopAnimations() {
    detail.layer?.removeAnimation(forKey: "step")
    instruction.layer?.removeAnimation(forKey: "step")
    for row in profiles { row.layer?.removeAnimation(forKey: "appear") }
    spinner.stopAnimation(nil)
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
    brand.font = .systemFont(ofSize: 13, weight: .semibold)
    brand.textColor = .secondaryLabelColor
    subject.imageScaling = .scaleProportionallyUpOrDown
    subject.setAccessibilityElement(false)
    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.isDisplayedWhenStopped = false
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
    for field in [title, detail, instruction] {
      field.maximumNumberOfLines = 0
      document.addSubview(field)
    }
    document.addSubview(resultIcon)
    document.addSubview(subject, positioned: .below, relativeTo: resultIcon)
    document.addSubview(spinner)
    document.addSubview(list)
    for control in [icon, brand, closeButton, progress, scroll, primary, secondary] {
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
    for field in [title, detail, instruction] { field.alignment = rtl ? .right : .left }
    let safari = session.kind == .safariAccessibility
    title.stringValue = L10n.tr(safari ? "Safari profiles" : "Folder access")
    subject.image = safari
      ? AppIconCache.shared.icon(forFile: "/Applications/Safari.app", size: 56)
      : NSWorkspace.shared.icon(for: .folder)
    instruction.stringValue = ""
    spinner.stopAnimation(nil)
    closeButton.toolTip = L10n.tr("Close")
    closeButton.setAccessibilityLabel(closeButton.toolTip)
    secondary.isHidden = true
    primary.isHidden = true
    progress.isHidden = true
    resultIcon.isHidden = true
    let previousDetail = detail.stringValue
    detail.stringValue = ""
    switch session.phase {
    case .explaining, .waiting:
      if session.kind == .safariAccessibility, session.items.first?.status == .granted {
        detail.stringValue = L10n.tr("Reading Safari profiles…")
        if !reducesMotion { spinner.startAnimation(nil) }
      } else {
        showInstructions(for: session.kind)
      }
    case .completed:
      if let summary = session.completionSummary { showCompletion(summary) }
      configure(primary, L10n.tr("Continue"), "return", #selector(returnPressed), prominent: true)
    case .failed(let message):
      detail.stringValue = L10n.tr(message)
      showResultIcon(success: false)
      configure(secondary, L10n.tr("Back"), "return", #selector(returnPressed))
      configure(primary, session.isChecking ? L10n.tr("Checking…") : L10n.tr("Try Again"),
        "check-now", #selector(retryPressed), prominent: true)
      primary.isEnabled = !session.isChecking
    }
    if previousDetail != detail.stringValue {
      scrollAnchor = nil
      document.scroll(.zero)
      if !reducesMotion {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.18
        detail.layer?.add(fade, forKey: "step")
        instruction.layer?.add(fade, forKey: "step")
      }
    }
    let names: [String]
    if case .safariAccessibility(let found) = session.completionSummary {
      names = found
    } else {
      names = []
    }
    if profiles.map(\.name.stringValue) != names {
      for row in profiles { row.removeFromSuperview() }
      profiles = names.enumerated().map { index, name in
        let row = PermissionProfileRow(name: name, index: index)
        list.addSubview(row)
        if !reducesMotion {
          let fade = CABasicAnimation(keyPath: "opacity")
          fade.fromValue = 0
          fade.toValue = 1
          fade.duration = 0.24
          fade.beginTime = CACurrentMediaTime() + Double(min(index, 4)) * 0.045
          fade.fillMode = .backwards
          row.layer?.add(fade, forKey: "appear")
        }
        return row
      }
    }
    let items = session.kind == .filesAndFolders ? session.items : []
    if items != rows.map(\.item) {
      // A granted row loses its folder button. Keep the browser at the top of the viewport in place.
      let top = scroll.documentVisibleRect.minY - list.frame.minY
      if let row = rows.first(where: { $0.frame.minY <= top && top < $0.frame.maxY }) {
        scrollAnchor = (row.item.id, top - row.frame.minY)
      }
      for row in rows { row.removeFromSuperview() }
      rows = items.map { item in
        let row = PermissionBrowserRow(item: item) { [weak coordinator] in
          Task { await coordinator?.chooseProfileFolder(for: item.id) }
        }
        list.addSubview(row)
        return row
      }
    }
    needsLayout = true
  }

  private func showInstructions(for kind: PermissionGuideKind) {
    let pages = steps(for: kind)
    detail.stringValue = pages[step].title
    instruction.stringValue = pages[step].instruction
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
      .withSymbolConfiguration(.init(pointSize: 16, weight: .medium))
    resultIcon.contentTintColor = success ? .systemGreen : .systemOrange
    resultIcon.isHidden = false
  }

  private func showCompletion(_ summary: PermissionGuideCompletionSummary) {
    switch summary {
    case .filesAndFolders(_, let removed, let unreadable, _):
      showResultIcon(success: unreadable.isEmpty)
      detail.stringValue = L10n.tr(unreadable.isEmpty ? "Profile settings loaded" : "Couldn’t load profiles")
      var notes: [String] = []
      if !unreadable.isEmpty {
        notes.append(L10n.tr("Couldn’t read profiles for {0}.", unreadable.joined(separator: ", ")))
      }
      if removed > 0 { notes.append(RescanSummary(removedCount: removed).browserText) }
      instruction.stringValue = notes.joined(separator: "\n")
    case .safariAccessibility(let names):
      showResultIcon(success: true)
      detail.stringValue = AppModel.profileCountText(names.count)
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
    if #available(macOS 26, *) {
      button.controlSize = .large
    } else {
      button.controlSize = .regular
    }
    button.keyEquivalent = prominent ? "\r" : ""
    if #available(macOS 26, *) {
      button.tintProminence = prominent ? .primary : .none
    }
    button.title = name
    button.font = .systemFont(ofSize: NSFont.systemFontSize(for: button.controlSize))
    button.target = self
    button.action = action
    button.setAccessibilityIdentifier("permission-guide-\(id)")
    button.isHidden = false
    button.isEnabled = true
  }

  private func changeStep(by offset: Int) {
    step += offset
    applyState()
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

  // The AppKit frame includes bezel margins outside its alignment rect.
  private func size(of button: NSButton) -> NSSize {
    let fitting = button.intrinsicContentSize
    let margins = button.alignmentRectInsets
    let text = button.attributedTitle.size()
    return NSSize(width: ceil(max(fitting.width, text.width + 28) + margins.left + margins.right),
                  height: ceil(fitting.height + margins.top + margins.bottom))
  }

  private var footerHeight: CGFloat {
    guard !primary.isHidden else { return 4 }
    let main = size(of: primary)
    let other = size(of: secondary)
    let stacked = !secondary.isHidden && other.width + main.width + 10 > Self.cardWidth - 2 * Self.inset
    return 16 + main.height + (stacked ? other.height + 8 : 0)
  }

  private func listHeight(width: CGFloat) -> CGFloat {
    let inner = width - 24
    return rows.reduce(0) { $0 + $1.requiredHeight(width: inner) }
      + profiles.reduce(0) { $0 + $1.requiredHeight(width: inner) }
  }

  func requiredHeight(forWidth width: CGFloat) -> CGFloat {
    let innerWidth = width - Self.inset * 2
    let rowsHeight = listHeight(width: innerWidth)
    let measured = Self.headerHeight + textHeight(width: innerWidth)
      + min(rowsHeight, maxChecklistHeight) + footerHeight
    return min(measured, maxCardHeight ?? measured)
  }

  private func headingHeight(width: CGFloat) -> CGFloat {
    max(56, title.height(forGuideWidth: width - 64) + 3 + detail.height(forGuideWidth: width - 64))
  }

  private func textHeight(width: CGFloat) -> CGFloat {
    let extra = instruction.stringValue.isEmpty ? 0 : instruction.height(forGuideWidth: width) + 12
    return headingHeight(width: width) + extra + 14
  }

  override func layout() {
    super.layout()
    let rtl = userInterfaceLayoutDirection == .rightToLeft
    let inset = Self.inset
    let width = bounds.width - 2 * inset
    surfaceView?.frame = bounds
    bodyContainer.frame = bounds
    let brandWidth = ceil(brand.intrinsicContentSize.width)
    icon.frame = NSRect(x: rtl ? bounds.width - inset - 22 : inset, y: 13, width: 22, height: 22)
    brand.frame = NSRect(
      x: rtl ? icon.frame.minX - 5 - brandWidth : icon.frame.maxX + 5, y: 15, width: brandWidth, height: 19)
    closeButton.frame = NSRect(x: rtl ? inset - 2 : bounds.width - inset - 21, y: 12, width: 23, height: 24)
    progress.frame = NSRect(x: inset, y: 37, width: width, height: 10)

    let main = size(of: primary)
    let other = size(of: secondary)
    let stacked = !secondary.isHidden && main.width + other.width + 10 > width
    let primaryWidth = min(width, main.width)
    let secondaryWidth = min(width, other.width)
    primary.frame = NSRect(
      x: rtl ? inset : bounds.width - inset - primaryWidth,
      y: bounds.height - main.height - 13, width: primaryWidth, height: main.height)
    secondary.frame = NSRect(
      x: rtl ? bounds.width - inset - secondaryWidth : inset,
      y: stacked ? primary.frame.minY - other.height - 8 : primary.frame.minY,
      width: secondaryWidth, height: other.height)

    let viewportHeight = max(1, bounds.height - footerHeight - Self.headerHeight)
    scroll.frame = NSRect(x: inset, y: Self.headerHeight, width: width, height: viewportHeight)
    let needsScroll = textHeight(width: width) + listHeight(width: width) > viewportHeight
    scroll.hasVerticalScroller = needsScroll
    let docWidth = scroll.contentSize.width
    let gutter: CGFloat = needsScroll && scroll.scrollerStyle == .overlay ? 14 : 0
    let textWidth = docWidth - gutter
    let x = rtl ? gutter : 0
    let heading = headingHeight(width: textWidth)
    let labelWidth = textWidth - 64
    let labelX = rtl ? x : x + 64
    let titleHeight = title.height(forGuideWidth: labelWidth)
    let detailHeight = detail.height(forGuideWidth: labelWidth)
    subject.frame = NSRect(x: rtl ? x + textWidth - 56 : x, y: floor((heading - 56) / 2), width: 56, height: 56)
    resultIcon.frame = NSRect(x: rtl ? subject.frame.minX : subject.frame.maxX - 19,
                              y: subject.frame.maxY - 19, width: 19, height: 19)
    spinner.frame = resultIcon.frame
    title.frame = NSRect(x: labelX, y: floor((heading - titleHeight - detailHeight - 3) / 2),
                         width: labelWidth, height: titleHeight)
    detail.frame = NSRect(x: labelX, y: title.frame.maxY + 3, width: labelWidth, height: detailHeight)
    instruction.isHidden = instruction.stringValue.isEmpty
    instruction.frame = NSRect(x: x, y: heading + 12, width: textWidth, height: instruction.height(forGuideWidth: textWidth))
    list.frame = NSRect(x: x, y: textHeight(width: textWidth), width: textWidth, height: listHeight(width: textWidth))
    list.isHidden = rows.isEmpty && profiles.isEmpty
    var y: CGFloat = 0
    for row in rows {
      row.frame = NSRect(x: 12, y: y, width: textWidth - 24, height: row.requiredHeight(width: textWidth - 24))
      y = row.frame.maxY
    }
    for row in profiles {
      row.frame = NSRect(x: 12, y: y, width: textWidth - 24, height: row.requiredHeight(width: textWidth - 24))
      y = row.frame.maxY
    }
    list.needsDisplay = true
    document.frame.size = NSSize(width: docWidth, height: max(list.frame.maxY, viewportHeight))
    if let anchor = scrollAnchor, let row = rows.first(where: { $0.item.id == anchor.id }) {
      document.scroll(NSPoint(x: 0, y: list.frame.minY + row.frame.minY + min(anchor.offset, row.frame.height - 1)))
    }
    scrollAnchor = nil
  }
}

private final class PermissionList: NSView {
  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 13, yRadius: 13)
    NSColor.controlBackgroundColor.withAlphaComponent(0.6).setFill()
    shape.fill()
    NSColor.separatorColor.withAlphaComponent(0.16).setStroke()
    shape.lineWidth = 0.5
    shape.stroke()
    for row in subviews.dropFirst() {
      let start: CGFloat = userInterfaceLayoutDirection == .rightToLeft ? 12 : 46
      NSBezierPath.strokeLine(from: NSPoint(x: start, y: row.frame.minY),
                              to: NSPoint(x: bounds.width - 58 + start, y: row.frame.minY))
    }
  }
}

private final class PermissionProfileRow: NSView {
  let name = NSTextField(wrappingLabelWithString: "")
  private let initial = NSTextField(labelWithString: "")

  init(name: String, index: Int) {
    super.init(frame: .zero)
    wantsLayer = true
    self.name.stringValue = name
    self.name.font = .systemFont(ofSize: 13, weight: .medium)
    self.name.maximumNumberOfLines = 0
    initial.stringValue = String(name.prefix(1)).uppercased()
    initial.font = .systemFont(ofSize: 12, weight: .semibold)
    initial.alignment = .center
    initial.textColor = index.isMultiple(of: 2) ? .systemIndigo : .systemTeal
    initial.setAccessibilityElement(false)
    addSubview(initial)
    addSubview(self.name)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  func requiredHeight(width: CGFloat) -> CGFloat {
    max(42, name.height(forGuideWidth: width - 34) + 14)
  }

  override func draw(_ dirtyRect: NSRect) {
    initial.textColor?.withAlphaComponent(0.15).setFill()
    NSBezierPath(ovalIn: NSRect(x: initial.frame.minX, y: bounds.midY - 12, width: 24, height: 24)).fill()
  }

  override func layout() {
    super.layout()
    let rtl = L10n.isRightToLeft(L10n.currentCode)
    initial.frame = NSRect(x: rtl ? bounds.width - 24 : 0, y: floor(bounds.midY - 8), width: 24, height: 16)
    let height = name.height(forGuideWidth: bounds.width - 34)
    name.frame = NSRect(x: rtl ? 0 : 34, y: floor(bounds.midY - height / 2), width: bounds.width - 34, height: height)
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
      choose.bezelStyle = .push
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
    material = .popover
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
