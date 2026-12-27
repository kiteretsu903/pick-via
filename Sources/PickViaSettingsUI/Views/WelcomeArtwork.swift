import AppKit
import PickViaCore
import PickViaRuntime
import SwiftUI

/// The opening illustration and review use the same rows and surface as the live panel.
struct WelcomeArtwork: View {
  enum Scene { case intro, flow, review, ready }
  private enum Stage { case link, press, open, point, select, launch }
  let scene: Scene
  @Environment(AppModel.self) private var model
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var stage = Stage.link
  @State private var rowY: CGFloat = 0
  private var still: Bool { reduceMotion || model.reducesPickerMotion }
  private var glass: Bool { LiquidGlassAppearance.isActive(preference: model.usesLiquidGlass) }

  var body: some View {
    ZStack {
      LinearGradient(
        colors: [Color(red: 0.09, green: 0.13, blue: 0.34), Color(red: 0.35, green: 0.38, blue: 0.8),
          Color(red: 0.78, green: 0.66, blue: 0.95), Color(red: 1, green: 0.76, blue: 0.66)],
        startPoint: .top, endPoint: .bottomTrailing)
      RadialGradient(
        colors: [Color.indigo.opacity(0.45), .clear],
        center: still || stage == .link || stage == .press ? .leading : .trailing, startRadius: 0, endRadius: 370)
      switch scene {
      case .intro:
        introduction
      case .review:
        let sample = presentation
        if sample.groups.isEmpty {
          PickViaAppIconImage(size: 80)
        } else {
          chooser(sample)
        }
      case .flow:
        HStack(spacing: 20) {
          Image(systemName: "link").font(.largeTitle).foregroundStyle(.white)
          routeArrow
          PickViaAppIconImage(size: 94)
          routeArrow
          VStack {
            ForEach(model.browsers.filter { $0.isAvailable(for: .web) }.prefix(3), id: \.id) { app in
              PickerTargetIcon(applicationURL: app.applicationURL, size: 48)
            }
          }
        }
      case .ready:
        PickViaAppIconImage(size: 80).offset(y: -60)
      }
    }
    .clipped()
    .accessibilityHidden(true)
    .allowsHitTesting(false)
  }

  private var introduction: some View {
    let sample = presentation
    let browser = sample.groups.first.flatMap { sample.application(for: $0.browserID) }
    let link = browser == nil || (!still && (stage == .link || stage == .press))
    let launch = !still && stage == .launch
    let pointing = stage == .point || stage == .select
    return ZStack {
      Label("example.com", systemImage: "link")
        .font(.title3.weight(.medium)).padding(.horizontal, 26).padding(.vertical, 13)
        .pickViaSurfaceCard(glass: glass, cornerRadius: 26)
        .scaleEffect(link ? (stage == .press && !still ? 0.94 : 1) : 1.18)
        .opacity(link ? 1 : 0)
      if let browser {
        chooser(sample)
          .scaleEffect(link ? 0.54 : launch ? 0.72 : 1)
          .opacity(link || launch ? 0 : 1)
        if !still {
          PickerTargetIcon(applicationURL: browser.applicationURL, size: 92)
            .scaleEffect(launch ? 1 : 0.24)
            .offset(y: launch ? 0 : rowY)
            .opacity(launch ? 1 : 0)
          let arrow = NSCursor.arrow
          Image(nsImage: arrow.image)
            .shadow(radius: 2, y: 2)
            .scaleEffect(stage == .press || stage == .select ? 0.82 : 1, anchor: .topLeading)
            .offset(x: arrow.image.size.width / 2 - arrow.hotSpot.x, y: arrow.image.size.height / 2 - arrow.hotSpot.y)
            .offset(x: pointing ? 0 : stage == .link ? 86 : 46, y: pointing ? rowY : stage == .link ? 40 : 4)
            .opacity(launch ? 0 : 1)
        }
      }
    }
    .task(id: still || browser == nil) {
      stage = .link
      guard !still, browser != nil else { return }
      let beats: [(Stage, Int, Double)] = [
        (.press, 1150, 0.26), (.open, 310, 0.44), (.point, 850, 0.52),
        (.select, 570, 0.16), (.launch, 440, 0.46), (.link, 1320, 0.48),
      ]
      while !Task.isCancelled {
        for (next, delay, duration) in beats {
          do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
          withAnimation(.smooth(duration: duration)) { stage = next }
        }
      }
    }
  }

