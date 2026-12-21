import Darwin
import Foundation

public protocol FileSystem: Sendable {
  func createDirectory(at url: URL) throws
  func fileExists(at url: URL) -> Bool
  func read(from url: URL) throws -> Data
  func writeAtomically(_ data: Data, to url: URL) throws
  func moveItem(at source: URL, to destination: URL) throws
  func replaceItem(at destination: URL, with source: URL) throws
}

public struct FoundationFileSystem: FileSystem, Sendable {
  public init() {}

  public func createDirectory(at url: URL) throws {
    try FileManager.default.createDirectory(
      at: url,
      withIntermediateDirectories: true
    )
  }

  public func fileExists(at url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
  }

  public func read(from url: URL) throws -> Data {
    try Data(contentsOf: url)
  }

  public func writeAtomically(_ data: Data, to url: URL) throws {
    try data.write(to: url, options: .atomic)
  }

  public func moveItem(at source: URL, to destination: URL) throws {
    try FileManager.default.moveItem(at: source, to: destination)
  }

  public func replaceItem(at destination: URL, with source: URL) throws {
    _ = try FileManager.default.replaceItemAt(destination, withItemAt: source)
  }
}

public protocol ConfigStoring: Sendable {
  func load() throws -> PickViaConfig
  func loadOutcome() -> ConfigLoadOutcome
  func save(_ config: PickViaConfig) throws
  func update<Result>(
    fallback: PickViaConfig,
    _ transform: (PickViaConfig) throws -> (config: PickViaConfig, shouldSave: Bool, result: Result)
  ) throws -> Result
}

public enum ConfigLoadFailure: Error, Equatable, Sendable {
  case directoryUnavailable
  case readFailed
  case recoveryFailed
}

public enum ConfigLoadOutcome: Equatable, Sendable {
  case missing(PickViaConfig)
  case loaded(PickViaConfig)
  case recoveredCorruption(PickViaConfig)
  case failure(ConfigLoadFailure)

  public var config: PickViaConfig? {
    switch self {
    case .missing(let config), .loaded(let config), .recoveredCorruption(let config): config
    case .failure: nil
    }
  }
}

public enum FirefoxPersistencePolicy {
  public static func hasValidProfileIdentity(_ target: RouteTarget) -> Bool {
    if let identity = target.profileIdentity {
      return FirefoxProfileIdentity.isOpaqueIdentifier(identity)
    }
    return target.profileIdentifier == nil && target.profileDisplayName == nil
      && target.profileLaunchPath == nil
  }

  public static func isPersistenceSafe(_ target: RouteTarget) -> Bool {
    guard hasValidProfileIdentity(target) else { return false }
    if target.origin == .detected {
      return target.id == BrowserCatalog.targetID(
        bundleIdentifier: target.applicationID,
        profileIdentifier: target.profileIdentity,
        mode: target.mode
      )
    }
    return true
  }
}

extension ConfigStoring {
  public func loadOutcome() -> ConfigLoadOutcome {
    do {
      return .loaded(try load())
    } catch {
      return .failure(.readFailed)
    }
  }

  public func update<Result>(
    fallback: PickViaConfig,
    _ transform: (PickViaConfig) throws -> (config: PickViaConfig, shouldSave: Bool, result: Result)
  ) throws -> Result {
    let outcome = try transform(fallback)
    if outcome.shouldSave {
      try save(outcome.config)
    }
    return outcome.result
  }
}

public struct JSONConfigStore: ConfigStoring, Sendable {
  public let directory: URL
  private let now: @Sendable () -> Date
  private let fileSystem: any FileSystem
  private let browserDescriptors: [BrowserDescriptor]

  public init(
    directory: URL,
    now: @escaping @Sendable () -> Date = Date.init,
    fileSystem: any FileSystem = FoundationFileSystem()
  ) {
    self.init(
      directory: directory,
      now: now,
      fileSystem: fileSystem,
      browserDescriptors: BrowserDescriptor.supported
    )
  }

  init(
    directory: URL,
    now: @escaping @Sendable () -> Date = Date.init,
    fileSystem: any FileSystem = FoundationFileSystem(),
    browserDescriptors: [BrowserDescriptor]
  ) {
    self.directory = directory
    self.now = now
    self.fileSystem = fileSystem
    self.browserDescriptors = browserDescriptors
  }

  private var fileURL: URL {
    directory.appending(path: "PickViaConfig.json")
  }

  private var lockFileURL: URL {
    directory.appending(path: "PickViaConfig.json.lock")
  }

