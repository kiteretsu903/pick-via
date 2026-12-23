import AppKit
import CoreServices
import Foundation
@testable import PickViaCore
@testable import PickViaRuntime
import XCTest

@MainActor
final class ApplicationInstallerTests: XCTestCase {
  func testTriggerRecognizesReadOnlyVolumesDiskImage() {
    let dmgVolume = URL(fileURLWithPath: "/Volumes/PickVia", isDirectory: true)
    let installer = makeInstaller(
      bundleURL: URL(fileURLWithPath: "/Volumes/PickVia/PickVia.app", isDirectory: true),
      volumeDetector: StubVolumeDetector { _ in
        ApplicationVolumeInfo(mountPointURL: dmgVolume, isReadOnly: true, isDiskImage: true)
      }
    )

    XCTAssertEqual(installer.installTrigger(), .readOnlyDiskImage(volumeURL: dmgVolume))
  }

  func testTriggerRejectsReadOnlyNonDiskImageVolumesMount() {
    let externalVolume = URL(fileURLWithPath: "/Volumes/ReadOnlyBackup", isDirectory: true)
    let ejector = RecordingVolumeEjector()
    let launcher = RecordingApplicationLauncher()
    let installer = makeInstaller(
      bundleURL: URL(fileURLWithPath: "/Volumes/ReadOnlyBackup/PickVia.app", isDirectory: true),
      volumeDetector: StubVolumeDetector { _ in
        ApplicationVolumeInfo(mountPointURL: externalVolume, isReadOnly: true, isDiskImage: false)
      },
      launcher: launcher,
      volumeEjector: ejector
    )

    XCTAssertNil(installer.installTrigger())
    XCTAssertFalse(installer.installIfNeeded())
    XCTAssertTrue(launcher.openedApplications.isEmpty)
    XCTAssertTrue(ejector.ejectRequests.isEmpty)
  }

  func testDiskImagePlistMatchingHandlesMountPointDeviceAndUnrelatedVolumes() throws {
    let plist: [String: Any] = [
      "images": [
        [
          "system-entities": [
            [
              "dev-entry": "/dev/disk4s1",
              "mount-point": "/Volumes/PickVia",
            ]
          ]
        ]
      ]
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)

    XCTAssertTrue(
      SystemApplicationVolumeDetector.matchesAttachedDiskImage(
        plistData: data,
        mountPointPath: "/Volumes/PickVia",
        devicePath: nil
      )
    )
    XCTAssertTrue(
      SystemApplicationVolumeDetector.matchesAttachedDiskImage(
        plistData: data,
        mountPointPath: "/Volumes/PickVia/",
        devicePath: "/dev/disk4s1"
      )
    )
    XCTAssertTrue(
      SystemApplicationVolumeDetector.matchesAttachedDiskImage(
        plistData: data,
        mountPointPath: "/Volumes/OtherPath",
        devicePath: "/dev/disk4s1"
      )
    )
    XCTAssertFalse(
      SystemApplicationVolumeDetector.matchesAttachedDiskImage(
        plistData: data,
        mountPointPath: "/Volumes/ReadOnlyShare",
        devicePath: "//server/share"
      )
    )
    XCTAssertFalse(
      SystemApplicationVolumeDetector.matchesAttachedDiskImage(
        plistData: Data("not-a-plist".utf8),
        mountPointPath: "/Volumes/PickVia",
        devicePath: "/dev/disk4s1"
      )
    )
  }

  func testTriggerRecognizesAppTranslocationPath() {
    let installer = makeInstaller(
      bundleURL: URL(
        fileURLWithPath: "/private/var/folders/ab/cd/T/AppTranslocation/1234-5678/d/PickVia.app",
        isDirectory: true
      )
    )

    XCTAssertEqual(installer.installTrigger(), .appTranslocation)
  }

  func testTriggerIsNoOpForApplicationsUserApplicationsAndDevOrTmpPaths() {
    let systemApps = URL(fileURLWithPath: "/Applications", isDirectory: true)
    let userApps = URL(fileURLWithPath: "/Users/tester/Applications", isDirectory: true)

    let cases: [(URL, ApplicationVolumeInfo?)] = [
      (
        URL(fileURLWithPath: "/Applications/PickVia.app", isDirectory: true),
        ApplicationVolumeInfo(mountPointURL: URL(fileURLWithPath: "/", isDirectory: true), isReadOnly: false, isDiskImage: false)
      ),
      (
        URL(fileURLWithPath: "/Applications/Utilities/PickVia.app", isDirectory: true),
        ApplicationVolumeInfo(mountPointURL: URL(fileURLWithPath: "/", isDirectory: true), isReadOnly: false, isDiskImage: false)
      ),
      (
        URL(fileURLWithPath: "/Users/tester/Applications/PickVia.app", isDirectory: true),
        ApplicationVolumeInfo(mountPointURL: URL(fileURLWithPath: "/System/Volumes/Data", isDirectory: true), isReadOnly: false, isDiskImage: false)
      ),
      (
        URL(fileURLWithPath: "/Users/tester/gitrepos/pick-via/build/PickVia.app", isDirectory: true),
        ApplicationVolumeInfo(mountPointURL: URL(fileURLWithPath: "/System/Volumes/Data", isDirectory: true), isReadOnly: false, isDiskImage: false)
      ),
      (
        URL(fileURLWithPath: "/tmp/pickvia-staging/PickVia.app", isDirectory: true),
        ApplicationVolumeInfo(mountPointURL: URL(fileURLWithPath: "/System/Volumes/Data", isDirectory: true), isReadOnly: false, isDiskImage: false)
      ),
      (
        URL(fileURLWithPath: "/private/tmp/pickvia-staging/PickVia.app", isDirectory: true),
        ApplicationVolumeInfo(mountPointURL: URL(fileURLWithPath: "/System/Volumes/Data", isDirectory: true), isReadOnly: false, isDiskImage: false)
      ),
      (
        URL(fileURLWithPath: "/Volumes/ExternalSSD/gitrepos/pick-via/build/PickVia.app", isDirectory: true),
        ApplicationVolumeInfo(mountPointURL: URL(fileURLWithPath: "/Volumes/ExternalSSD", isDirectory: true), isReadOnly: false, isDiskImage: false)
      ),
      (
        URL(fileURLWithPath: "/Volumes/FakeFolder/PickVia.app", isDirectory: true),
        ApplicationVolumeInfo(mountPointURL: URL(fileURLWithPath: "/", isDirectory: true), isReadOnly: true, isDiskImage: true)
      ),
      (
        URL(fileURLWithPath: "/Volumes/PickVia/PickVia", isDirectory: false),
        ApplicationVolumeInfo(mountPointURL: URL(fileURLWithPath: "/Volumes/PickVia", isDirectory: true), isReadOnly: true, isDiskImage: true)
      ),
    ]

    for (bundleURL, volumeInfo) in cases {
      let installer = makeInstaller(
        bundleURL: bundleURL,
        systemApplicationsDirectory: systemApps,
        userApplicationsDirectory: userApps,
        volumeDetector: StubVolumeDetector { _ in volumeInfo }
      )
      XCTAssertNil(installer.installTrigger(), "Expected no-op for \(bundleURL.path)")
    }
  }

  func testSkipAutoInstallUserDefaultsDisablesTrigger() {
    let defaults = makeIsolatedDefaults()
    defaults.set(true, forKey: ApplicationInstaller.skipAutoInstallDefaultsKey)

    let dmgInstaller = makeInstaller(
      bundleURL: URL(fileURLWithPath: "/Volumes/PickVia/PickVia.app", isDirectory: true),
      userDefaults: defaults,
      volumeDetector: StubVolumeDetector { _ in
        ApplicationVolumeInfo(
          mountPointURL: URL(fileURLWithPath: "/Volumes/PickVia", isDirectory: true),
          isReadOnly: true,
          isDiskImage: true
        )
      }
    )
    let translocatedInstaller = makeInstaller(
      bundleURL: URL(
        fileURLWithPath: "/private/var/folders/ab/cd/T/AppTranslocation/UUID/d/PickVia.app",
        isDirectory: true
      ),
      userDefaults: defaults
    )

    XCTAssertNil(dmgInstaller.installTrigger())
    XCTAssertNil(translocatedInstaller.installTrigger())
    XCTAssertFalse(dmgInstaller.installIfNeeded())
  }

  func testSystemVolumeDetectorReportsWritableNonDiskImageForTemporaryDirectory() {
    let info = SystemApplicationVolumeDetector().volumeInfo(for: FileManager.default.temporaryDirectory)
    XCTAssertNotNil(info)
    XCTAssertEqual(info?.isReadOnly, false)
    XCTAssertEqual(info?.isDiskImage, false)
    XCTAssertFalse(info?.mountPointURL.path.hasPrefix("/Volumes/") ?? true)
  }

