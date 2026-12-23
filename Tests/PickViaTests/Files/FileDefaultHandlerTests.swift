import Foundation
import PickViaCore
import XCTest
@testable import PickViaRuntime

@MainActor
final class FileDefaultHandlerTests: XCTestCase {
  func testAddFileHandlersCreatesIndependentHandlersEnablesOnlyPreviousDefaultAndRecordsBeforeSwitching() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let previewURL = try makeApplication(in: root, name: "Preview", id: "com.apple.Preview")
    let acrobatURL = try makeApplication(in: root, name: "Acrobat", id: "com.adobe.Acrobat")
    let catalog = FileCatalog(
      lookup: { _ in [previewURL, acrobatURL] },
      lookupType: { _ in [previewURL, acrobatURL] },
      lookupDefaultType: { _ in previewURL },
      applicationURL: { id in
        if id == "com.apple.Preview" { return previewURL }
        if id == "com.adobe.Acrobat" { return acrobatURL }
        return nil
      }
    )

    let mockDefaults = MockFileDefaultHandlerService(initialStatuses: [
      .fileExtension("pdf"): .otherApp(
        FileDefaultApplication(
          bundleIdentifier: "com.apple.Preview",
          applicationPath: previewURL.resolvingSymlinksInPath().standardizedFileURL.path,
          displayName: "Preview"
        )
      ),
      .fileExtension("png"): .isPickVia,
    ])
    let store = RoutingPolicyStore(directory: root)
    let settings = RoutingPolicySettings(
      store: store,
      fileCatalog: catalog,
      fileDefaultHandler: mockDefaults
    )

    var persistedPreviousBeforeClaim: FileDefaultApplication?
    mockDefaults.onSetPickViaAsDefault = { match in
      if match == .fileExtension("pdf") {
        let onDisk = try? store.load()
        persistedPreviousBeforeClaim = onDisk?.fileHandlers?
          .first(where: { $0.matches == [.fileExtension("pdf")] })?
          .previousDefaultApplication
      }
    }

    let result = try await settings.addFileHandlers(
      for: [.fileExtension("pdf"), .fileExtension("png"), .fileExtension("pdf")],
      setPickViaAsDefault: true
    )

    XCTAssertEqual(result.addedHandlers.count, 2)
    XCTAssertTrue(result.failedDefaultMatches.isEmpty)
    XCTAssertEqual(settings.fileHandlers.map(\.matches), [[.fileExtension("pdf")], [.fileExtension("png")]])

    // Previous default was recorded on disk BEFORE calling setPickViaAsDefault.
    XCTAssertEqual(persistedPreviousBeforeClaim?.bundleIdentifier, "com.apple.Preview")
    XCTAssertEqual(persistedPreviousBeforeClaim?.displayName, "Preview")

    // .pdf enables ONLY Preview (not Acrobat), and recorded Preview as previous default.
    let pdfHandler = try XCTUnwrap(settings.fileHandlers.first { $0.matches == [.fileExtension("pdf")] })
    XCTAssertEqual(pdfHandler.applications.map(\.id), ["com.apple.Preview"])
    XCTAssertTrue(pdfHandler.applications[0].isIncluded)
    XCTAssertEqual(pdfHandler.previousDefaultApplication?.bundleIdentifier, "com.apple.Preview")

    // .png was ALREADY defaulted to PickVia, so it starts with 0 enabled apps and did not call setPickViaAsDefault.
    let pngHandler = try XCTUnwrap(settings.fileHandlers.first { $0.matches == [.fileExtension("png")] })
    XCTAssertTrue(pngHandler.applications.isEmpty)
    XCTAssertNil(pngHandler.previousDefaultApplication)
    XCTAssertEqual(mockDefaults.claimedMatches, [.fileExtension("pdf")])

