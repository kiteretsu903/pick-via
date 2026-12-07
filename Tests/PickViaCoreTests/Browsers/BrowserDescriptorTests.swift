import Testing

@testable import PickViaCore

struct BrowserDescriptorTests {
  @Test func builtInDescriptorsHaveUniqueBundleIDs() {
    let descriptors = BrowserDescriptor.supported
    #expect(!descriptors.isEmpty)
    #expect(Set(descriptors.map(\.bundleIdentifier)).count == descriptors.count)
  }

  @Test func workspaceOnlyFamiliesExposeOnlyOrdinaryNormalRoutes() throws {
    let workspaceIDs = [
      "com.apple.SafariTechnologyPreview",
      "com.operasoftware.Opera",
      "company.thebrowser.Browser",
      "com.kagi.kagimacOS",
    ]
    for id in workspaceIDs {
      let descriptor = try #require(BrowserDescriptor.descriptor(forBundleIdentifier: id))
      #expect(descriptor.launchStrategy == .workspace)
      #expect(descriptor.profileStrategy == .none)
      #expect(descriptor.privateStrategy == .unsupported)
      #expect(descriptor.supportsRoute(hasProfile: false, mode: .normal))
      #expect(!descriptor.supportsProfiles)
      #expect(!descriptor.supportsPrivateMode)
      #expect(!descriptor.supportsNewWindow(hasProfile: false, mode: .normal))
    }
  }

  @Test func safariSupportsAccessibilityProfilesWithoutFileBackedRootsOrPrivateMode() throws {
    let descriptor = try #require(BrowserDescriptor.descriptor(forBundleIdentifier: "com.apple.Safari"))
    #expect(descriptor.launchStrategy == .workspace)
    #expect(descriptor.profileStrategy == .safariAccessibility)
    #expect(descriptor.privateStrategy == .unsupported)
    #expect(descriptor.supportsRoute(hasProfile: false, mode: .normal))
    #expect(descriptor.supportsRoute(hasProfile: true, mode: .normal))
    #expect(descriptor.supportsProfiles)
    #expect(!descriptor.hasFileBackedProfiles)
    #expect(!descriptor.supportsPrivateMode)
    #expect(!descriptor.supportsRoute(hasProfile: true, mode: .private))
    #expect(!descriptor.supportsNewWindow(hasProfile: false, mode: .normal))
    #expect(!descriptor.supportsNewWindow(hasProfile: true, mode: .normal))
  }

  @Test func duckDuckGoSupportsExecutableNormalAndFirePrivateWithoutProfiles() {
    let descriptor = BrowserDescriptor.descriptor(
      forBundleIdentifier: DuckDuckGoBuildCompatibilityChecker.bundleIdentifier
    )
    #expect(descriptor?.family == .duckDuckGo)
    #expect(descriptor?.launchStrategy == .duckDuckGo)
    #expect(descriptor?.privateStrategy == .duckDuckGoFire)
    #expect(descriptor?.supportsRoute(hasProfile: false, mode: .normal) == true)
    #expect(descriptor?.supportsPrivateMode == true)
    #expect(descriptor?.supportsProfiles == false)
    #expect(descriptor?.hasFileBackedProfiles == false)
    #expect(descriptor?.supportsNewWindow(hasProfile: false, mode: .normal) == false)
  }

  @Test func chromiumDescriptorsConfigureMarkersArgumentsAndNamedPrivateSupport() {
    let chromium = BrowserDescriptor.supported.filter { $0.family == .chromium }
    #expect(!chromium.isEmpty)
    for descriptor in chromium {
      #expect(descriptor.requiredProfileMarker == "Local State")
      #expect(descriptor.profileRoot != nil)
      #expect(descriptor.executableRelativePath != nil)
      #expect(descriptor.supportsProfiles)
      #expect(descriptor.hasFileBackedProfiles)
      #expect(descriptor.supportsPrivateMode)
      #expect(descriptor.supportsNewWindow(hasProfile: true, mode: .normal))

      let expectedPrivateArg =
        descriptor.bundleIdentifier.hasPrefix("com.microsoft.edgemac") ? "--inprivate" : "--incognito"
      #expect(descriptor.privateStrategy == .argument(expectedPrivateArg))

      let expectsProfilePrivate =
        descriptor.bundleIdentifier == "com.google.Chrome"
        || descriptor.bundleIdentifier == "com.brave.Browser"
      #expect(descriptor.supportsRoute(hasProfile: true, mode: .private) == expectsProfilePrivate)
    }
  }

  @Test func firefoxAndZenDescriptorsConfigureMarkersArgumentsAndNamedPrivateSupport() {
    let firefox = BrowserDescriptor.supported.filter { $0.family == .firefox }
    #expect(firefox.count == 4)
    for descriptor in firefox {
      #expect(descriptor.requiredProfileMarker == "profiles.ini")
      #expect(descriptor.privateStrategy == .argument("-private-window"))
      #expect(descriptor.supportsProfiles)
      #expect(descriptor.hasFileBackedProfiles)
      #expect(descriptor.supportsPrivateMode)
      #expect(descriptor.supportsNewWindow(hasProfile: true, mode: .normal))

      let expectsProfilePrivate = BrowserDescriptor.firefoxNamedPrivateBundleIdentifiers.contains(
        descriptor.bundleIdentifier
      )
      #expect(descriptor.supportsRoute(hasProfile: true, mode: .private) == expectsProfilePrivate)
    }
  }

  @Test func routeCapabilityPolicyAnswersEveryExactProfileAndModeCombination() {
    let ordinary = BrowserRouteCapabilityPolicy(
      normal: .workspace,
      browserPrivate: true,
      profile: true,
      profilePrivate: false
    )
    #expect(ordinary.supportsRoute(hasProfile: false, mode: .normal))
    #expect(ordinary.supportsRoute(hasProfile: false, mode: .private))
    #expect(ordinary.supportsRoute(hasProfile: true, mode: .normal))
    #expect(!ordinary.supportsRoute(hasProfile: true, mode: .private))

    let profilePrivateOnly = BrowserRouteCapabilityPolicy(
      normal: .unsupported,
      browserPrivate: false,
      profile: false,
      profilePrivate: true
    )
    #expect(!profilePrivateOnly.supportsRoute(hasProfile: false, mode: .normal))
    #expect(!profilePrivateOnly.supportsRoute(hasProfile: false, mode: .private))
    #expect(!profilePrivateOnly.supportsRoute(hasProfile: true, mode: .normal))
    #expect(profilePrivateOnly.supportsRoute(hasProfile: true, mode: .private))
  }
}
