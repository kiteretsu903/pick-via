import Testing

@testable import PickViaCore

struct BrowserDescriptorTests {
  @Test func newWindowAndFolderControlsFollowBrowserCapabilities() throws {
    for browser in workspaceOnlyBrowsers {
      let descriptor = try #require(BrowserDescriptor.descriptor(forBundleIdentifier: browser.bundleIdentifier))
      #expect(!descriptor.supportsProfiles)
      #expect(!descriptor.supportsPrivateMode)
      #expect(!descriptor.supportsNewWindow(hasProfile: false, mode: .normal))
    }
    let safari = try #require(BrowserDescriptor.descriptor(forBundleIdentifier: "com.apple.Safari"))
    #expect(safari.supportsProfiles)
    #expect(!safari.hasFileBackedProfiles)
    #expect(!safari.supportsRoute(hasProfile: true, mode: .private))
    #expect(!safari.supportsNewWindow(hasProfile: true, mode: .normal))

    let duckDuckGo = try #require(BrowserDescriptor.descriptor(forBundleIdentifier: "com.duckduckgo.macos.browser"))
    #expect(!duckDuckGo.supportsProfiles)
    #expect(!duckDuckGo.supportsNewWindow(hasProfile: false, mode: .normal))

    for edition in profileEditionExpectations {
      let descriptor = try #require(BrowserDescriptor.descriptor(forBundleIdentifier: edition.bundleIdentifier))
      #expect(descriptor.hasFileBackedProfiles)
      #expect(descriptor.supportsNewWindow(hasProfile: true, mode: .normal))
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