  func testFreshInstallFromTranslocatedBundlePreservesSymlinksAndLaunches() throws {
    let root = try makeTemporaryDirectory()
    let sourceBundle = root.appending(
      path: "AppTranslocation/1111-2222/d/PickVia.app",
      directoryHint: .isDirectory
    )
    try createSyntheticAppBundle(
      at: sourceBundle,
      version: "1.5.1",
      build: "7",
      includeSettingsHelper: true,
      includeFrameworkSymlink: true
    )

    let systemApps = root.appending(path: "Applications", directoryHint: .isDirectory)
    let userApps = root.appending(path: "UserApplications", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)

    let launcher = RecordingApplicationLauncher()
    let ejector = RecordingVolumeEjector()
    let alerts = RecordingAlertPresenter()
    let installer = makeInstaller(
      bundleURL: sourceBundle,
      currentProcessIdentifier: 9001,
      systemApplicationsDirectory: systemApps,
      userApplicationsDirectory: userApps,
      fileSystem: SystemApplicationBundleFileSystem(),
      bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
      launcher: launcher,
      volumeEjector: ejector,
      alertPresenter: alerts
    )

    XCTAssertTrue(installer.installIfNeeded())

    let installedBundle = systemApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    XCTAssertTrue(FileManager.default.fileExists(atPath: installedBundle.path))
    XCTAssertEqual(try readBundleVersion(at: installedBundle), "1.5.1")

    let symlinkURL = installedBundle.appending(
      path: "Contents/Frameworks/Sparkle.framework/Versions/Current"
    )
    let symlinkDestination = try FileManager.default.destinationOfSymbolicLink(atPath: symlinkURL.path)
    XCTAssertEqual(symlinkDestination, "B")

    let remainingEntries = try FileManager.default.contentsOfDirectory(atPath: systemApps.path)
    XCTAssertEqual(remainingEntries, ["PickVia.app"])

    XCTAssertEqual(launcher.openedApplications, [.init(url: installedBundle, createNewInstance: true)])
    XCTAssertTrue(ejector.ejectRequests.isEmpty)
    XCTAssertTrue(alerts.presentedFailures.isEmpty)
  }

  func testReplacingExistingAppAtomicallyTerminatesOldInstanceLaunchesAndEjectsDMG() throws {
    let root = try makeTemporaryDirectory()
    let sourceBundle = root.appending(path: "Source/PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: sourceBundle, version: "2.0.0", build: "8")

    let systemApps = root.appending(path: "Applications", directoryHint: .isDirectory)
    let userApps = root.appending(path: "UserApplications", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)
    let existingDestination = systemApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: existingDestination, version: "1.0.0", build: "5")

    let events = EventLog()
    let dmgVolume = URL(fileURLWithPath: "/Volumes/PickVia", isDirectory: true)
    let dmgBundle = URL(fileURLWithPath: "/Volumes/PickVia/PickVia.app", isDirectory: true)
    let fileSystem = RecordingFileSystem(
      base: SystemApplicationBundleFileSystem(),
      remappedSource: (from: dmgBundle, to: sourceBundle),
      eventLog: events
    )
    let launcher = RecordingApplicationLauncher(
      runningPIDsByPath: [existingDestination.resolvingSymlinksInPath().standardizedFileURL.path: [4242]],
      eventLog: events
    )
    let ejector = RecordingVolumeEjector(eventLog: events)
    let alerts = RecordingAlertPresenter()

    let installer = makeInstaller(
      bundleURL: dmgBundle,
      bundleIdentifier: "dev.bozhenpeng.PickVia",
      currentProcessIdentifier: 7777,
      systemApplicationsDirectory: systemApps,
      userApplicationsDirectory: userApps,
      volumeDetector: StubVolumeDetector { _ in
        ApplicationVolumeInfo(mountPointURL: dmgVolume, isReadOnly: true, isDiskImage: true)
      },
      fileSystem: fileSystem,
      bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
      launcher: launcher,
      volumeEjector: ejector,
      alertPresenter: alerts
    )

    XCTAssertTrue(installer.installIfNeeded())
    XCTAssertEqual(try readBundleVersion(at: existingDestination), "2.0.0")
    XCTAssertEqual(
      try FileManager.default.contentsOfDirectory(atPath: systemApps.path),
      ["PickVia.app"]
    )
    XCTAssertEqual(launcher.terminatedPIDs, [4242])
    XCTAssertEqual(launcher.openedApplications, [.init(url: existingDestination, createNewInstance: true)])
    XCTAssertEqual(ejector.ejectRequests.count, 1)
    XCTAssertEqual(ejector.ejectRequests.first?.volumeURL, dmgVolume)
    XCTAssertEqual(ejector.ejectRequests.first?.pid, 7777)
    XCTAssertEqual(alerts.quitRunningPromptCount, 1)
    XCTAssertTrue(alerts.presentedFailures.isEmpty)
    XCTAssertEqual(
      events.snapshot(),
      ["copy", "terminate:4242", "replace", "open:new=true", "eject:/Volumes/PickVia"]
    )
  }

  func testReplacingRunningAppWhenUserCancelsQuitLeavesExistingUntouchedAndExitsDMG() throws {
    let root = try makeTemporaryDirectory()
    let sourceBundle = root.appending(path: "Source/PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: sourceBundle, version: "2.0.0", build: "8")

    let systemApps = root.appending(path: "Applications", directoryHint: .isDirectory)
    let userApps = root.appending(path: "UserApplications", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)
    let existingDestination = systemApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: existingDestination, version: "1.0.0", build: "5")

    let dmgVolume = URL(fileURLWithPath: "/Volumes/PickVia", isDirectory: true)
    let dmgBundle = URL(fileURLWithPath: "/Volumes/PickVia/PickVia.app", isDirectory: true)
    let launcher = RecordingApplicationLauncher(
      runningPIDsByPath: [existingDestination.resolvingSymlinksInPath().standardizedFileURL.path: [4242]]
    )
    let ejector = RecordingVolumeEjector()
    let alerts = RecordingAlertPresenter(quitRunningDecision: false)

    let installer = makeInstaller(
      bundleURL: dmgBundle,
      bundleIdentifier: "dev.bozhenpeng.PickVia",
      systemApplicationsDirectory: systemApps,
      userApplicationsDirectory: userApps,
      volumeDetector: StubVolumeDetector { _ in
        ApplicationVolumeInfo(mountPointURL: dmgVolume, isReadOnly: true, isDiskImage: true)
      },
      fileSystem: RecordingFileSystem(
        base: SystemApplicationBundleFileSystem(),
        remappedSource: (from: dmgBundle, to: sourceBundle)
      ),
      bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
      launcher: launcher,
      volumeEjector: ejector,
      alertPresenter: alerts
    )

    XCTAssertTrue(installer.installIfNeeded())
    XCTAssertEqual(try readBundleVersion(at: existingDestination), "1.0.0")
    XCTAssertEqual(alerts.quitRunningPromptCount, 1)
    XCTAssertTrue(alerts.presentedFailures.isEmpty)
    XCTAssertTrue(launcher.terminatedPIDs.isEmpty)
    XCTAssertTrue(launcher.openedApplications.isEmpty)
    XCTAssertTrue(ejector.ejectRequests.isEmpty)
  }

