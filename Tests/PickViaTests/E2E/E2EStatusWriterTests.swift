#if PICKVIA_E2E_AUTOMATION
  import Darwin
  import Foundation
  import XCTest

  @testable import PickViaRuntime

  final class E2EStatusWriterTests: XCTestCase {
    func testWriterEmitsExactlySortedSessionAndClosedOutcome() throws {
      try withTemporaryRoot { root in
        let fifo = root.appending(path: "status.fifo")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        let reader = try openFIFOReader(fifo)

        XCTAssertTrue(
          E2EStatusWriter().write(
            .selected,
            sessionNonce: "session_0123456789",
            to: fifo
          )
        )

        let line = try XCTUnwrap(reader.readToEnd())
        XCTAssertEqual(
          String(decoding: line, as: UTF8.self),
          #"{"outcome":"selected","session":"session_0123456789"}"# + "\n"
        )
      }
    }

    func testWriterRejectsRegularFileSymlinksAndMissingPath() throws {
      try withTemporaryRoot { root in
        let regular = root.appending(path: "regular")
        XCTAssertTrue(FileManager.default.createFile(atPath: regular.path, contents: Data()))
        let fifo = root.appending(path: "status.fifo")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        let fifoSymlink = root.appending(path: "fifo-symlink")
        try FileManager.default.createSymbolicLink(at: fifoSymlink, withDestinationURL: fifo)

        let reader = try openFIFOReader(fifo)
        defer { try? reader.close() }
        let writer = E2EStatusWriter()
        for invalid in [
          regular,
          fifoSymlink,
          root.appending(path: "missing"),
        ] {
          XCTAssertFalse(
            writer.write(.selected, sessionNonce: "session_0123456789", to: invalid),
            "unexpectedly wrote to \(invalid.path)"
          )
        }
      }
    }

    func testWriterRejectsFIFOOwnedByAnotherUID() throws {
      try withTemporaryRoot { root in
        let fifo = root.appending(path: "status.fifo")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        let reader = try openFIFOReader(fifo)
        withExtendedLifetime(reader) {
          XCTAssertFalse(
            E2EStatusWriter(currentUID: getuid() &+ 1).write(
              .selected,
              sessionNonce: "session_0123456789",
              to: fifo
            )
          )
        }
      }
    }

    func testMissingReaderFailsImmediatelyWithoutOpeningOrHanging() throws {
      try withTemporaryRoot { root in
        let fifo = root.appending(path: "unread.fifo")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)

        let start = ContinuousClock.now
        XCTAssertFalse(
          E2EStatusWriter().write(
            .selected,
            sessionNonce: "session_0123456789",
            to: fifo
          )
        )
        XCTAssertLessThan(start.duration(to: .now), .milliseconds(250))
      }
    }

    func testWriterRejectsArbitraryOrMalformedSessionText() throws {
      let invalidSessions = [
        "https://example.test/private",
        "target||id||is||not||a||session",
        "session_01234567\nsecret",
        String(repeating: "a", count: 65),
        "too_short",
      ]

      try withTemporaryRoot { root in
        let fifo = root.appending(path: "status.fifo")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        let reader = try openFIFOReader(fifo)
        withExtendedLifetime(reader) {
          for session in invalidSessions {
            XCTAssertFalse(E2EStatusWriter().write(.selected, sessionNonce: session, to: fifo))
          }
        }
      }
    }

    private func withTemporaryRoot(
      _ body: (URL) throws -> Void
    ) throws {
      let root = URL(
        fileURLWithPath: "/private/tmp/pickvia-e2e-status-\(UUID().uuidString)",
        isDirectory: true
      )
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
      defer { try? FileManager.default.removeItem(at: root) }
      try body(root)
    }
  }

  // Both writers close the FIFO before returning, so the entire record is ready to read.
  func openFIFOReader(_ url: URL) throws -> FileHandle {
    let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
  }
#endif