    // Duplicate addition is rejected cleanly.
    do {
      _ = try await settings.addFileHandlers(for: [.fileExtension("pdf")], setPickViaAsDefault: false)
      XCTFail("Expected duplicate extension addition to throw")
    } catch let error as RoutingPolicyError {
      XCTAssertEqual(error, .invalidFileHandler)
    }
  }

  func testAddFileHandlersWithoutClaimingDefaultEnablesCurrentDefaultWithoutMutatingSystemDefaults() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let previewURL = try makeApplication(in: root, name: "Preview", id: "com.apple.Preview")
    let catalog = FileCatalog(
      lookupType: { _ in [previewURL] },
      lookupDefaultType: { _ in previewURL },
      applicationURL: { _ in previewURL }
    )
    let mockDefaults = MockFileDefaultHandlerService(initialStatuses: [
      .fileExtension("pdf"): .otherApp(
        FileDefaultApplication(
          bundleIdentifier: "com.apple.Preview",
          applicationPath: previewURL.resolvingSymlinksInPath().standardizedFileURL.path,
          displayName: "Preview"
        )
      )
    ])
    let settings = RoutingPolicySettings(
      store: RoutingPolicyStore(directory: root),
      fileCatalog: catalog,
      fileDefaultHandler: mockDefaults
    )

    let result = try await settings.addFileHandlers(
      for: [.fileExtension("pdf")],
      setPickViaAsDefault: false
    )

    XCTAssertEqual(result.addedHandlers.count, 1)
    XCTAssertTrue(mockDefaults.claimedMatches.isEmpty)
    XCTAssertEqual(settings.fileHandlers[0].applications.map(\.id), ["com.apple.Preview"])
    XCTAssertNil(settings.fileHandlers[0].previousDefaultApplication)
  }

  func testSetDefaultRestoreSwitchAndRemoveWithRestoreLifecycle() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let previewURL = try makeApplication(in: root, name: "Preview", id: "com.apple.Preview")
    let acrobatURL = try makeApplication(in: root, name: "Acrobat", id: "com.adobe.Acrobat")
    let catalog = FileCatalog(
      lookupType: { _ in [previewURL, acrobatURL] },
      applicationURL: { id in
        if id == "com.apple.Preview" { return previewURL }
        if id == "com.adobe.Acrobat" { return acrobatURL }
        return nil
      }
    )
    let previewDefault = FileDefaultApplication(
      bundleIdentifier: "com.apple.Preview",
      applicationPath: previewURL.resolvingSymlinksInPath().standardizedFileURL.path,
      displayName: "Preview"
    )
    let mockDefaults = MockFileDefaultHandlerService(initialStatuses: [
      .fileExtension("pdf"): .otherApp(previewDefault)
    ])
    let settings = RoutingPolicySettings(
      store: RoutingPolicyStore(directory: root),
      fileCatalog: catalog,
      fileDefaultHandler: mockDefaults
    )

    let added = try await settings.addFileHandlers(for: [.fileExtension("pdf")], setPickViaAsDefault: false)
    let handlerID = try XCTUnwrap(added.addedHandlers.first?.id)

    // Failure while claiming default rolls back previousDefaultApplication.
    mockDefaults.shouldFailSetPickVia = true
    do {
      try await settings.setPickViaAsDefault(for: handlerID)
      XCTFail("Expected setPickViaAsDefault failure")
    } catch let error as FileDefaultHandlerError {
      XCTAssertEqual(error, .systemUpdateFailed)
    }
    XCTAssertNil(settings.fileHandlers.first?.previousDefaultApplication)

    // Succeeding setPickViaAsDefault records Preview and switches status to PickVia.
    mockDefaults.shouldFailSetPickVia = false
    try await settings.setPickViaAsDefault(for: handlerID)
    XCTAssertEqual(mockDefaults.status(for: .fileExtension("pdf")), .isPickVia)
    XCTAssertEqual(settings.fileHandlers.first?.previousDefaultApplication?.bundleIdentifier, "com.apple.Preview")

    // Restore brings Preview back and clears previousDefaultApplication.
    try await settings.restorePreviousDefault(for: handlerID)
    XCTAssertEqual(mockDefaults.restoredCalls.last?.0.path, previewURL.resolvingSymlinksInPath().standardizedFileURL.path)
    XCTAssertNil(settings.fileHandlers.first?.previousDefaultApplication)

    // Re-claim and switch to arbitrary compatible app (Acrobat).
    try await settings.setPickViaAsDefault(for: handlerID)
    let acrobatApp = try XCTUnwrap(catalog.application(at: acrobatURL))
    try await settings.setSystemDefaultApplication(acrobatApp, for: handlerID)
    XCTAssertEqual(mockDefaults.restoredCalls.last?.0.path, acrobatURL.resolvingSymlinksInPath().standardizedFileURL.path)
    XCTAssertNil(settings.fileHandlers.first?.previousDefaultApplication)

    // Re-claim from Acrobat, then test remove-with-restore failure keeps handler intact.
    try await settings.setPickViaAsDefault(for: handlerID)
    XCTAssertEqual(settings.fileHandlers.first?.previousDefaultApplication?.bundleIdentifier, "com.adobe.Acrobat")
    mockDefaults.shouldFailSetApplication = true
    do {
      try await settings.removeFileHandler(id: handlerID, restorePreviousDefault: true)
      XCTFail("Expected restore error to keep handler")
    } catch let error as FileDefaultHandlerError {
      XCTAssertEqual(error, .systemUpdateFailed)
    }
    XCTAssertEqual(settings.fileHandlers.count, 1)

    // Succeeding remove-with-restore restores Acrobat and removes handler.
    mockDefaults.shouldFailSetApplication = false
    try await settings.removeFileHandler(id: handlerID, restorePreviousDefault: true)
    XCTAssertTrue(settings.fileHandlers.isEmpty)
    XCTAssertEqual(mockDefaults.restoredCalls.last?.0.path, acrobatURL.resolvingSymlinksInPath().standardizedFileURL.path)
  }

  func testRemoveOnlyDoesNotMutateSystemDefault() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let previewURL = try makeApplication(in: root, name: "Preview", id: "com.apple.Preview")
    let catalog = FileCatalog(lookupType: { _ in [previewURL] }, applicationURL: { _ in previewURL })
    let mockDefaults = MockFileDefaultHandlerService(initialStatuses: [
      .fileExtension("pdf"): .otherApp(
        FileDefaultApplication(
          bundleIdentifier: "com.apple.Preview",
          applicationPath: previewURL.resolvingSymlinksInPath().standardizedFileURL.path,
          displayName: "Preview"
        )
      )
    ])
    let settings = RoutingPolicySettings(
      store: RoutingPolicyStore(directory: root),
      fileCatalog: catalog,
      fileDefaultHandler: mockDefaults
    )

    let added = try await settings.addFileHandlers(for: [.fileExtension("pdf")], setPickViaAsDefault: true)
    let handlerID = try XCTUnwrap(added.addedHandlers.first?.id)
    try await settings.removeFileHandler(id: handlerID, restorePreviousDefault: false)
    XCTAssertTrue(settings.fileHandlers.isEmpty)
    XCTAssertTrue(mockDefaults.restoredCalls.isEmpty)
    XCTAssertEqual(mockDefaults.status(for: .fileExtension("pdf")), .isPickVia)
  }

  func testFileRoutingWithModifierTriggerForcesChooserViaRoutingCoordinator() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let previewURL = try makeApplication(in: root, name: "Preview", id: "com.apple.Preview")
    let acrobatURL = try makeApplication(in: root, name: "Acrobat", id: "com.adobe.Acrobat")
    let samplePDF = root.appending(path: "Sample.pdf")
    try Data("%PDF-1.4\n".utf8).write(to: samplePDF)

    let catalog = FileCatalog(
      lookup: { _ in [previewURL, acrobatURL] },
      lookupType: { _ in [previewURL, acrobatURL] },
      applicationURL: { id in
        if id == "com.apple.Preview" { return previewURL }
        if id == "com.adobe.Acrobat" { return acrobatURL }
        return nil
      }
    )
    let settings = RoutingPolicySettings(
      store: RoutingPolicyStore(directory: root),
      fileCatalog: catalog,
      fileDefaultHandler: MockFileDefaultHandlerService()
    )
    let handlerID = UUID()
    let previewTargetID = FileCatalog.targetID(handlerID: handlerID, appID: "com.apple.Preview")
    let handler = FileHandler(
      id: handlerID,
      name: ".pdf",
      matches: [.fileExtension("pdf")],
      applications: [
        FileApplicationChoice(bundleIdentifier: "com.apple.Preview", isIncluded: true),
        FileApplicationChoice(bundleIdentifier: "com.adobe.Acrobat", isIncluded: true),
      ],
      policy: RoutingPolicy(usualAction: .open(previewTargetID), pickerModifiers: [.option])
    )
    try settings.saveFileHandler(handler)

    let chooser = RecordingFileChooserPresenter()
    let launcher = RecordingFileRouteLauncher()
    let coordinator = RoutingCoordinator(
      targetProvider: MutableTargetSnapshot(),
      chooser: chooser,
      launcher: launcher,
      fileRouting: { settings.fileRouting(for: $0, allowingFiles: true) },
      acceptsFile: { catalog.acceptsInput($0) }
    )

    // With Option held, chooser pops up instead of auto-opening Preview.
    let invocation = try RouteInvocation(nativeFileURL: samplePDF)
    coordinator.enqueue(invocation, context: RoutingContext(modifiers: [.option]))
    XCTAssertEqual(chooser.presentedRequests.count, 1)
    XCTAssertEqual(chooser.presentedRequests[0].trace?.explanation, .userRequestedChooser)
    let launchCountAfterModifier = await launcher.launchCount
    XCTAssertEqual(launchCountAfterModifier, 0)
    coordinator.cancelCurrent()

    // Without modifiers held, auto-opens Preview directly.
    coordinator.enqueue(invocation, context: RoutingContext(modifiers: []))
    try await Task.sleep(for: .milliseconds(50))
    let launchedTargets = await launcher.launchedTargetIDs
    XCTAssertEqual(launchedTargets, [previewTargetID])
  }

  func testRestoreAndSwitchDefaultPreserveConcurrentEditsAndDoNotResurrectRemovedHandlers() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let previewURL = try makeApplication(in: root, name: "Preview", id: "com.apple.Preview")
    let acrobatURL = try makeApplication(in: root, name: "Acrobat", id: "com.adobe.Acrobat")
    let catalog = FileCatalog(
      lookupType: { _ in [previewURL, acrobatURL] },
      applicationURL: { id in
        if id == "com.apple.Preview" { return previewURL }
        if id == "com.adobe.Acrobat" { return acrobatURL }
        return nil
      }
    )
    let mockDefaults = MockFileDefaultHandlerService(initialStatuses: [
      .fileExtension("pdf"): .otherApp(
        FileDefaultApplication(
          bundleIdentifier: "com.apple.Preview",
          applicationPath: previewURL.resolvingSymlinksInPath().standardizedFileURL.path,
          displayName: "Preview"
        )
      ),
      .fileExtension("png"): .otherApp(
        FileDefaultApplication(
          bundleIdentifier: "com.apple.Preview",
          applicationPath: previewURL.resolvingSymlinksInPath().standardizedFileURL.path,
          displayName: "Preview"
        )
      ),
    ])
    let settings = RoutingPolicySettings(
      store: RoutingPolicyStore(directory: root),
      fileCatalog: catalog,
      fileDefaultHandler: mockDefaults
    )

    let added = try await settings.addFileHandlers(
      for: [.fileExtension("pdf"), .fileExtension("png")],
      setPickViaAsDefault: true
    )
    let pdfID = try XCTUnwrap(added.addedHandlers.first { $0.matches == [.fileExtension("pdf")] }?.id)
    let pngID = try XCTUnwrap(added.addedHandlers.first { $0.matches == [.fileExtension("png")] }?.id)

    // Case 1: Concurrent app toggle edit during restorePreviousDefault is preserved.
    mockDefaults.onSetDefaultApplication = { _, match in
      guard match == .fileExtension("pdf"),
        var current = settings.fileHandlers.first(where: { $0.id == pdfID })
      else { return }
      current.applications.append(FileApplicationChoice(bundleIdentifier: "com.adobe.Acrobat", isIncluded: true))
      try? settings.saveFileHandler(current)
    }
    try await settings.restorePreviousDefault(for: pdfID)
    let updatedPDF = try XCTUnwrap(settings.fileHandlers.first { $0.id == pdfID })
    XCTAssertNil(updatedPDF.previousDefaultApplication)
    XCTAssertEqual(Set(updatedPDF.applications.map(\.id)), Set(["com.apple.Preview", "com.adobe.Acrobat"]))

    // Case 2: Concurrent handler removal during setSystemDefaultApplication does not resurrect the removed handler.
    let acrobatApp = try XCTUnwrap(catalog.application(at: acrobatURL))
    mockDefaults.onSetDefaultApplication = { _, match in
      guard match == .fileExtension("png") else { return }
      try? settings.saveFileHandlers(settings.fileHandlers.filter { $0.id != pngID })
    }
    try await settings.setSystemDefaultApplication(acrobatApp, for: pngID)
    XCTAssertFalse(settings.fileHandlers.contains { $0.id == pngID })
  }

  func testIsUpdatingFileDefaultTracksSuspendedAsyncMutationsAcrossSuccessAndFailure() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let previewURL = try makeApplication(in: root, name: "Preview", id: "com.apple.Preview")
    let acrobatURL = try makeApplication(in: root, name: "Acrobat", id: "com.adobe.Acrobat")
    let catalog = FileCatalog(
      lookupType: { _ in [previewURL, acrobatURL] },
      applicationURL: { id in
        if id == "com.apple.Preview" { return previewURL }
        if id == "com.adobe.Acrobat" { return acrobatURL }
        return nil
      }
    )
    let previewDefault = FileDefaultApplication(
      bundleIdentifier: "com.apple.Preview",
      applicationPath: previewURL.resolvingSymlinksInPath().standardizedFileURL.path,
      displayName: "Preview"
    )
    let mockDefaults = MockFileDefaultHandlerService(initialStatuses: [
      .fileExtension("pdf"): .otherApp(previewDefault),
      .fileExtension("png"): .otherApp(previewDefault),
    ])
    let settings = RoutingPolicySettings(
      store: RoutingPolicyStore(directory: root),
      fileCatalog: catalog,
      fileDefaultHandler: mockDefaults
    )

    XCTAssertFalse(settings.isUpdatingFileDefault)

    // 1. addFileHandlers (suspended success)
    var gate: CheckedContinuation<Void, Never>?
    mockDefaults.suspendSetPickVia = {
      await withCheckedContinuation { continuation in
        gate = continuation
      }
    }
    let addTask = Task {
      try await settings.addFileHandlers(for: [.fileExtension("pdf")], setPickViaAsDefault: true)
    }
    while gate == nil { await Task.yield() }
    XCTAssertTrue(settings.isUpdatingFileDefault)
    gate?.resume()
    gate = nil
    let added = try await addTask.value
    let pdfID = try XCTUnwrap(added.addedHandlers.first?.id)
    XCTAssertFalse(settings.isUpdatingFileDefault)

    // 2. restorePreviousDefault (suspended failure)
    mockDefaults.shouldFailSetApplication = true
    mockDefaults.suspendSetApplication = {
      await withCheckedContinuation { continuation in
        gate = continuation
      }
    }
    let failingRestoreTask = Task {
      try await settings.restorePreviousDefault(for: pdfID)
    }
    while gate == nil { await Task.yield() }
    XCTAssertTrue(settings.isUpdatingFileDefault)
    gate?.resume()
    gate = nil
    do {
      try await failingRestoreTask.value
      XCTFail("Expected restore failure")
    } catch let error as FileDefaultHandlerError {
      XCTAssertEqual(error, .systemUpdateFailed)
    }
    XCTAssertFalse(settings.isUpdatingFileDefault)

    // 3. setSystemDefaultApplication (suspended success)
    mockDefaults.shouldFailSetApplication = false
    let acrobatApp = try XCTUnwrap(catalog.application(at: acrobatURL))
    let switchTask = Task {
      try await settings.setSystemDefaultApplication(acrobatApp, for: pdfID)
    }
    while gate == nil { await Task.yield() }
    XCTAssertTrue(settings.isUpdatingFileDefault)
    gate?.resume()
    gate = nil
    try await switchTask.value
    XCTAssertFalse(settings.isUpdatingFileDefault)

    // 4. setPickViaAsDefault (suspended failure, then success)
    mockDefaults.shouldFailSetPickVia = true
    let failingClaimTask = Task {
      try await settings.setPickViaAsDefault(for: pdfID)
    }
    while gate == nil { await Task.yield() }
    XCTAssertTrue(settings.isUpdatingFileDefault)
    gate?.resume()
    gate = nil
    do {
      try await failingClaimTask.value
      XCTFail("Expected claim failure")
    } catch let error as FileDefaultHandlerError {
      XCTAssertEqual(error, .systemUpdateFailed)
    }
    XCTAssertFalse(settings.isUpdatingFileDefault)

    mockDefaults.shouldFailSetPickVia = false
    mockDefaults.suspendSetPickVia = nil
    try await settings.setPickViaAsDefault(for: pdfID)
    XCTAssertFalse(settings.isUpdatingFileDefault)

    // 5. removeFileHandler(restorePreviousDefault: true) (suspended success)
    let removeTask = Task {
      try await settings.removeFileHandler(id: pdfID, restorePreviousDefault: true)
    }
    while gate == nil { await Task.yield() }
    XCTAssertTrue(settings.isUpdatingFileDefault)
    gate?.resume()
    gate = nil
    try await removeTask.value
    XCTAssertFalse(settings.isUpdatingFileDefault)
    XCTAssertTrue(settings.fileHandlers.isEmpty)
  }

  func testSharedUTTypeBatchAddDeduplicatesClaimPropagatesPreviousAndRollsBackBothOnFailure() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let previewURL = try makeApplication(in: root, name: "Preview", id: "com.apple.Preview")
    let catalog = FileCatalog(
      lookupType: { _ in [previewURL] },
      lookupDefaultType: { _ in previewURL },
      applicationURL: { id in id == "com.apple.Preview" ? previewURL : nil }
    )
    let previewDefault = FileDefaultApplication(
      bundleIdentifier: "com.apple.Preview",
      applicationPath: previewURL.resolvingSymlinksInPath().standardizedFileURL.path,
      displayName: "Preview"
    )
    let mockDefaults = MockFileDefaultHandlerService(initialStatuses: [
      .fileExtension("jpg"): .otherApp(previewDefault)
    ])
    let settings = RoutingPolicySettings(
      store: RoutingPolicyStore(directory: root),
      fileCatalog: catalog,
      fileDefaultHandler: mockDefaults
    )

    // Failure case: single claim fails -> both .jpg and .jpeg report failure and clear previousDefaultApplication.
    mockDefaults.shouldFailSetPickVia = true
    let failedResult = try await settings.addFileHandlers(
      for: [.fileExtension("jpg"), .fileExtension("jpeg")],
      setPickViaAsDefault: true
    )
    XCTAssertEqual(failedResult.addedHandlers.count, 2)
    XCTAssertEqual(failedResult.failedDefaultMatches, [.fileExtension("jpg"), .fileExtension("jpeg")])
    XCTAssertTrue(settings.fileHandlers.allSatisfy { $0.previousDefaultApplication == nil })
    XCTAssertTrue(mockDefaults.claimedMatches.isEmpty)

    // Remove both and retry with success: setPickViaAsDefault is called ONCE for public.jpeg,
    // and both handlers record Preview as previousDefaultApplication.
    try settings.saveFileHandlers([])
    mockDefaults.shouldFailSetPickVia = false
    let revisionBefore = settings.fileDefaultStatusRevision
    let batchResult = try await settings.addFileHandlers(
      for: [.fileExtension("jpg"), .fileExtension("jpeg")],
      setPickViaAsDefault: true
    )
    XCTAssertEqual(batchResult.addedHandlers.count, 2)
    XCTAssertTrue(batchResult.failedDefaultMatches.isEmpty)
    XCTAssertEqual(mockDefaults.claimedMatches, [.fileExtension("jpg")])
    XCTAssertGreaterThan(settings.fileDefaultStatusRevision, revisionBefore)
    XCTAssertEqual(
      settings.fileHandlers.map { $0.previousDefaultApplication?.bundleIdentifier },
      ["com.apple.Preview", "com.apple.Preview"]
    )
    let jpgHandler = try XCTUnwrap(settings.fileHandlers.first { $0.matches == [.fileExtension("jpg")] })
    let jpegHandler = try XCTUnwrap(settings.fileHandlers.first { $0.matches == [.fileExtension("jpeg")] })
    XCTAssertEqual(settings.siblingFileHandlers(sharingContentTypeWith: jpgHandler).map(\.id), [jpegHandler.id])

    // Sequential add: remove .jpeg only (system default stays PickVia), then re-add .jpeg.
    // Zero redundant setPickViaAsDefault calls, and .jpeg inherits Preview from sibling .jpg.
    try await settings.removeFileHandler(id: jpegHandler.id, restorePreviousDefault: false)
    XCTAssertEqual(
      settings.fileHandlers.first { $0.id == jpgHandler.id }?.previousDefaultApplication?.bundleIdentifier,
      "com.apple.Preview"
    )
    mockDefaults.claimedMatches.removeAll()
    let sequentialResult = try await settings.addFileHandlers(
      for: [.fileExtension("jpeg")],
      setPickViaAsDefault: true
    )
    XCTAssertTrue(mockDefaults.claimedMatches.isEmpty)
    let readdedJPEG = try XCTUnwrap(sequentialResult.addedHandlers.first)
    XCTAssertEqual(readdedJPEG.previousDefaultApplication?.bundleIdentifier, "com.apple.Preview")
    XCTAssertEqual(readdedJPEG.applications.map(\.id), ["com.apple.Preview"])
  }

  func testSharedUTTypeRestoreSwitchAndRemoveWithRestoreClearSiblingMetadata() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let previewURL = try makeApplication(in: root, name: "Preview", id: "com.apple.Preview")
    let editorURL = try makeApplication(in: root, name: "PixelEditor", id: "com.example.PixelEditor")
    let catalog = FileCatalog(
      lookupType: { _ in [previewURL, editorURL] },
      lookupDefaultType: { _ in previewURL },
      applicationURL: { id in
        if id == "com.apple.Preview" { return previewURL }
        if id == "com.example.PixelEditor" { return editorURL }
        return nil
      }
    )
    let previewDefault = FileDefaultApplication(
      bundleIdentifier: "com.apple.Preview",
      applicationPath: previewURL.resolvingSymlinksInPath().standardizedFileURL.path,
      displayName: "Preview"
    )
    let mockDefaults = MockFileDefaultHandlerService(initialStatuses: [
      .fileExtension("jpg"): .otherApp(previewDefault)
    ])
    let settings = RoutingPolicySettings(
      store: RoutingPolicyStore(directory: root),
      fileCatalog: catalog,
      fileDefaultHandler: mockDefaults
    )

    let added = try await settings.addFileHandlers(
      for: [.fileExtension("jpg"), .fileExtension("jpeg")],
      setPickViaAsDefault: true
    )
    let jpgID = try XCTUnwrap(added.addedHandlers.first { $0.matches == [.fileExtension("jpg")] }?.id)
    let jpegID = try XCTUnwrap(added.addedHandlers.first { $0.matches == [.fileExtension("jpeg")] }?.id)

    // 1. restorePreviousDefault on .jpg clears sibling .jpeg's previousDefaultApplication and bumps revision.
    let rev1 = settings.fileDefaultStatusRevision
    try await settings.restorePreviousDefault(for: jpgID)
    XCTAssertGreaterThan(settings.fileDefaultStatusRevision, rev1)
    XCTAssertNil(settings.fileHandlers.first { $0.id == jpgID }?.previousDefaultApplication)
    XCTAssertNil(settings.fileHandlers.first { $0.id == jpegID }?.previousDefaultApplication)

    // 2. Re-claiming on .jpg populates previousDefaultApplication on sibling .jpeg too.
    try await settings.setPickViaAsDefault(for: jpgID)
    XCTAssertEqual(
      settings.fileHandlers.first { $0.id == jpegID }?.previousDefaultApplication?.bundleIdentifier,
      "com.apple.Preview"
    )

    // 3. setSystemDefaultApplication on .jpg clears sibling .jpeg's previousDefaultApplication.
    let editorApp = try XCTUnwrap(catalog.application(at: editorURL))
    let rev2 = settings.fileDefaultStatusRevision
    try await settings.setSystemDefaultApplication(editorApp, for: jpgID)
    XCTAssertGreaterThan(settings.fileDefaultStatusRevision, rev2)
    XCTAssertNil(settings.fileHandlers.first { $0.id == jpgID }?.previousDefaultApplication)
    XCTAssertNil(settings.fileHandlers.first { $0.id == jpegID }?.previousDefaultApplication)

    // 4. Re-claim from PixelEditor, then remove .jpg with restorePreviousDefault: true -> clears sibling .jpeg's metadata.
    try await settings.setPickViaAsDefault(for: jpgID)
    XCTAssertEqual(
      settings.fileHandlers.first { $0.id == jpegID }?.previousDefaultApplication?.bundleIdentifier,
      "com.example.PixelEditor"
    )
    let rev3 = settings.fileDefaultStatusRevision
    try await settings.removeFileHandler(id: jpgID, restorePreviousDefault: true)
    XCTAssertGreaterThan(settings.fileDefaultStatusRevision, rev3)
    XCTAssertEqual(settings.fileHandlers.map(\.id), [jpegID])
    XCTAssertNil(settings.fileHandlers.first { $0.id == jpegID }?.previousDefaultApplication)
    XCTAssertEqual(
      mockDefaults.status(for: .fileExtension("jpeg")),
      .otherApp(
        FileDefaultApplication(
          bundleIdentifier: "com.example.PixelEditor",
          applicationPath: editorURL.resolvingSymlinksInPath().standardizedFileURL.path,
          displayName: "PixelEditor"
        )
      )
    )
  }

  func testSetPickViaAsDefaultSeedsPreviousDefaultIntoEmptyHandlersAndLeavesPopulatedHandlersUntouched() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let previewURL = try makeApplication(in: root, name: "Preview", id: "com.apple.Preview")
    let acrobatURL = try makeApplication(in: root, name: "Acrobat", id: "com.adobe.Acrobat")
    let catalog = FileCatalog(
      lookupType: { _ in [previewURL, acrobatURL] },
      lookupDefaultType: { _ in previewURL },
      applicationURL: { id in
        if id == "com.apple.Preview" { return previewURL }
        if id == "com.adobe.Acrobat" { return acrobatURL }
        return nil
      }
    )
    let previewDefault = FileDefaultApplication(
      bundleIdentifier: "com.apple.Preview",
      applicationPath: previewURL.resolvingSymlinksInPath().standardizedFileURL.path,
      displayName: "Preview"
    )
    let mockDefaults = MockFileDefaultHandlerService(initialStatuses: [
      .fileExtension("png"): .otherApp(previewDefault),
      .fileExtension("gif"): .otherApp(previewDefault),
      .fileExtension("pdf"): .otherApp(previewDefault),
      // .tiff intentionally omitted -> .unknown status falls back to fileCatalog.defaultApplication(for:)
    ])
    let settings = RoutingPolicySettings(
      store: RoutingPolicyStore(directory: root),
      fileCatalog: catalog,
      fileDefaultHandler: mockDefaults
    )

    let emptyPNG = FileHandler(name: ".png", matches: [.fileExtension("png")], applications: [])
    let disabledGIF = FileHandler(
      name: ".gif",
      matches: [.fileExtension("gif")],
      applications: [FileApplicationChoice(bundleIdentifier: "com.apple.Preview", isIncluded: false)]
    )
    let populatedPDF = FileHandler(
      name: ".pdf",
      matches: [.fileExtension("pdf")],
      applications: [FileApplicationChoice(bundleIdentifier: "com.adobe.Acrobat", isIncluded: true)]
    )
    let unknownTIFF = FileHandler(name: ".tiff", matches: [.fileExtension("tiff")], applications: [])
    try settings.saveFileHandlers([emptyPNG, disabledGIF, populatedPDF, unknownTIFF])

    // 1. Legacy empty handler gets Preview seeded with applicationPath == nil.
    try await settings.setPickViaAsDefault(for: emptyPNG.id)
    let updatedPNG = try XCTUnwrap(settings.fileHandlers.first { $0.id == emptyPNG.id })
    XCTAssertEqual(updatedPNG.previousDefaultApplication?.bundleIdentifier, "com.apple.Preview")
    XCTAssertEqual(updatedPNG.applications, [FileApplicationChoice(bundleIdentifier: "com.apple.Preview", isIncluded: true)])
    XCTAssertNil(updatedPNG.applications.first?.applicationPath)

    // 2. Handler with disabled Preview flips isIncluded = true in place without duplicating.
    try await settings.setPickViaAsDefault(for: disabledGIF.id)
    let updatedGIF = try XCTUnwrap(settings.fileHandlers.first { $0.id == disabledGIF.id })
    XCTAssertEqual(updatedGIF.applications, [FileApplicationChoice(bundleIdentifier: "com.apple.Preview", isIncluded: true)])

    // 3. Handler with >=1 included app is left untouched.
    try await settings.setPickViaAsDefault(for: populatedPDF.id)
    let updatedPDF = try XCTUnwrap(settings.fileHandlers.first { $0.id == populatedPDF.id })
    XCTAssertEqual(updatedPDF.previousDefaultApplication?.bundleIdentifier, "com.apple.Preview")
    XCTAssertEqual(updatedPDF.applications, [FileApplicationChoice(bundleIdentifier: "com.adobe.Acrobat", isIncluded: true)])

    // 4. Unknown status falls back to fileCatalog.defaultApplication(for:).
    try await settings.setPickViaAsDefault(for: unknownTIFF.id)
    let updatedTIFF = try XCTUnwrap(settings.fileHandlers.first { $0.id == unknownTIFF.id })
    XCTAssertEqual(updatedTIFF.previousDefaultApplication?.bundleIdentifier, "com.apple.Preview")
    XCTAssertEqual(updatedTIFF.applications, [FileApplicationChoice(bundleIdentifier: "com.apple.Preview", isIncluded: true)])
  }

  func testSetPickViaAsDefaultForAllNonDefaultHandlersDeduplicatesSeedsAndRollsBackFailedClaims() async throws {
    let root = try makeRoot()
    defer { try? FileManager.default.removeItem(at: root) }

    let previewURL = try makeApplication(in: root, name: "Preview", id: "com.apple.Preview")
    let acrobatURL = try makeApplication(in: root, name: "Acrobat", id: "com.adobe.Acrobat")
    let catalog = FileCatalog(
      lookupType: { _ in [previewURL, acrobatURL] },
      lookupDefaultType: { _ in previewURL },
      applicationURL: { id in
        if id == "com.apple.Preview" { return previewURL }
        if id == "com.adobe.Acrobat" { return acrobatURL }
        return nil
      }
    )
    let previewDefault = FileDefaultApplication(
      bundleIdentifier: "com.apple.Preview",
      applicationPath: previewURL.resolvingSymlinksInPath().standardizedFileURL.path,
      displayName: "Preview"
    )
    let acrobatDefault = FileDefaultApplication(
      bundleIdentifier: "com.adobe.Acrobat",
      applicationPath: acrobatURL.resolvingSymlinksInPath().standardizedFileURL.path,
      displayName: "Acrobat"
    )
    let mockDefaults = MockFileDefaultHandlerService(initialStatuses: [
      .fileExtension("txt"): .isPickVia,
      .fileExtension("jpg"): .otherApp(previewDefault),
      .fileExtension("pdf"): .otherApp(acrobatDefault),
      .fileExtension("png"): .otherApp(previewDefault),
    ])
    let store = RoutingPolicyStore(directory: root)
    let settings = RoutingPolicySettings(
      store: store,
      fileCatalog: catalog,
      fileDefaultHandler: mockDefaults
    )

    let alreadyDefaultTXT = FileHandler(name: ".txt", matches: [.fileExtension("txt")], applications: [])
    let emptyJPG = FileHandler(name: ".jpg", matches: [.fileExtension("jpg")], applications: [])
    let disabledJPEG = FileHandler(
      name: ".jpeg",
      matches: [.fileExtension("jpeg")],
      applications: [FileApplicationChoice(bundleIdentifier: "com.apple.Preview", isIncluded: false)]
    )
    let populatedPDF = FileHandler(
      name: ".pdf",
      matches: [.fileExtension("pdf")],
      applications: [FileApplicationChoice(bundleIdentifier: "com.apple.Preview", isIncluded: true)]
    )
    let failingPNG = FileHandler(name: ".png", matches: [.fileExtension("png")], applications: [])
    try settings.saveFileHandlers([alreadyDefaultTXT, emptyJPG, disabledJPEG, populatedPDF, failingPNG])

    // Fail .png while letting .jpg/.jpeg (shared UTType) and .pdf succeed.
    mockDefaults.failingSetPickViaMatches = [.fileExtension("png")]
    var persistedJPGPreviousBeforeClaim: FileDefaultApplication?
    mockDefaults.onSetPickViaAsDefault = { match in
      if match == .fileExtension("jpg") {
        let onDisk = try? store.load()
        persistedJPGPreviousBeforeClaim = onDisk?.fileHandlers?
          .first(where: { $0.id == emptyJPG.id })?
          .previousDefaultApplication
      }
    }

    let revBefore = settings.fileDefaultStatusRevision
    let failedMatches = try await settings.setPickViaAsDefaultForAllNonDefaultHandlers()

    XCTAssertEqual(failedMatches, [.fileExtension("png")])
    XCTAssertGreaterThan(settings.fileDefaultStatusRevision, revBefore)
    // .jpg and .jpeg deduplicated to a single claim; .txt skipped because already PickVia.
    XCTAssertEqual(mockDefaults.claimedMatches, [.fileExtension("jpg"), .fileExtension("pdf")])
    // Saved before await.
    XCTAssertEqual(persistedJPGPreviousBeforeClaim?.bundleIdentifier, "com.apple.Preview")

    // .jpg and .jpeg both recorded Preview and seeded Preview.
    let updatedJPG = try XCTUnwrap(settings.fileHandlers.first { $0.id == emptyJPG.id })
    let updatedJPEG = try XCTUnwrap(settings.fileHandlers.first { $0.id == disabledJPEG.id })
    XCTAssertEqual(updatedJPG.previousDefaultApplication?.bundleIdentifier, "com.apple.Preview")
    XCTAssertEqual(updatedJPG.applications, [FileApplicationChoice(bundleIdentifier: "com.apple.Preview", isIncluded: true)])
    XCTAssertEqual(updatedJPEG.previousDefaultApplication?.bundleIdentifier, "com.apple.Preview")
    XCTAssertEqual(updatedJPEG.applications, [FileApplicationChoice(bundleIdentifier: "com.apple.Preview", isIncluded: true)])

    // .pdf kept its existing included app (Preview) untouched while recording Acrobat as previous default.
    let updatedPDF = try XCTUnwrap(settings.fileHandlers.first { $0.id == populatedPDF.id })
    XCTAssertEqual(updatedPDF.previousDefaultApplication?.bundleIdentifier, "com.adobe.Acrobat")
    XCTAssertEqual(updatedPDF.applications, [FileApplicationChoice(bundleIdentifier: "com.apple.Preview", isIncluded: true)])

    // Failed .png rolled back previousDefaultApplication to nil.
    let updatedPNG = try XCTUnwrap(settings.fileHandlers.first { $0.id == failingPNG.id })
    XCTAssertNil(updatedPNG.previousDefaultApplication)

    // Failing a shared-UTType claim (.jpg + .jpeg) rolls back both handlers and returns both matches.
    let failJPG = FileHandler(name: ".jpg", matches: [.fileExtension("jpg")], applications: [])
    let failJPEG = FileHandler(name: ".jpeg", matches: [.fileExtension("jpeg")], applications: [])
    try settings.saveFileHandlers([failJPG, failJPEG])
    let sharedFailDefaults = MockFileDefaultHandlerService(initialStatuses: [
      .fileExtension("jpg"): .otherApp(previewDefault)
    ])
    sharedFailDefaults.shouldFailSetPickVia = true
    let sharedSettings = RoutingPolicySettings(
      store: RoutingPolicyStore(directory: root),
      fileCatalog: catalog,
      fileDefaultHandler: sharedFailDefaults
    )
    try sharedSettings.saveFileHandlers([failJPG, failJPEG])
    let sharedRevBefore = sharedSettings.fileDefaultStatusRevision
    let sharedFailed = try await sharedSettings.setPickViaAsDefaultForAllNonDefaultHandlers()
    XCTAssertEqual(sharedFailed, [.fileExtension("jpg"), .fileExtension("jpeg")])
    XCTAssertEqual(sharedSettings.fileDefaultStatusRevision, sharedRevBefore)
    XCTAssertTrue(sharedSettings.fileHandlers.allSatisfy { $0.previousDefaultApplication == nil })
  }

  private func makeRoot() throws -> URL {
    let root = URL(filePath: "/private/tmp", directoryHint: .isDirectory)
      .appending(path: "PickViaFileDefaultTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    return root
  }

  private func makeApplication(in root: URL, name: String, id: String) throws -> URL {
    let app = root.appending(path: name + ".app", directoryHint: .isDirectory)
    let binary = app.appending(path: "Contents/MacOS/Receiver")
    try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
    let info = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleExecutable": "Receiver"]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      .write(to: app.appending(path: "Contents/Info.plist"))
    try Data("Synthetic fixture".utf8).write(to: binary)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
    return app
  }
}