  private var routeArrow: some View {
    Image(systemName: "chevron.forward.2")
      .font(.title3.weight(.medium)).foregroundStyle(.white)
      .symbolEffect(.pulse, options: .repeating, isActive: !still)
  }

  private var presentation: ChooserPresentation {
    ChooserPresentation.make(
      request: RoutingRequest(kind: .web, url: URL(string: "https://example.com")!),
      applications: model.browsers, targets: model.targets,
      assignedKeys: model.routingPolicySettings.policies.pickerKeys?.assignments(for: .web) ?? [:])
  }

  private func chooser(_ presentation: ChooserPresentation) -> some View {
    var sample = presentation
    if scene == .intro && stage == .select && !still { sample.moveSelection(.down) }
    let density = model.chooserDensity
    let width = density.localizedContentWidth
    return GeometryReader { proxy in
      let scale = min(1, max(1, proxy.size.width - 28) / width)
      let height = max(1, proxy.size.height - (scene == .review ? 80 : 48)) / scale
      WelcomeChooser(
        presentation: sample, density: density, height: height, glass: glass,
        showsURL: model.showsURLInChooser, styles: model.routingPolicySettings.policies.pickerStyles ?? [:],
        scale: scale, firstRowY: scene == .intro ? $rowY : nil)
        .animation(still || scene != .review ? nil : .smooth(duration: 0.24), value: sample.rows)
        .frame(width: width, height: height)
        .scaleEffect(scale)
        .shadow(color: .black.opacity(0.18), radius: 12, y: 7)
        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
    }
  }
}

private struct WelcomeChooser: NSViewRepresentable {
  let presentation: ChooserPresentation
  let density: ChooserDensity
  let height: CGFloat
  let glass: Bool
  let showsURL: Bool
  let styles: [RouteTarget.ID: PickerTargetStyle]
  let scale: CGFloat
  let firstRowY: Binding<CGFloat>?

  func makeNSView(context: Context) -> PreviewContainer {
    let chooser = ChooserContentView(
      presentation: presentation, showsURL: showsURL, density: density, maximumContentHeight: height,
      styles: styles, showsDetails: false, usesLiquidGlass: glass, highlightedControl: nil,
      callbacks: .illustration)
    return PreviewContainer(chooser: chooser)
  }

  func updateNSView(_ view: PreviewContainer, context: Context) {
    if firstRowY == nil, context.transaction.animation != nil, !context.transaction.disablesAnimations {
      let fade = CATransition()
      fade.type = .fade
      fade.duration = 0.24
      view.layer?.add(fade, forKey: "targets")
    }
    view.chooser.update(
      presentation: presentation, showsURL: showsURL, density: density, maximumContentHeight: height,
      styles: styles, showsDetails: false, usesLiquidGlass: glass, highlightedControl: nil,
      callbacks: .illustration)
    view.scale = scale
    view.firstRowY = firstRowY
    view.needsLayout = true
  }

  final class PreviewContainer: NSView {
    let chooser: ChooserContentView
    var scale: CGFloat = 1
    var firstRowY: Binding<CGFloat>?

    init(chooser: ChooserContentView) {
      self.chooser = chooser
      super.init(frame: .zero)
      wantsLayer = true
      addSubview(chooser)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
      super.layout()
      let height = chooser.requiredHeight(forWidth: bounds.width, maximumHeight: bounds.height)
      let frame = NSRect(x: 0, y: floor((bounds.height - height) / 2), width: bounds.width, height: height)
      chooser.frame = frame
      // Measure the actual target, including any group header and the current density.
      if let firstRowY, let row = chooser.firstTargetFrame {
        let y = (frame.minY + row.midY - bounds.midY) * scale
        if firstRowY.wrappedValue != y {
          DispatchQueue.main.async { firstRowY.wrappedValue = y }
        }
      }
    }
  }
}
