import AppKit
import PickViaCore
import SwiftUI

public struct WelcomeView: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  @Environment(AppModel.self) private var model
  @Environment(\.dismissWindow) private var dismissWindow
  @State private var targetEditFailed = false

  public init() {}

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
    WelcomeLifecycle(dismiss: { dismissWindow(id: "welcome") })
  }

  private var welcomeContent: some View {
    let step = welcomeStep(for: model.onboardingStep)
    return VStack(alignment: .leading, spacing: 20) {
      HStack(spacing: 14) {
        PickViaAppIconImage(size: 52)
          .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        VStack(alignment: .leading, spacing: 8) {
          Text(L10n.tr("Welcome to PickVia"))
            .font(.title.bold())
          stepProgressBar(currentStepIndex: step?.stepIndex ?? 1)
        }
      }

      if let step {
        Group {
          switch step {
          case .discovery:
            discoveryStep
          case .browserReview:
            reviewStep
          case .defaultBrowser:
            defaultBrowserStep
          case .mailReview:
            mailReviewStep
          case .defaultMail:
            defaultMailStep
          }
        }
        .padding(20)
        .pickViaSurfaceCard(glass: model.usesLiquidGlass, cornerRadius: 18)
        .overlay {
          if !LiquidGlassAppearance.isActive(preference: model.usesLiquidGlass) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
              .strokeBorder(.primary.opacity(0.10), lineWidth: 0.5)
              .allowsHitTesting(false)
          }
        }
      }

      if let errorMessage = targetEditFailed ? "Could not save the target choice. Try again." : onboardingErrorMessage {
        Label(L10n.tr(errorMessage), systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.red)
          .accessibilityIdentifier("welcome-error")
      }
    }
    .padding(28)
    .frame(width: min(560, LocalizationLayout.availableWidth - 32))
    .frame(minHeight: 360, alignment: .topLeading)
  }

  private func stepProgressBar(currentStepIndex: Int) -> some View {
    HStack(spacing: 6) {
      ForEach(1...5, id: \.self) { index in
        Capsule()
          .fill(index <= currentStepIndex ? Color.accentColor : Color.primary.opacity(0.14))
          .frame(height: 4)
      }
    }
    .accessibilityHidden(true)
  }

  private var discoveryStep: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label(L10n.tr("Discover browsers"), systemImage: "sparkle.magnifyingglass")
        .font(.title3.bold())
      LabeledContent(
        L10n.tr("Browsers"), value: String(model.browsers.filter(\.isAvailable).count)
      )
      .foregroundStyle(.secondary)
      profileAccessGuidance
      PickViaGlassButtonGroup(glass: model.usesLiquidGlass, reducesMotion: model.reducesPickerMotion) {
        Button(L10n.tr("Scan Again")) { rescan() }
          .disabled(model.isRescanningBrowsers)
        Spacer()
        Button(L10n.tr("Continue")) { model.advanceOnboarding() }
          .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
          .accessibilityIdentifier("welcome-discover-continue")
      }
    }
  }

  private var reviewStep: some View {
    let targets = model.targets.filter { $0.routeKind == .web }.sorted {
      ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id)
    }
    let labels = ChooserPresentation.distinctLabels(applications: model.browsers, targets: targets)
    return VStack(alignment: .leading, spacing: 14) {
      Label(L10n.tr("Review browser targets"), systemImage: "checklist")
        .font(.title3.bold())
      Text(L10n.tr("Choose which profiles and modes should appear when you open a link."))
        .foregroundStyle(.secondary)
      List(targets) { target in
        let browser = model.browsers.first { $0.id == target.applicationID }
        targetToggle(target,
          name: labels[target.id] ?? target.localizedLabel(applicationName: browser?.displayName ?? target.label),
          applicationURL: browser?.applicationURL,
          available: target.availability == .available && browser?.isAvailable(for: .web) == true)
          .listRowSeparator(.hidden)
      }
      .scrollContentBackground(.hidden)
      .pickViaSoftScrollEdge()
      .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .frame(minHeight: 176)
      profileAccessGuidance
      if !model.canContinueOnboardingReview {
        Text(L10n.tr("Enable at least one available browser target to continue."))
          .foregroundStyle(.secondary)
      }
      Button(L10n.tr("Preview Browser Chooser…")) { model.previewChooser(kind: .web) }
        .disabled(!model.canContinueOnboardingReview)
        .accessibilityIdentifier("welcome-browser-preview")
      PickViaGlassButtonGroup(glass: model.usesLiquidGlass, reducesMotion: model.reducesPickerMotion) {
        backButton
        Button(L10n.tr("Rescan")) { rescan() }
          .disabled(model.isRescanningBrowsers)
        Spacer()
        Button(L10n.tr("Continue")) {
          model.advanceOnboarding()
        }
        .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
        .disabled(!model.canContinueOnboardingReview)
        .accessibilityIdentifier("welcome-browser-continue")
      }
    }
  }

  private var defaultBrowserStep: some View {
    let ownsDefault = model.setupOwnsWebDefault
    return VStack(alignment: .leading, spacing: 14) {
      Label(L10n.tr("Make PickVia your default browser"), systemImage: "checkmark.seal")
        .font(.title3.bold())
      if !ownsDefault {
        Text(L10n.tr("macOS asks separately for permission to handle HTTP and HTTPS links."))
          .foregroundStyle(.secondary)
      }
      BrowserDefaultStatusRows(status: model.defaultStatus)
      PickViaGlassButtonGroup(glass: model.usesLiquidGlass, reducesMotion: model.reducesPickerMotion) {
        backButton
        Spacer()
        Button(L10n.tr(ownsDefault ? "Continue" : "Set as Default")) {
          if ownsDefault {
            model.continueWithCurrentDefault(.web)
          } else {
            Task { await model.requestDefaultBrowser() }
          }
        }
        .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
        .disabled(model.isRequestingDefault || !model.canRequestDefaultBrowser)
        .accessibilityIdentifier("welcome-web-default")
      }
    }
  }

  private var mailReviewStep: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label(L10n.tr("Review mail apps"), systemImage: "envelope.badge")
        .font(.title3.bold())
      Text(L10n.tr("Choose which mail applications should appear when you open a mail link."))
        .foregroundStyle(.secondary)
      List(mailReviewRows) { row in
        targetToggle(row.target, name: row.application.displayName,
          applicationURL: row.application.applicationURL, available: row.isAvailable)
          .listRowSeparator(.hidden)
      }
      .scrollContentBackground(.hidden)
      .pickViaSoftScrollEdge()
      .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .frame(minHeight: 176)
      Button(L10n.tr("Preview Mail Chooser…")) { model.previewChooser(kind: .mail) }
        .disabled(!model.canContinueMailReview)
        .accessibilityIdentifier("welcome-mail-preview")
      PickViaGlassButtonGroup(glass: model.usesLiquidGlass, reducesMotion: model.reducesPickerMotion) {
        Button(L10n.tr("Rescan")) { _ = try? model.userRequestedMailRescan() }
          .disabled(model.isRescanningMail)
        Spacer()
        Button(L10n.tr("Skip Mail Setup")) { model.skipMailSetup() }
          .disabled(model.isRequestingDefault)
          .accessibilityIdentifier("welcome-skip-mail")
        Button(L10n.tr("Continue")) { model.continueMailReview() }
          .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
          .disabled(!model.canContinueMailReview)
          .accessibilityIdentifier("welcome-mail-continue")
      }
    }
  }

  private var defaultMailStep: some View {
    let ownsDefault = model.setupOwnsMailDefault
    return VStack(alignment: .leading, spacing: 14) {
      Label(L10n.tr("Make PickVia your default mail app"), systemImage: "checkmark.seal")
        .font(.title3.bold())
      if !ownsDefault {
        Text(L10n.tr("macOS asks for permission to handle mail links."))
          .foregroundStyle(.secondary)
      }
      Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
        DefaultStatusRow(scheme: "MAILTO", status: model.defaultStatus.mailto)
      }
      PickViaGlassButtonGroup(glass: model.usesLiquidGlass, reducesMotion: model.reducesPickerMotion) {
        backButton
        Spacer()
        Button(L10n.tr("Skip Mail Setup")) { model.skipMailSetup() }
          .disabled(model.isRequestingDefault)
          .accessibilityIdentifier("welcome-skip-mail")
        Button(L10n.tr(ownsDefault ? "Continue" : "Set as Default")) {
          if ownsDefault {
            model.continueWithCurrentDefault(.mail)
          } else {
            Task { await model.requestDefaultMail() }
          }
        }
        .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
        .disabled(model.isRequestingDefault || !model.canContinueMailReview)
        .accessibilityIdentifier("welcome-mail-default")
      }
    }
  }

  private var mailReviewRows: [MailSettingsRow] {
    makeMailSettingsRows(
      applications: model.mailApplications,
      targets: model.mailTargets
    )
  }

  private var onboardingErrorMessage: String? {
    switch welcomeStep(for: model.onboardingStep) {
    case .mailReview, .defaultMail:
      model.mailErrorMessage ?? model.errorMessage
    case .discovery, .browserReview, .defaultBrowser, .none:
      model.errorMessage
    }
  }

  @ViewBuilder
  private var profileAccessGuidance: some View {
    if !model.accessDeniedBrowsers.isEmpty {
      let names = model.accessDeniedBrowsers.map(\.displayName).joined(separator: ", ")
      VStack(alignment: .leading, spacing: 8) {
        Label(
          L10n.tr(
            "Allow PickVia in System Settings → Privacy & Security → Files & Folders to read profiles for {0}.",
            names
          ),
          systemImage: "lock.shield"
        )
        .font(.callout)
        .foregroundStyle(.orange)
        Button {
          model.openFilesAndFoldersSettings()
        } label: {
          Label(L10n.tr("Open Files & Folders Settings"), systemImage: "lock.shield")
        }
        .labelStyle(.titleAndIcon)
        .pickViaProminentButtonStyle(glass: model.usesLiquidGlass)
      }
    }
  }

  private var backButton: some View {
    Button(L10n.tr("Back")) { model.goBackInOnboarding() }
      .disabled(model.isRequestingDefault)
      .accessibilityIdentifier("welcome-back")
  }

  private func targetToggle(
    _ target: RouteTarget, name: String, applicationURL: URL?, available: Bool
  ) -> some View {
    Toggle(isOn: Binding(get: { target.isEnabled }, set: { enabled in
      do {
        if target.routeKind == .web {
          try model.setTargetEnabled(id: target.id, isEnabled: enabled)
        } else {
          try model.setMailTargetEnabled(id: target.id, isEnabled: enabled)
        }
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

enum WelcomeStep: Equatable {
  case discovery
  case browserReview
  case defaultBrowser
  case mailReview
  case defaultMail

  var stepIndex: Int {
    switch self {
    case .discovery: 1
    case .browserReview: 2
    case .defaultBrowser: 3
    case .mailReview: 4
    case .defaultMail: 5
    }
  }
}

func welcomeStep(for onboardingStep: Int) -> WelcomeStep? {
  switch onboardingStep {
  case 1: .discovery
  case 2: .browserReview
  case 3: .defaultBrowser
  case 4: .mailReview
  case 5: .defaultMail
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
    HStack(spacing: 10) {
      DefaultStatusRow(scheme: "HTTP", status: status.http)
      DefaultStatusRow(scheme: "HTTPS", status: status.https)
    }
  }
}

struct DefaultStatusRow: View {
  @AppStorage(L10n.preferenceKey) private var localizationSelection = L10n.system
  let scheme: String
  let status: SchemeStatus

  var body: some View {
    let _ = localizationSelection
    PickViaStatusBadge(
      text: statusDescription,
      prefix: scheme,
      systemImage: status == .isDefault ? "checkmark.circle.fill" : "exclamationmark.circle",
      tone: status == .isDefault ? .positive : .neutral
    )
  }

  private var statusDescription: String {
    switch status {
    case .isDefault: "PickVia"
    case .notDefault: L10n.tr("Another app")
    case .unknown: L10n.tr("Unknown")
    }
  }
}
