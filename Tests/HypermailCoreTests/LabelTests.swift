import Foundation
import Testing

@testable import HypermailCore

@Suite("Labels")
struct LabelTests {
    private func thread(_ labels: [Set<String>]) -> MailThread {
        MailThread(
            id: "t",
            messages: labels.enumerated().map { index, labels in
                MailMessage(
                    id: "m\(index)", labels: labels, sender: "a@example.com", subject: "Hi",
                    date: Date(timeIntervalSince1970: Double(index)), snippet: "")
            })
    }

    @Test("Adding a label marks every message that lacks it, skipping drafts")
    func addLabel() {
        let conversation = thread([["INBOX"], ["INBOX", "Label_1"], ["DRAFT"]])
        #expect(
            conversation.changes(for: .addLabel("Label_1")) == [
                LabelChange(messageID: "m0", label: "Label_1", add: true)
            ])
    }

    @Test("Removing a label clears it from every message that has it")
    func removeLabel() {
        let conversation = thread([["Label_1"], ["INBOX", "Label_1"], ["INBOX"]])
        #expect(
            conversation.changes(for: .removeLabel("Label_1")) == [
                LabelChange(messageID: "m0", label: "Label_1", add: false),
                LabelChange(messageID: "m1", label: "Label_1", add: false)
            ])
        #expect(conversation.hasLabel("Label_1"))
        #expect(!conversation.hasLabel("Label_2"))
    }

    @Test("A draft-only conversation can't take labels")
    func draftOnly() {
        #expect(!thread([["DRAFT"]]).canTakeLabels)
        #expect(thread([["DRAFT"], ["SENT"]]).canTakeLabels)
    }

    @Test("Names are trimmed, matched without case, and user labels sort by name")
    func names() {
        let labels = [
            GmailLabel(id: "2", name: "travel"), GmailLabel(id: "1", name: "Receipts"),
            GmailLabel(id: "INBOX", name: "INBOX", type: "system")
        ]
        #expect(GmailLabel.cleanName("  Work  ") == "Work")
        #expect(GmailLabel.cleanName(" \n ") == nil)
        #expect(GmailLabel.named(" TRAVEL ", in: labels)?.id == "2")
        #expect(GmailLabel.named("Taxes", in: labels) == nil)
        #expect(GmailLabel.sorted(labels).map(\.id) == ["1", "2"])
    }

    @Test("Create posts a visible label and returns Gmail's copy")
    func create() async throws {
        let log = CallLog()
        let api = fakeGmail(log) { _ in (#"{"id":"Label_9","name":"Work","type":"user"}"#, 200) }
        let label = try await api.createLabel(named: "Work")
        #expect(label == GmailLabel(id: "Label_9", name: "Work"))
        #expect(
            await log.calls == [
                #"POST labels {"labelListVisibility":"labelShow","messageListVisibility":"show","name":"Work"}"#
            ])
    }

    @Test("Create reports a name Gmail already has as HTTP 409")
    func createDuplicate() async throws {
        let api = fakeGmail(CallLog()) { _ in (#"{"error":{"code":409}}"#, 409) }
        await #expect(throws: GmailError.http(409)) { try await api.createLabel(named: "Work") }
    }
}
