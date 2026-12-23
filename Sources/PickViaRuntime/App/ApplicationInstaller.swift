import AppKit
import Darwin
import Foundation
import PickViaCore

@MainActor
package protocol ApplicationInstalling: AnyObject {
  /// Installs the running `.app` bundle to Applications when launched from a
  /// read-only disk image or App Translocation path.
  /// Returns `true` when the current DMG/translocated instance should exit
  /// immediately (after handing off to Applications or when the user cancels
  /// replacing an already-installed copy).
  func installIfNeeded() -> Bool
}

@MainActor
package final class NoopApplicationInstaller: ApplicationInstalling {
  package init() {}
  package func installIfNeeded() -> Bool { false }
}

package enum ApplicationInstallTrigger: Equatable, Sendable {
  case readOnlyDiskImage(volumeURL: URL)
  case appTranslocation
}

package struct ApplicationVolumeInfo: Equatable, Sendable {
  package let mountPointURL: URL
  package let isReadOnly: Bool
  package let isDiskImage: Bool

  package init(mountPointURL: URL, isReadOnly: Bool, isDiskImage: Bool) {
    self.mountPointURL = mountPointURL
    self.isReadOnly = isReadOnly
    self.isDiskImage = isDiskImage
  }
}

package struct ApplicationBundleMetadata: Equatable, Sendable {
  package let bundleIdentifier: String
  package let shortVersion: String?
  package let buildVersion: String?
  package let executableName: String?

  package init(
    bundleIdentifier: String,
    shortVersion: String? = nil,
    buildVersion: String? = nil,
    executableName: String? = nil
  ) {
    self.bundleIdentifier = bundleIdentifier
    self.shortVersion = shortVersion
    self.buildVersion = buildVersion
    self.executableName = executableName
  }

  package static func read(from bundleURL: URL) -> ApplicationBundleMetadata? {
    let plistURL = bundleURL.appending(path: "Contents/Info.plist")
    guard let data = try? Data(contentsOf: plistURL),
      let plist = try? PropertyListSerialization.propertyList(
        from: data,
        options: [],
        format: nil
      ) as? [String: Any],
      let rawIdentifier = plist["CFBundleIdentifier"] as? String
    else {
      return nil
    }
    let bundleIdentifier = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !bundleIdentifier.isEmpty else { return nil }

    let shortVersion = (plist["CFBundleShortVersionString"] as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let buildVersion = (plist["CFBundleVersion"] as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let executableName = (plist["CFBundleExecutable"] as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines)

    return ApplicationBundleMetadata(
      bundleIdentifier: bundleIdentifier,
      shortVersion: shortVersion?.isEmpty == true ? nil : shortVersion,
      buildVersion: buildVersion?.isEmpty == true ? nil : buildVersion,
      executableName: executableName?.isEmpty == true ? nil : executableName
    )
  }
}

package enum ApplicationInstallNewerVersionAction: Equatable, Sendable {
  case openExisting
  case replaceWithOlder
  case cancel
}

package protocol ApplicationVolumeDetecting: Sendable {
  func volumeInfo(for url: URL) -> ApplicationVolumeInfo?
}

package protocol ApplicationBundleFileSystem: Sendable {
  func itemExists(at url: URL) -> Bool
  func isExecutableFile(at url: URL) -> Bool
  func isWritable(at url: URL) -> Bool
  func readBundleMetadata(at bundleURL: URL) -> ApplicationBundleMetadata?
  func createDirectory(at url: URL) throws
  func copyBundle(from sourceURL: URL, to destinationURL: URL) throws
  func moveItem(at sourceURL: URL, to destinationURL: URL) throws
  func replaceItem(at destinationURL: URL, withItemAt replacementURL: URL) throws
  func removeItem(at url: URL) throws
}

package protocol ApplicationBundleValidating: Sendable {
  func validateStagedBundle(
    at stagedURL: URL,
    matchingSourceAt sourceURL: URL,
    expectedBundleIdentifier: String,
    fileSystem: any ApplicationBundleFileSystem
  ) throws
}

package protocol InstalledApplicationLaunching: Sendable {
  func runningProcessIdentifiers(
    bundleIdentifier: String,
    at bundleURL: URL,
    excludingProcessIdentifier currentProcessIdentifier: Int32
  ) -> [Int32]
  func terminateProcess(processIdentifier: Int32) throws
  func openInstalledApplication(at applicationURL: URL, createNewInstance: Bool) throws
}

package protocol DiskImageVolumeEjecting: Sendable {
  func ejectVolumeAfterExit(at volumeURL: URL, waitingForProcessIdentifier pid: Int32)
}

@MainActor
package protocol ApplicationInstallAlertPresenting: AnyObject {
  func presentFailure(title: String, message: String)
  func confirmNewerVersion(
    existingVersion: String,
    incomingVersion: String
  ) -> ApplicationInstallNewerVersionAction
  func confirmQuitRunningApplication() -> Bool
}

package enum ApplicationInstallerError: LocalizedError, Equatable {
  case destinationNotWritable(String)
  case incompatibleExistingDestination(String)
  case existingInstanceDidNotQuit
  case copyFailed(String)
  case stagedBundleInvalid(String)
  case launchFailed(String)

  package var errorDescription: String? {
    switch self {
    case .destinationNotWritable(let path):
      return "Destination folder is not writable: \(path)"
    case .incompatibleExistingDestination(let path):
      return "An incompatible item already exists at \(path) and was left unchanged."
    case .existingInstanceDidNotQuit:
      return "Could not quit the running copy of PickVia. Quit PickVia and try again."
    case .copyFailed(let detail):
      return detail
    case .stagedBundleInvalid(let detail):
      return detail
    case .launchFailed(let detail):
      return detail
    }
  }
}

package struct SystemApplicationVolumeDetector: ApplicationVolumeDetecting {
  private let diskImageInfoProvider: @Sendable () -> Data?

  package init(
    diskImageInfoProvider: @escaping @Sendable () -> Data? = SystemApplicationVolumeDetector.readAttachedDiskImagesPlist
  ) {
    self.diskImageInfoProvider = diskImageInfoProvider
  }

  package func volumeInfo(for url: URL) -> ApplicationVolumeInfo? {
    var stat = statfs()
    let resourceValues = try? url.resourceValues(forKeys: [.volumeURLKey, .volumeIsReadOnlyKey])
    if statfs(url.path, &stat) == 0 {
      let mountPointPath = Self.decodeStatfsString(stat.f_mntonname)
      guard !mountPointPath.isEmpty else { return nil }
      let devicePath = Self.decodeStatfsString(stat.f_mntfromname)
      let statReadOnly = (stat.f_flags & UInt32(MNT_RDONLY)) != 0
      let isReadOnly = statReadOnly && (resourceValues?.volumeIsReadOnly ?? true)
      let isDiskImage: Bool
      if isReadOnly && mountPointPath.hasPrefix("/Volumes/"), let plistData = diskImageInfoProvider() {
        isDiskImage = Self.matchesAttachedDiskImage(
          plistData: plistData,
          mountPointPath: mountPointPath,
          devicePath: devicePath.isEmpty ? nil : devicePath
        )
      } else {
        isDiskImage = false
      }
      return ApplicationVolumeInfo(
        mountPointURL: URL(fileURLWithPath: mountPointPath, isDirectory: true),
        isReadOnly: isReadOnly,
        isDiskImage: isDiskImage
      )
    }

    guard let volumeURL = resourceValues?.volume,
      let isReadOnly = resourceValues?.volumeIsReadOnly
    else {
      return nil
    }
    let mountPointPath = volumeURL.standardizedFileURL.path
    let isDiskImage: Bool
    if isReadOnly && mountPointPath.hasPrefix("/Volumes/"), let plistData = diskImageInfoProvider() {
      isDiskImage = Self.matchesAttachedDiskImage(
        plistData: plistData,
        mountPointPath: mountPointPath,
        devicePath: nil
      )
    } else {
      isDiskImage = false
    }
    return ApplicationVolumeInfo(
      mountPointURL: volumeURL,
      isReadOnly: isReadOnly,
      isDiskImage: isDiskImage
    )
  }

  package static func matchesAttachedDiskImage(
    plistData: Data,
    mountPointPath: String,
    devicePath: String?
  ) -> Bool {
    guard let plist = try? PropertyListSerialization.propertyList(
      from: plistData,
      options: [],
      format: nil
    ) as? [String: Any],
      let images = plist["images"] as? [[String: Any]]
    else {
      return false
    }
    let normalizedMountPoint = URL(fileURLWithPath: mountPointPath).standardizedFileURL.path
    for image in images {
      guard let entities = image["system-entities"] as? [[String: Any]] else { continue }
      for entity in entities {
        if let entityMount = entity["mount-point"] as? String,
          URL(fileURLWithPath: entityMount).standardizedFileURL.path == normalizedMountPoint
        {
          return true
        }
        if let devicePath, !devicePath.isEmpty,
          let entityDevice = entity["dev-entry"] as? String,
          entityDevice == devicePath
        {
          return true
        }
      }
    }
    return false
  }

  private static func readAttachedDiskImagesPlist() -> Data? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
    process.arguments = ["info", "-plist"]
    process.standardInput = FileHandle.nullDevice
    let outputPipe = Pipe()
    process.standardOutput = outputPipe
    process.standardError = FileHandle.nullDevice

    do {
      try process.run()
    } catch {
      return nil
    }
    let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationReason == .exit, process.terminationStatus == 0 else {
      return nil
    }
    return outputData
  }

  private static func decodeStatfsString<T>(_ value: T) -> String {
    withUnsafePointer(to: value) { pointer in
      pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) {
        String(cString: $0)
      }
    }
  }
}