  func testTerminateFailureAbortsInstallWithoutReplacingOrLaunchingDuplicate() throws {
    let root = try makeTemporaryDirectory()
    let sourceBundle = root.appending(path: "Source/PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: sourceBundle, version: "2.0.0", build: "8")

    let systemApps = root.appending(path: "Applications", directoryHint: .isDirectory)
    let userApps = root.appending(path: "UserApplications", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)
    let existingDestination = systemApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: existingDestination, version: "1.0.0", build: "5")

    let dmgVolume = URL(fileURLWithPath: "/Volumes/PickVia", isDirectory: true)
    let dmgBundle = URL(fileURLWithPath: "/Volumes/PickVia/PickVia.app", isDirectory: true)
    let launcher = RecordingApplicationLauncher(
      runningPIDsByPath: [existingDestination.resolvingSymlinksInPath().standardizedFileURL.path: [4242]],
      terminateError: ApplicationInstallerError.existingInstanceDidNotQuit
    )
    let ejector = RecordingVolumeEjector()
    let alerts = RecordingAlertPresenter(quitRunningDecision: true)

    let installer = makeInstaller(
      bundleURL: dmgBundle,
      bundleIdentifier: "dev.bozhenpeng.PickVia",
      systemApplicationsDirectory: systemApps,
      userApplicationsDirectory: userApps,
      volumeDetector: StubVolumeDetector { _ in
        ApplicationVolumeInfo(mountPointURL: dmgVolume, isReadOnly: true, isDiskImage: true)
      },
      fileSystem: RecordingFileSystem(
        base: SystemApplicationBundleFileSystem(),
        remappedSource: (from: dmgBundle, to: sourceBundle)
      ),
      bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
      launcher: launcher,
      volumeEjector: ejector,
      alertPresenter: alerts
    )

    XCTAssertFalse(installer.installIfNeeded())
    XCTAssertEqual(try readBundleVersion(at: existingDestination), "1.0.0")
    XCTAssertEqual(
      try FileManager.default.contentsOfDirectory(atPath: systemApps.path),
      ["PickVia.app"]
    )
    XCTAssertEqual(alerts.quitRunningPromptCount, 1)
    XCTAssertEqual(launcher.terminatedPIDs, [4242])
    XCTAssertTrue(launcher.openedApplications.isEmpty)
    XCTAssertTrue(ejector.ejectRequests.isEmpty)
    XCTAssertEqual(alerts.presentedFailures.count, 1)
    XCTAssertTrue(
      alerts.presentedFailures.first?.message.contains("Could not quit the running copy of PickVia") == true
    )
  }

  func testSystemApplicationLauncherTerminateAndWaitRespectsReturnValueAndWaitsWithoutBlocking() throws {
    // 1) Already terminated returns immediately.
    var terminateCalls = 0
    var waitCalls = 0
    try SystemApplicationLauncher.terminateAndWait(
      requestTermination: {
        terminateCalls += 1
        return true
      },
      isTerminated: { true },
      timeout: 1.0,
      waitStep: { _ in waitCalls += 1 }
    )
    XCTAssertEqual(terminateCalls, 0)
    XCTAssertEqual(waitCalls, 0)

    // 2) Refused terminate() throws immediately without waiting.
    waitCalls = 0
    XCTAssertThrowsError(
      try SystemApplicationLauncher.terminateAndWait(
        requestTermination: { false },
        isTerminated: { false },
        timeout: 1.0,
        waitStep: { _ in waitCalls += 1 }
      )
    ) { error in
      XCTAssertEqual(error as? ApplicationInstallerError, .existingInstanceDidNotQuit)
    }
    XCTAssertEqual(waitCalls, 0)

    // 3) Exits on second wait step succeeds.
    var now = Date(timeIntervalSinceReferenceDate: 1000)
    waitCalls = 0
    try SystemApplicationLauncher.terminateAndWait(
      requestTermination: { true },
      isTerminated: { waitCalls >= 2 },
      timeout: 1.0,
      now: { now },
      waitStep: { nextDate in
        waitCalls += 1
        now = nextDate
      }
    )
    XCTAssertEqual(waitCalls, 2)

    // 4) Never terminates before timeout throws existingInstanceDidNotQuit.
    now = Date(timeIntervalSinceReferenceDate: 2000)
    waitCalls = 0
    XCTAssertThrowsError(
      try SystemApplicationLauncher.terminateAndWait(
        requestTermination: { true },
        isTerminated: { false },
        timeout: 0.12,
        now: { now },
        waitStep: { nextDate in
          waitCalls += 1
          now = nextDate
        }
      )
    ) { error in
      XCTAssertEqual(error as? ApplicationInstallerError, .existingInstanceDidNotQuit)
    }
    XCTAssertGreaterThan(waitCalls, 0)
  }

  func testRefusesToOverwriteIncompatibleExistingBundleOrDirectory() throws {
    let root = try makeTemporaryDirectory()
    let sourceBundle = root.appending(
      path: "AppTranslocation/E1/d/PickVia.app",
      directoryHint: .isDirectory
    )
    try createSyntheticAppBundle(at: sourceBundle, version: "1.5.1", build: "7")

    let systemApps = root.appending(path: "Applications", directoryHint: .isDirectory)
    let userApps = root.appending(path: "UserApplications", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)
    let unrelatedApp = systemApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(
      at: unrelatedApp,
      bundleIdentifier: "com.unrelated.OtherApp",
      version: "9.0.0",
      build: "90"
    )

    let launcher = RecordingApplicationLauncher()
    let ejector = RecordingVolumeEjector()
    let alerts = RecordingAlertPresenter()
    let installer = makeInstaller(
      bundleURL: sourceBundle,
      bundleIdentifier: "dev.bozhenpeng.PickVia",
      systemApplicationsDirectory: systemApps,
      userApplicationsDirectory: userApps,
      fileSystem: SystemApplicationBundleFileSystem(),
      bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
      launcher: launcher,
      volumeEjector: ejector,
      alertPresenter: alerts
    )

    XCTAssertFalse(installer.installIfNeeded())
    XCTAssertEqual(
      ApplicationBundleMetadata.read(from: unrelatedApp)?.bundleIdentifier,
      "com.unrelated.OtherApp"
    )
    XCTAssertTrue(launcher.openedApplications.isEmpty)
    XCTAssertTrue(ejector.ejectRequests.isEmpty)
    XCTAssertEqual(alerts.presentedFailures.count, 1)
    XCTAssertTrue(alerts.presentedFailures.first?.message.contains("incompatible") == true)

    // Also test a plain directory with no Info.plist at PickVia.app.
    try FileManager.default.removeItem(at: unrelatedApp)
    try FileManager.default.createDirectory(at: unrelatedApp, withIntermediateDirectories: true)
    let marker = unrelatedApp.appending(path: "keep.txt")
    try Data("keep".utf8).write(to: marker)

    XCTAssertFalse(installer.installIfNeeded())
    XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
    XCTAssertEqual(alerts.presentedFailures.count, 2)
  }

