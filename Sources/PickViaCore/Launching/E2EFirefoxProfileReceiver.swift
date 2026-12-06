#if PICKVIA_E2E_AUTOMATION
  import Darwin
  import Foundation

  struct E2EFirefoxProfileReceiver: Equatable {
    struct ProfileDirectoryIdentity: Equatable, Sendable {
      let url: URL
      let owner: uid_t
      let device: UInt64
      let inode: ino_t
    }

    let pid: pid_t
    private let startSeconds: UInt64
    private let startMicroseconds: UInt64
    private let device: dev_t
    private let inode: ino_t

    static func profileIdentity(at directory: URL) -> ProfileDirectoryIdentity? {
      var metadata = stat()
      guard directory.path.withCString({ lstat($0, &metadata) }) == 0,
        metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR)
      else { return nil }
      return ProfileDirectoryIdentity(
        url: directory,
        owner: metadata.st_uid,
        device: UInt64(bitPattern: Int64(metadata.st_dev)),
        inode: metadata.st_ino
      )
    }

    static func capture(profile: ProfileDirectoryIdentity, executable: URL) -> Self? {
      func openProfile() -> Int32 {
        profile.url.withUnsafeFileSystemRepresentation { path in
          guard let path else { return -1 }
          return open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        }
      }
      func matchesProfile(_ descriptor: Int32) -> Bool {
        var metadata = stat()
        return fstat(descriptor, &metadata) == 0 && metadata.st_uid == profile.owner
          && UInt64(bitPattern: Int64(metadata.st_dev)) == profile.device && metadata.st_ino == profile.inode
      }

      let directory = openProfile()
      guard directory >= 0 else { return nil }
      defer { close(directory) }
      guard matchesProfile(directory) else { return nil }

      let descriptor = openat(directory, ".parentlock", O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
      guard descriptor >= 0 else { return nil }
      defer { close(descriptor) }

      var file = stat()
      var volume = statfs()
      guard fstat(descriptor, &file) == 0,
        file.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), file.st_uid == getuid(),
        file.st_nlink == 1, file.st_mode & 0o022 == 0,
        fstatfs(descriptor, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0,
        let pid = wholeFileWriteLockOwner(descriptor), let first = processInfo(pid)
      else { return nil }

      // Darwin's PROC_PIDPATHINFO_MAXSIZE macro is unavailable to Swift.
      var executablePath = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
      guard proc_pidpath(pid, &executablePath, UInt32(executablePath.count)) > 0,
        executablePath.withUnsafeBufferPointer({ $0.baseAddress.flatMap { String(validatingCString: $0) } })
          == executable.path,
        let second = processInfo(pid), second.pbi_start_tvsec == first.pbi_start_tvsec,
        second.pbi_start_tvusec == first.pbi_start_tvusec,
        wholeFileWriteLockOwner(descriptor) == pid
      else { return nil }

      let currentDirectory = openProfile()
      guard currentDirectory >= 0 else { return nil }
      defer { close(currentDirectory) }
      var current = stat()
      guard matchesProfile(currentDirectory),
        fstatat(currentDirectory, ".parentlock", &current, AT_SYMLINK_NOFOLLOW) == 0,
        current.st_dev == file.st_dev, current.st_ino == file.st_ino
      else { return nil }
      return Self(pid: pid, startSeconds: first.pbi_start_tvsec,
        startMicroseconds: first.pbi_start_tvusec, device: file.st_dev, inode: file.st_ino)
    }

    private static func wholeFileWriteLockOwner(_ descriptor: Int32) -> pid_t? {
      var lock = flock()
      lock.l_type = Int16(F_WRLCK)
      lock.l_whence = Int16(SEEK_SET)
      guard withUnsafeMutablePointer(to: &lock, { fcntl(descriptor, F_GETLK, $0) }) == 0,
        lock.l_type == Int16(F_WRLCK), lock.l_whence == Int16(SEEK_SET),
        lock.l_start == 0, lock.l_len == 0, lock.l_pid > 0
      else { return nil }
      return lock.l_pid
    }

    private static func processInfo(_ pid: pid_t) -> proc_bsdinfo? {
      var info = proc_bsdinfo()
      let size = Int32(MemoryLayout<proc_bsdinfo>.size)
      guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
        info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(), info.pbi_start_tvsec > 0
      else { return nil }
      return info
    }
  }
#endif
