import Foundation

extension GmailAPI {
    /// Creates a user label that shows in Gmail's label list and on conversations.
    public func createLabel(named name: String) async throws -> GmailLabel {
        struct Body: Encodable {
            let name: String
            let labelListVisibility = "labelShow"
            let messageListVisibility = "show"
        }
        let body = try JSONEncoder().encode(Body(name: name))
        return try await decode(GmailLabel.self, path: ["labels"], body: body)
    }
}

extension GmailLabel {
    /// A label name as the user typed it, trimmed, or nil if nothing is left.
    public static func cleanName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The label called `name` in `labels`, ignoring case, as Gmail does when it checks for duplicates.
    public static func named(_ name: String, in labels: [GmailLabel]) -> GmailLabel? {
        guard let name = cleanName(name) else { return nil }
        return labels.first { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
    }

    /// User labels sorted the way Hypermail lists them.
    public static func sorted(_ labels: [GmailLabel]) -> [GmailLabel] {
        labels.filter { $0.type == "user" }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

extension MailThread {
    /// Whether the conversation carries `label`, by label ID. Messages that can't take labels don't count.
    public func hasLabel(_ label: String) -> Bool {
        messages.contains { $0.labels.contains(label) && $0.labels.isDisjoint(with: ["DRAFT", "TRASH", "SPAM"]) }
    }

    /// Whether the conversation has a message that can take a label.
    public var canTakeLabels: Bool {
        messages.contains { $0.labels.isDisjoint(with: ["DRAFT", "TRASH", "SPAM"]) }
    }
}