  func testNewerInstalledVersionPromptsAndCanOpenExistingCancelOrReplace() throws {
    let root = try makeTemporaryDirectory()
    let olderSource = root.appending(path: "Source/PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: olderSource, version: "1.5.1", build: "7")

    let systemApps = root.appending(path: "Applications", directoryHint: .isDirectory)
    let userApps = root.appending(path: "UserApplications", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)
    let newerInstalled = systemApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: newerInstalled, version: "1.5.1", build: "8")

    let dmgVolume = URL(fileURLWithPath: "/Volumes/PickVia", isDirectory: true)
    let dmgBundle = URL(fileURLWithPath: "/Volumes/PickVia/PickVia.app", isDirectory: true)

    // 1) User cancels: destination untouched, no launch, no eject, returns true so DMG exits.
    do {
      let launcher = RecordingApplicationLauncher()
      let ejector = RecordingVolumeEjector()
      let alerts = RecordingAlertPresenter(newerVersionDecision: .cancel)
      let installer = makeInstaller(
        bundleURL: dmgBundle,
        systemApplicationsDirectory: systemApps,
        userApplicationsDirectory: userApps,
        volumeDetector: StubVolumeDetector { _ in
          ApplicationVolumeInfo(mountPointURL: dmgVolume, isReadOnly: true, isDiskImage: true)
        },
        fileSystem: RecordingFileSystem(
          base: SystemApplicationBundleFileSystem(),
          remappedSource: (from: dmgBundle, to: olderSource)
        ),
        bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
        launcher: launcher,
        volumeEjector: ejector,
        alertPresenter: alerts
      )

      XCTAssertTrue(installer.installIfNeeded())
      XCTAssertEqual(ApplicationBundleMetadata.read(from: newerInstalled)?.buildVersion, "8")
      XCTAssertEqual(alerts.newerVersionPrompts.count, 1)
      XCTAssertEqual(alerts.newerVersionPrompts.first?.existing, "1.5.1 (8)")
      XCTAssertEqual(alerts.newerVersionPrompts.first?.incoming, "1.5.1 (7)")
      XCTAssertTrue(launcher.openedApplications.isEmpty)
      XCTAssertTrue(ejector.ejectRequests.isEmpty)
      XCTAssertTrue(alerts.presentedFailures.isEmpty)
    }

    // 2) User chooses Open Installed Version while an instance is already running:
    // reopens via NSWorkspace (createNewInstance: false) so LSUIElement receives reopen without duplicating.
    do {
      let launcher = RecordingApplicationLauncher(
        runningPIDsByPath: [newerInstalled.resolvingSymlinksInPath().standardizedFileURL.path: [3333]]
      )
      let ejector = RecordingVolumeEjector()
      let alerts = RecordingAlertPresenter(newerVersionDecision: .openExisting)
      let installer = makeInstaller(
        bundleURL: dmgBundle,
        systemApplicationsDirectory: systemApps,
        userApplicationsDirectory: userApps,
        volumeDetector: StubVolumeDetector { _ in
          ApplicationVolumeInfo(mountPointURL: dmgVolume, isReadOnly: true, isDiskImage: true)
        },
        fileSystem: RecordingFileSystem(
          base: SystemApplicationBundleFileSystem(),
          remappedSource: (from: dmgBundle, to: olderSource)
        ),
        bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
        launcher: launcher,
        volumeEjector: ejector,
        alertPresenter: alerts
      )

      XCTAssertTrue(installer.installIfNeeded())
      XCTAssertEqual(ApplicationBundleMetadata.read(from: newerInstalled)?.buildVersion, "8")
      XCTAssertEqual(
        launcher.openedApplications,
        [.init(url: newerInstalled, createNewInstance: false)]
      )
      XCTAssertEqual(ejector.ejectRequests.first?.volumeURL, dmgVolume)
    }

    // 3) User chooses Open Installed Version when not running: launches existing without overwriting.
    do {
      let launcher = RecordingApplicationLauncher()
      let ejector = RecordingVolumeEjector()
      let alerts = RecordingAlertPresenter(newerVersionDecision: .openExisting)
      let installer = makeInstaller(
        bundleURL: dmgBundle,
        systemApplicationsDirectory: systemApps,
        userApplicationsDirectory: userApps,
        volumeDetector: StubVolumeDetector { _ in
          ApplicationVolumeInfo(mountPointURL: dmgVolume, isReadOnly: true, isDiskImage: true)
        },
        fileSystem: RecordingFileSystem(
          base: SystemApplicationBundleFileSystem(),
          remappedSource: (from: dmgBundle, to: olderSource)
        ),
        bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
        launcher: launcher,
        volumeEjector: ejector,
        alertPresenter: alerts
      )

      XCTAssertTrue(installer.installIfNeeded())
      XCTAssertEqual(ApplicationBundleMetadata.read(from: newerInstalled)?.buildVersion, "8")
      XCTAssertEqual(
        launcher.openedApplications,
        [.init(url: newerInstalled, createNewInstance: true)]
      )
      XCTAssertEqual(ejector.ejectRequests.first?.volumeURL, dmgVolume)
    }

    // 4) User explicitly chooses Replace Anyway: downgrades cleanly.
    do {
      let launcher = RecordingApplicationLauncher()
      let ejector = RecordingVolumeEjector()
      let alerts = RecordingAlertPresenter(newerVersionDecision: .replaceWithOlder)
      let installer = makeInstaller(
        bundleURL: dmgBundle,
        systemApplicationsDirectory: systemApps,
        userApplicationsDirectory: userApps,
        volumeDetector: StubVolumeDetector { _ in
          ApplicationVolumeInfo(mountPointURL: dmgVolume, isReadOnly: true, isDiskImage: true)
        },
        fileSystem: RecordingFileSystem(
          base: SystemApplicationBundleFileSystem(),
          remappedSource: (from: dmgBundle, to: olderSource)
        ),
        bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
        launcher: launcher,
        volumeEjector: ejector,
        alertPresenter: alerts
      )

      XCTAssertTrue(installer.installIfNeeded())
      XCTAssertEqual(ApplicationBundleMetadata.read(from: newerInstalled)?.buildVersion, "7")
      XCTAssertEqual(
        launcher.openedApplications,
        [.init(url: newerInstalled, createNewInstance: true)]
      )
      XCTAssertEqual(ejector.ejectRequests.first?.volumeURL, dmgVolume)
    }
  }

  func testFallbackToUserApplicationsWhenSystemApplicationsIsReadOnly() throws {
    let root = try makeTemporaryDirectory()
    let sourceBundle = root.appending(
      path: "AppTranslocation/AAAA/d/PickVia.app",
      directoryHint: .isDirectory
    )
    try createSyntheticAppBundle(at: sourceBundle, version: "1.5.1", build: "7")

    let systemApps = root.appending(path: "ReadOnlyApplications", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: systemApps.path)
    addTeardownBlock {
      try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: systemApps.path)
    }

    let userApps = root.appending(path: "Home/Applications", directoryHint: .isDirectory)
    XCTAssertFalse(FileManager.default.fileExists(atPath: userApps.path))

    let launcher = RecordingApplicationLauncher()
    let alerts = RecordingAlertPresenter()
    let installer = makeInstaller(
      bundleURL: sourceBundle,
      systemApplicationsDirectory: systemApps,
      userApplicationsDirectory: userApps,
      fileSystem: SystemApplicationBundleFileSystem(),
      bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
      launcher: launcher,
      alertPresenter: alerts
    )

    XCTAssertTrue(installer.installIfNeeded())

