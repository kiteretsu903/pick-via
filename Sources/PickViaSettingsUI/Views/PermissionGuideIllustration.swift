import AppKit
import PickViaCore
import PickViaRuntime
import SwiftUI

/// A passive illustration. Its clock drives only the example, never permission state.
enum GuideScene: Equatable {
  case requester, scope, target, always
  case control(String)
  case find(inline: Bool)
  case folders([PermissionGuideItem], inline: Bool)

  static let width: CGFloat = 348
  var height: CGFloat {
    if case .find = self { return 176 }
    if case .folders(let items, let inline) = self {
      return (inline ? 64 : 116) + 29 * CGFloat(min(4, items.count))
    }
    return 188
  }

  var adding: Bool { self == .requester || self == .target }

  var taps: [Double] {
    switch self {
    case .requester, .target: return [1.04, 2.15, 3.12]
    case .scope: return [1.38]
    case .always: return [1.1, 2.35, 3.65]
    case .control: return [1.22]
    case .find: return [1.25]
    case .folders(let items, let inline):
      let count = min(4, items.count)
      var result = (0..<count).map { 1.12 + 0.85 * Double($0) }
      if !inline { result.append(1.58 + 0.85 * Double(count)) }
      return result
    }
  }

  var still: Double {
    switch self {
    case .requester, .target: 0.94
    case .always: 2.22
    default: taps[0] - 0.11
    }
  }
}

private struct TapTargets: SwiftUI.PreferenceKey {
  static var defaultValue: [Int: Anchor<CGPoint>] { [:] }
  static func reduce(value: inout [Int: Anchor<CGPoint>], nextValue: () -> [Int: Anchor<CGPoint>]) {
    value.merge(nextValue(), uniquingKeysWith: { _, new in new })
  }
}

private extension View {
  // Aim just inside the bottom edge of text controls, clear of the localized label.
  func tapTarget(_ index: Int?, at point: UnitPoint = .center) -> some View {
    anchorPreference(key: TapTargets.self, value: .unitPoint(point)) { anchor in
      if let index { return [index: anchor] }
      return [:]
    }
  }
}

struct PermissionGuideIllustration: View {
  let scene: GuideScene
  let start: Date
  let pausedAt: Double?
  let width: CGFloat

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 30, paused: pausedAt != nil)) { clock in
      let taps = scene.taps
      let elapsed = max(0, pausedAt ?? clock.date.timeIntervalSince(start))
      let duration = taps.last! + 1.35
      let t = elapsed.truncatingRemainder(dividingBy: duration)
      // Let Add finish pulsing and fade the pointer before returning to the settings pane.
      let pointerEnd = scene.adding ? taps.last! + 0.56 : duration - 0.11
      let picked = scene.adding && t >= pointerEnd
      SettingsExcerpt(scene: scene, time: t, taps: taps, elapsed: elapsed, duration: duration, picked: picked)
        .overlayPreferenceValue(TapTargets.self) { targets in
          if !picked {
            GeometryReader { proxy in
              // Anchors already resolve in physical coordinates, including in RTL.
              pointer(taps, targets: targets.mapValues { proxy[$0] }, time: t, end: pointerEnd)
                .environment(\.layoutDirection, .leftToRight)
            }
          }
        }
        .clipShape(.rect(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.08), lineWidth: 0.6))
        .scaleEffect(width / GuideScene.width)
    }
    .environment(\.layoutDirection, Locale.Language(identifier: Locale.preferredLanguages.first ?? "en").characterDirection == .rightToLeft ? .rightToLeft : .leftToRight)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func pointer(_ taps: [Double], targets: [Int: CGPoint], time: Double, end pointerEnd: Double) -> some View {
    func ramp(_ a: Double, _ b: Double) -> Double {
      let x = min(1, max(0, (time - a) / (b - a)))
      return x * x * (3 - 2 * x)
    }
    let recent = taps.indices.last { time >= taps[$0] }
    let next = taps.indices.first { time < taps[$0] }
    let left = scene.adding || scene == .find(inline: true)
    let from = recent.flatMap { targets[$0] } ?? CGPoint(x: left ? 208 : 96, y: 52)
    let to = next.flatMap { targets[$0] } ?? from
    let last = recent.map { taps[$0] } ?? 0
    let end = next.map { taps[$0] } ?? pointerEnd
    let move = next == nil ? 0 : ramp(max(last + 0.18, end - 0.82), end - 0.1)
    let px = from.x + (to.x - from.x) * move
    let py = from.y + (to.y - from.y) * move + sin(move * .pi) * (left ? -10 : 7)
    let dt = min(time - last, end - time)
    let pulse = ramp(last, last + 0.41)
    return ZStack(alignment: .topLeading) {
      if recent != nil && pulse < 1 {
        Circle().stroke(Color.accentColor.opacity(0.75 * (1 - pulse)), lineWidth: 2)
          .frame(width: 10 + 30 * pulse, height: 10 + 30 * pulse).position(from)
      }
      GuidePointer(scale: 0.84 + 0.24 * min(1, dt / 0.16))
        .offset(x: px, y: py)
        .opacity(ramp(0, 0.19) * (1 - ramp(pointerEnd - (scene.adding ? 0.25 : 0.41), pointerEnd)))
    }.frame(width: GuideScene.width, height: scene.height, alignment: .topLeading)
  }
}

