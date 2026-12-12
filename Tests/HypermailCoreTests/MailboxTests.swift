import Foundation
import Testing

@testable import HypermailCore

@Suite("Mailbox rules and navigation")
struct MailboxTests {
    @Test("Split requires INBOX and IMPORTANT on the same message")
    func splitRequiresInboxAndImportanceOnSameMessage() {
        let thread = MailThread(
            id: "x",
            messages: [
                message("archived-important", labels: ["IMPORTANT"]),
                message("current", labels: ["INBOX", "UNREAD"])
            ])
        #expect(thread.split == .other)
        #expect(MailThread(id: "y", messages: [message("both", labels: ["INBOX", "IMPORTANT"])]).split == .important)
        #expect(MailThread(id: "z", messages: [message("archived", labels: ["IMPORTANT"])]).split == nil)
    }

    @Test("Splits are numbered from 1 in display order for ⌘-number shortcuts")
    func splitShortcutNumbers() {
        #expect(InboxSplit.important.shortcutNumber == 1)
        #expect(InboxSplit.other.shortcutNumber == 2)
        #expect(InboxSplit.allCases.compactMap(\.shortcutNumber) == Array(1...min(9, InboxSplit.allCases.count)))
    }

    @Test("Mark done and undo preserve unrelated labels and new messages")
    func markDoneAndUndoPreserveUnrelatedLabelsAndNewMessages() {
        var thread = MailThread(
            id: "x",
            messages: [
                message("first", labels: ["IMPORTANT", "INBOX", "STARRED"]),
                message("older", labels: ["IMPORTANT"]),
                message("second", labels: ["INBOX", "Label_3"])
            ])
        let edits = thread.changes(for: .done)
        #expect(Set(edits.map(\.messageID)) == ["first", "second"])

        thread.apply(edits)
        #expect(thread.split == nil)
        #expect(MailboxView.done.includes(thread))
        thread.messages.append(message("arrived", labels: ["INBOX", "Label_17"]))

        thread.apply(edits.map(\.inverse))
        #expect(thread.split == .important)
        #expect(thread.messages.first { $0.id == "older" }?.labels == ["IMPORTANT"])
        #expect(thread.messages.first { $0.id == "first" }?.labels == ["IMPORTANT", "INBOX", "STARRED"])
        #expect(thread.messages.first { $0.id == "arrived" }?.labels == ["INBOX", "Label_17"])
    }

    @Test("Back restores the selection and each mailbox keeps its own anchor")
    func backRestoresSelectionAndIndependentAnchors() {
        var navigation = MailboxNavigation()
        navigation.select("focused")
        navigation.scroll(to: "anchor")
        navigation.open("focused")
        navigation.back()
        #expect(navigation.threadID == nil)
        #expect(navigation.selection == "focused")
        #expect(navigation.anchor == "anchor")

        navigation.show(.inbox(.other))
        navigation.select("other-focused")
        navigation.scroll(to: "other-anchor")
        navigation.show(.inbox(.important))
        #expect(navigation.selection == "focused")
        #expect(navigation.anchor == "anchor")
        navigation.show(.inbox(.other))
        #expect(navigation.anchor == "other-anchor")
    }

    @Test("Mark unread sets UNREAD without toggling an unread thread back")
    func markUnreadSetsUnreadWithoutTogglingAnUnreadThreadBack() {
        var thread = MailThread(
            id: "x",
            messages: [
                message("a", labels: ["INBOX"]),
                message("b", labels: ["INBOX", "STARRED"]),
                message("c", labels: ["DRAFT"])
            ])

        let edits = thread.changes(for: .markUnread)
        #expect(edits == [LabelChange(messageID: "b", label: "UNREAD", add: true, isManualUnread: true)])
        thread.apply(edits)
        #expect(thread.isUnread)
        #expect(thread.knownUnreadCount == 0)
        #expect(thread.changes(for: .markUnread).isEmpty)
        #expect(thread.changes(for: .toggleUnread) == edits.map(\.inverse))
        #expect(thread.messages[1].labels == ["INBOX", "STARRED", "UNREAD"])
    }

    @Test("Manual unread survives cache reload and sync until its label is cleared")
    func manualUnreadSurvivesCacheReloadAndSyncUntilItsLabelIsCleared() throws {
        let read = message("a", labels: ["INBOX"])
        let manuallyUnread = message("a", labels: ["INBOX", "UNREAD"])
        let incomingUnread = message("b", labels: ["INBOX", "UNREAD"])
        var thread = MailThread(id: "x", messages: [read])
        thread.apply(thread.changes(for: .toggleUnread))

        let cached = try JSONDecoder().decode(MailThread.self, from: JSONEncoder().encode(thread))
        #expect(cached.isUnread)
        #expect(cached.knownUnreadCount == 0)

        let synced = MailThread(id: "x", messages: [manuallyUnread, incomingUnread])
        #expect(synced.knownUnreadCount == 2)
        var merged = synced.preservingManualUnread(from: cached)
        #expect(merged.knownUnreadCount == 1)

        let markRead = merged.changes(for: .toggleUnread)
        merged.apply(markRead)
        #expect(!merged.isUnread)
        merged.apply(markRead.map(\.inverse))
        #expect(merged.isUnread)
        #expect(merged.knownUnreadCount == 1)

        let cleared = MailThread(id: "x", messages: [read]).preservingManualUnread(from: cached)
        let markedAgainElsewhere = MailThread(id: "x", messages: [manuallyUnread]).preservingManualUnread(from: cleared)
        #expect(markedAgainElsewhere.knownUnreadCount == 1)
    }