    let expectedDestination = userApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    XCTAssertTrue(FileManager.default.fileExists(atPath: expectedDestination.path))
    XCTAssertEqual(try readBundleVersion(at: expectedDestination), "1.5.1")
    XCTAssertEqual(launcher.openedApplications, [.init(url: expectedDestination, createNewInstance: true)])
    XCTAssertTrue(alerts.presentedFailures.isEmpty)
  }

  func testFallbackToUserApplicationsWhenExistingSystemAppIsNotWritable() throws {
    let root = try makeTemporaryDirectory()
    let sourceBundle = root.appending(
      path: "AppTranslocation/BBBB/d/PickVia.app",
      directoryHint: .isDirectory
    )
    try createSyntheticAppBundle(at: sourceBundle, version: "2.0.0", build: "8")

    let systemApps = root.appending(path: "SystemApplications", directoryHint: .isDirectory)
    let userApps = root.appending(path: "UserApplications", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)
    let lockedSystemApp = systemApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: lockedSystemApp, version: "1.0.0", build: "5")

    let fileSystem = RecordingFileSystem(
      base: SystemApplicationBundleFileSystem(),
      nonWritablePaths: [lockedSystemApp.path]
    )
    let launcher = RecordingApplicationLauncher()
    let alerts = RecordingAlertPresenter()
    let installer = makeInstaller(
      bundleURL: sourceBundle,
      systemApplicationsDirectory: systemApps,
      userApplicationsDirectory: userApps,
      fileSystem: fileSystem,
      bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
      launcher: launcher,
      alertPresenter: alerts
    )

    XCTAssertTrue(installer.installIfNeeded())

    XCTAssertEqual(try readBundleVersion(at: lockedSystemApp), "1.0.0")
    let expectedUserApp = userApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    XCTAssertEqual(try readBundleVersion(at: expectedUserApp), "2.0.0")
    XCTAssertEqual(launcher.openedApplications, [.init(url: expectedUserApp, createNewInstance: true)])
    XCTAssertTrue(alerts.presentedFailures.isEmpty)
  }

  func testCopyFailureLeavesExistingInstallIntactCleansStagingAndShowsAlert() throws {
    let root = try makeTemporaryDirectory()
    let sourceBundle = root.appending(path: "Source/PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: sourceBundle, version: "2.0.0", build: "8")

    let systemApps = root.appending(path: "Applications", directoryHint: .isDirectory)
    let userApps = root.appending(path: "UserApplications", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)
    let existingApp = systemApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: existingApp, version: "1.0.0", build: "5")

    let dmgVolume = URL(fileURLWithPath: "/Volumes/PickVia", isDirectory: true)
    let dmgBundle = URL(fileURLWithPath: "/Volumes/PickVia/PickVia.app", isDirectory: true)
    let fileSystem = RecordingFileSystem(
      base: SystemApplicationBundleFileSystem(),
      remappedSource: (from: dmgBundle, to: sourceBundle),
      copyError: ApplicationInstallerError.copyFailed("No space left on device"),
      createPartialStagingBeforeCopyError: true
    )
    let launcher = RecordingApplicationLauncher(
      runningPIDsByPath: [existingApp.resolvingSymlinksInPath().standardizedFileURL.path: [5151]]
    )
    let ejector = RecordingVolumeEjector()
    let alerts = RecordingAlertPresenter()

    let installer = makeInstaller(
      bundleURL: dmgBundle,
      bundleIdentifier: "dev.bozhenpeng.PickVia",
      systemApplicationsDirectory: systemApps,
      userApplicationsDirectory: userApps,
      volumeDetector: StubVolumeDetector { _ in
        ApplicationVolumeInfo(mountPointURL: dmgVolume, isReadOnly: true, isDiskImage: true)
      },
      fileSystem: fileSystem,
      bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
      launcher: launcher,
      volumeEjector: ejector,
      alertPresenter: alerts
    )

    XCTAssertFalse(installer.installIfNeeded())
    XCTAssertEqual(try readBundleVersion(at: existingApp), "1.0.0")
    XCTAssertEqual(
      try FileManager.default.contentsOfDirectory(atPath: systemApps.path),
      ["PickVia.app"]
    )
    XCTAssertTrue(launcher.terminatedPIDs.isEmpty)
    XCTAssertTrue(launcher.openedApplications.isEmpty)
    XCTAssertTrue(ejector.ejectRequests.isEmpty)
    XCTAssertEqual(alerts.presentedFailures.count, 1)
    XCTAssertEqual(
      alerts.presentedFailures.first?.title,
      L10n.tr("PickVia could not be installed to Applications")
    )
    XCTAssertTrue(alerts.presentedFailures.first?.message.contains("No space left on device") == true)
  }

  func testReplaceFailureLeavesExistingInstallIntactAndDoesNotLaunchOrEject() throws {
    let root = try makeTemporaryDirectory()
    let sourceBundle = root.appending(path: "Source/PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: sourceBundle, version: "2.0.0", build: "8")

    let systemApps = root.appending(path: "Applications", directoryHint: .isDirectory)
    let userApps = root.appending(path: "UserApplications", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)
    let existingApp = systemApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: existingApp, version: "1.0.0", build: "5")

    let dmgVolume = URL(fileURLWithPath: "/Volumes/PickVia", isDirectory: true)
    let dmgBundle = URL(fileURLWithPath: "/Volumes/PickVia/PickVia.app", isDirectory: true)
    let fileSystem = RecordingFileSystem(
      base: SystemApplicationBundleFileSystem(),
      remappedSource: (from: dmgBundle, to: sourceBundle),
      replaceError: NSError(
        domain: NSCocoaErrorDomain,
        code: NSFileWriteNoPermissionError,
        userInfo: [NSLocalizedDescriptionKey: "Replacement denied"]
      )
    )
    let launcher = RecordingApplicationLauncher()
    let ejector = RecordingVolumeEjector()
    let alerts = RecordingAlertPresenter()

    let installer = makeInstaller(
      bundleURL: dmgBundle,
      bundleIdentifier: "dev.bozhenpeng.PickVia",
      systemApplicationsDirectory: systemApps,
      userApplicationsDirectory: userApps,
      volumeDetector: StubVolumeDetector { _ in
        ApplicationVolumeInfo(mountPointURL: dmgVolume, isReadOnly: true, isDiskImage: true)
      },
      fileSystem: fileSystem,
      bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
      launcher: launcher,
      volumeEjector: ejector,
      alertPresenter: alerts
    )

    XCTAssertFalse(installer.installIfNeeded())
    XCTAssertEqual(try readBundleVersion(at: existingApp), "1.0.0")
    XCTAssertEqual(
      try FileManager.default.contentsOfDirectory(atPath: systemApps.path),
      ["PickVia.app"]
    )
    XCTAssertTrue(launcher.openedApplications.isEmpty)
    XCTAssertTrue(ejector.ejectRequests.isEmpty)
    XCTAssertEqual(alerts.presentedFailures.count, 1)
    XCTAssertTrue(alerts.presentedFailures.first?.message.contains("Replacement denied") == true)
  }

  func testLaunchFailureLeavesInstalledCopyIntactDoesNotEjectAndShowsAlert() throws {
    let root = try makeTemporaryDirectory()
    let sourceBundle = root.appending(path: "Source/PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: sourceBundle, version: "2.0.0", build: "8")

    let systemApps = root.appending(path: "Applications", directoryHint: .isDirectory)
    let userApps = root.appending(path: "UserApplications", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)

    let dmgVolume = URL(fileURLWithPath: "/Volumes/PickVia", isDirectory: true)
    let dmgBundle = URL(fileURLWithPath: "/Volumes/PickVia/PickVia.app", isDirectory: true)
    let fileSystem = RecordingFileSystem(
      base: SystemApplicationBundleFileSystem(),
      remappedSource: (from: dmgBundle, to: sourceBundle)
    )
    let launcher = RecordingApplicationLauncher(
      launchError: ApplicationInstallerError.launchFailed("LaunchServices refused")
    )
    let ejector = RecordingVolumeEjector()
    let alerts = RecordingAlertPresenter()

    let installer = makeInstaller(
      bundleURL: dmgBundle,
      systemApplicationsDirectory: systemApps,
      userApplicationsDirectory: userApps,
      volumeDetector: StubVolumeDetector { _ in
        ApplicationVolumeInfo(mountPointURL: dmgVolume, isReadOnly: true, isDiskImage: true)
      },
      fileSystem: fileSystem,
      bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
      launcher: launcher,
      volumeEjector: ejector,
      alertPresenter: alerts
    )

    XCTAssertFalse(installer.installIfNeeded())
    let installedApp = systemApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    XCTAssertEqual(try readBundleVersion(at: installedApp), "2.0.0")
    XCTAssertTrue(ejector.ejectRequests.isEmpty)
    XCTAssertEqual(alerts.presentedFailures.count, 1)
    XCTAssertEqual(
      alerts.presentedFailures.first?.title,
      L10n.tr("PickVia could not open the installed copy")
    )
    XCTAssertTrue(alerts.presentedFailures.first?.message.contains("LaunchServices refused") == true)
  }

  func testBothApplicationsDirectoriesUnwritableShowsAlertAndLeavesExistingIntact() throws {
    let root = try makeTemporaryDirectory()
    let sourceBundle = root.appending(
      path: "AppTranslocation/CCCC/d/PickVia.app",
      directoryHint: .isDirectory
    )
    try createSyntheticAppBundle(at: sourceBundle, version: "2.0.0", build: "8")

    let systemApps = root.appending(path: "SystemApps", directoryHint: .isDirectory)
    let userApps = root.appending(path: "UserApps", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: userApps, withIntermediateDirectories: true)

    let fileSystem = RecordingFileSystem(
      base: SystemApplicationBundleFileSystem(),
      nonWritablePaths: [systemApps.path, userApps.path]
    )
    let launcher = RecordingApplicationLauncher()
    let ejector = RecordingVolumeEjector()
    let alerts = RecordingAlertPresenter()

    let installer = makeInstaller(
      bundleURL: sourceBundle,
      systemApplicationsDirectory: systemApps,
      userApplicationsDirectory: userApps,
      fileSystem: fileSystem,
      bundleValidator: SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
      launcher: launcher,
      volumeEjector: ejector,
      alertPresenter: alerts
    )

    XCTAssertFalse(installer.installIfNeeded())
    XCTAssertTrue(launcher.openedApplications.isEmpty)
    XCTAssertTrue(ejector.ejectRequests.isEmpty)
    XCTAssertEqual(alerts.presentedFailures.count, 1)
    XCTAssertEqual(
      alerts.presentedFailures.first?.title,
      L10n.tr("PickVia could not be installed to Applications")
    )
  }

  func testStagedBundleValidationFailureCleansStagingAndLeavesExistingInstallIntact() throws {
    let root = try makeTemporaryDirectory()
    let sourceBundle = root.appending(
      path: "AppTranslocation/DDDD/d/PickVia.app",
      directoryHint: .isDirectory
    )
    try createSyntheticAppBundle(at: sourceBundle, version: "2.0.0", build: "8")

    let systemApps = root.appending(path: "Applications", directoryHint: .isDirectory)
    let userApps = root.appending(path: "UserApplications", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: systemApps, withIntermediateDirectories: true)
    let existingApp = systemApps.appending(path: "PickVia.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(at: existingApp, version: "1.0.0", build: "5")

    let launcher = RecordingApplicationLauncher(
      runningPIDsByPath: [existingApp.resolvingSymlinksInPath().standardizedFileURL.path: [7171]]
    )
    let ejector = RecordingVolumeEjector()
    let alerts = RecordingAlertPresenter()
    // Real codesign verification fails on an unsigned synthetic bundle.
    let installer = makeInstaller(
      bundleURL: sourceBundle,
      systemApplicationsDirectory: systemApps,
      userApplicationsDirectory: userApps,
      fileSystem: SystemApplicationBundleFileSystem(),
      bundleValidator: SystemApplicationBundleValidator(),
      launcher: launcher,
      volumeEjector: ejector,
      alertPresenter: alerts
    )

    XCTAssertFalse(installer.installIfNeeded())
    XCTAssertEqual(try readBundleVersion(at: existingApp), "1.0.0")
    XCTAssertEqual(
      try FileManager.default.contentsOfDirectory(atPath: systemApps.path),
      ["PickVia.app"]
    )
    XCTAssertTrue(launcher.terminatedPIDs.isEmpty)
    XCTAssertTrue(launcher.openedApplications.isEmpty)
    XCTAssertTrue(ejector.ejectRequests.isEmpty)
    XCTAssertEqual(alerts.presentedFailures.count, 1)
  }

  func testSystemBundleValidatorEnforcesBundleIDExecutableHelperFrameworkAndSignature() throws {
    let root = try makeTemporaryDirectory()
    let source = root.appending(path: "Source.app", directoryHint: .isDirectory)
    try createSyntheticAppBundle(
      at: source,
      version: "1.5.1",
      build: "7",
      includeSettingsHelper: true,
      includeFrameworkSymlink: true
    )

    let fs = SystemApplicationBundleFileSystem()
    let validator = SystemApplicationBundleValidator(codeSignatureVerifier: { _ in })

    // 1) Valid staged bundle passes.
    let validStaged = root.appending(path: "ValidStaged.app", directoryHint: .isDirectory)
    try fs.copyBundle(from: source, to: validStaged)
    XCTAssertNoThrow(
      try validator.validateStagedBundle(
        at: validStaged,
        matchingSourceAt: source,
        expectedBundleIdentifier: "dev.bozhenpeng.PickVia",
        fileSystem: fs
      )
    )

    // 2) Wrong bundle identifier fails.
    XCTAssertThrowsError(
      try validator.validateStagedBundle(
        at: validStaged,
        matchingSourceAt: source,
        expectedBundleIdentifier: "dev.bozhenpeng.Other",
        fileSystem: fs
      )
    )

    // 3) Missing main executable fails.
    let missingExec = root.appending(path: "MissingExec.app", directoryHint: .isDirectory)
    try fs.copyBundle(from: source, to: missingExec)
    try FileManager.default.removeItem(at: missingExec.appending(path: "Contents/MacOS/PickVia"))
    XCTAssertThrowsError(
      try validator.validateStagedBundle(
        at: missingExec,
        matchingSourceAt: source,
        expectedBundleIdentifier: "dev.bozhenpeng.PickVia",
        fileSystem: fs
      )
    )

    // 4) Missing PickViaSettings helper fails when source has it.
    let missingHelper = root.appending(path: "MissingHelper.app", directoryHint: .isDirectory)
    try fs.copyBundle(from: source, to: missingHelper)
    try FileManager.default.removeItem(at: missingHelper.appending(path: "Contents/MacOS/PickViaSettings"))
    XCTAssertThrowsError(
      try validator.validateStagedBundle(
        at: missingHelper,
        matchingSourceAt: source,
        expectedBundleIdentifier: "dev.bozhenpeng.PickVia",
        fileSystem: fs
      )
    )

    // 5) Missing Sparkle.framework fails when source has it.
    let missingSparkle = root.appending(path: "MissingSparkle.app", directoryHint: .isDirectory)
    try fs.copyBundle(from: source, to: missingSparkle)
    try FileManager.default.removeItem(at: missingSparkle.appending(path: "Contents/Frameworks/Sparkle.framework"))
    XCTAssertThrowsError(
      try validator.validateStagedBundle(
        at: missingSparkle,
        matchingSourceAt: source,
        expectedBundleIdentifier: "dev.bozhenpeng.PickVia",
        fileSystem: fs
      )
    )

    // 6) Signature failure propagates.
    let rejectingValidator = SystemApplicationBundleValidator(codeSignatureVerifier: { _ in
      throw ApplicationInstallerError.stagedBundleInvalid("Invalid code signature")
    })
    XCTAssertThrowsError(
      try rejectingValidator.validateStagedBundle(
        at: validStaged,
        matchingSourceAt: source,
        expectedBundleIdentifier: "dev.bozhenpeng.PickVia",
        fileSystem: fs
      )
    )
  }

  #if !PICKVIA_E2E_AUTOMATION
    func testAppDelegateTerminatesImmediatelyOnInteractiveLaunchWhenInstalled() {
      let installer = StubApplicationInstaller(result: true)
      let scheduler = InstallerTestLaunchSchedulerSpy()
      let updater = InstallerTestUpdaterSpy()
      var quitCount = 0

      let delegate = AppDelegate(
        model: makeTestAppModel(),
        launchScheduler: scheduler,
        launchEventProvider: { self.makeInteractiveOpenAppleEvent() },
        updater: updater,
        applicationInstaller: installer,
        openSettings: {},
        quitApplication: { quitCount += 1 },
        startsStatusBar: true,
        startsIdleTermination: true
      )

      delegate.applicationDidFinishLaunching(
        Notification(
          name: NSApplication.didFinishLaunchingNotification,
          object: nil,
          userInfo: [NSApplication.launchIsDefaultUserInfoKey: true]
        )
      )

      XCTAssertEqual(installer.callCount, 1)
      XCTAssertEqual(quitCount, 1)
      XCTAssertEqual(scheduler.scheduleCallCount, 0)
      XCTAssertEqual(updater.startCallCount, 0)
    }

    func testAppDelegateSkipsAutoInstallWhenLaunchedWithURLOrFile() throws {
      let url = try XCTUnwrap(URL(string: "https://example.invalid/keep-me"))
      let tempDir = try makeTemporaryDirectory()
      let fileURL = tempDir.appending(path: "payload.txt")
      try Data("payload".utf8).write(to: fileURL)

      for payload in [url, fileURL] {
        let routing = InstallerTestRoutingSpy()
        let installer = StubApplicationInstaller(result: true)
        let scheduler = InstallerTestLaunchSchedulerSpy()
        var quitCount = 0

        let delegate = AppDelegate(
          model: makeTestAppModel(routing: routing),
          launchScheduler: scheduler,
          launchEventProvider: { self.makeInteractiveOpenAppleEvent() },
          applicationInstaller: installer,
          openSettings: {},
          quitApplication: { quitCount += 1 }
        )

        delegate.application(NSApplication.shared, open: [payload])
        delegate.applicationDidFinishLaunching(
          Notification(
            name: NSApplication.didFinishLaunchingNotification,
            object: nil,
            userInfo: [NSApplication.launchIsDefaultUserInfoKey: true]
          )
        )

        XCTAssertEqual(installer.callCount, 0)
        XCTAssertEqual(quitCount, 0)
        XCTAssertEqual(scheduler.scheduleCallCount, 1)
        XCTAssertEqual(routing.acceptedURLs, [payload])
      }
    }

    func testAppDelegateSkipsAutoInstallForNonInteractiveAndActiveRoutingLaunches() {
      // 1) Non-interactive launch (no open-application Apple event).
      do {
        let installer = StubApplicationInstaller(result: true)
        var quitCount = 0
        let delegate = AppDelegate(
          model: makeTestAppModel(),
          launchScheduler: InstallerTestLaunchSchedulerSpy(),
          launchEventProvider: { nil },
          applicationInstaller: installer,
          openSettings: {},
          quitApplication: { quitCount += 1 }
        )
        delegate.applicationDidFinishLaunching(
          Notification(name: NSApplication.didFinishLaunchingNotification)
        )
        XCTAssertEqual(installer.callCount, 0)
        XCTAssertEqual(quitCount, 0)
      }

      // 2) Login item launch (defaultLaunch: false / keyAELaunchedAsLogInItem).
      do {
        let installer = StubApplicationInstaller(result: true)
        var quitCount = 0
        let loginEvent = makeInteractiveOpenAppleEvent()
        loginEvent.setParam(
          NSAppleEventDescriptor(enumCode: FourCharCode(keyAELaunchedAsLogInItem)),
          forKeyword: AEKeyword(keyAEPropData)
        )
        let delegate = AppDelegate(
          model: makeTestAppModel(),
          launchScheduler: InstallerTestLaunchSchedulerSpy(),
          launchEventProvider: { loginEvent },
          applicationInstaller: installer,
          openSettings: {},
          quitApplication: { quitCount += 1 }
        )
        delegate.applicationDidFinishLaunching(
          Notification(
            name: NSApplication.didFinishLaunchingNotification,
            object: nil,
            userInfo: [NSApplication.launchIsDefaultUserInfoKey: true]
          )
        )
        XCTAssertEqual(installer.callCount, 0)
        XCTAssertEqual(quitCount, 0)
      }

      // 3) Active routing work or presented picker.
      do {
        let routing = InstallerTestRoutingSpy()
        routing.hasActiveWork = true
        let installer = StubApplicationInstaller(result: true)
        let delegate = AppDelegate(
          model: makeTestAppModel(routing: routing),
          launchScheduler: InstallerTestLaunchSchedulerSpy(),
          launchEventProvider: { self.makeInteractiveOpenAppleEvent() },
          applicationInstaller: installer,
          openSettings: {}
        )
        delegate.applicationDidFinishLaunching(
          Notification(
            name: NSApplication.didFinishLaunchingNotification,
            object: nil,
            userInfo: [NSApplication.launchIsDefaultUserInfoKey: true]
          )
        )
        XCTAssertEqual(installer.callCount, 0)
      }

      do {
        let navigation = SettingsNavigation()
        navigation.isRoutingPickerPresented = true
        let installer = StubApplicationInstaller(result: true)
        let delegate = AppDelegate(
          model: makeTestAppModel(),
          navigation: navigation,
          launchScheduler: InstallerTestLaunchSchedulerSpy(),
          launchEventProvider: { self.makeInteractiveOpenAppleEvent() },
          applicationInstaller: installer,
          openSettings: {}
        )
        delegate.applicationDidFinishLaunching(
          Notification(
            name: NSApplication.didFinishLaunchingNotification,
            object: nil,
            userInfo: [NSApplication.launchIsDefaultUserInfoKey: true]
          )
        )
        XCTAssertEqual(installer.callCount, 0)
      }
    }

    private func makeInteractiveOpenAppleEvent() -> NSAppleEventDescriptor {
      NSAppleEventDescriptor(
        eventClass: AEEventClass(kCoreEventClass),
        eventID: AEEventID(kAEOpenApplication),
        targetDescriptor: nil,
        returnID: AEReturnID(kAutoGenerateReturnID),
        transactionID: AETransactionID(kAnyTransactionID)
      )
    }

    private func makeTestAppModel(routing: InstallerTestRoutingSpy = InstallerTestRoutingSpy()) -> AppModel {
      AppModel(
        configStore: InstallerTestConfigStoreStub(),
        browserCatalog: InstallerTestCatalogStub(),
        preferences: InstallerTestPreferencesStub(),
        defaultBrowser: InstallerTestDefaultBrowserStub(),
        loginItem: InstallerTestLoginItemStub(),
        routing: routing
      )
    }
  #endif

  // MARK: - Helpers

  private func makeInstaller(
    bundleURL: URL,
    bundleIdentifier: String? = "dev.bozhenpeng.PickVia",
    currentProcessIdentifier: Int32 = 1234,
    userDefaults: UserDefaults? = nil,
    systemApplicationsDirectory: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
    userApplicationsDirectory: URL = URL(fileURLWithPath: "/Users/tester/Applications", isDirectory: true),
    volumeDetector: any ApplicationVolumeDetecting = StubVolumeDetector { _ in nil },
    fileSystem: any ApplicationBundleFileSystem = SystemApplicationBundleFileSystem(),
    bundleValidator: any ApplicationBundleValidating = SystemApplicationBundleValidator(codeSignatureVerifier: { _ in }),
    launcher: any InstalledApplicationLaunching = RecordingApplicationLauncher(),
    volumeEjector: any DiskImageVolumeEjecting = RecordingVolumeEjector(),
    alertPresenter: any ApplicationInstallAlertPresenting = RecordingAlertPresenter()
  ) -> ApplicationInstaller {
    ApplicationInstaller(
      bundleURL: bundleURL,
      bundleIdentifier: bundleIdentifier,
      currentProcessIdentifier: currentProcessIdentifier,
      userDefaults: userDefaults ?? makeIsolatedDefaults(),
      systemApplicationsDirectory: systemApplicationsDirectory,
      userApplicationsDirectory: userApplicationsDirectory,
      volumeDetector: volumeDetector,
      fileSystem: fileSystem,
      bundleValidator: bundleValidator,
      launcher: launcher,
      volumeEjector: volumeEjector,
      alertPresenter: alertPresenter
    )
  }

  private func makeIsolatedDefaults() -> UserDefaults {
    let suiteName = "dev.bozhenpeng.PickVia.tests.installer.\(UUID().uuidString)"
    addTeardownBlock {
      UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }
    return UserDefaults(suiteName: suiteName)!
  }

  private func makeTemporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appending(
      path: "pickvia-installer-tests-\(UUID().uuidString)",
      directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock {
      try? FileManager.default.removeItem(at: directory)
    }
    return directory
  }

  private func createSyntheticAppBundle(
    at bundleURL: URL,
    bundleIdentifier: String = "dev.bozhenpeng.PickVia",
    version: String,
    build: String = "1",
    includeSettingsHelper: Bool = false,
    includeFrameworkSymlink: Bool = false
  ) throws {
    let fm = FileManager.default
    let contentsURL = bundleURL.appending(path: "Contents", directoryHint: .isDirectory)
    let macOSURL = contentsURL.appending(path: "MacOS", directoryHint: .isDirectory)
    try fm.createDirectory(at: macOSURL, withIntermediateDirectories: true)

    let plist: [String: Any] = [
      "CFBundleIdentifier": bundleIdentifier,
      "CFBundleShortVersionString": version,
      "CFBundleVersion": build,
      "CFBundleExecutable": "PickVia",
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: contentsURL.appending(path: "Info.plist"))

    let executableURL = macOSURL.appending(path: "PickVia")
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executableURL)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executableURL.path)

    if includeSettingsHelper {
      let helperURL = macOSURL.appending(path: "PickViaSettings")
      try Data("#!/bin/sh\nexit 0\n".utf8).write(to: helperURL)
      try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperURL.path)
    }

    if includeFrameworkSymlink {
      let frameworkURL = contentsURL.appending(
        path: "Frameworks/Sparkle.framework",
        directoryHint: .isDirectory
      )
      let versionsURL = frameworkURL.appending(path: "Versions", directoryHint: .isDirectory)
      try fm.createDirectory(
        at: versionsURL.appending(path: "B", directoryHint: .isDirectory),
        withIntermediateDirectories: true
      )
      try Data("sparkle".utf8).write(to: versionsURL.appending(path: "B/Sparkle"))
      try fm.createSymbolicLink(
        atPath: versionsURL.appending(path: "Current").path,
        withDestinationPath: "B"
      )
      try fm.createSymbolicLink(
        atPath: frameworkURL.appending(path: "Sparkle").path,
        withDestinationPath: "Versions/Current/Sparkle"
      )
    }
  }

  private func readBundleVersion(at bundleURL: URL) throws -> String? {
    let data = try Data(contentsOf: bundleURL.appending(path: "Contents/Info.plist"))
    let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
    return plist?["CFBundleShortVersionString"] as? String
  }
}