private struct SettingsExcerpt: View {
  let scene: GuideScene
  let time: Double
  let taps: [Double]
  let elapsed: Double
  let duration: Double
  let picked: Bool
  @Environment(\.colorScheme) private var mode

  private var surface: Color { mode == .dark ? Color(white: 0.19) : .white }
  private var well: Color { .primary.opacity(mode == .dark ? 0.08 : 0.04) }

  private func press(_ i: Int) -> Bool { abs(time - taps[i]) < 0.115 }
  private func on(_ i: Int) -> Bool { time >= taps[i] + 0.08 }

  // The pane language follows System Settings even when PickVia uses another language.
  private static let labels = Dictionary(uniqueKeysWithValues: [
    "System & App Protection Override", "Files & Folders", "Override System Protections", "Choose Apps",
    "Cancel", "Add", "Done", "Access to Protected Folders", "Ask First", "Always",
    "No Items", "Choose Apps for “%@” to Control",
  ].map { ($0, L10n.systemLabel($0)) })
  private func label(_ key: String) -> String { Self.labels[key] ?? key }

  var body: some View {
    ZStack {
      LinearGradient(colors: [.blue.opacity(0.47), .indigo.opacity(0.32),
          isFolder ? .cyan.opacity(0.36) : .orange.opacity(0.32)], startPoint: .topLeading, endPoint: .bottomTrailing)
        .background(surface)
      let choosing = scene.adding && time >= 1.18 && !picked
      // Retain the tap anchors while the pointer travels between panes.
      if scene.adding && !picked { chooseApp.opacity(choosing ? 1 : 0) }
      Group {
        switch scene {
        case .requester: systemList(label("System & App Protection Override"))
        case .control(let title): systemList(title)
        case .find: systemList(label("Files & Folders"))
        case .scope: scope
        case .target, .always: safari
        case .folders(let items, let inline): folders(items, inline: inline)
        }
      }.opacity(choosing ? 0 : 1)
    }
    .font(.system(size: 12))
    .frame(width: GuideScene.width, height: scene.height)
  }

  private var isFolder: Bool {
    switch scene {
    case .find, .folders: true
    default: false
    }
  }

