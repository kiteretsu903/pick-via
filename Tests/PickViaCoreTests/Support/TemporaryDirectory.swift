import Foundation

func makeTemporaryDirectoryURL(prefix: String = "PickViaCoreTests") -> URL {
  FileManager.default.temporaryDirectory
    .appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
}

func makeTemporaryDirectory(prefix: String = "PickViaCoreTests") throws -> URL {
  let directory = makeTemporaryDirectoryURL(prefix: prefix)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  return directory
}
