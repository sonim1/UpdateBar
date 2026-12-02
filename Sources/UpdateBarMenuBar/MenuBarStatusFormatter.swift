import Foundation
import UpdateBarCore

public struct MenuBarState: Equatable {
    public var title: String
    public var badgeValue: String?
    public var outdatedItems: [StatusItem]
    public var approvalItems: [StatusItem]
    public var errorItems: [StatusItem]
    public var okItems: [StatusItem]
    public var allItems: [StatusItem]

    public var isEmpty: Bool {
        allItems.isEmpty && outdatedItems.isEmpty && approvalItems.isEmpty
            && errorItems.isEmpty && okItems.isEmpty
    }

    public var needsAttentionCount: Int {
        approvalItems.count + errorItems.count
    }

    public var needsAttentionSummary: String? {
        switch needsAttentionCount {
        case 0:
            nil
        case 1:
            "1 needs attention"
        default:
            "\(needsAttentionCount) need attention"
        }
    }

    public init(
        title: String,
        badgeValue: String?,
        outdatedItems: [StatusItem],
        approvalItems: [StatusItem],
        errorItems: [StatusItem],
        okItems: [StatusItem],
        allItems: [StatusItem] = []
    ) {
        self.title = title
        self.badgeValue = badgeValue
        self.outdatedItems = outdatedItems
        self.approvalItems = approvalItems
        self.errorItems = errorItems
        self.okItems = okItems
        self.allItems = allItems
    }
}

public struct MenuBarStatusFormatter: Sendable {
    public init() {}

    public func makeState(
        from snapshot: StatusSnapshot,
        approvalsByItemID: [String: [CommandApprovalStatus]] = [:]
    ) -> MenuBarState {
        let approvals = snapshot.items.filter { item in
            if let approvalStatuses = approvalsByItemID[item.id] {
                return approvalStatuses.contains { !$0.approved }
            }
            return item.status == .untrusted
        }
        let approvalIDs = Set(approvals.map(\.id))
        let outdated = snapshot.items.filter {
            $0.status == .outdated && !approvalIDs.contains($0.id)
        }
        let errors = snapshot.items.filter { $0.status == .error }
        let ok = snapshot.items.filter { $0.status == .ok && !approvalIDs.contains($0.id) }
        let updateCount = outdated.count
        let needsAttention = !approvals.isEmpty || !errors.isEmpty

        return MenuBarState(
            title: snapshot.items.isEmpty
                ? "No tracked items"
                : title(updateCount: updateCount, needsAttention: needsAttention),
            badgeValue: badgeValue(updateCount: updateCount, needsAttention: needsAttention),
            outdatedItems: outdated,
            approvalItems: approvals,
            errorItems: errors,
            okItems: ok,
            allItems: snapshot.items
        )
    }

    private func title(updateCount: Int, needsAttention: Bool) -> String {
        switch updateCount {
        case 0:
            needsAttention ? "Needs attention" : "Up to date"
        case 1:
            "1 update"
        default:
            "\(updateCount) updates"
        }
    }

    private func badgeValue(updateCount: Int, needsAttention: Bool) -> String? {
        if updateCount > 0 {
            return "\(updateCount)"
        }
        return needsAttention ? "!" : nil
    }
}