@MainActor
private final class MockFileDefaultHandlerService: FileDefaultHandlerServicing {
  private var statusesByKey: [String: FileDefaultStatus]
  var claimedMatches: [FileMatch] = []
  var restoredCalls: [(URL, FileMatch)] = []
  var shouldFailSetPickVia = false
  var failingSetPickViaMatches: Set<FileMatch> = []
  var shouldFailSetApplication = false
  var onSetPickViaAsDefault: ((FileMatch) -> Void)?
  var onSetDefaultApplication: ((URL, FileMatch) -> Void)?
  var suspendSetPickVia: (@MainActor () async -> Void)?
  var suspendSetApplication: (@MainActor () async -> Void)?

  init(initialStatuses: [FileMatch: FileDefaultStatus] = [:]) {
    var mapped: [String: FileDefaultStatus] = [:]
    for (match, status) in initialStatuses {
      mapped[Self.key(for: match)] = status
    }
    self.statusesByKey = mapped
  }

  private static func key(for match: FileMatch) -> String {
    match.contentType?.identifier ?? "ext:\(match.extensionName)"
  }

  func status(for match: FileMatch) -> FileDefaultStatus {
    statusesByKey[Self.key(for: match)] ?? .unknown
  }

  func setPickViaAsDefault(for match: FileMatch) async throws {
    onSetPickViaAsDefault?(match)
    if let suspendSetPickVia {
      await suspendSetPickVia()
    }
    if shouldFailSetPickVia || failingSetPickViaMatches.contains(match) {
      throw FileDefaultHandlerError.systemUpdateFailed
    }
    claimedMatches.append(match)
    statusesByKey[Self.key(for: match)] = .isPickVia
  }