// MARK: - Test Doubles

private final class EventLog: @unchecked Sendable {
  private let lock = NSLock()
  private var events: [String] = []

  func append(_ event: String) {
    lock.lock()
    defer { lock.unlock() }
    events.append(event)
  }

  func snapshot() -> [String] {
    lock.lock()
    defer { lock.unlock() }
    return events
  }
}

private struct StubVolumeDetector: ApplicationVolumeDetecting {
  let lookup: @Sendable (URL) -> ApplicationVolumeInfo?

  func volumeInfo(for url: URL) -> ApplicationVolumeInfo? {
    lookup(url)
  }
}

private final class RecordingFileSystem: ApplicationBundleFileSystem, @unchecked Sendable {
  private let base: any ApplicationBundleFileSystem
  private let remappedSource: (from: URL, to: URL)?
  private let nonWritablePaths: Set<String>
  private let copyError: (any Error)?
  private let createPartialStagingBeforeCopyError: Bool
  private let replaceError: (any Error)?
  private let eventLog: EventLog?

  init(
    base: any ApplicationBundleFileSystem,
    remappedSource: (from: URL, to: URL)? = nil,
    nonWritablePaths: Set<String> = [],
    copyError: (any Error)? = nil,
    createPartialStagingBeforeCopyError: Bool = false,
    replaceError: (any Error)? = nil,
    eventLog: EventLog? = nil
  ) {
    self.base = base
    self.remappedSource = remappedSource
    self.nonWritablePaths = nonWritablePaths
    self.copyError = copyError
    self.createPartialStagingBeforeCopyError = createPartialStagingBeforeCopyError
    self.replaceError = replaceError
    self.eventLog = eventLog
  }