    @Test("Unread count tracks message label changes")
    func unreadCountTracksMessageLabelChanges() {
        var thread = MailThread(
            id: "x",
            messages: [
                message("a", labels: ["INBOX"]),
                message("b", labels: ["INBOX", "UNREAD"]),
                message("c", labels: ["INBOX", "UNREAD"])
            ])

        #expect(thread.unreadCount == 2)
        thread.apply([LabelChange(messageID: "b", label: "UNREAD", add: false)])
        #expect(thread.unreadCount == 1)
        thread.apply(thread.changes(for: .toggleUnread))
        #expect(thread.unreadCount == 0)
    }

    @Test("Last inbox split survives mailbox navigation")
    func lastInboxSplitSurvivesMailboxNavigation() {
        var navigation = MailboxNavigation()
        #expect(navigation.lastInboxSplit == .important)
        navigation.show(.inbox(.other))
        navigation.show(.sent)
        navigation.show(.search)
        #expect(navigation.lastInboxSplit == .other)
        navigation.show(.inbox(.important))
        #expect(navigation.lastInboxSplit == .important)
    }

    @Test("Removal advances to the next row and the last row falls back")
    func removalAdvancesToNextRowAndLastRowFallsBack() {
        var navigation = MailboxNavigation()
        navigation.open("middle")
        navigation.reconcile(previous: ["first", "middle", "last"], current: ["first", "last"])
        #expect(navigation.threadID == nil)
        #expect(navigation.selection == "last")
        navigation.reconcile(previous: ["first", "last"], current: ["first"])
        #expect(navigation.selection == "first")
    }

    @Test("Snooze presets keep local 9 AM across daylight saving")
    func snoozePresetsKeepLocalNineAMAcrossDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let saturday = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 22)))

        for (preset, day) in zip(SnoozePreset.allCases, [8, 9, 10, 9]) {
            let expected = calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: 9))
            #expect(preset.date(relativeTo: saturday, calendar: calendar) == expected)
        }
    }

    @Test("Next week uses the first Monday after today")
    func nextWeekUsesTheFirstMondayAfterToday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let sunday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 6)))
        let monday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7)))

        #expect(
            SnoozePreset.nextWeek.date(relativeTo: sunday, calendar: calendar)
                == calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9)))
        #expect(
            SnoozePreset.nextWeek.date(relativeTo: monday, calendar: calendar)
                == calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 9)))
    }

    @Test("Plain-text fallback shows content without active markup")
    func textFallbackShowsContentWithoutActiveMarkup() {
        let html = """
            <head><title>document</title></head><p>A &amp; B &#x2014; hello</p>
            <script src="https://invalid.example/test">ignore this text</script><p>Next<br>line</p>
            """
        let body = MailText.plainText(fromHTML: html)
        #expect(body.contains("A & B — hello"))
        #expect(body.contains("Next\nline"))
        #expect(!body.contains("ignore"))
        #expect(!body.contains("invalid.example"))
        #expect(MailText.decodeBody(Base64URL.encode(Data("Gmail 🙂".utf8))) == "Gmail 🙂")
    }

    private func message(_ id: String, labels: Set<String>) -> MailMessage {
        MailMessage(
            id: id, labels: labels, sender: "Example", subject: "Subject", date: Date(timeIntervalSince1970: 10))
    }

    @Test("Threads cached before reply headers were synced still decode")
    func oldCacheFormatDecodes() throws {
        let json = """
            [{"id":"t","gmailHistoryID":"7","messages":[{"id":"m","labels":["INBOX","UNREAD"],
              "sender":"Alice <alice@example.com>","recipient":"me@example.com","subject":"Hi",
              "date":721692800,"snippet":"Hello"}]}]
            """
        let threads = try JSONDecoder().decode([MailThread].self, from: Data(json.utf8))
        let message = try #require(threads.first?.messages.first)
        #expect(message.sender == "Alice <alice@example.com>")
        #expect(message.isUnread)
        #expect(message.cc == nil)
        #expect(message.replyTo == nil)
        #expect(message.messageID == nil)
        #expect(message.references == nil)

        let reencoded = try JSONDecoder().decode([MailThread].self, from: JSONEncoder().encode(threads))
        #expect(reencoded == threads)
    }
}
