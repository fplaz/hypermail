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

    func testMarkUnreadSetsUnreadWithoutTogglingAnUnreadThreadBack() {
        var thread = MailThread(id: "x", messages: [
            message("a", labels: ["INBOX"]),
            message("b", labels: ["INBOX", "STARRED"]),
            message("c", labels: ["DRAFT"])
        ])

        let edits = thread.changes(for: .markUnread)
        XCTAssertEqual(edits, [LabelChange(messageID: "b", label: "UNREAD", add: true, isManualUnread: true)])
        thread.apply(edits)
        XCTAssertTrue(thread.isUnread)
        XCTAssertEqual(thread.knownUnreadCount, 0)
        XCTAssertTrue(thread.changes(for: .markUnread).isEmpty)
        XCTAssertEqual(thread.changes(for: .toggleUnread), edits.map(\.inverse))
        XCTAssertEqual(thread.messages[1].labels, ["INBOX", "STARRED", "UNREAD"])
    }

    func testManualUnreadSurvivesCacheReloadAndSyncUntilItsLabelIsCleared() throws {
        let read = message("a", labels: ["INBOX"])
        let manuallyUnread = message("a", labels: ["INBOX", "UNREAD"])
        let incomingUnread = message("b", labels: ["INBOX", "UNREAD"])
        var thread = MailThread(id: "x", messages: [read])
        thread.apply(thread.changes(for: .toggleUnread))

        let cached = try JSONDecoder().decode(MailThread.self, from: JSONEncoder().encode(thread))
        XCTAssertTrue(cached.isUnread)
        XCTAssertEqual(cached.knownUnreadCount, 0)

        let synced = MailThread(id: "x", messages: [manuallyUnread, incomingUnread])
        XCTAssertEqual(synced.knownUnreadCount, 2)
        var merged = synced.preservingManualUnread(from: cached)
        XCTAssertEqual(merged.knownUnreadCount, 1)

        let markRead = merged.changes(for: .toggleUnread)
        merged.apply(markRead)
        XCTAssertFalse(merged.isUnread)
        merged.apply(markRead.map(\.inverse))
        XCTAssertTrue(merged.isUnread)
        XCTAssertEqual(merged.knownUnreadCount, 1)

        let cleared = MailThread(id: "x", messages: [read]).preservingManualUnread(from: cached)
        let markedAgainElsewhere = MailThread(id: "x", messages: [manuallyUnread]).preservingManualUnread(from: cleared)
        XCTAssertEqual(markedAgainElsewhere.knownUnreadCount, 1)
    }

    func testUnreadCountTracksMessageLabelChanges() {
        var thread = MailThread(id: "x", messages: [
            message("a", labels: ["INBOX"]),
            message("b", labels: ["INBOX", "UNREAD"]),
            message("c", labels: ["INBOX", "UNREAD"])
        ])

        XCTAssertEqual(thread.unreadCount, 2)
        thread.apply([LabelChange(messageID: "b", label: "UNREAD", add: false)])
        XCTAssertEqual(thread.unreadCount, 1)
        thread.apply(thread.changes(for: .toggleUnread))
        XCTAssertEqual(thread.unreadCount, 0)
    }

    func testLastInboxSplitSurvivesMailboxNavigation() {
        var navigation = MailboxNavigation()
        XCTAssertEqual(navigation.lastInboxSplit, .important)
        navigation.show(.inbox(.other))
        navigation.show(.sent)
        navigation.show(.search)
        XCTAssertEqual(navigation.lastInboxSplit, .other)
        navigation.show(.inbox(.important))
        XCTAssertEqual(navigation.lastInboxSplit, .important)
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

    func testSnoozePresetsKeepLocalNineAMAcrossDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let saturday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 22)))

        for (preset, day) in zip(SnoozePreset.allCases, [8, 9, 10, 9]) {
            let expected = calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: 9))
            XCTAssertEqual(preset.date(relativeTo: saturday, calendar: calendar), expected)
        }
    }

    func testNextWeekUsesTheFirstMondayAfterToday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let sunday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 6)))
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7)))

        XCTAssertEqual(SnoozePreset.nextWeek.date(relativeTo: sunday, calendar: calendar),
                       calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9)))
        XCTAssertEqual(SnoozePreset.nextWeek.date(relativeTo: monday, calendar: calendar),
                       calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 9)))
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