  private func pane<C: View>(_ width: CGFloat = 312, _ height: CGFloat = 156, @ViewBuilder _ content: () -> C) -> some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    return content().frame(width: width, height: height, alignment: .topLeading)
      .background(surface, in: shape).clipShape(shape)
      .overlay(shape.strokeBorder(.primary.opacity(0.09), lineWidth: 0.5))
      .background(shape.fill(.black.opacity(0.12)).shadow(color: .black.opacity(0.26), radius: 7, y: 5))
  }

  private func icon(_ image: NSImage, _ size: CGFloat = 22) -> some View {
    Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
  }

  private static let applications = FileManager.default.displayName(atPath: "/Applications")
  private static let safariIcon = AppIconCache.shared.icon(
    forFile: URL(fileURLWithPath: "/Applications/Safari.app").resolvingSymlinksInPath().path, size: 24)

  private func button(_ title: String, _ width: CGFloat, active: Bool = false, down: Bool = false) -> some View {
    Text(label(title)).font(.system(size: 11.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.72)
      .foregroundStyle(active ? Color.white : Color.primary)
      .frame(width: width, height: 22)
      .background(active ? Color.accentColor : .primary.opacity(0.085), in: .rect(cornerRadius: 5))
      .overlay(RoundedRectangle(cornerRadius: 5).fill(.black.opacity(down ? 0.18 : 0)))
      .scaleEffect(down ? 0.965 : 1)
  }

  private var strip: some View {
    HStack(spacing: 0) {
      Image(systemName: "plus").frame(width: 23, height: 19)
        .background(.primary.opacity(scene.adding && press(0) ? 0.14 : 0), in: .rect(cornerRadius: 4))
        .tapTarget(scene.adding ? 0 : nil)
      Divider().frame(height: 14)
      Image(systemName: "minus").opacity(0.43).frame(width: 23)
      Spacer()
    }.foregroundStyle(.secondary).frame(height: 21)
      .background(.primary.opacity(0.034)).overlay(alignment: .top) { Divider().opacity(0.55) }
  }

  private func toggle(_ i: Int) -> some View {
    // NSSwitch loses its accent in a non-key panel. Draw the passive sample
    // with the system accent and the thumb proportions of the running OS.
    let modern: Bool
    if #available(macOS 26, *) { modern = true } else { modern = false }
    let progress = min(1, max(0, (time - taps[i]) / 0.18))
    return Capsule().fill(.primary.opacity(0.14))
      .overlay(Capsule().fill(Color.accentColor).opacity(progress))
      .frame(width: modern ? 36 : 26, height: 16)
      .overlay(Capsule().fill(.white).frame(width: modern ? 21 : 13, height: 13)
        .shadow(color: .black.opacity(0.16), radius: 1, y: 0.5)
        .offset(x: (progress - 0.5) * (modern ? 12 : 10)))
      .frame(width: 37).scaleEffect(press(i) ? 0.94 : 1)
      .tapTarget(i)
  }

  private func systemList(_ title: String) -> some View {
    pane(312, scene.height - 32) {
      VStack(spacing: 0) {
        HStack(spacing: 9) {
          Image(systemName: "chevron.left")
          Image(systemName: "chevron.right").opacity(0.26)
          Text(title).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.75)
          Spacer(minLength: 0)
        }.padding(.horizontal, 12).frame(height: 33)
        VStack(spacing: 0) {
          placeholder
          Divider().padding(.leading, 37)
          if scene == .requester && !picked {
            placeholder
          } else {
            HStack(spacing: 8) {
              if scene == .find(inline: true) {
                Image(systemName: "chevron.right").rotationEffect(.degrees(on(0) ? 90 : 0))
                  .tapTarget(0)
              }
              icon(NSApp.applicationIconImage)
              Text("PickVia")
              Spacer()
              if case .control = scene {
                toggle(0)
              } else if scene != .find(inline: true) {
                Image(systemName: "info.circle").font(.system(size: 13))
                  .foregroundStyle(on(0) ? Color.accentColor : Color.secondary)
                  .tapTarget(0)
              }
            }.padding(.horizontal, 10).frame(height: 40)
          }
        }.padding(.horizontal, 2).background(well, in: .rect(cornerRadius: 9)).padding(.horizontal, 9)
        Spacer(minLength: 0)
        if !isFolder || scene == .find(inline: false) { strip }
      }
    }
  }

  private var placeholder: some View {
    HStack(spacing: 9) {
      RoundedRectangle(cornerRadius: 5).frame(width: 20, height: 20)
      Capsule().frame(width: 74, height: 6)
      Spacer()
      if scene == .requester || scene == .find(inline: false) { Image(systemName: "info.circle") }
    }.foregroundStyle(.primary.opacity(0.12)).padding(.horizontal, 11).frame(height: 40)
  }

  private var scope: some View {
    pane(330, 154) {
      VStack(spacing: 0) {
        icon(NSApp.applicationIconImage, 34).padding(.top, 9)
        Text(label("Choose Apps for “%@” to Control").replacingOccurrences(of: "%@", with: "PickVia"))
          .font(.system(size: 13, weight: .bold)).lineLimit(1).minimumScaleFactor(0.75).padding(.top, 6)
        VStack(spacing: 5) {
          ForEach([245, 215, 132], id: \.self) { w in Capsule().frame(width: CGFloat(w), height: 4) }
        }.foregroundStyle(.primary.opacity(0.12)).padding(.top, 10)
        Spacer()
        Divider()
        HStack(spacing: 5) {
          button("Override System Protections", 155)
          Spacer(minLength: 0)
          button("Cancel", 49)
          button("Choose Apps", 87, active: true, down: press(0))
            .tapTarget(0, at: UnitPoint(x: 0.90, y: 0.88))
        }.padding(.horizontal, 9).frame(height: 46)
      }
    }
  }

  private var chooseApp: some View {
    pane {
      VStack(spacing: 0) {
        HStack(spacing: 6) {
          Image(systemName: "chevron.left").foregroundStyle(.secondary)
          Image(systemName: "chevron.right").opacity(0.2)
          Spacer()
          Image(systemName: "folder.fill").foregroundStyle(.cyan)
          Text(Self.applications).fontWeight(.medium)
          Image(systemName: "chevron.up.chevron.down").font(.system(size: 8))
          Spacer()
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary).frame(width: 25)
        }.padding(.horizontal, 11).frame(height: 34)
        Divider()
        Capsule().fill(.primary.opacity(0.08)).frame(width: 57, height: 5)
          .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 16).frame(height: 21)
        HStack(spacing: 5) {
          icon(scene == .requester ? NSApp.applicationIconImage : Self.safariIcon, 18)
          Text(scene == .requester ? "PickVia" : "Safari")
          Spacer()
        }.padding(.horizontal, 9).frame(height: 23)
          .foregroundStyle(on(1) ? Color.white : Color.primary)
          .background(on(1) ? Color.accentColor : well, in: .rect(cornerRadius: 4)).padding(.horizontal, 7)
          .tapTarget(1, at: UnitPoint(x: 0.35, y: 0.5))
        Spacer()
        Divider()
        HStack(spacing: 7) {
          Spacer()
          button("Cancel", 57)
          button("Add", 66, active: on(1), down: press(2)).opacity(on(1) ? 1 : 0.5)
            .tapTarget(2, at: UnitPoint(x: 0.90, y: 0.88))
        }.frame(height: 43).padding(.horizontal, 11)
      }
    }
  }

  private var safari: some View {
    let menu = scene == .always && on(0) && !on(1)
    let always = scene == .always && on(1)
    return pane(312, 164) {
      VStack(spacing: 0) {
        Text("PickVia").fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading).frame(height: 36)
        VStack(spacing: 0) {
          if scene == .target && !picked {
            Text(label("No Items")).foregroundStyle(.secondary).frame(height: 57)
          } else {
            HStack(spacing: 8) {
              icon(Self.safariIcon)
              Text("Safari")
              Spacer()
              Text(label(always ? "Always" : "Ask First")).lineLimit(1).minimumScaleFactor(0.8)
              Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                .frame(width: 18, height: 18).background(.primary.opacity(0.07), in: Circle())
                .tapTarget(0, at: UnitPoint(x: 0.75, y: 0.75))
            }.padding(.horizontal, 10).frame(height: 57)
          }
          strip
        }.background(well, in: .rect(cornerRadius: 10)).clipShape(.rect(cornerRadius: 10))
        Spacer()
        done
      }.padding(.horizontal, 12)
        .overlay(alignment: .topTrailing) {
          if scene == .always {
            VStack(spacing: 0) {
              ForEach(["Ask First", "Always"], id: \.self) { name in
                let hovered = (name == "Always") == (time >= 1.94)
                HStack(spacing: 4) {
                  Image(systemName: "checkmark").opacity(name == "Ask First" ? 1 : 0)
                  Text(label(name)).lineLimit(1).minimumScaleFactor(0.75)
                  Spacer(minLength: 0)
                }.padding(.horizontal, 6).frame(height: 23)
                  .foregroundStyle(hovered ? Color.white : Color.primary)
                  .background(hovered ? Color.accentColor : .clear, in: .rect(cornerRadius: 6))
                  .tapTarget(name == "Always" ? 1 : nil, at: UnitPoint(x: 0.90, y: 0.88))
              }
            }.frame(minWidth: 87, maxWidth: 127).fixedSize(horizontal: true, vertical: false).padding(4)
              .background(surface, in: .rect(cornerRadius: 10))
              .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.13), lineWidth: 0.5))
              .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
              .offset(x: -13, y: 49)
              .opacity(menu ? 1 : 0)
          }
        }
    }
  }

  private var done: some View {
    VStack(spacing: 0) {
      Divider().padding(.horizontal, -12)
      HStack {
        Spacer()
        button("Done", 62, active: true, down: scene != .target && press(taps.count - 1))
          .tapTarget(scene == .target ? nil : taps.count - 1, at: UnitPoint(x: 0.90, y: 0.75))
      }.frame(height: 40)
    }
  }

  private func folders(_ items: [PermissionGuideItem], inline: Bool) -> some View {
    // Cycle a long example in groups. The live status list always includes every browser.
    let group = Int(elapsed / duration) % ((items.count + 3) / 4)
    let start = min(max(0, items.count - 4), group * 4)
    let page = items.dropFirst(start).prefix(4)
    return pane(312, scene.height - 24) {
      VStack(spacing: 0) {
        HStack(spacing: 6) {
          if inline {
            Image(systemName: "chevron.down")
            icon(NSApp.applicationIconImage)
            Text("PickVia")
          } else {
            Text(label("Access to Protected Folders")).fontWeight(.semibold)
          }
          Spacer()
        }.frame(height: 31)
        VStack(spacing: 0) {
          ForEach(Array(page.enumerated()), id: \.element.id) { index, item in
            HStack(spacing: 7) {
              if let url = item.applicationURL {
                icon(AppIconCache.shared.icon(forFile: url.path, size: 21), 21)
              }
              Text(item.title).lineLimit(1).minimumScaleFactor(0.8)
              Spacer()
              toggle(index)
            }.padding(.horizontal, 10).frame(height: 29)
              .overlay(alignment: .bottom) {
                if index + 1 < page.count { Divider().opacity(0.65).padding(.leading, 38) }
              }
          }
          if !inline { strip }
        }.background(well, in: .rect(cornerRadius: 10)).clipShape(.rect(cornerRadius: 10))
        Spacer(minLength: 0)
        if !inline { done }
      }.padding(.horizontal, 12)
    }
  }
}
