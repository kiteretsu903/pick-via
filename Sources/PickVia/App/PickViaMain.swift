import AppKit
import PickViaCore
import PickViaRuntime

private extension PickViaShortcutKind {
  var routeKind: RouteKind {
    switch self {
    case .browser: .web
    case .mail: .mail
    }
  }
}

@main
enum PickViaMain {
  @MainActor
  static func main() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    let model = delegate.model
    let actions = PickViaShortcutActions(
      destinations: { [weak model] kind in
        guard let model else {
          throw PickViaShortcutFailure(message: "PickVia routing is unavailable.")
        }
        return model.shortcutDestinationItems(for: kind.routeKind).map {
          PickViaShortcutDestination(id: $0.id, name: $0.name)
        }
      },
      open: { [weak model] kind, targetID, url in
        guard let model else {
          throw PickViaShortcutFailure(message: "PickVia routing is unavailable.")
        }
        do {
          try await model.openShortcutURL(url, in: targetID, kind: kind.routeKind)
        } catch let error as LaunchFailure {
          throw PickViaShortcutFailure(message: error.message)
        }
      }
    )
    actions.register()
    app.delegate = delegate
    app.run()
  }
}