  private func mapURL(_ url: URL) -> URL {
    guard let remappedSource else { return url }
    let fromPath = remappedSource.from.standardizedFileURL.path
    let urlPath = url.standardizedFileURL.path
    if urlPath == fromPath {
      return remappedSource.to
    }
    let prefix = fromPath.hasSuffix("/") ? fromPath : fromPath + "/"
    if urlPath.hasPrefix(prefix) {
      let suffix = String(urlPath.dropFirst(prefix.count))
      return remappedSource.to.appending(path: suffix)
    }
    return url
  }

  func itemExists(at url: URL) -> Bool { base.itemExists(at: mapURL(url)) }

  func isExecutableFile(at url: URL) -> Bool { base.isExecutableFile(at: mapURL(url)) }

  func isWritable(at url: URL) -> Bool {
    if nonWritablePaths.contains(url.path) { return false }
    return base.isWritable(at: mapURL(url))
  }

  func readBundleMetadata(at bundleURL: URL) -> ApplicationBundleMetadata? {
    base.readBundleMetadata(at: mapURL(bundleURL))
  }

  func createDirectory(at url: URL) throws { try base.createDirectory(at: url) }

  func copyBundle(from sourceURL: URL, to destinationURL: URL) throws {
    eventLog?.append("copy")
    if let copyError {
      if createPartialStagingBeforeCopyError {
        try? FileManager.default.createDirectory(at: destinationURL, withIntermediateDirectories: true)
      }
      throw copyError
    }
    try base.copyBundle(from: mapURL(sourceURL), to: destinationURL)
  }

