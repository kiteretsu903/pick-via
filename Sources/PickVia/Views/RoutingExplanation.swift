import PickViaCore
import SwiftUI

struct RoutingDecisionSummary: View {
  let decision: RoutingDecision
  let names: [RouteTarget.ID: String]

  var body: some View {
    Text(decision.trace.exceptionSummary)
    switch decision.outcome {
    case .open(let id):
      Text(L10n.tr("Opens directly in {0}", names[id] ?? id)).fontWeight(.medium)
    case .choose:
      Text(L10n.tr("Shows the chooser")).fontWeight(.medium)
    }
    if let issue = decision.trace.issueSummary { Text(issue) }
  }
}

extension RoutingDecision.Trace {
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
