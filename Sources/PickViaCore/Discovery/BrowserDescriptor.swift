import Foundation

public enum BrowserProfileStrategy: Equatable, Sendable {
  case none
  case chromium(root: String)
  case firefox(root: String)

  var requiredProfileMarker: String? {
    switch self {
    case .none:
      nil
    case .chromium:
      "Local State"
    case .firefox:
      "profiles.ini"
    }
  }
}

public enum BrowserLaunchStrategy: Equatable, Sendable {
  case workspace
  case chromium(executableRelativePath: String, profileArgument: String)
  case firefox(executableRelativePath: String)
  case duckDuckGo
}

public enum BrowserPrivateStrategy: Equatable, Sendable {
  case unsupported
  case argument(String)
  case duckDuckGoFire
}

public enum BrowserNormalStrategy: Equatable, Sendable {
  case unsupported
  case workspace
  case executable
}

public struct BrowserRouteCapabilityPolicy: Equatable, Sendable {
  public let normal: BrowserNormalStrategy
  public let browserPrivate: Bool
  public let profile: Bool
  public let profilePrivate: Bool

  public init(
    normal: BrowserNormalStrategy,
    browserPrivate: Bool,
    profile: Bool,
    profilePrivate: Bool
  ) {
    self.normal = normal
    self.browserPrivate = browserPrivate
    self.profile = profile
    self.profilePrivate = profilePrivate
  }

  public func supportsRoute(
    hasProfile: Bool,
    mode: BrowserMode
  ) -> Bool {
    switch (hasProfile, mode) {
    case (false, .normal):
      normal != .unsupported
    case (false, .private):
      browserPrivate
    case (true, .normal):
      profile
    case (true, .private):
      profilePrivate
    }
  }
}

public enum BrowserPrivateCapabilityResolver {
  public static func isAvailable(
    descriptor: BrowserDescriptor,
    applicationID: RoutedApplication.ID,
    targets: [RouteTarget]
  ) -> Bool {
    guard
      descriptor.bundleIdentifier == applicationID,
      descriptor.supportsRoute(hasProfile: false, mode: .private)
    else { return false }
    guard case .duckDuckGoFire = descriptor.privateStrategy else { return true }
    let canonicalID = BrowserCatalog.targetID(
      bundleIdentifier: applicationID,
      profileIdentifier: nil,
      mode: .private
    )
    return targets.contains { target in
      target.id == canonicalID && target.availability == .available
    }
  }
}

public struct BrowserDescriptor: Equatable, Sendable {
  public let bundleIdentifier: String
  public let family: BrowserFamily
  public let displayName: String
  public let profileStrategy: BrowserProfileStrategy
  public let launchStrategy: BrowserLaunchStrategy
  public let privateStrategy: BrowserPrivateStrategy
  public let routeCapabilityPolicy: BrowserRouteCapabilityPolicy

  public init(
    bundleIdentifier: String,
    family: BrowserFamily,
    displayName: String,
    profileStrategy: BrowserProfileStrategy,
    launchStrategy: BrowserLaunchStrategy,
    privateStrategy: BrowserPrivateStrategy,
    routeCapabilityPolicy: BrowserRouteCapabilityPolicy
  ) {
    self.bundleIdentifier = bundleIdentifier
    self.family = family
    self.displayName = displayName
    self.profileStrategy = profileStrategy
    self.launchStrategy = launchStrategy
    self.privateStrategy = privateStrategy
    self.routeCapabilityPolicy = routeCapabilityPolicy
  }

  public var profileRoot: String? {
    switch profileStrategy {
    case .none:
      nil
    case .chromium(let root), .firefox(let root):
      root
    }
  }

  public var requiredProfileMarker: String? {
    profileStrategy.requiredProfileMarker
  }

  public var executableRelativePath: String? {
    switch launchStrategy {
    case .workspace, .duckDuckGo:
      nil
    case .chromium(let executableRelativePath, _), .firefox(let executableRelativePath):
      executableRelativePath
    }
  }

  public var supportsProfiles: Bool {
    supportsRoute(hasProfile: true, mode: .normal)
      || supportsRoute(hasProfile: true, mode: .private)
  }

