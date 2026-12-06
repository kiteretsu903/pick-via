import Darwin
import Foundation

struct PrivateArchiveFiles: Sendable {
  enum AccessError: Error { case invalidStorage, unsafeDirectory }

  let directory: URL
  let name: String
  let pending: String
  let maximumBytes: Int

  func withDirectory<Value>(create: Bool = false, missing: @autoclosure () -> Value,
    locking: Bool, privateDirectory: Bool = true, relativeTo parent: Int32? = nil,
    clearsPending: Bool = true, _ operation: (Int32) throws -> Value
  ) throws -> Value {
    let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    let component = directory.lastPathComponent
    func openDirectory() -> Int32 {
      if let parent { return openat(parent, component, flags) }
      return open(directory.path, flags)
    }
    var descriptor = openDirectory()
    if descriptor == -1, errno == ENOENT {
      guard create else { return missing() }
      if let parent {
        guard mkdirat(parent, component, 0o700) == 0 || errno == EEXIST else { throw AccessError.invalidStorage }
      } else {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
          attributes: [.posixPermissions: 0o700])
      }
      descriptor = openDirectory()
    }
    guard descriptor != -1 else { throw AccessError.invalidStorage }
    defer { close(descriptor) }
    var info = stat()
    let forbiddenPermissions: mode_t = privateDirectory ? 0o077 : 0o022
    guard fstat(descriptor, &info) == 0 else { throw AccessError.invalidStorage }
    guard info.st_uid == getuid(), info.st_mode & forbiddenPermissions == 0 else { throw AccessError.unsafeDirectory }
    if locking {
      // Lock the directory inode because the archive itself is atomically replaced.
      while flock(descriptor, LOCK_EX) == -1 {
        guard errno == EINTR else { throw AccessError.invalidStorage }
      }
      if clearsPending { try remove(pending, in: descriptor) }
    }
    return try operation(descriptor)
  }

  func read(in directory: Int32, privateFile: Bool = true) throws -> Data? {
    let descriptor = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
    if descriptor == -1, errno == ENOENT { return nil }
    guard descriptor != -1 else { throw AccessError.invalidStorage }
    defer { close(descriptor) }
    var info = stat()
    let forbiddenPermissions: mode_t = privateFile ? 0o077 : 0o022
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_uid == getuid(), info.st_mode & forbiddenPermissions == 0,
      info.st_size <= maximumBytes else { throw AccessError.invalidStorage }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    let bytes = try handle.read(upToCount: maximumBytes + 1) ?? Data()
    guard bytes.count <= maximumBytes else { throw AccessError.invalidStorage }
    return bytes
  }

  func write(_ bytes: Data, in directory: Int32) throws {
    guard bytes.count <= maximumBytes else { throw AccessError.invalidStorage }
    let descriptor = openat(directory, pending, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard descriptor != -1 else { throw AccessError.invalidStorage }
    defer {
      close(descriptor)
      _ = unlinkat(directory, pending, 0)
    }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    try handle.write(contentsOf: bytes)
    try handle.synchronize()
    guard renameat(directory, pending, directory, name) == 0 else { throw AccessError.invalidStorage }
  }

  func remove(_ name: String, in directory: Int32) throws {
    guard unlinkat(directory, name, 0) == 0 || errno == ENOENT else { throw AccessError.invalidStorage }
  }
}