package struct SystemApplicationBundleFileSystem: ApplicationBundleFileSystem {
  package init() {}

  package func itemExists(at url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
  }

  package func isExecutableFile(at url: URL) -> Bool {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
      !isDirectory.boolValue
    else {
      return false
    }
    return FileManager.default.isExecutableFile(atPath: url.path)
  }

  package func isWritable(at url: URL) -> Bool {
    FileManager.default.isWritableFile(atPath: url.path)
  }

  package func readBundleMetadata(at bundleURL: URL) -> ApplicationBundleMetadata? {
    ApplicationBundleMetadata.read(from: bundleURL)
  }

  package func createDirectory(at url: URL) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  package func copyBundle(from sourceURL: URL, to destinationURL: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    // Preserve symlinks, permissions, and code signatures while omitting quarantine so
    // the installed copy is not re-translocated on launch.
    process.arguments = ["--noqtn", sourceURL.path, destinationURL.path]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    let errorPipe = Pipe()
    process.standardError = errorPipe

    try process.run()
    let stderrData = errorPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()

    guard process.terminationReason == .exit, process.terminationStatus == 0 else {
      let stderrText = String(data: stderrData, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let detail = stderrText.isEmpty
        ? "ditto exited with status \(process.terminationStatus)."
        : stderrText
      throw ApplicationInstallerError.copyFailed(detail)
    }
  }

  package func moveItem(at sourceURL: URL, to destinationURL: URL) throws {
    try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
  }

  package func replaceItem(at destinationURL: URL, withItemAt replacementURL: URL) throws {
    _ = try FileManager.default.replaceItemAt(
      destinationURL,
      withItemAt: replacementURL,
      backupItemName: nil,
      options: []
    )
  }

  package func removeItem(at url: URL) throws {
    try FileManager.default.removeItem(at: url)
  }
}

package struct SystemApplicationBundleValidator: ApplicationBundleValidating {
  private let codeSignatureVerifier: @Sendable (URL) throws -> Void

  package init(
    codeSignatureVerifier: @escaping @Sendable (URL) throws -> Void =
      SystemApplicationBundleValidator.verifyCodeSignature(at:)
  ) {
    self.codeSignatureVerifier = codeSignatureVerifier
  }

  package func validateStagedBundle(
    at stagedURL: URL,
    matchingSourceAt sourceURL: URL,
    expectedBundleIdentifier: String,
    fileSystem: any ApplicationBundleFileSystem
  ) throws {
    guard fileSystem.itemExists(at: stagedURL),
      let metadata = fileSystem.readBundleMetadata(at: stagedURL)
    else {
      throw ApplicationInstallerError.stagedBundleInvalid(
        "The copied application bundle is missing a readable Info.plist."
      )
    }
    guard metadata.bundleIdentifier == expectedBundleIdentifier else {
      throw ApplicationInstallerError.stagedBundleInvalid(
        "The copied application bundle identifier did not match PickVia."
      )
    }
    guard let executableName = metadata.executableName,
      !executableName.isEmpty,
      !executableName.contains("/"),
      executableName != ".",
      executableName != ".."
    else {
      throw ApplicationInstallerError.stagedBundleInvalid(
        "The copied application bundle is missing CFBundleExecutable."
      )
    }
    let executableURL = stagedURL.appending(path: "Contents/MacOS/\(executableName)")
    guard fileSystem.isExecutableFile(at: executableURL) else {
      throw ApplicationInstallerError.stagedBundleInvalid(
        "The copied application executable is missing or not executable."
      )
    }

    let settingsHelperRelativePath = "Contents/MacOS/PickViaSettings"
    if fileSystem.itemExists(at: sourceURL.appending(path: settingsHelperRelativePath)) {
      guard fileSystem.isExecutableFile(at: stagedURL.appending(path: settingsHelperRelativePath)) else {
        throw ApplicationInstallerError.stagedBundleInvalid(
          "The copied application is missing PickViaSettings."
        )
      }
    }

    let sparkleRelativePath = "Contents/Frameworks/Sparkle.framework"
    if fileSystem.itemExists(at: sourceURL.appending(path: sparkleRelativePath)) {
      let stagedSparkle = stagedURL.appending(path: sparkleRelativePath)
      guard fileSystem.itemExists(at: stagedSparkle),
        fileSystem.itemExists(at: stagedSparkle.appending(path: "Sparkle"))
      else {
        throw ApplicationInstallerError.stagedBundleInvalid(
          "The copied application is missing Sparkle.framework."
        )
      }
    }

    try codeSignatureVerifier(stagedURL)
  }

  package static func verifyCodeSignature(at bundleURL: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    process.arguments = ["--verify", "--deep", "--strict", bundleURL.path]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    let errorPipe = Pipe()
    process.standardError = errorPipe

    try process.run()
    let stderrData = errorPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()

    guard process.terminationReason == .exit, process.terminationStatus == 0 else {
      let stderrText = String(data: stderrData, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let detail = stderrText.isEmpty
        ? "Code signature verification failed with status \(process.terminationStatus)."
        : stderrText
      throw ApplicationInstallerError.stagedBundleInvalid(detail)
    }
  }
}

private final class LaunchResultBox: @unchecked Sendable {
  private let lock = NSLock()
  private var result: Result<Void, any Error>?

  func set(_ value: Result<Void, any Error>) {
    lock.lock()
    defer { lock.unlock() }
    result = value
  }

  func get() -> Result<Void, any Error>? {
    lock.lock()
    defer { lock.unlock() }
    return result
  }
}

package struct SystemApplicationLauncher: InstalledApplicationLaunching {
  private let terminationTimeout: TimeInterval
  private let waitStep: @Sendable (Date) -> Void

  package init(
    terminationTimeout: TimeInterval = 5.0,
    waitStep: @escaping @Sendable (Date) -> Void = { date in
      RunLoop.current.run(mode: .default, before: date)
    }
  ) {
    self.terminationTimeout = terminationTimeout
    self.waitStep = waitStep
  }

  package func runningProcessIdentifiers(
    bundleIdentifier: String,
    at bundleURL: URL,
    excludingProcessIdentifier currentProcessIdentifier: Int32
  ) -> [Int32] {
    let expectedPath = bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
    return NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
      .compactMap { application in
        guard application.processIdentifier != currentProcessIdentifier,
          let runningURL = application.bundleURL,
          runningURL.resolvingSymlinksInPath().standardizedFileURL.path == expectedPath
        else {
          return nil
        }
        return application.processIdentifier
      }
  }

  package func terminateProcess(processIdentifier: Int32) throws {
    guard let application = NSRunningApplication(processIdentifier: processIdentifier) else {
      return
    }
    try Self.terminateAndWait(
      requestTermination: { application.terminate() },
      isTerminated: { application.isTerminated || Self.hasExited(processIdentifier: processIdentifier) },
      timeout: terminationTimeout,
      waitStep: waitStep
    )
  }

  package static func terminateAndWait(
    requestTermination: () -> Bool,
    isTerminated: () -> Bool,
    timeout: TimeInterval,
    now: () -> Date = Date.init,
    waitStep: (Date) -> Void
  ) throws {
    if isTerminated() {
      return
    }
    guard requestTermination() else {
      throw ApplicationInstallerError.existingInstanceDidNotQuit
    }
    let deadline = now().addingTimeInterval(timeout)
    while !isTerminated() {
      let current = now()
      guard current < deadline else {
        throw ApplicationInstallerError.existingInstanceDidNotQuit
      }
      waitStep(min(deadline, current.addingTimeInterval(0.05)))
    }
  }

  private static func hasExited(processIdentifier: Int32) -> Bool {
    kill(processIdentifier, 0) != 0 && errno == ESRCH
  }

  package func openInstalledApplication(at applicationURL: URL, createNewInstance: Bool) throws {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = createNewInstance
    configuration.activates = true

    let semaphore = DispatchSemaphore(value: 0)
    let box = LaunchResultBox()
    NSWorkspace.shared.openApplication(
      at: applicationURL,
      configuration: configuration
    ) { runningApplication, error in
      if let error {
        box.set(.failure(error))
      } else if runningApplication == nil {
        box.set(.failure(ApplicationInstallerError.launchFailed("LaunchServices did not return an application.")))
      } else {
        box.set(.success(()))
      }
      semaphore.signal()
    }

    if semaphore.wait(timeout: .now() + .seconds(15)) == .timedOut {
      throw ApplicationInstallerError.launchFailed("Timed out waiting for the installed application to open.")
    }
    if case .failure(let error) = box.get() {
      throw error
    }
  }
}

package struct SystemDiskImageVolumeEjector: DiskImageVolumeEjecting {
  package init() {}

  package func ejectVolumeAfterExit(at volumeURL: URL, waitingForProcessIdentifier pid: Int32) {
    // Eject only after the DMG-backed binary exits so the kernel releases the mounted volume.
    let script = """
      pid="$1"
      vol="$2"
      i=0
      while [ "$i" -lt 25 ] && /bin/kill -0 "$pid" 2>/dev/null; do
        /bin/sleep 0.2
        i=$((i + 1))
      done
      /bin/sleep 0.2
      /usr/sbin/diskutil eject "$vol" >/dev/null 2>&1 || /usr/bin/hdiutil detach -quiet "$vol" >/dev/null 2>&1 || true
      """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script, "_", String(pid), volumeURL.path]
    process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try? process.run()
  }
}

@MainActor
package final class AppKitApplicationInstallAlertPresenter: ApplicationInstallAlertPresenting {
  package init() {}

  package func presentFailure(title: String, message: String) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = title
    alert.informativeText = message
    alert.addButton(withTitle: L10n.tr("OK"))
    alert.runModal()
  }

  package func confirmNewerVersion(
    existingVersion: String,
    incomingVersion: String
  ) -> ApplicationInstallNewerVersionAction {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.alertStyle = .informational
    alert.messageText = L10n.tr("A newer version of PickVia is already installed")
    alert.informativeText = L10n.tr(
      "Applications already has PickVia {0}. This copy is PickVia {1}.",
      existingVersion,
      incomingVersion
    )
    alert.addButton(withTitle: L10n.tr("Open Installed Version"))
    alert.addButton(withTitle: L10n.tr("Cancel"))
    alert.addButton(withTitle: L10n.tr("Replace Anyway"))
    switch alert.runModal() {
    case .alertFirstButtonReturn:
      return .openExisting
    case .alertThirdButtonReturn:
      return .replaceWithOlder
    default:
      return .cancel
    }
  }

  package func confirmQuitRunningApplication() -> Bool {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.alertStyle = .informational
    alert.messageText = L10n.tr("PickVia is currently running")
    alert.informativeText = L10n.tr("Quit the running copy of PickVia to finish installing?")
    alert.addButton(withTitle: L10n.tr("Quit and Install"))
    alert.addButton(withTitle: L10n.tr("Cancel"))
    return alert.runModal() == .alertFirstButtonReturn
  }
}

