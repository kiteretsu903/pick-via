#if PICKVIA_E2E_AUTOMATION
  import Foundation
  import PickViaCore

  package struct E2EPrivateBrowserProcessGuard: ProcessRunning {
    private let unexpectedLaunch: URL

    package init(control: E2EControl) {
      let directory = control.applicationSupportDirectory
      unexpectedLaunch = directory.appending(path: "private-policy-unexpected-process")
      // A runner must be armed before the driver sends any input, even on a stale build.
      try? Data(control.sessionNonce.utf8).write(
        to: directory.appending(path: "private-policy-ready"), options: .withoutOverwriting)
    }

    package func run(executable: URL, arguments: [String]) throws -> Int32 {
      try Data().write(to: unexpectedLaunch, options: .withoutOverwriting)
      throw LaunchFailure(message: "An isolated private browsing test prevented an unexpected browser launch.")
    }
  }
#endif
