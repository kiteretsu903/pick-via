#if PICKVIA_E2E_AUTOMATION
  import Darwin
  import Foundation
  import Testing
  @testable import PickViaCore

  struct E2EFirefoxProfileReceiverTests {
    @Test func movingTheLockedFileDoesNotBindAReplacementProfile() async throws {
      let manager = FileManager.default
      let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        .appending(path: "pickvia-firefox-lock-\(UUID().uuidString)")
      let profile = root.appending(path: "Profile")
      let ready = root.appending(path: "ready")
      let file = profile.appending(path: ".parentlock")
      try manager.createDirectory(at: profile, withIntermediateDirectories: true)
      defer { try? manager.removeItem(at: root) }

      let input = Pipe()
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
      process.arguments = ["-c", """
        import fcntl, os, pathlib, sys
        with open(sys.argv[1], 'wb') as lock:
            os.fchmod(lock.fileno(), 0o600)
            fcntl.lockf(lock, fcntl.LOCK_EX)
            pathlib.Path(sys.argv[2]).touch()
            sys.stdin.buffer.read()
        """, file.path, ready.path]
      process.standardInput = input
      try process.run()
      defer {
        input.fileHandleForWriting.closeFile()
        process.waitUntilExit()
      }

      let deadline = ContinuousClock.now + .seconds(5)
      while process.isRunning, ContinuousClock.now < deadline, !manager.fileExists(atPath: ready.path) {
        try await Task.sleep(for: .milliseconds(20))
      }
      try #require(manager.fileExists(atPath: ready.path))
      var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
      try #require(proc_pidpath(process.processIdentifier, &path, UInt32(path.count)) > 0)
      let executablePath = path.withUnsafeBufferPointer { $0.baseAddress.flatMap { String(validatingCString: $0) } }
      let executable = URL(fileURLWithPath: try #require(executablePath))
      let expected = try directoryEntry(profile)
      let verified = try #require(E2EFirefoxProfileReceiver.capture(profile: expected, executable: executable))
      #expect(verified.pid == process.processIdentifier)
      #expect(E2EFirefoxProfileReceiver.capture(profile: expected, executable: URL(fileURLWithPath: "/bin/sleep")) == nil)

      let moved = root.appending(path: "Moved Profile")
      try manager.moveItem(at: profile, to: moved)
      try manager.createDirectory(at: profile, withIntermediateDirectories: false)
      try manager.moveItem(at: moved.appending(path: ".parentlock"), to: file)
      let replacement = try directoryEntry(profile)
      #expect(replacement.inode != expected.inode)
      #expect(E2EFirefoxProfileReceiver.capture(profile: replacement, executable: executable) == verified)
      #expect(E2EFirefoxProfileReceiver.capture(profile: expected, executable: executable) == nil)
    }

    private func directoryEntry(_ directory: URL) throws -> BrowserProfileLaunchValidation.Entry {
      var info = stat()
      try #require(directory.path.withCString { lstat($0, &info) } == 0)
      return BrowserProfileLaunchValidation.Entry(url: directory, kind: .directory,
        device: UInt64(bitPattern: Int64(info.st_dev)), inode: info.st_ino, owner: info.st_uid,
        mode: UInt16(info.st_mode & 0o7777), size: 0,
        modificationSeconds: 0, modificationNanoseconds: 0, changeSeconds: 0, changeNanoseconds: 0)
    }
  }
#endif
