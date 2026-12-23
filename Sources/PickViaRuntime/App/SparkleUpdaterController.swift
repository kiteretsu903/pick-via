import AppKit
import Foundation
#if !PICKVIA_E2E_AUTOMATION
  import Sparkle
#endif

@MainActor
package protocol AppUpdating: AnyObject {
  var isSessionInProgress: Bool { get }
  var automaticallyChecksForUpdates: Bool { get set }
  var onSessionStateChanged: (@MainActor () -> Void)? { get set }
  var onAutomaticChecksChanged: (@MainActor (Bool) -> Void)? { get set }
  var onWillInstallOrRelaunch: (@MainActor () -> Void)? { get set }
  var onShouldPostponeRelaunch: (@MainActor (@escaping @MainActor () -> Void) -> Bool)? { get set }
  func startIfNeeded()
  func checkForUpdates()
}

@MainActor
package final class NoopAppUpdater: AppUpdating {
  package var isSessionInProgress = false
  package var automaticallyChecksForUpdates = true {
    didSet { onAutomaticChecksChanged?(automaticallyChecksForUpdates) }
  }
  package var onSessionStateChanged: (@MainActor () -> Void)?
  package var onAutomaticChecksChanged: (@MainActor (Bool) -> Void)?
  package var onWillInstallOrRelaunch: (@MainActor () -> Void)?
  package var onShouldPostponeRelaunch: (@MainActor (@escaping @MainActor () -> Void) -> Bool)?

  package init() {}
  package func startIfNeeded() {}
  package func checkForUpdates() {}
}

#if !PICKVIA_E2E_AUTOMATION
  @MainActor
  final class SparkleUpdaterDelegate: NSObject, SPUUpdaterDelegate {
    var onWillInstallOrRelaunch: (@MainActor () -> Void)?
    var onSessionStateChanged: (@MainActor () -> Void)?
    var onShouldPostponeRelaunch: (@MainActor (@escaping @MainActor () -> Void) -> Bool)?

    // Keep release notes strictly inline in the signed appcast; never fetch external URLs.
    func updater(
      _ updater: SPUUpdater,
      shouldDownloadReleaseNotesForUpdate item: SUAppcastItem
    ) -> Bool {
      false
    }

    func updater(
      _ updater: SPUUpdater,
      shouldPostponeRelaunchForUpdate item: SUAppcastItem,
      untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
      onShouldPostponeRelaunch?({
        installHandler()
      }) ?? false
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
      onWillInstallOrRelaunch?()
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
      onWillInstallOrRelaunch?()
    }

    func updater(
      _ updater: SPUUpdater,
      didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
      error: (any Error)?
    ) {
      onSessionStateChanged?()
    }
  }

  @MainActor
  package final class SparkleAppUpdater: AppUpdating {
    private let delegate = SparkleUpdaterDelegate()
    private let controller: SPUStandardUpdaterController?
    private var started = false
    private var sessionObservation: NSKeyValueObservation?
    private var automaticChecksObservation: NSKeyValueObservation?

    package var onSessionStateChanged: (@MainActor () -> Void)? {
      didSet { delegate.onSessionStateChanged = onSessionStateChanged }
    }
    package var onAutomaticChecksChanged: (@MainActor (Bool) -> Void)?
    package var onWillInstallOrRelaunch: (@MainActor () -> Void)? {
      didSet { delegate.onWillInstallOrRelaunch = onWillInstallOrRelaunch }
    }
    package var onShouldPostponeRelaunch: (@MainActor (@escaping @MainActor () -> Void) -> Bool)? {
      didSet { delegate.onShouldPostponeRelaunch = onShouldPostponeRelaunch }
    }

    package init(bundle: Bundle = .main) {
      guard Self.isConfiguredAppBundle(bundle) else {
        self.controller = nil
        return
      }
      let controller = SPUStandardUpdaterController(
        startingUpdater: false,
        updaterDelegate: delegate,
        userDriverDelegate: nil
      )
      self.controller = controller
      sessionObservation = controller.updater.observe(
        \.sessionInProgress,
        options: [.new]
      ) { [weak self] _, _ in
        Task { @MainActor [weak self] in
          self?.onSessionStateChanged?()
        }
      }
      automaticChecksObservation = controller.updater.observe(
        \.automaticallyChecksForUpdates,
        options: [.new]
      ) { [weak self] updater, _ in
        Task { @MainActor [weak self] in
          self?.onAutomaticChecksChanged?(updater.automaticallyChecksForUpdates)
        }
      }
    }

    package var isSessionInProgress: Bool {
      controller?.updater.sessionInProgress ?? false
    }

    package var automaticallyChecksForUpdates: Bool {
      get { controller?.updater.automaticallyChecksForUpdates ?? true }
      set {
        guard let updater = controller?.updater else { return }
        updater.automaticallyChecksForUpdates = newValue
      }
    }

    package func startIfNeeded() {
      guard !started, let controller else { return }
      started = true
      controller.startUpdater()
    }

    package func checkForUpdates() {
      guard let controller else { return }
      startIfNeeded()
      NSApp.activate(ignoringOtherApps: true)
      controller.checkForUpdates(nil)
    }

    private static func isConfiguredAppBundle(_ bundle: Bundle) -> Bool {
      guard bundle.bundleURL.pathExtension == "app" else { return false }
      let feed = (bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String)?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let key = (bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      return !feed.isEmpty && !key.isEmpty
    }
  }
#endif
