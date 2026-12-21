import PickViaCore
import PickViaRuntime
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