  public func load() throws -> PickViaConfig {
    switch loadOutcome() {
    case .missing(let config), .loaded(let config), .recoveredCorruption(let config):
      return config
    case .failure(let failure):
      throw failure
    }
  }

  public func loadOutcome() -> ConfigLoadOutcome {
    do {
      try fileSystem.createDirectory(at: directory)
    } catch {
      return .failure(.directoryUnavailable)
    }
    guard fileSystem.fileExists(at: fileURL) else {
      return .missing(.initial)
    }

    let data: Data
    do {
      data = try fileSystem.read(from: fileURL)
    } catch {
      return .failure(.readFailed)
    }

    do {
      let decoded = try JSONDecoder().decode(PickViaConfig.self, from: data)
      return .loaded(try decoded.validatedAndMigrated(descriptors: browserDescriptors))
    } catch {
      guard fileSystem is FoundationFileSystem else {
        return quarantineCorruptConfig()
      }
      do {
        return try withExclusiveFileLock {
          guard fileSystem.fileExists(at: fileURL) else {
            return .missing(.initial)
          }
          let lockedData: Data
          do {
            lockedData = try fileSystem.read(from: fileURL)
          } catch {
            return .failure(.readFailed)
          }
          do {
            let lockedDecoded = try JSONDecoder().decode(PickViaConfig.self, from: lockedData)
            return .loaded(try lockedDecoded.validatedAndMigrated(descriptors: browserDescriptors))
          } catch {
            return quarantineCorruptConfig()
          }
        }
      } catch {
        return .failure(.recoveryFailed)
      }
    }
  }

  public func save(_ config: PickViaConfig) throws {
    try withExclusiveFileLock {
      try saveUnlocked(config)
    }
  }

  public func update<Result>(
    fallback: PickViaConfig,
    _ transform: (PickViaConfig) throws -> (config: PickViaConfig, shouldSave: Bool, result: Result)
  ) throws -> Result {
    try withExclusiveFileLock {
      let base: PickViaConfig
      if fileSystem.fileExists(at: fileURL) {
        do {
          let data = try fileSystem.read(from: fileURL)
          let decoded = try JSONDecoder().decode(PickViaConfig.self, from: data)
          base = try decoded.validatedAndMigrated(descriptors: browserDescriptors)
        } catch {
          throw ConfigLoadFailure.readFailed
        }
      } else {
        base = fallback
      }
      let outcome = try transform(base)
      if outcome.shouldSave {
        try saveUnlocked(outcome.config)
      }
      return outcome.result
    }
  }

  private func quarantineCorruptConfig() -> ConfigLoadOutcome {
    let quarantine = directory.appending(
      path: "PickViaConfig.json.corrupt-\(Int(now().timeIntervalSince1970))"
    )
    do {
      try fileSystem.moveItem(at: fileURL, to: quarantine)
      return .recoveredCorruption(.initial)
    } catch {
      return .failure(.recoveryFailed)
    }
  }

  private func withExclusiveFileLock<T>(_ body: () throws -> T) throws -> T {
    try ExclusiveFileLock.withLock(
      at: lockFileURL,
      directory: directory,
      fileSystem: fileSystem,
      onLockFailure: { ConfigLoadFailure.readFailed },
      body
    )
  }

  private func saveUnlocked(_ config: PickViaConfig) throws {
    try fileSystem.createDirectory(at: directory)
    let temporary = directory.appending(path: "PickViaConfig.json.tmp-\(UUID().uuidString)")
    var completed = false
    defer {
      if !completed && fileSystem is FoundationFileSystem {
        try? FileManager.default.removeItem(at: temporary)
      }
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(config)
    try fileSystem.writeAtomically(data, to: temporary)

    if fileSystem.fileExists(at: fileURL) {
      try fileSystem.replaceItem(at: fileURL, with: temporary)
    } else {
      try fileSystem.moveItem(at: temporary, to: fileURL)
    }
    completed = true
  }
}

enum ExclusiveFileLock {
  static func withLock<T>(
    at lockFileURL: URL,
    directory: URL,
    fileSystem: any FileSystem,
    onLockFailure: () -> any Error,
    _ body: () throws -> T
  ) throws -> T {
    guard fileSystem is FoundationFileSystem else {
      return try body()
    }
    try fileSystem.createDirectory(at: directory)
    var fd: Int32 = -1
    while true {
      fd = Darwin.open(
        lockFileURL.path,
        O_CREAT | O_RDWR | O_CLOEXEC | O_EXLOCK,
        mode_t(0o600)
      )
      if fd != -1 { break }
      if errno == EINTR { continue }
      throw onLockFailure()
    }
    defer {
      Darwin.close(fd)
    }
    return try body()
  }
}
