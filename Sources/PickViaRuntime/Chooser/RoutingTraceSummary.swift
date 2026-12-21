import PickViaCore

package extension RoutingDecision.Trace {
  var exceptionSummary: String {
    if let exceptionName { return L10n.tr("Matched exception: {0}", exceptionName) }
    if explanation == .userRequestedChooser { return L10n.tr("The chooser was requested for this item.") }
    return L10n.tr("No exception matched. Using the usual action.")
  }

  var issueSummary: String? {
    switch explanation {
    case .configuredAction, .userRequestedChooser: nil
    case .targetUnavailable: L10n.tr("The configured app is unavailable.")
    case .webmailCannotCompose: L10n.tr("The webmail destination could not create a draft.")
    case .noEligibleTargets: L10n.tr("No available apps match this rule.")
    }
  }
}