  public var supportsPrivateMode: Bool {
    supportsRoute(hasProfile: false, mode: .private)
  }

  public var hasFileBackedProfiles: Bool {
    guard supportsProfiles else { return false }
    switch profileStrategy {
    case .chromium, .firefox: return true
    case .none: return false
    }
  }

  public func supportsRoute(hasProfile: Bool, mode: BrowserMode) -> Bool {
    routeCapabilityPolicy.supportsRoute(hasProfile: hasProfile, mode: mode)
  }

  public var hasCompatibleStrategies: Bool {
    let profiles: Bool
    switch (profileStrategy, launchStrategy) {
    case (.none, _), (.chromium, .chromium), (.firefox, .firefox): profiles = true
    default: profiles = false
    }
    let privateMode: Bool
    switch privateStrategy {
    case .unsupported: privateMode = true
    case .argument:
      switch launchStrategy {
      case .chromium, .firefox: privateMode = true
      case .workspace, .duckDuckGo: privateMode = false
      }
    case .duckDuckGoFire: privateMode = launchStrategy == .duckDuckGo
    }
    let profilePolicy = !(routeCapabilityPolicy.profile || routeCapabilityPolicy.profilePrivate)
      || (profileStrategy != .none && profiles)
    let privatePolicy = !(routeCapabilityPolicy.browserPrivate || routeCapabilityPolicy.profilePrivate)
      || privateStrategy != .unsupported
    let normalPolicy = routeCapabilityPolicy.normal != .executable || launchStrategy != .workspace
    return profiles && privateMode && profilePolicy && privatePolicy && normalPolicy
  }

  public func supportsNewWindow(hasProfile: Bool, mode: BrowserMode) -> Bool {
    guard supportsRoute(hasProfile: hasProfile, mode: mode) else { return false }
    switch launchStrategy {
    case .chromium, .firefox: return true
    case .workspace, .duckDuckGo: return false
    }
  }

