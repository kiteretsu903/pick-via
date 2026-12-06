#if PICKVIA_E2E_AUTOMATION
  import Darwin
  import Foundation

  enum E2EChromiumProfileReceiver: Equatable {
    case cold
    case running(Generation)

    struct Generation: Equatable {
      let pid: pid_t
      let startSeconds: UInt64
      let startMicroseconds: UInt64
    }

    var receiverState: ChromiumProfileReceiver.State {
      switch self {
      case .cold: .cold
      case .running(let generation): .running(processIdentifier: generation.pid)
      }
    }

    static func capture(_ binding: ChromiumReceiverBinding, executable: URL,
      current: (URL, URL) -> ChromiumProfileReceiver.State?) -> Self?
    {
      switch current(binding.applicationURL, binding.root) {
      case .cold:
        return .cold
      case .running(let pid):
        guard let first = generation(pid) else { return nil }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0,
          path.withUnsafeBufferPointer({ $0.baseAddress.flatMap { String(validatingCString: $0) } }) == executable.path,
          current(binding.applicationURL, binding.root) == .running(processIdentifier: pid),
          generation(pid) == first
        else { return nil }
        return .running(first)
      case nil:
        return nil
      }
    }

    static func generation(_ pid: pid_t) -> Generation? {
      guard pid > 0 else { return nil }
      var info = proc_bsdinfo()
      let size = Int32(MemoryLayout<proc_bsdinfo>.size)
      guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
        info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(), info.pbi_start_tvsec > 0
      else { return nil }
      return Generation(pid: pid, startSeconds: info.pbi_start_tvsec, startMicroseconds: info.pbi_start_tvusec)
    }
  }
#endif
