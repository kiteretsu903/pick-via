import AppKit
import PickViaCore
import PickViaRuntime
import SwiftUI

public struct WelcomeView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model
  @Environment(\.dismissWindow) private var dismissWindow
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var started = false
  @State private var permissionRequest: ProfilePermissionRequest?
  @State private var targetEditFailed = false
  @State private var browserListHeight: CGFloat = 0
  @State private var welcomeContentHeight: CGFloat = 0
  private let onDismiss: (@MainActor () -> Void)?

  public init(onDismiss: (@MainActor () -> Void)? = nil) {
    self.onDismiss = onDismiss
  }

  public var body: some View {
    let _ = localizationSelection
    Group {
      if lifecycle.shouldShowContent(isOnboardingComplete: model.isOnboardingComplete) {
        let maxWelcomeHeight = max(280, LocalizationLayout.availableHeight - 80)
        if welcomeContentHeight > maxWelcomeHeight {
          ScrollView(.vertical) {
            measuredWelcomeContent
          }
          .scrollBounceBehavior(.basedOnSize)
          .frame(height: maxWelcomeHeight)
        } else {
          measuredWelcomeContent
        }
      } else {
        CompletedWelcomeWindow(shouldClose: { [weak model] in model?.isOnboardingComplete == true })
          .frame(width: 0, height: 0)
          .accessibilityHidden(true)
      }
    }
    .pickViaSettingsAppearance()
    .navigationTitle(L10n.tr("Welcome to PickVia"))
    .onAppear {
      if model.onboardingStep > Onboarding.defaultBrowserStep { started = true }
      lifecycle.synchronize(isOnboardingComplete: model.isOnboardingComplete)
    }
    .onChange(of: model.isOnboardingComplete) { _, isComplete in
      lifecycle.synchronize(isOnboardingComplete: isComplete)
    }
    .onChange(of: model.onboardingStep) { _, _ in targetEditFailed = false }
  }

  private var lifecycle: WelcomeLifecycle {
    WelcomeLifecycle(dismiss: {
      onDismiss?()
      dismissWindow(id: "welcome")
    })
  }

  private var measuredWelcomeContent: some View {
    welcomeContent
      .fixedSize(horizontal: false, vertical: true)
      .background {
        GeometryReader { proxy in
          Color.clear.preference(key: WelcomeContentHeightKey.self, value: proxy.size.height)
        }
      }
      .onPreferenceChange(WelcomeContentHeightKey.self) { height in
        if height > 0, abs(height - welcomeContentHeight) > 0.5 {
          welcomeContentHeight = height
        }
      }
  }

  private var welcomeContent: some View {
    let step = welcomeStep(for: model.onboardingStep)
    let introduction = step == .defaultBrowser && !started
    let index = introduction ? 0 : step?.stepIndex
    let width = min(740, LocalizationLayout.availableWidth - 32)
    let split = step == .browserSelection && width >= 680
    return VStack(spacing: 14) {
      if let step {
        Group {
          switch step {
          case .defaultBrowser where introduction:
            VStack(spacing: 14) {
              WelcomeArtwork(scene: .intro)
                .frame(height: 312)
                .overlay(alignment: .bottom) {
                  PickViaAppIconImage(size: 74).offset(y: 34)
                }
                .padding(.bottom, 28)
              Text(L10n.tr("Welcome to PickVia")).font(.largeTitle.bold())
              Text(L10n.tr("Open every link your way."))
                .font(.title3).foregroundStyle(.secondary)
              Button(L10n.tr("Get Started")) { started = true }
                .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("welcome-start")
                .padding(.top, 6)
            }
            .multilineTextAlignment(.center)
          case .defaultBrowser:
            VStack(spacing: 20) {
              WelcomeArtwork(scene: .flow).frame(height: 230)
              defaultBrowserStep.padding(.horizontal, 24)
            }
          case .browserSelection:
            if split {
              browserSelectionStep
                .padding(.top, 40)
            } else {
              VStack {
                WelcomeArtwork(scene: .review).frame(height: 224)
                browserSelectionStep.padding(.horizontal, 24)
              }
            }
          case .ready:
            readyStep
          }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .id(index)
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
      }

      if !introduction, let errorMessage = targetEditFailed ? "Could not save the target choice. Try again." : model.errorMessage,
        errorMessage != AppModel.webDefaultUnconfirmed
      {
        Label(L10n.tr(errorMessage), systemImage: "exclamationmark.triangle.fill")
          .font(.callout)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("welcome-error")
      }
    }
    .padding(.bottom, 22)
    .padding(.leading, split ? 336 : 0)
    .padding(.trailing, split ? 24 : 0)
    .frame(width: width)
    .background(alignment: .leading) {
      if split {
        WelcomeArtwork(scene: .review)
          .frame(width: 312)
      }
    }
    .animation(reduceMotion || model.reducesPickerMotion ? nil : .easeInOut(duration: 0.24), value: index)
    .modifier(ProfilePermissionSheet(request: $permissionRequest))
  }

  private func stepIndicator(_ step: WelcomeStep) -> some View {
    HStack(spacing: 7) {
      ForEach(0..<4) { i in
        Circle().fill(Color.primary.opacity(i == step.stepIndex ? 0.8 : 0.15)).frame(width: 6, height: 6)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(L10n.tr("{0} of {1}", String(step.stepIndex + 1), "4"))
  }

  // MARK: - Step 1: Default Browser

  private var defaultBrowserStep: some View {
    let ownsDefault = model.setupOwnsWebDefault
    return VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 3) {
        Text(L10n.tr("Choose where links open"))
          .font(.title3.weight(.semibold))
        Text(L10n.tr(ownsDefault
          ? "PickVia is already set as your default browser."
          : "Set PickVia as your default browser to choose a browser or profile when you open a link."))
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if model.defaultStatus.http != model.defaultStatus.https {
        BrowserDefaultStatusRows(status: model.defaultStatus)
      } else if model.errorMessage == AppModel.webDefaultUnconfirmed {
        Text(L10n.tr("Couldn’t confirm the default browser change."))
          .font(.callout)
          .foregroundStyle(.secondary)
      }

      Divider()

      HStack(spacing: 10) {
        HStack(spacing: 10) {
          Button(L10n.tr("Back")) { started = false }
            .pickViaSecondaryButtonStyle(glass: model.usesLiquidGlass)
            .controlSize(.large)
            .disabled(model.isRequestingDefault)
          if !ownsDefault {
            Button(L10n.tr("Set Up Later")) {
              model.advanceOnboarding()
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .disabled(model.isRequestingDefault)
            .accessibilityIdentifier("welcome-setup-later")
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        stepIndicator(.defaultBrowser)
        Button(L10n.tr(ownsDefault ? "Continue" : "Set as Default")) {
          if ownsDefault {
            model.continueWithCurrentWebDefault()
          } else {
            Task { await model.requestDefaultBrowser() }
          }
        }
        .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
        .controlSize(.large)
        .disabled(model.isRequestingDefault || (!ownsDefault && !model.canRequestDefaultBrowser))
        .accessibilityIdentifier("welcome-web-default")
        .frame(maxWidth: .infinity, alignment: .trailing)
      }
    }
  }

  // MARK: - Step 2: Choose Browsers

  private var browserSelectionStep: some View {
    let globalWebTargets = model.targets.filter { $0.routeKind == .web }.sorted {
      ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id)
    }
    let sections = welcomeBrowserSections(browsers: model.browsers, targets: globalWebTargets)
    let labels = ChooserPresentation.distinctLabels(applications: model.browsers, targets: globalWebTargets)
    let needsRescan = !sections.contains { section in
      section.isAvailable && section.targets.contains { $0.availability == .available }
    }
    let maxListHeight = max(160, LocalizationLayout.availableHeight - 282)
    let estimatedHeight = CGFloat(sections.count) * 74
    return VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 4) {
        Text(L10n.tr("Keep your favorite browsers handy"))
          .font(.title3.weight(.semibold))
        Text(L10n.tr("Select which browsers and profiles appear when you open a link."))
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      if sections.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          Text(L10n.tr("No Supported Browsers"))
            .font(.callout.weight(.semibold))
          Text(L10n.tr("Install a supported browser, then rescan."))
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .welcomeInsetSurface()
      } else {
        ScrollView(.vertical) {
          browserSectionsList(sections: sections, labels: labels)
            .background {
              GeometryReader { proxy in
                Color.clear.preference(key: BrowserListHeightKey.self, value: proxy.size.height)
              }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(
          height: browserListHeight > 0
            ? min(browserListHeight, maxListHeight)
            : min(estimatedHeight, maxListHeight)
        )
        .onPreferenceChange(BrowserListHeightKey.self) { height in
          if height > 0, abs(height - browserListHeight) > 0.5 {
            browserListHeight = height
          }
        }
        .welcomeInsetSurface()
      }

      if !model.canContinueOnboardingReview && !sections.isEmpty {
        Text(L10n.tr(needsRescan ? "No browsers are available. Rescan to find browsers." : "Select at least one browser."))
          .font(.callout)
          .foregroundStyle(.secondary)
      }

      Divider()

      let secondaryActions = HStack(spacing: 10) {
        backButton
        if needsRescan {
          Button(L10n.tr("Rescan")) { rescan() }
            .pickViaSecondaryButtonStyle(glass: model.usesLiquidGlass)
            .controlSize(.large)
            .disabled(model.isRescanningBrowsers)
            .accessibilityIdentifier("welcome-browser-rescan")
        }
      }
      let next = Button(L10n.tr("Continue")) {
        model.advanceOnboarding()
      }
      .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
      .controlSize(.large)
      .disabled(!model.canContinueOnboardingReview)
      .accessibilityIdentifier("welcome-browser-continue")

      ViewThatFits(in: .horizontal) {
        HStack(spacing: 10) {
          secondaryActions.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
          stepIndicator(.browserSelection)
          next.fixedSize().frame(maxWidth: .infinity, alignment: .trailing)
        }
        HStack(spacing: 10) {
          secondaryActions
          Spacer(minLength: 0)
          next
        }
        VStack(alignment: .trailing, spacing: 10) {
          secondaryActions.frame(maxWidth: .infinity, alignment: .leading)
          next
        }
      }
    }
  }

  private func browserSectionsList(
    sections: [WelcomeBrowserSection],
    labels: [RouteTarget.ID: String]
  ) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(sections) { section in
        if section.id != sections.first?.id {
          Divider().padding(.leading, 45)
        }
        let status = model.metadataStatus(for: section.id)
        let isAccessDenied = status == .accessDenied
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 8) {
            PickerTargetIcon(applicationURL: section.applicationURL, size: 24)
            Text(section.title)
              .font(.body.weight(.semibold))
            Spacer()
            if section.id == MacOSControlPermission.safariBundleIdentifier, section.isAvailable,
              !model.safariProfilesEnabled || !model.hasSafariAccessibilityAccess
            {
              SafariProfileButton(request: $permissionRequest)
                .controlSize(.small)
            } else if status == .notRequested || isAccessDenied {
              ProfileFolderButton(request: $permissionRequest, id: section.id, name: section.title, url: section.applicationURL)
                .controlSize(.small)
                .accessibilityIdentifier(isAccessDenied ? "welcome-allow-folder-access" : "welcome-find-profiles-" + section.id)
            } else if let result = model.profileDiscoverySummary(for: section.id) {
              Text(result)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("welcome-profile-result-" + section.id)
            }
          }

          VStack(alignment: .leading, spacing: 8) {
            let options = ForEach(section.targets) { target in
              targetToggle(
                target,
                browser: section.title,
                name: section.optionLabel(for: target, labels: labels),
                available: target.availability == .available && section.isAvailable
              )
            }
            ViewThatFits(in: .horizontal) {
              if section.targets.count <= 2 {
                HStack(spacing: 22) { options }
                  .fixedSize(horizontal: true, vertical: false)
              }
              VStack(alignment: .leading, spacing: 8) { options }
            }

            if section.id == MacOSControlPermission.safariBundleIdentifier, section.isAvailable,
              let error = model.safariRefreshErrorMessage, model.hasSafariAccessibilityAccess
            {
              Divider()
              VStack(alignment: .leading, spacing: 6) {
                Text(L10n.tr(error)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                Button(L10n.tr("Refresh Profiles")) {
                  Task { _ = try? await model.refreshSafariProfiles() }
                }
                .pickViaSecondaryButtonStyle(glass: model.usesLiquidGlass)
                .disabled(model.isRescanningBrowsers)
                .accessibilityIdentifier("welcome-refresh-safari")
              }
            }
          }
          .padding(.leading, 32)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
        .animation(reduceMotion || model.reducesPickerMotion ? nil : .smooth(duration: 0.25), value: section.targets.map(\.id))
      }
    }
  }

  // MARK: - Step 3: Ready to Route

  private var readyStep: some View {
    VStack(alignment: .leading, spacing: 18) {
      WelcomeArtwork(scene: .ready)
        .frame(height: 300)
        .padding(.horizontal, -24)
        .overlay {
          Button {
            model.previewChooser(kind: .web)
          } label: {
            Label(L10n.tr("Try a Sample Link"), systemImage: "link")
          }
          .controlSize(.large)
          .pickViaSecondaryButtonStyle(glass: model.usesLiquidGlass)
          .disabled(!model.canContinueOnboardingReview)
          .accessibilityIdentifier("welcome-browser-preview")
        }
      VStack(spacing: 8) {
        Text(L10n.tr(model.setupOwnsWebDefault ? "Try your first link" : "Preview the link chooser"))
          .font(.title.bold())
        Text(L10n.tr(model.setupOwnsWebDefault
          ? "Try a sample link or start using PickVia right away."
          : "You can set PickVia as your default browser later in Settings."))
          .foregroundStyle(.secondary)
      }
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)

      if model.loginItemStatus == .needsApproval {
        HStack(spacing: 10) {
          Text(L10n.tr("Waiting for approval in macOS Login Items."))
            .font(.caption)
            .foregroundStyle(.secondary)
          Spacer()
          Button(L10n.tr("Open Login Items…")) { model.openLoginItems() }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
      } else if model.loginItemStatus == .unavailable {
        Text(L10n.tr("macOS can’t find this copy in Login Items."))
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      Divider()

      HStack(spacing: 10) {
        Toggle(
          L10n.tr("Open at Login"),
          isOn: Binding(
            get: { model.loginItemStatus.isRegistered },
            set: { model.setLaunchAtLogin($0) }
          )
        )
        .toggleStyle(.checkbox)
        .disabled(model.loginItemStatus == .unavailable)
        .accessibilityIdentifier("welcome-open-at-login")

        Spacer()

        backButton

        Button(L10n.tr("Done")) {
          model.advanceOnboarding()
        }
        .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
        .controlSize(.large)
        .accessibilityIdentifier("welcome-done")
      }
    }
    .padding(.horizontal, 24)
  }

  private var backButton: some View {
    Button(L10n.tr("Back")) { model.goBackInOnboarding() }
      .pickViaSecondaryButtonStyle(glass: model.usesLiquidGlass)
      .controlSize(.large)
      .disabled(model.isRequestingDefault)
      .accessibilityIdentifier("welcome-back")
  }

  private func targetToggle(
    _ target: RouteTarget, browser: String, name: String, available: Bool
  ) -> some View {
    let label = available ? name : L10n.tr("{0} (Unavailable)", name)
    return Toggle(isOn: Binding(get: { target.isEnabled }, set: { enabled in
      do {
        try model.setTargetEnabled(id: target.id, isEnabled: enabled)
        targetEditFailed = false
      } catch {
        targetEditFailed = true
      }
    })) {
      Text(label)
        .font(.callout)
    }
    .toggleStyle(.checkbox)
    .disabled(!available)
    .accessibilityLabel(Text(verbatim: "\(browser), \(label)"))
    .accessibilityIdentifier("welcome-target-\(target.id)")
  }

  private func rescan() {
    Task { _ = try? await model.userRequestedRescan() }
  }
}

private struct BrowserListHeightKey: SwiftUI.PreferenceKey {
  static let defaultValue: CGFloat = 0

  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}

private struct WelcomeContentHeightKey: SwiftUI.PreferenceKey {
  static let defaultValue: CGFloat = 0

  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}

struct WelcomeBrowserSection: Identifiable, Equatable {
  let id: String
  let title: String
  let applicationURL: URL
  let isAvailable: Bool
  let targets: [RouteTarget]

  func optionLabel(for target: RouteTarget, labels: [RouteTarget.ID: String]) -> String {
    if let distinct = labels[target.id] { return distinct }
    let name = target.localizedLabel(applicationName: title)
    guard target.origin == .detected, target.profileIdentifier == nil,
      target.label == (target.mode == .normal ? title : "\(title) Private")
    else { return name }
    let mode = L10n.tr(target.mode == .normal ? "Normal" : "Private")
    return targets.contains { $0.id != target.id && $0.localizedLabel(applicationName: title) == mode } ? name : mode
  }
}

func welcomeBrowserSections(
  browsers: [RoutedApplication],
  targets: [RouteTarget]
) -> [WelcomeBrowserSection] {
  let webTargets = targets.filter { $0.routeKind == .web }
  guard !webTargets.isEmpty else { return [] }

  var grouped: [String: [RouteTarget]] = [:]
  for target in webTargets {
    grouped[target.applicationID, default: []].append(target)
  }

  return browsers.compactMap { browser in
    guard let browserTargets = grouped[browser.id], !browserTargets.isEmpty else { return nil }
    let sorted = browserTargets.sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
    return WelcomeBrowserSection(
      id: browser.id,
      title: browser.displayName,
      applicationURL: browser.applicationURL,
      isAvailable: browser.isAvailable(for: .web),
      targets: sorted
    )
  }
}

private extension View {
  func welcomeInsetSurface() -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return self
      .background(Color(nsColor: .controlBackgroundColor), in: shape)
      .clipShape(shape)
      .overlay {
        shape
          .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
          .allowsHitTesting(false)
      }
  }
}

enum WelcomeStep: Equatable {
  case defaultBrowser
  case browserSelection
  case ready

  var stepIndex: Int {
    switch self {
    case .defaultBrowser: 1
    case .browserSelection: 2
    case .ready: 3
    }
  }
}

func welcomeStep(for onboardingStep: Int) -> WelcomeStep? {
  switch onboardingStep {
  case Onboarding.defaultBrowserStep: .defaultBrowser
  case Onboarding.browserReviewStep: .browserSelection
  case Onboarding.readyStep: .ready
  default: nil
  }
}

struct CompletedWelcomeWindow: NSViewRepresentable {
  let shouldClose: @MainActor () -> Bool

  func makeNSView(context: Context) -> ClosingView {
    let view = ClosingView()
    view.shouldClose = shouldClose
    return view
  }

  func updateNSView(_ view: ClosingView, context: Context) {
    view.shouldClose = shouldClose
  }

  final class ClosingView: NSView {
    var shouldClose: @MainActor () -> Bool = { false }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
      guard let window else { return }
      NotificationCenter.default.addObserver(
        self, selector: #selector(windowDidBecomeKey), name: NSWindow.didBecomeKeyNotification, object: window)
      closeWhenVisible(window)
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
      guard let window = notification.object as? NSWindow else { return }
      closeWhenVisible(window)
    }

    private func closeWhenVisible(_ window: NSWindow) {
      // SwiftUI can order the completed scene in after its initial dismiss action.
      DispatchQueue.main.async { [weak self, weak window] in
        guard let self, let window, self.window === window,
          window.identifier?.rawValue == "welcome", window.isVisible, self.shouldClose() else { return }
        window.close()
      }
    }
  }
}

@MainActor
struct WelcomeLifecycle {
  let dismiss: @MainActor () -> Void

  func shouldShowContent(isOnboardingComplete: Bool) -> Bool {
    !isOnboardingComplete
  }

  func synchronize(isOnboardingComplete: Bool) {
    if isOnboardingComplete {
      dismiss()
    }
  }
}

struct BrowserDefaultStatusRows: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  let status: DefaultHandlerStatus

  var body: some View {
    let _ = localizationSelection
    VStack(spacing: 0) {
      DefaultStatusRow(scheme: "HTTP", status: status.http)
      Divider()
      DefaultStatusRow(scheme: "HTTPS", status: status.https)
    }
    .welcomeInsetSurface()
  }
}

struct DefaultStatusRow: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  let scheme: String
  let status: SchemeStatus

  var body: some View {
    let _ = localizationSelection
    HStack {
      Text(scheme)
        .font(.callout.weight(.medium))
      Spacer()
      if status == .isDefault {
        HStack(spacing: 4) {
          Image(systemName: "checkmark")
            .font(.caption.weight(.semibold))
          Text("PickVia")
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(.green)
      } else {
        Text(statusDescription)
          .font(.callout)
          .foregroundStyle(.secondary)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
  }

  private var statusDescription: String {
    switch status {
    case .isDefault: "PickVia"
    case .notDefault: L10n.tr("Another app")
    case .unknown: L10n.tr("Unknown")
    }
  }
}