@MainActor
package final class ApplicationInstaller: ApplicationInstalling {
  package static let skipAutoInstallDefaultsKey = "PickViaSkipAutoInstall"
  package static let defaultAppBundleName = "PickVia.app"

  private let bundleURL: URL
  private let bundleIdentifier: String?
  private let currentProcessIdentifier: Int32
  private let userDefaults: UserDefaults
  private let systemApplicationsDirectory: URL
  private let userApplicationsDirectory: URL
  private let destinationAppName: String
  private let volumeDetector: any ApplicationVolumeDetecting
  private let fileSystem: any ApplicationBundleFileSystem
  private let bundleValidator: any ApplicationBundleValidating
  private let launcher: any InstalledApplicationLaunching
  private let volumeEjector: any DiskImageVolumeEjecting
  private let alertPresenter: any ApplicationInstallAlertPresenting

  package init(
    bundleURL: URL = Bundle.main.bundleURL,
    bundleIdentifier: String? = Bundle.main.bundleIdentifier,
    currentProcessIdentifier: Int32 = ProcessInfo.processInfo.processIdentifier,
    userDefaults: UserDefaults = .standard,
    systemApplicationsDirectory: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
    userApplicationsDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
      .appending(path: "Applications", directoryHint: .isDirectory),
    destinationAppName: String = ApplicationInstaller.defaultAppBundleName,
    volumeDetector: any ApplicationVolumeDetecting = SystemApplicationVolumeDetector(),
    fileSystem: any ApplicationBundleFileSystem = SystemApplicationBundleFileSystem(),
    bundleValidator: any ApplicationBundleValidating = SystemApplicationBundleValidator(),
    launcher: any InstalledApplicationLaunching = SystemApplicationLauncher(),
    volumeEjector: any DiskImageVolumeEjecting = SystemDiskImageVolumeEjector(),
    alertPresenter: any ApplicationInstallAlertPresenting = AppKitApplicationInstallAlertPresenter()
  ) {
    self.bundleURL = bundleURL
    self.bundleIdentifier = bundleIdentifier
    self.currentProcessIdentifier = currentProcessIdentifier
    self.userDefaults = userDefaults
    self.systemApplicationsDirectory = systemApplicationsDirectory
    self.userApplicationsDirectory = userApplicationsDirectory
    self.destinationAppName = destinationAppName
    self.volumeDetector = volumeDetector
    self.fileSystem = fileSystem
    self.bundleValidator = bundleValidator
    self.launcher = launcher
    self.volumeEjector = volumeEjector
    self.alertPresenter = alertPresenter
  }

  package func installTrigger() -> ApplicationInstallTrigger? {
    guard bundleURL.pathExtension == "app" else { return nil }
    guard !userDefaults.bool(forKey: Self.skipAutoInstallDefaultsKey) else { return nil }
    guard !Self.isSameOrDescendant(bundleURL, of: systemApplicationsDirectory),
      !Self.isSameOrDescendant(bundleURL, of: userApplicationsDirectory)
    else {
      return nil
    }

    if Self.isAppTranslocationPath(bundleURL) {
      return .appTranslocation
    }

    if Self.isUnderVolumes(bundleURL),
      let volumeInfo = volumeDetector.volumeInfo(for: bundleURL),
      volumeInfo.isReadOnly,
      volumeInfo.isDiskImage,
      Self.isUnderVolumes(volumeInfo.mountPointURL)
    {
      return .readOnlyDiskImage(volumeURL: volumeInfo.mountPointURL)
    }

    return nil
  }

  package func installIfNeeded() -> Bool {
    guard let trigger = installTrigger() else { return false }

    let destinationURL: URL
    do {
      let sourceMetadata = fileSystem.readBundleMetadata(at: bundleURL)
      guard let expectedBundleIdentifier = bundleIdentifier ?? sourceMetadata?.bundleIdentifier,
        !expectedBundleIdentifier.isEmpty
      else {
        throw ApplicationInstallerError.stagedBundleInvalid("Missing PickVia bundle identifier.")
      }

      let resolved = try resolveDestination()
      destinationURL = resolved.destinationURL
      let existingDestination = fileSystem.itemExists(at: destinationURL)
      var runningPIDs: [Int32] = []

      if existingDestination {
        guard let existingMetadata = fileSystem.readBundleMetadata(at: destinationURL),
          existingMetadata.bundleIdentifier == expectedBundleIdentifier
        else {
          throw ApplicationInstallerError.incompatibleExistingDestination(destinationURL.path)
        }

        if let sourceMetadata, Self.isNewer(existing: existingMetadata, than: sourceMetadata) {
          let labels = Self.comparisonLabels(existing: existingMetadata, incoming: sourceMetadata)
          switch alertPresenter.confirmNewerVersion(
            existingVersion: labels.existing,
            incomingVersion: labels.incoming
          ) {
          case .cancel:
            return true
          case .openExisting:
            return openExistingInstalledCopy(
              at: destinationURL,
              bundleIdentifier: expectedBundleIdentifier,
              trigger: trigger
            )
          case .replaceWithOlder:
            break
          }
        }

        runningPIDs = launcher.runningProcessIdentifiers(
          bundleIdentifier: expectedBundleIdentifier,
          at: destinationURL,
          excludingProcessIdentifier: currentProcessIdentifier
        )
        if !runningPIDs.isEmpty && !alertPresenter.confirmQuitRunningApplication() {
          return true
        }
      }

      let stagingURL = resolved.directoryURL.appending(
        path: ".\(destinationAppName).install-\(UUID().uuidString)",
        directoryHint: .isDirectory
      )
      defer {
        if fileSystem.itemExists(at: stagingURL) {
          try? fileSystem.removeItem(at: stagingURL)
        }
      }

      try fileSystem.copyBundle(from: bundleURL, to: stagingURL)
      try bundleValidator.validateStagedBundle(
        at: stagingURL,
        matchingSourceAt: bundleURL,
        expectedBundleIdentifier: expectedBundleIdentifier,
        fileSystem: fileSystem
      )

      if existingDestination {
        if runningPIDs.isEmpty {
          let newlyRunningPIDs = launcher.runningProcessIdentifiers(
            bundleIdentifier: expectedBundleIdentifier,
            at: destinationURL,
            excludingProcessIdentifier: currentProcessIdentifier
          )
          if !newlyRunningPIDs.isEmpty {
            guard alertPresenter.confirmQuitRunningApplication() else {
              return true
            }
            runningPIDs = newlyRunningPIDs
          }
        }
        // Only terminate after staging copy + validation succeeded, and abort before
        // touching destination if the existing instance refuses to quit.
        for pid in runningPIDs {
          try launcher.terminateProcess(processIdentifier: pid)
        }
        try fileSystem.replaceItem(at: destinationURL, withItemAt: stagingURL)
      } else {
        try fileSystem.moveItem(at: stagingURL, to: destinationURL)
      }
    } catch {
      alertPresenter.presentFailure(
        title: L10n.tr("PickVia could not be installed to Applications"),
        message: Self.failureMessage(
          guidance: L10n.tr("Move PickVia to Applications manually and open it from there."),
          error: error
        )
      )
      return false
    }

    do {
      try launcher.openInstalledApplication(at: destinationURL, createNewInstance: true)
    } catch {
      alertPresenter.presentFailure(
        title: L10n.tr("PickVia could not open the installed copy"),
        message: Self.failureMessage(
          guidance: L10n.tr("Open PickVia from Applications to continue."),
          error: error
        )
      )
      return false
    }

    ejectIfDiskImage(trigger)
    return true
  }

  private func openExistingInstalledCopy(
    at destinationURL: URL,
    bundleIdentifier: String,
    trigger: ApplicationInstallTrigger
  ) -> Bool {
    let alreadyRunning = !launcher.runningProcessIdentifiers(
      bundleIdentifier: bundleIdentifier,
      at: destinationURL,
      excludingProcessIdentifier: currentProcessIdentifier
    ).isEmpty
    do {
      try launcher.openInstalledApplication(
        at: destinationURL,
        createNewInstance: !alreadyRunning
      )
    } catch {
      alertPresenter.presentFailure(
        title: L10n.tr("PickVia could not open the installed copy"),
        message: Self.failureMessage(
          guidance: L10n.tr("Open PickVia from Applications to continue."),
          error: error
        )
      )
      return false
    }
    ejectIfDiskImage(trigger)
    return true
  }

  private func ejectIfDiskImage(_ trigger: ApplicationInstallTrigger) {
    if case .readOnlyDiskImage(let volumeURL) = trigger {
      volumeEjector.ejectVolumeAfterExit(
        at: volumeURL,
        waitingForProcessIdentifier: currentProcessIdentifier
      )
    }
  }

  private func resolveDestination() throws -> (directoryURL: URL, destinationURL: URL) {
    let systemDestination = systemApplicationsDirectory.appending(
      path: destinationAppName,
      directoryHint: .isDirectory
    )
    if canInstall(into: systemApplicationsDirectory, destination: systemDestination) {
      return (systemApplicationsDirectory, systemDestination)
    }

    if !fileSystem.itemExists(at: userApplicationsDirectory) {
      try fileSystem.createDirectory(at: userApplicationsDirectory)
    }
    let userDestination = userApplicationsDirectory.appending(
      path: destinationAppName,
      directoryHint: .isDirectory
    )
    guard canInstall(into: userApplicationsDirectory, destination: userDestination) else {
      throw ApplicationInstallerError.destinationNotWritable(userApplicationsDirectory.path)
    }
    return (userApplicationsDirectory, userDestination)
  }

  private func canInstall(into directoryURL: URL, destination destinationURL: URL) -> Bool {
    guard fileSystem.itemExists(at: directoryURL),
      fileSystem.isWritable(at: directoryURL)
    else {
      return false
    }
    if fileSystem.itemExists(at: destinationURL) {
      return fileSystem.isWritable(at: destinationURL)
    }
    return true
  }

  package static func isNewer(
    existing: ApplicationBundleMetadata,
    than incoming: ApplicationBundleMetadata
  ) -> Bool {
    if let existingShort = existing.shortVersion.flatMap(parseNumericVersion),
      let incomingShort = incoming.shortVersion.flatMap(parseNumericVersion)
    {
      let ordering = compareNumericVersions(existingShort, incomingShort)
      if ordering != .orderedSame {
        return ordering == .orderedDescending
      }
    }
    if let existingBuild = existing.buildVersion.flatMap(parseNumericVersion),
      let incomingBuild = incoming.buildVersion.flatMap(parseNumericVersion)
    {
      return compareNumericVersions(existingBuild, incomingBuild) == .orderedDescending
    }
    return false
  }

  private static func comparisonLabels(
    existing: ApplicationBundleMetadata,
    incoming: ApplicationBundleMetadata
  ) -> (existing: String, incoming: String) {
    if let existingShort = existing.shortVersion,
      let incomingShort = incoming.shortVersion
    {
      if existingShort != incomingShort {
        return (existingShort, incomingShort)
      }
      if let existingBuild = existing.buildVersion, let incomingBuild = incoming.buildVersion {
        return ("\(existingShort) (\(existingBuild))", "\(incomingShort) (\(incomingBuild))")
      }
      return (existingShort, incomingShort)
    }
    return (
      existing.shortVersion ?? existing.buildVersion ?? "?",
      incoming.shortVersion ?? incoming.buildVersion ?? "?"
    )
  }

  private static func parseNumericVersion(_ raw: String) -> [Int]? {
    let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
    guard !parts.isEmpty else { return nil }
    var numbers: [Int] = []
    numbers.reserveCapacity(parts.count)
    for part in parts {
      guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }),
        let value = Int(part)
      else {
        return nil
      }
      numbers.append(value)
    }
    return numbers
  }

  private static func compareNumericVersions(_ lhs: [Int], _ rhs: [Int]) -> ComparisonResult {
    let count = max(lhs.count, rhs.count)
    for index in 0..<count {
      let left = index < lhs.count ? lhs[index] : 0
      let right = index < rhs.count ? rhs[index] : 0
      if left < right { return .orderedAscending }
      if left > right { return .orderedDescending }
    }
    return .orderedSame
  }

  private static func failureMessage(guidance: String, error: any Error) -> String {
    let detail = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !detail.isEmpty else { return guidance }
    return "\(guidance)\n\n\(detail)"
  }

  private static func isAppTranslocationPath(_ url: URL) -> Bool {
    let standardizedPath = url.standardizedFileURL.path
    if standardizedPath.contains("/AppTranslocation/") {
      return true
    }
    return url.resolvingSymlinksInPath().standardizedFileURL.path.contains("/AppTranslocation/")
  }

  private static func isUnderVolumes(_ url: URL) -> Bool {
    let path = url.standardizedFileURL.path
    guard path.hasPrefix("/Volumes/") else { return false }
    let remainder = path.dropFirst("/Volumes/".count)
    return !remainder.isEmpty && remainder != "/"
  }

  private static func isSameOrDescendant(_ url: URL, of directory: URL) -> Bool {
    let urlPath = url.resolvingSymlinksInPath().standardizedFileURL.path
    let directoryPath = directory.resolvingSymlinksInPath().standardizedFileURL.path
    let prefix = directoryPath.hasSuffix("/") ? directoryPath : directoryPath + "/"
    return urlPath == directoryPath || urlPath.hasPrefix(prefix)
  }
}