  func moveItem(at sourceURL: URL, to destinationURL: URL) throws {
    eventLog?.append("move")
    try base.moveItem(at: sourceURL, to: destinationURL)
  }

  func replaceItem(at destinationURL: URL, withItemAt replacementURL: URL) throws {
    eventLog?.append("replace")
    if let replaceError { throw replaceError }
    try base.replaceItem(at: destinationURL, withItemAt: replacementURL)
  }

  func removeItem(at url: URL) throws {
    try base.removeItem(at: url)
  }
}

private final class RecordingApplicationLauncher: InstalledApplicationLaunching, @unchecked Sendable {
  struct OpenRequest: Equatable {
    let url: URL
    let createNewInstance: Bool
  }

  private let lock = NSLock()
  private let runningPIDsByPath: [String: [Int32]]
  private let terminateError: (any Error)?
  private let launchError: (any Error)?
  private let eventLog: EventLog?
  private(set) var terminatedPIDs: [Int32] = []
  private(set) var openedApplications: [OpenRequest] = []

  init(
    runningPIDsByPath: [String: [Int32]] = [:],
    terminateError: (any Error)? = nil,
    launchError: (any Error)? = nil,
    eventLog: EventLog? = nil
  ) {
    self.runningPIDsByPath = runningPIDsByPath
    self.terminateError = terminateError
    self.launchError = launchError
    self.eventLog = eventLog
  }

  func runningProcessIdentifiers(
    bundleIdentifier: String,
    at bundleURL: URL,
    excludingProcessIdentifier currentProcessIdentifier: Int32
  ) -> [Int32] {
    let key = bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
    return (runningPIDsByPath[key] ?? []).filter { $0 != currentProcessIdentifier }
  }

  func terminateProcess(processIdentifier: Int32) throws {
    lock.lock()
    terminatedPIDs.append(processIdentifier)
    lock.unlock()
    eventLog?.append("terminate:\(processIdentifier)")
    if let terminateError { throw terminateError }
  }

  func openInstalledApplication(at applicationURL: URL, createNewInstance: Bool) throws {
    eventLog?.append("open:new=\(createNewInstance)")
    if let launchError { throw launchError }
    lock.lock()
    openedApplications.append(OpenRequest(url: applicationURL, createNewInstance: createNewInstance))
    lock.unlock()
  }
}

private final class RecordingVolumeEjector: DiskImageVolumeEjecting, @unchecked Sendable {
  struct Request: Equatable {
    let volumeURL: URL
    let pid: Int32
  }

  private let lock = NSLock()
  private let eventLog: EventLog?
  private(set) var ejectRequests: [Request] = []

  init(eventLog: EventLog? = nil) {
    self.eventLog = eventLog
  }

  func ejectVolumeAfterExit(at volumeURL: URL, waitingForProcessIdentifier pid: Int32) {
    lock.lock()
    ejectRequests.append(Request(volumeURL: volumeURL, pid: pid))
    lock.unlock()
    eventLog?.append("eject:\(volumeURL.path)")
  }
}

@MainActor
private final class RecordingAlertPresenter: ApplicationInstallAlertPresenting {
  struct Failure: Equatable {
    let title: String
    let message: String
  }

  struct NewerVersionPrompt: Equatable {
    let existing: String
    let incoming: String
  }

  private let newerVersionDecision: ApplicationInstallNewerVersionAction
  private let quitRunningDecision: Bool
  private(set) var presentedFailures: [Failure] = []
  private(set) var newerVersionPrompts: [NewerVersionPrompt] = []
  private(set) var quitRunningPromptCount = 0

  init(
    newerVersionDecision: ApplicationInstallNewerVersionAction = .cancel,
    quitRunningDecision: Bool = true
  ) {
    self.newerVersionDecision = newerVersionDecision
    self.quitRunningDecision = quitRunningDecision
  }

  func presentFailure(title: String, message: String) {
    presentedFailures.append(Failure(title: title, message: message))
  }

  func confirmNewerVersion(
    existingVersion: String,
    incomingVersion: String
  ) -> ApplicationInstallNewerVersionAction {
    newerVersionPrompts.append(
      NewerVersionPrompt(existing: existingVersion, incoming: incomingVersion)
    )
    return newerVersionDecision
  }

  func confirmQuitRunningApplication() -> Bool {
    quitRunningPromptCount += 1
    return quitRunningDecision
  }
}

#if !PICKVIA_E2E_AUTOMATION
  @MainActor
  private final class StubApplicationInstaller: ApplicationInstalling {
    let result: Bool
    private(set) var callCount = 0

    init(result: Bool) {
      self.result = result
    }

    func installIfNeeded() -> Bool {
      callCount += 1
      return result
    }
  }

  @MainActor
  private final class InstallerTestLaunchSchedulerSpy: AppLaunchScheduling {
    private(set) var scheduleCallCount = 0

    func schedule(_ action: @escaping @MainActor @Sendable () -> Void) {
      scheduleCallCount += 1
    }
  }

  @MainActor
  private final class InstallerTestUpdaterSpy: AppUpdating {
    var isSessionInProgress = false
    var automaticallyChecksForUpdates = true
    var onSessionStateChanged: (@MainActor () -> Void)?
    var onAutomaticChecksChanged: (@MainActor (Bool) -> Void)?
    var onWillInstallOrRelaunch: (@MainActor () -> Void)?
    var onShouldPostponeRelaunch: (@MainActor (@escaping @MainActor () -> Void) -> Bool)?
    private(set) var startCallCount = 0

    func startIfNeeded() {
      startCallCount += 1
    }

    func checkForUpdates() {}
  }

  private struct InstallerTestConfigStoreStub: ConfigStoring {
    func load() throws -> PickViaConfig { .initial }
    func loadOutcome() -> ConfigLoadOutcome { .loaded(.initial) }
    func save(_ config: PickViaConfig) throws {}
  }

  private struct InstallerTestCatalogStub: BrowserDiscovering {
    func scanResult() -> BrowserScanResult { BrowserScanResult(browsers: []) }
    func reconcile(discovered: [DiscoveredBrowser], with config: PickViaConfig) -> PickViaConfig { config }
  }

  @MainActor
  private final class InstallerTestPreferencesStub: PreferencesStoring {
    func bool(forKey key: String) -> Bool? { nil }
    func integer(forKey key: String) -> Int? { nil }
    func set(_ value: Bool, forKey key: String) {}
    func set(_ value: Int, forKey key: String) {}
  }

  @MainActor
  private final class InstallerTestDefaultBrowserStub: DefaultHandlerServicing {
    func status() -> DefaultHandlerStatus { .unknown }
    func requestDefault(for schemes: [String]) async throws {}
  }

  @MainActor
  private final class InstallerTestLoginItemStub: LoginItemServicing {
    var registrationStatus: LoginItemStatus { .off }
    var isEnabled: Bool { false }
    func setEnabled(_ enabled: Bool) throws {}
  }

  @MainActor
  private final class InstallerTestRoutingSpy: AppRouting {
    private(set) var acceptedURLs: [URL] = []
    var hasActiveWork = false
    var onWorkStateChange: (@MainActor (Bool) -> Void)?
    func accept(_ invocation: RouteInvocation, context: RoutingContext) {
      acceptedURLs.append(invocation.route.url)
    }
    func shortcutDestinations(for kind: RouteKind) -> RoutingTargetSnapshot {
      .init(applications: [], targets: [])
    }
    func openShortcutURL(_ url: URL, in targetID: RouteTarget.ID, kind: RouteKind) async throws {}
    func preview(_ url: URL) {}
    func refreshCurrent() {}
    func setContextualChooserSettingsOpen(_ isOpen: Bool) {}
    func excludeNewChooserRule(_ ruleID: RoutingRule.ID, for requestID: UUID) {}
  }
#endif
