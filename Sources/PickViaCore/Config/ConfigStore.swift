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
  @discardableResult func save(_ config: PickViaConfig) throws -> PickViaConfig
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
  }

  @discardableResult
  public func save(_ config: PickViaConfig) throws -> PickViaConfig {
    let config = try Self.persistable(config, browserDescriptors: browserDescriptors)
    try fileSystem.createDirectory(at: directory)
    let temporary = directory.appending(path: "PickViaConfig.json.tmp")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(config)
    try fileSystem.writeAtomically(data, to: temporary)

    if fileSystem.fileExists(at: fileURL) {
      try fileSystem.replaceItem(at: fileURL, with: temporary)
    } else {
      try fileSystem.moveItem(at: temporary, to: fileURL)
    }
    return config
  }

  static func persistable(_ config: PickViaConfig, browserDescriptors: [BrowserDescriptor] = BrowserDescriptor.supported
  ) throws -> PickViaConfig {
    let config = try config.validatedAndMigrated(descriptors: browserDescriptors)
    let applicationsByID = Dictionary(uniqueKeysWithValues: config.applications.map { ($0.id, $0) })
    let descriptorsByBundle = Dictionary(browserDescriptors.map { ($0.bundleIdentifier, $0) },
      uniquingKeysWith: { first, _ in first })
    guard
      config.targets.allSatisfy({ target in
        guard
          let application = applicationsByID[target.applicationID],
          let descriptor = descriptorsByBundle[application.bundleIdentifier],
          case .firefox = descriptor.profileStrategy,
          target.browserOptions != nil
        else { return true }
        return FirefoxPersistencePolicy.isPersistenceSafe(target)
      })
    else {
      throw ConfigDocumentError.invalidTarget
    }
    return config
  }
}
