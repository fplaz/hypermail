import Foundation
import XCTest
@testable import HypermailCore

final class MailboxTests: XCTestCase {
    func testSplitRequiresInboxAndImportanceOnSameMessage() {
        let thread = MailThread(id: "x", messages: [
            message("archived-important", labels: ["IMPORTANT"]),
            message("current", labels: ["INBOX", "UNREAD"])
        ])
        XCTAssertEqual(thread.split, .other)
        XCTAssertEqual(
            MailThread(id: "y", messages: [message("both", labels: ["INBOX", "IMPORTANT"])]).split,
            .important
        )
        XCTAssertNil(MailThread(id: "z", messages: [message("archived", labels: ["IMPORTANT"])]).split)
    }

    func testMarkDoneAndUndoPreserveUnrelatedLabelsAndNewMessages() {
        var thread = MailThread(id: "x", messages: [
            message("first", labels: ["IMPORTANT", "INBOX", "STARRED"]),
            message("older", labels: ["IMPORTANT"]),
            message("second", labels: ["INBOX", "Label_3"])
        ])
        let edits = thread.changes(for: .done)
        XCTAssertEqual(Set(edits.map(\.messageID)), ["first", "second"])

        thread.apply(edits)
        XCTAssertNil(thread.split)
        XCTAssertTrue(MailboxView.done.includes(thread))
        thread.messages.append(message("arrived", labels: ["INBOX", "Label_17"]))

        thread.apply(edits.map(\.inverse))
        XCTAssertEqual(thread.split, .important)
        XCTAssertEqual(thread.messages.first { $0.id == "older" }?.labels, ["IMPORTANT"])
        XCTAssertEqual(thread.messages.first { $0.id == "first" }?.labels, ["IMPORTANT", "INBOX", "STARRED"])
        XCTAssertEqual(thread.messages.first { $0.id == "arrived" }?.labels, ["INBOX", "Label_17"])
    }

    func testBackRestoresSelectionAndIndependentAnchors() {
        var navigation = MailboxNavigation()
        navigation.select("focused")
        navigation.scroll(to: "anchor")
        navigation.open("focused")
        navigation.back()
        XCTAssertNil(navigation.threadID)
        XCTAssertEqual(navigation.selection, "focused")
        XCTAssertEqual(navigation.anchor, "anchor")

        navigation.show(.inbox(.other))
        navigation.select("other-focused")
        navigation.scroll(to: "other-anchor")
        navigation.show(.inbox(.important))
        XCTAssertEqual(navigation.selection, "focused")
        XCTAssertEqual(navigation.anchor, "anchor")
        navigation.show(.inbox(.other))
        XCTAssertEqual(navigation.anchor, "other-anchor")
    }

    func testRemovalAdvancesToNextRowAndLastRowFallsBack() {
        var navigation = MailboxNavigation()
        navigation.open("middle")
        navigation.reconcile(previous: ["first", "middle", "last"], current: ["first", "last"])
        XCTAssertNil(navigation.threadID)
        XCTAssertEqual(navigation.selection, "last")
        navigation.reconcile(previous: ["first", "last"], current: ["first"])
        XCTAssertEqual(navigation.selection, "first")
    }

    func testTextFallbackShowsContentWithoutActiveMarkup() {
        let html = """
        <head><title>document</title></head><p>A &amp; B &#x2014; hello</p>
        <script src="https://invalid.example/test">ignore this text</script><p>Next<br>line</p>
        """
        let body = MailText.plainText(fromHTML: html)
        XCTAssertTrue(body.contains("A & B — hello"))
        XCTAssertTrue(body.contains("Next\nline"))
        XCTAssertFalse(body.contains("ignore"))
        XCTAssertFalse(body.contains("invalid.example"))
        XCTAssertEqual(MailText.decodeBody(Base64URL.encode(Data("Gmail 🙂".utf8))), "Gmail 🙂")
    }

    private func message(_ id: String, labels: Set<String>) -> MailMessage {
        MailMessage(id: id, labels: labels, sender: "Example", subject: "Subject", date: Date(timeIntervalSince1970: 10))
    }
}