  func setDefaultApplication(at applicationURL: URL, for match: FileMatch) async throws {
    onSetDefaultApplication?(applicationURL, match)
    if let suspendSetApplication {
      await suspendSetApplication()
    }
    if shouldFailSetApplication { throw FileDefaultHandlerError.systemUpdateFailed }
    let resolved = applicationURL.resolvingSymlinksInPath().standardizedFileURL
    restoredCalls.append((resolved, match))
    let bundleID = ApplicationInfoPlist.bundleIdentifier(at: resolved) ?? resolved.lastPathComponent
    let name = resolved.deletingPathExtension().lastPathComponent
    statusesByKey[Self.key(for: match)] = .otherApp(
      FileDefaultApplication(bundleIdentifier: bundleID, applicationPath: resolved.path, displayName: name)
    )
  }
}

@MainActor
private final class RecordingFileChooserPresenter: ChooserPresenting {
  var presentedRequests: [RoutingRequest] = []

  func captureChooserAnchor() -> ChooserAnchor? { nil }

  func present(
    request: RoutingRequest,
    applications: [RoutedApplication],
    targets: [RouteTarget],
    error: LaunchFailure?,
    onSelection: @escaping (RouteTarget.ID) -> Void,
    onCancel: @escaping () -> Void
  ) {
    presentedRequests.append(request)
  }

  func dismiss() {}
  func expectRoutedApplicationActivation(at applicationURL: URL) {}
}

private actor RecordingFileRouteLauncher: RouteLaunching {
  private(set) var launchedTargetIDs: [RouteTarget.ID] = []
  var launchCount: Int { launchedTargetIDs.count }

  func launch(
    url: URL,
    application: RoutedApplication,
    target: RouteTarget,
    discoveredChromiumProfile: RouteTarget?
  ) async throws {
    launchedTargetIDs.append(target.id)
  }
}