  public static let supported: [BrowserDescriptor] = [
    BrowserDescriptor(
      bundleIdentifier: "com.apple.Safari",
      family: .safari,
      displayName: "Safari",
      profileStrategy: .none,
      launchStrategy: .workspace,
      privateStrategy: .unsupported,
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .workspace,
        browserPrivate: false,
        profile: false,
        profilePrivate: false
      )
    ),
    BrowserDescriptor(
      bundleIdentifier: "com.apple.SafariTechnologyPreview",
      family: .safari,
      displayName: "Safari Technology Preview",
      profileStrategy: .none,
      launchStrategy: .workspace,
      privateStrategy: .unsupported,
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .workspace,
        browserPrivate: false,
        profile: false,
        profilePrivate: false
      )
    ),
    BrowserDescriptor(
      bundleIdentifier: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier,
      family: .duckDuckGo,
      displayName: "DuckDuckGo",
      profileStrategy: .none,
      launchStrategy: .duckDuckGo,
      privateStrategy: .duckDuckGoFire,
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .executable,
        browserPrivate: true,
        profile: false,
        profilePrivate: false
      )
    ),
    chromium(
      bundleIdentifier: "com.google.Chrome",
      displayName: "Google Chrome",
      profileRoot: "Library/Application Support/Google/Chrome",
      executableRelativePath: "Contents/MacOS/Google Chrome",
      profilePrivate: true
    ),
    chromium(
      bundleIdentifier: "com.google.Chrome.beta",
      displayName: "Google Chrome Beta",
      profileRoot: "Library/Application Support/Google/Chrome Beta",
      executableRelativePath: "Contents/MacOS/Google Chrome Beta"
    ),
    chromium(
      bundleIdentifier: "com.google.Chrome.dev",
      displayName: "Google Chrome Dev",
      profileRoot: "Library/Application Support/Google/Chrome Dev",
      executableRelativePath: "Contents/MacOS/Google Chrome Dev"
    ),
    chromium(
      bundleIdentifier: "com.google.Chrome.canary",
      displayName: "Google Chrome Canary",
      profileRoot: "Library/Application Support/Google/Chrome Canary",
      executableRelativePath: "Contents/MacOS/Google Chrome Canary"
    ),
    chromium(
      bundleIdentifier: "org.chromium.Chromium",
      displayName: "Chromium",
      profileRoot: "Library/Application Support/Chromium",
      executableRelativePath: "Contents/MacOS/Chromium"
    ),
    chromium(
      bundleIdentifier: "net.imput.helium",
      displayName: "Helium",
      profileRoot: "Library/Application Support/net.imput.helium",
      executableRelativePath: "Contents/MacOS/Helium"
    ),
    chromium(
      bundleIdentifier: "com.microsoft.edgemac",
      displayName: "Microsoft Edge",
      profileRoot: "Library/Application Support/Microsoft Edge",
      executableRelativePath: "Contents/MacOS/Microsoft Edge",
      privateArgument: "--inprivate"
    ),
    chromium(
      bundleIdentifier: "com.microsoft.edgemac.Beta",
      displayName: "Microsoft Edge Beta",
      profileRoot: "Library/Application Support/Microsoft Edge Beta",
      executableRelativePath: "Contents/MacOS/Microsoft Edge Beta",
      privateArgument: "--inprivate"
    ),
    chromium(
      bundleIdentifier: "com.microsoft.edgemac.Dev",
      displayName: "Microsoft Edge Dev",
      profileRoot: "Library/Application Support/Microsoft Edge Dev",
      executableRelativePath: "Contents/MacOS/Microsoft Edge Dev",
      privateArgument: "--inprivate"
    ),
    chromium(
      bundleIdentifier: "com.microsoft.edgemac.Canary",
      displayName: "Microsoft Edge Canary",
      profileRoot: "Library/Application Support/Microsoft Edge Canary",
      executableRelativePath: "Contents/MacOS/Microsoft Edge Canary",
      privateArgument: "--inprivate"
    ),
    chromium(
      bundleIdentifier: "com.brave.Browser",
      displayName: "Brave Browser",
      profileRoot: "Library/Application Support/BraveSoftware/Brave-Browser",
      executableRelativePath: "Contents/MacOS/Brave Browser",
      profilePrivate: true
    ),
    chromium(
      bundleIdentifier: "com.brave.Browser.beta",
      displayName: "Brave Beta",
      profileRoot: "Library/Application Support/BraveSoftware/Brave-Browser-Beta",
      executableRelativePath: "Contents/MacOS/Brave Browser Beta"
    ),
    chromium(
      bundleIdentifier: "com.brave.Browser.nightly",
      displayName: "Brave Nightly",
      profileRoot: "Library/Application Support/BraveSoftware/Brave-Browser-Nightly",
      executableRelativePath: "Contents/MacOS/Brave Browser Nightly"
    ),
    chromium(
      bundleIdentifier: "com.brave.Browser.origin",
      displayName: "Brave Origin",
      profileRoot: "Library/Application Support/BraveSoftware/Brave-Origin",
      executableRelativePath: "Contents/MacOS/Brave Origin"
    ),
    chromium(
      bundleIdentifier: "com.brave.Browser.origin.beta",
      displayName: "Brave Origin Beta",
      profileRoot: "Library/Application Support/BraveSoftware/Brave-Origin-Beta",
      executableRelativePath: "Contents/MacOS/Brave Origin Beta"
    ),
    chromium(
      bundleIdentifier: "com.brave.Browser.origin.nightly",
      displayName: "Brave Origin Nightly",
      profileRoot: "Library/Application Support/BraveSoftware/Brave-Origin-Nightly",
      executableRelativePath: "Contents/MacOS/Brave Origin Nightly"
    ),
    chromium(
      bundleIdentifier: "ai.perplexity.comet",
      displayName: "Comet",
      profileRoot: "Library/Application Support/Comet",
      executableRelativePath: "Contents/MacOS/Comet"
    ),
    chromium(
      bundleIdentifier: "com.vivaldi.Vivaldi",
      displayName: "Vivaldi",
      profileRoot: "Library/Application Support/Vivaldi",
      executableRelativePath: "Contents/MacOS/Vivaldi"
    ),
    chromium(
      bundleIdentifier: "com.vivaldi.Vivaldi.snapshot",
      displayName: "Vivaldi Snapshot",
      profileRoot: "Library/Application Support/Vivaldi Snapshot",
      executableRelativePath: "Contents/MacOS/Vivaldi Snapshot"
    ),
    firefox(
      bundleIdentifier: "org.mozilla.firefox",
      displayName: "Firefox"
    ),
    firefox(
      bundleIdentifier: "org.mozilla.firefoxdeveloperedition",
      displayName: "Firefox Developer Edition"
    ),
    firefox(
      bundleIdentifier: "org.mozilla.nightly",
      displayName: "Firefox Nightly"
    ),
    firefox(
      bundleIdentifier: "app.zen-browser.zen",
      displayName: "Zen Browser",
      profileRoot: "Library/Application Support/zen",
      executableRelativePath: "Contents/MacOS/zen"
    ),
    BrowserDescriptor(
      bundleIdentifier: "com.operasoftware.Opera",
      family: .opera,
      displayName: "Opera",
      profileStrategy: .none,
      launchStrategy: .workspace,
      privateStrategy: .unsupported,
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .workspace,
        browserPrivate: false,
        profile: false,
        profilePrivate: false
      )
    ),
    BrowserDescriptor(
      bundleIdentifier: "company.thebrowser.Browser",
      family: .arc,
      displayName: "Arc",
      profileStrategy: .none,
      launchStrategy: .workspace,
      privateStrategy: .unsupported,
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .workspace,
        browserPrivate: false,
        profile: false,
        profilePrivate: false
      )
    ),
    BrowserDescriptor(
      bundleIdentifier: "com.kagi.kagimacOS",
      family: .orion,
      displayName: "Orion",
      profileStrategy: .none,
      launchStrategy: .workspace,
      privateStrategy: .unsupported,
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .workspace,
        browserPrivate: false,
        profile: false,
        profilePrivate: false
      )
    ),
  ]

  public static func family(forBundleIdentifier bundleIdentifier: String) -> BrowserFamily? {
    descriptor(forBundleIdentifier: bundleIdentifier)?.family
  }

  public static func descriptor(forBundleIdentifier bundleIdentifier: String) -> BrowserDescriptor?
  {
    supported.first { $0.bundleIdentifier == bundleIdentifier }
  }

  private static func chromium(
    bundleIdentifier: String,
    displayName: String,
    profileRoot: String,
    executableRelativePath: String,
    privateArgument: String = "--incognito",
    profilePrivate: Bool = false
  ) -> BrowserDescriptor {
    BrowserDescriptor(
      bundleIdentifier: bundleIdentifier,
      family: .chromium,
      displayName: displayName,
      profileStrategy: .chromium(root: profileRoot),
      launchStrategy: .chromium(
        executableRelativePath: executableRelativePath,
        profileArgument: "--profile-directory="
      ),
      privateStrategy: .argument(privateArgument),
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .workspace,
        browserPrivate: true,
        profile: true,
        profilePrivate: profilePrivate
      )
    )
  }

  static let firefoxNamedPrivateBundleIdentifiers: Set<String> = [
    "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition",
  ]

  private static func firefox(
    bundleIdentifier: String,
    displayName: String,
    profileRoot: String = "Library/Application Support/Firefox",
    executableRelativePath: String = "Contents/MacOS/firefox"
  ) -> BrowserDescriptor {
    BrowserDescriptor(
      bundleIdentifier: bundleIdentifier,
      family: .firefox,
      displayName: displayName,
      profileStrategy: .firefox(root: profileRoot),
      launchStrategy: .firefox(executableRelativePath: executableRelativePath),
      privateStrategy: .argument("-private-window"),
      routeCapabilityPolicy: BrowserRouteCapabilityPolicy(
        normal: .executable,
        browserPrivate: true,
        profile: true,
        profilePrivate: firefoxNamedPrivateBundleIdentifiers.contains(bundleIdentifier)
      )
    )
  }
}
