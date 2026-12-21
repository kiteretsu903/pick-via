#if PICKVIA_E2E_AUTOMATION
  import Darwin
  import Foundation

  extension E2ESelectionOutcome: Codable {}

  struct E2EStatusRecord: Codable, Equatable {
    let session: String
    let outcome: E2ESelectionOutcome

    func encodedLine() throws -> Data {
      guard E2ENonce.isValid(session) else {
        throw EncodingError.invalidSessionNonce
      }

      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      var data = try encoder.encode(self)
      data.append(0x0A)
      guard data.count <= E2EStatusWriter.maximumRecordBytes else {
        throw EncodingError.recordTooLarge
      }
      return data
    }

    enum EncodingError: Error {
      case invalidSessionNonce
      case recordTooLarge
    }
  }

  enum E2EFIFOWriter {
    static func write(_ data: Data, to fifo: URL, currentUID: uid_t = getuid()) -> Bool {
      guard fifo.isFileURL else { return false }
      let descriptor = fifo.withUnsafeFileSystemRepresentation { path in
        guard let path else { return Int32(-1) }
        return open(path, O_WRONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
      }
      guard descriptor >= 0 else { return false }
      defer { close(descriptor) }

      var metadata = stat()
      guard
        fstat(descriptor, &metadata) == 0,
        metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFIFO),
        metadata.st_uid == currentUID,
        fcntl(descriptor, F_SETNOSIGPIPE, 1) == 0
      else { return false }

      let written = data.withUnsafeBytes { bytes in
        guard let baseAddress = bytes.baseAddress else { return -1 }
        return Darwin.write(descriptor, baseAddress, bytes.count)
      }
      return written == data.count
    }
  }

  package protocol E2EStatusWriting {
    func write(
      _ outcome: E2ESelectionOutcome,
      sessionNonce: String,
      to fifo: URL
    ) -> Bool
  }

  package struct E2EStatusWriter: E2EStatusWriting {
    // POSIX guarantees atomic FIFO writes through at least this size.
    package static let maximumRecordBytes = 512

    private let currentUID: uid_t

    package init(currentUID: uid_t = getuid()) {
      self.currentUID = currentUID
    }

    package func write(
      _ outcome: E2ESelectionOutcome,
      sessionNonce: String,
      to fifo: URL
    ) -> Bool {
      guard
        let record = try? E2EStatusRecord(
          session: sessionNonce,
          outcome: outcome
        ).encodedLine()
      else { return false }

      return E2EFIFOWriter.write(record, to: fifo, currentUID: currentUID)
    }
  }
#endif
