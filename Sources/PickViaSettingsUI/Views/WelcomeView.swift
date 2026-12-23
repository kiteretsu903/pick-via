import AppKit
import PickViaCore
import PickViaRuntime
import SwiftUI

public struct WelcomeView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model
  @Environment(\.dismissWindow) private var dismissWindow
  @State private var targetEditFailed = false
  @State private var browserListHeight: CGFloat = 0
  private let onDismiss: (@MainActor () -> Void)?

  public init(onDismiss: (@MainActor () -> Void)? = nil) {
    self.onDismiss = onDismiss
  }

  public var body: some View {
    let _ = localizationSelection
    Group {
      if lifecycle.shouldShowContent(isOnboardingComplete: model.isOnboardingComplete) {
        ViewThatFits(in: .vertical) {
          welcomeContent.fixedSize(horizontal: false, vertical: true)
          ScrollView(.vertical) { welcomeContent }
            .pickViaSoftScrollEdge()
        }
        .frame(maxHeight: max(240, LocalizationLayout.availableHeight - 80))
      } else {
        CompletedWelcomeWindow(shouldClose: { [weak model] in model?.isOnboardingComplete == true })
          .frame(width: 0, height: 0)
          .accessibilityHidden(true)
      }
    }
    .pickViaSettingsAppearance()
    .navigationTitle(L10n.tr("Welcome to PickVia"))
    .onAppear {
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

  private var welcomeContent: some View {
    let step = welcomeStep(for: model.onboardingStep)
    return VStack(alignment: .leading, spacing: 20) {
      if let step {
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Spacer()
            Text(L10n.tr("{0} of {1}", String(step.stepIndex), "3"))
              .font(.caption)
              .monospacedDigit()
              .foregroundStyle(.secondary)
          }
          stepProgressBar(currentStepIndex: step.stepIndex)
        }

        switch step {
        case .defaultBrowser:
          defaultBrowserStep
        case .browserSelection:
          browserSelectionStep
        case .ready:
          readyStep
        }
      }

      if let errorMessage = targetEditFailed ? "Could not save the target choice. Try again." : model.errorMessage {
        Label(L10n.tr(errorMessage), systemImage: "exclamationmark.triangle.fill")
          .font(.callout)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("welcome-error")
      }
    }
    .padding(.horizontal, 28)
    .padding(.top, 18)
    .padding(.bottom, 24)
    .frame(width: min(520, LocalizationLayout.availableWidth - 32), alignment: .topLeading)
  }

  private func stepProgressBar(currentStepIndex: Int) -> some View {
    HStack(spacing: 6) {
      ForEach(1...3, id: \.self) { index in
        Capsule()
          .fill(index <= currentStepIndex ? Color.accentColor : Color.primary.opacity(0.14))
          .frame(height: 3)
      }
    }
    .accessibilityHidden(true)
  }

  // MARK: - Step 1: Default Browser

  private var defaultBrowserStep: some View {
    let ownsDefault = model.setupOwnsWebDefault
    return VStack(alignment: .leading, spacing: 18) {
      HStack(alignment: .center, spacing: 14) {
        PickViaAppIconImage(size: 44)
        VStack(alignment: .leading, spacing: 3) {
          Text(L10n.tr("Set PickVia as your default browser"))
            .font(.title3.weight(.semibold))
          Text(L10n.tr("macOS asks twice, once for HTTP and once for HTTPS. Choose “Use PickVia” in both prompts."))
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }

      BrowserDefaultStatusRows(status: model.defaultStatus)

      Divider()

      HStack(spacing: 10) {
        Button(L10n.tr("Set Up Later")) {
          model.advanceOnboarding()
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .disabled(model.isRequestingDefault)
        .accessibilityIdentifier("welcome-setup-later")

        Spacer()

        Button(L10n.tr(ownsDefault ? "Continue" : "Set as Default")) {
          if ownsDefault {
            model.continueWithCurrentWebDefault()
          } else {
            Task { await model.requestDefaultBrowser() }
          }
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.isRequestingDefault || (!ownsDefault && !model.canRequestDefaultBrowser))
        .accessibilityIdentifier("welcome-web-default")
      }
    }
  }

  // MARK: - Step 2: Choose Browsers

  private var browserSelectionStep: some View {
    let targets = model.targets.filter { $0.routeKind == .web }.sorted {
      ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id)
    }
    let labels = ChooserPresentation.distinctLabels(applications: model.browsers, targets: targets)
    return VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 4) {
        Text(L10n.tr("Choose your browsers"))
          .font(.title3.weight(.semibold))
        Text(L10n.tr("Select which browsers and profiles appear when you open a link."))
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      if targets.isEmpty {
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
          browserTargetsList(targets: targets, labels: labels)
            .background {
              GeometryReader { proxy in
                Color.clear.preference(key: BrowserListHeightKey.self, value: proxy.size.height)
              }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .pickViaSoftScrollEdge()
        .frame(
          height: browserListHeight > 0
            ? min(browserListHeight, 220)
            : min(CGFloat(targets.count) * 36, 220)
        )
        .onPreferenceChange(BrowserListHeightKey.self) { height in
          if height > 0, abs(height - browserListHeight) > 0.5 {
            browserListHeight = height
          }
        }
        .welcomeInsetSurface()
      }

      profileAccessGuidance

      if !model.canContinueOnboardingReview && !targets.isEmpty {
        Text(L10n.tr("Enable at least one available browser target to continue."))
          .font(.callout)
          .foregroundStyle(.secondary)
      }

      Text(L10n.tr("Safari profiles require an extra permission and can be turned on later in Browser Settings."))
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      Divider()

      HStack(spacing: 10) {
        backButton
        if !model.canContinueOnboardingReview {
          Button(L10n.tr("Rescan")) { rescan() }
            .buttonStyle(.bordered)
            .disabled(model.isRescanningBrowsers)
            .accessibilityIdentifier("welcome-browser-rescan")
        }
        Spacer()
        Button(L10n.tr("Continue")) {
          model.advanceOnboarding()
        }
        .buttonStyle(.borderedProminent)
        .disabled(!model.canContinueOnboardingReview)
        .accessibilityIdentifier("welcome-browser-continue")
      }
    }
  }

  private func browserTargetsList(
    targets: [RouteTarget],
    labels: [RouteTarget.ID: String]
  ) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
        let browser = model.browsers.first { $0.id == target.applicationID }
        targetToggle(
          target,
          name: labels[target.id] ?? target.localizedLabel(applicationName: browser?.displayName ?? target.label),
          applicationURL: browser?.applicationURL,
          available: target.availability == .available && browser?.isAvailable(for: .web) == true
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)

        if index < targets.count - 1 {
          Divider()
        }
      }
    }
  }

  // MARK: - Step 3: Ready to Route

  private var readyStep: some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 4) {
        Text(L10n.tr("Ready to route"))
          .font(.title3.weight(.semibold))
        Text(L10n.tr("Try the chooser once, or start using PickVia right away."))
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      HStack(spacing: 12) {
        Text(L10n.tr("Preview the link chooser"))
          .font(.callout.weight(.medium))
        Spacer()
        Button(L10n.tr("Try a Sample Link")) {
          model.previewChooser(kind: .web)
        }
        .buttonStyle(.bordered)
        .disabled(!model.canContinueOnboardingReview)
        .accessibilityIdentifier("welcome-browser-preview")
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .welcomeInsetSurface()

      VStack(alignment: .leading, spacing: 14) {
        featureRow(
          systemImage: "globe",
          title: L10n.tr("Web rules"),
          detail: L10n.tr("Send specific domains or source apps straight to a profile or Private window.")
        )
        featureRow(
          systemImage: "envelope",
          title: L10n.tr("Mail links"),
          detail: L10n.tr("Route mailto links to Apple Mail, third-party mail apps, or webmail.")
        )
        featureRow(
          systemImage: "doc",
          title: L10n.tr("File types"),
          detail: L10n.tr("Choose which app opens PDFs, images, code, and other files in Settings.")
        )
      }
      .padding(.top, 2)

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
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("welcome-done")
      }
    }
  }

  private func featureRow(systemImage: String, title: String, detail: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: systemImage)
        .font(.system(size: 17, weight: .regular))
        .foregroundStyle(.secondary)
        .frame(width: 22, alignment: .center)
        .padding(.top, 1)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.callout.weight(.semibold))
        Text(detail)
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  @ViewBuilder
  private var profileAccessGuidance: some View {
    if !model.accessDeniedBrowsers.isEmpty {
      let names = model.accessDeniedBrowsers.map(\.displayName).joined(separator: ", ")
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .top, spacing: 8) {
          Image(systemName: "lock.shield")
            .foregroundStyle(.secondary)
            .padding(.top, 1)
            .accessibilityHidden(true)
          Text(
            L10n.tr(
              "Allow PickVia in System Settings → Privacy & Security → Files & Folders to read profiles for {0}.",
              names
            )
          )
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        }
        Button(L10n.tr("Open Files & Folders Settings")) {
          model.openFilesAndFoldersSettings()
        }
        .buttonStyle(.bordered)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(12)
      .welcomeInsetSurface()
    }
  }

  private var backButton: some View {
    Button(L10n.tr("Back")) { model.goBackInOnboarding() }
      .buttonStyle(.bordered)
      .disabled(model.isRequestingDefault)
      .accessibilityIdentifier("welcome-back")
  }

  private func targetToggle(
    _ target: RouteTarget, name: String, applicationURL: URL?, available: Bool
  ) -> some View {
    Toggle(isOn: Binding(get: { target.isEnabled }, set: { enabled in
      do {
        try model.setTargetEnabled(id: target.id, isEnabled: enabled)
        targetEditFailed = false
      } catch {
        targetEditFailed = true
      }
    })) {
      HStack(spacing: 8) {
        if let applicationURL {
          PickerTargetIcon(applicationURL: applicationURL, size: 18)
        }
        Text(available ? name : L10n.tr("{0} (Unavailable)", name))
          .font(.callout)
      }
    }
    .toggleStyle(.checkbox)
    .disabled(!available)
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
