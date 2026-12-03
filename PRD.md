# Hypermail Product Requirements Document

**Status** Draft for product review  
**Updated** 3 December 2026  
**Release** V1 for personal use

Hypermail is a native macOS email client for the owner's everyday Gmail use after switching from Superhuman. The main window shows two tabs across the top, Important and Other, with a conversation list below. Opening a conversation replaces the list with the thread. The core workflow is to read or reply, mark the thread Done, and return to the list using familiar shortcuts. The app connects directly to Google for sign-in and Gmail operations. Gmail holds the authoritative mailbox, and the Mac keeps an on-device cache. Hypermail has no hosted application backend, relay, or mailbox service.

## Personal use and product goals

V1 is for one user on their own Mac. The product succeeds when Hypermail can replace Superhuman for the owner's daily Gmail triage. A future release to other people remains a separate product decision.

- Prioritize the inbox and thread interface, real Gmail connection, and the keyboard loop for opening, reading, replying, marking Done or unread, advancing, and returning to the list.
- Make everyday navigation feel immediate on a warm cache and surface the difference between local work and changes confirmed by Gmail.
- Give users confidence that drafts survive interruptions and that a send with an uncertain outcome will never be retried automatically.
- Work with personal Gmail and Gmail-enabled Google Workspace accounts, including custom-domain addresses where the administrator permits access.

The working environment is a local Xcode build on Apple silicon with macOS 15 or later. The first milestone connects one Gmail mailbox. Initialize the two default splits for every account on connection so the same behavior applies when account switching is added.

## Superhuman Mail research and product implications

The benchmark uses Superhuman's official Mac shortcut guide and product help. Hypermail adopts the navigation model, visual restraint, and keyboard rhythm with its own typography, colors, spacing, and visual assets.

| Workflow | Superhuman Mail behavior | Hypermail decision |
| --- | --- | --- |
| Commands and shortcuts | Superhuman exposes actions by name and provides shortcuts for navigating and handling mail. | Match familiar shortcuts for supported workflows. The contextual command palette also serves as a shortcut guide. [Superhuman Mac shortcuts](https://superhuman.com/mail/shortcuts) |
| Inbox triage | Mark Done archives a conversation, and a combined send action also marks it Done. | Use **Mark Done** throughout the interface. Build it in the first milestone and add **Send and Mark Done** once sending and recovery are reliable. [Mark Done](https://help.superhuman.com/hc/en-us/articles/47439134613773-Mark-Done) |
| Split Inbox | Superhuman places its inbox splits across the top. | Every new Gmail inbox starts with **Important** and **Other**, in that order. The Gmail `IMPORTANT` label decides which split an inbox conversation belongs to. [Default Split Inbox](https://help.superhuman.com/hc/en-us/articles/46005619081101-Default-Split-Inbox), [Gmail importance markers](https://support.google.com/mail/answer/186543) |
| Search and offline work | Search supports operators and recent offline results. Offline Access documents cached mail and sending after reconnection. | Show cached matches immediately, then merge Gmail results. Let users deliberately queue a send offline and show its delivery state. [Search](https://help.superhuman.com/hc/en-us/articles/46005672652301-Search), [Offline Access](https://help.superhuman.com/hc/en-us/articles/46005499629325-Offline-Access) |
| Undo and reusable replies | Superhuman offers a short Undo window and Snippets for reusable text. | Hold a send locally before submitting it to Gmail. Add personal snippets once the compose and draft flows are reliable. [Undo](https://help.superhuman.com/hc/en-us/articles/46005666743309-Undo), [Snippets](https://help.superhuman.com/hc/en-us/articles/46005686571149-Snippets) |
| Reminders and scheduled send | Remind Me resurfaces threads and can cancel when a reply arrives. Scheduled messages have a dedicated view. | A later local reminder can resurface a conversation in Hypermail. Scheduled send remains a separate feature decision. [Remind Me](https://help.superhuman.com/hc/en-us/articles/46005666142733-Remind-Me), [Scheduled Folder](https://new.superhuman.com/scheduled-folder-79741) |

## Release scope

| Milestone | Deliverables |
| --- | --- |
| First working build | Local macOS app, connect one Gmail account, load real mail into Important and Other, open a full thread, return to the original list, switch splits, mark Done or unread, undo triage, and expose the core actions in the command palette. Review look and feel on the owner's Mac. |
| V1 daily use | Incremental sync and reconnect, Gmail-compatible command coverage, compose and reply, attachments, Gmail drafts, Undo Send, Send and Mark Done, local and remote search, offline reading and outbox, account removal, and keyboard accessibility. |
| Later | Account switching with separate local stores, smarter importance decisions, custom inbox views, personal snippets, and local snooze and follow-up reminders. Calendar, AI, and scheduled send require their own feature decisions. |

## V1 workflows and acceptance criteria

### Sign in and reach the first inbox

1. **Add Gmail Account** opens Google sign-in in the default browser from the welcome screen, which explains Gmail access and local storage. After consent, show the connected address and mailbox loading progress. Initialize **Important** first and **Other** second, select Important by default, and render the first usable page while older items load.
2. Handle consent cancellation, blocked Workspace access, a Google account without Gmail, and transient network failure with distinct messages and recovery actions. Reconnect keeps the cache and local work only when the Google account identifier matches. The first build supports connecting a different account after the existing one is removed explicitly.
3. Settings show the connected address, last successful sync, cache usage, and pending work. Disconnect warns about unsynced drafts and queued sends, stops network jobs, revokes access where reachable, and deletes local tokens, cache, and account settings. If Google revocation cannot complete, local deletion still completes and Settings offers a link to remove access in Google Account settings. [Google desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app)

**Acceptance** The owner's Gmail account loads real mail and opens on Important with Other adjacent. A blocked or cancelled sign-in leaves a usable welcome screen. Disconnect followed by relaunch presents the welcome screen and exposes no prior mail or pending work.

### Split inbox and conversation navigation

- The app displays one primary view at a time. The inbox list spans the window beneath the two split tabs, and the thread view takes over the same content area. Use an uncluttered toolbar, compact rows, a clear unread indicator, and a comfortably bounded reading column for long messages. Each list row shows participants, subject, time, and a preview. A row click or Return opens the full thread, focused on the last unread message or the newest message if all are read.
- A visible Back control or Escape at the thread level restores the originating list, split, scroll position, and selection when the row is still available. The list keeps separate scroll and selection state for each split. If sync removed or moved the selected row, focus the closest remaining row. For a thread opened from search or another mailbox view, Back restores that originating view.
- An inbox conversation qualifies only while at least one message carries `INBOX`. Put it in **Important** if at least one message carries both `INBOX` and `IMPORTANT`. Put it in **Other** otherwise. Each conversation appears in at most one split. Read and unread conversations appear in either split as eligible. Gmail label changes can move a thread on its next sync. A thread with no inbox messages appears in neither split, even if some messages still carry `IMPORTANT`. Both tabs stay visible when empty. [Gmail importance markers](https://support.google.com/mail/answer/186543), [Gmail message and thread labels](https://developers.google.com/workspace/gmail/api/guides/labels)
- Reach Done, All Mail, Sent, Drafts, Starred, Spam, Trash, and existing Gmail labels through the command palette, native menus, or a toolbar mailbox menu. Each destination opens as a full list. Done shows archived conversations. Search continues to find archived mail.

**Acceptance** Connect an inbox containing read, unread, Important, Other, and archived conversations, including a thread whose only `IMPORTANT` message has already been archived. Confirm each eligible thread appears in exactly one tab, and the mixed-label thread goes to Other. Open a thread with the mouse and with Return. Back and Escape each restore the originating list and its scroll and focus. Change importance in Gmail and confirm the thread moves once Hypermail syncs.

### Mark Done and other triage actions

- **Mark Done** removes `INBOX` from the conversation's current inbox messages. It removes the row from the split immediately and preserves message content and unrelated labels. In the list it selects the next visible row, falling back to the previous row at the end. In the thread view it returns to the originating list and focuses the next remaining row if the action removed the current row. New incoming mail can return a Done conversation to the appropriate split when Gmail applies `INBOX`. [Superhuman Mark Done](https://help.superhuman.com/hc/en-us/articles/47439134613773-Mark-Done), [Gmail message and thread labels](https://developers.google.com/workspace/gmail/api/guides/labels)
- **Mark Not Done** moves an archived conversation back to the inbox. Also support marking read or unread, starring, applying or removing existing labels, moving to Trash or Spam, and restoring. Support eligible single and bulk actions from menus and the palette. Use an Undo affordance for reversible actions.
- Use reversible label changes and Gmail Trash. A short Undo affordance applies to explicit triage actions. If a change already reached Gmail, Undo submits a compensating action for the original affected messages. Preserve unrelated label changes and any messages that arrived later. If the original action fails permanently, reconcile with Gmail and clearly surface the failure.

**Acceptance** Mark a thread Done from each split and from the thread view. Confirm it leaves both splits and remains searchable, then undo and confirm only its original inbox membership is restored. Verify Mark Not Done, a new reply reopening the conversation, and a 20-conversation keyboard triage pass with predictable selection after each action. Distinguish an empty split, loading, and a stale offline view.

### Use commands and navigate by keyboard

The palette opens with **⌘K** and lists actions valid for the current account, view, selection, or composer. It matches action names and common synonyms, including **Archive** as a search alias for **Mark Done**, shows shortcuts, and returns focus to the previous surface on Escape. The same actions are available from native menus or visible controls. **Shortcuts** opens the complete Hypermail command reference from the palette.

| Key | Action |
| --- | --- |
| ⌘K and `/` | Open the command palette or focus mailbox search when browsing |
| `G` then `I` or `G` then `O` | Jump directly to Important or Other |
| `J` or `K` | Move to the next or previous conversation in the current list or thread view |
| Return and Escape | Open the selected thread from a list or go back from the thread |
| `E` and `⇧E` | Mark Done or Mark Not Done |
| `U` and `Z` | Toggle read state or undo the last reversible action |
| `C`, `R`, Return, and `F` | Compose from a mailbox view, or reply, reply all, and forward in a thread |
| ⌘Return and ⇧⌘Return | Send or Send and Mark Done from the composer |

Use Superhuman's Mac shortcut guide as the parity checklist. Track every published mail action with its Hypermail behavior, context and key binding, or the feature or platform capability it depends on. The first working build prioritizes split navigation, search entry, selection, Back, Mark Done, unread, and undo. The V1 command set covers inbox and thread navigation, mailbox jumps, multi-selection, triage, Gmail labels, search and filters, opening attachments, composing, formatting, draft actions, sending, and view controls. Shortcuts for future features, including account switching, snippets, reminders, scheduled send, calendar, and AI, follow their underlying features. Keep Gmail-specific behavior and provider limitations explicit in the checklist. [Superhuman Mac shortcut reference](https://superhuman.com/mail/shortcuts)

Match familiar bindings where the action and context agree. Tab and Shift-Tab move between the splits when the split control owns focus and preserve normal traversal elsewhere. Give Escape to the active menu, editor, or dialog before the thread can go back. Mail shortcuts respect text editing, input method composition, macOS keyboard navigation, and VoiceOver. Offer a single-key shortcut setting and preserve visible focus. Support system appearance, text size, and reduced motion.

**Acceptance** Switch splits, open and read a conversation, return to the list, mark a thread Done and undo it, and mark a second thread unread using the keyboard. Every in-scope command has a tested entry in the checklist and appears in its expected context. Repeat the core workflow with VoiceOver and verify that typing in search, recipients, or the composer triggers only the intended action.

### Compose, save drafts, and send

- Support new messages, reply, reply all, and forward with To, Cc, Bcc, subject, plain text and basic rich-text formatting, quoted context, and local file attachments. Show the sending address before send and validate recipients and attachment size. Suggest addresses observed in the current mailbox or used previously on this Mac. For replies, respect `Reply-To`, preserve threading headers and Gmail `threadId`, and deduplicate reply-all recipients. Show the recipient address when the original message was addressed to an alias so the user can see that the reply will use their primary identity. [Gmail thread rules](https://developers.google.com/workspace/gmail/api/guides/threads)
- Save edits locally as they are made and mirror to Gmail Drafts when online. Keep the Gmail draft ID separate from its replaceable message ID. If Gmail web changes or deletes a draft while local edits are pending, preserve the local revision and offer to reopen the Gmail version or save the local copy as a separate draft. Handle drafts sent from another client by reconciling the original and preserving unsynced edits only as a recoverable copy. [Gmail drafts](https://developers.google.com/workspace/gmail/api/guides/drafts)
- Online send enters a durable **Sending in 10 seconds** state. Undo before the Gmail request starts returns the same content and attachments to the composer. After the hold, submit the current draft, then show **Sent** when Gmail confirms it. If Hypermail quits or crashes during the hold, require explicit send confirmation when it reopens. For a timeout or other ambiguous submission, show **Checking Sent** and reconcile against Gmail before offering any manual retry. Never resend merely because a response was lost.
- Offline select **Queue Send** explicitly. The outbox shows queued items and allows cancellation or return to Drafts until submission starts. Queued sends become eligible when Hypermail is running, online, and authenticated. A rejected send stays actionable with the draft intact. A send interrupted after submission enters reconciliation on relaunch. [Gmail REST methods](https://developers.google.com/workspace/gmail/api/reference/rest)
- **Send and Mark Done** uses the same send delay and recovery rules. Once Gmail confirms the send, queue Mark Done for the inbox messages handled by the reply. An incoming message observed after the action stays in Inbox. If marking Done fails after the send succeeds, report the triage failure and keep the send confirmed.

**Acceptance** Gmail web can open a mirrored draft and see a successful send in the correct thread. Test undo, rejected send, offline queuing, network loss during submission, and force quit during draft editing and both sides of the send boundary. Across these cases, user content remains recoverable and Hypermail submits no duplicate message automatically.

### Search and work offline

- Show local matches for cached sender, recipient, subject, and available body text while the user types. When online, send the settled query to Gmail and merge duplicate results by thread ID. Show any remaining cache-only matches as local results. Support Gmail query syntax such as `from:`, `subject:`, `has:attachment`, and date operators online. Preserve the query exactly when submitting it to Gmail. Gmail API search can differ from Gmail web in alias expansion and thread-wide matching. [Gmail API search behavior](https://developers.google.com/workspace/gmail/api/guides/filtering)
- Offline search explicitly says **On this Mac** and indicates the cached scope. Unsupported local operators explain that the query needs a connection. Keep local results visible if Gmail fails or times out, with a retry action and a clear indication that results are incomplete. An older response must never replace results for a newer query.
- Offline users can read cached conversation data, edit drafts, queue sends, and apply supported triage actions. An uncached body or attachment shows that it requires a connection. Show last sync time, pending changes, and a manual refresh path. When connectivity returns, reconcile with Gmail and replay safe pending work. If a target disappears or an action is rejected, surface the item and its recovery options.

**Acceptance** Find a cached subject offline and an older uncached message online. Offline use and stale or failed Gmail search remain distinguishable from a complete search with zero matches. Verify that a queued Mark Done action and a draft survive relaunch and reconcile after reconnection.

## Gmail integration and on-device architecture

Use Swift with SwiftUI for the application shell and AppKit where native focus, editing, or list behavior warrants it. Use a local SQLite-based store for mailbox state, a full-text index, pending work, and per-account settings, plus macOS Keychain for credentials and local encryption keys. The Gmail integration uses the Gmail REST API over TLS directly from the Mac. [Apple Keychain Services](https://developer.apple.com/documentation/security/keychain-services), [Gmail REST reference](https://developers.google.com/workspace/gmail/api/reference/rest)

### Authorization and data boundary

- Register a Google OAuth **Desktop app** client. Request `gmail.modify` for reading, drafting, sending, trashing, and reversible mailbox changes, and `openid` for account identity. Use the system browser, an ephemeral loopback callback bound only to the Mac, PKCE S256, and a validated OAuth `state`. Close the in-app listener after completion or timeout. The desktop client is public, so embedded credentials cannot serve as app secrets. Use the validated OpenID Connect `sub` claim to bind the local store and match reconnects. Get the current Gmail address from `users.getProfile` and keep refresh tokens in non-synchronizing Keychain storage. [Desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app), [Google OpenID Connect](https://developers.google.com/identity/openid-connect/openid-connect), [Gmail scopes](https://developers.google.com/workspace/gmail/api/auth/scopes), [Gmail profile](https://developers.google.com/workspace/gmail/api/reference/rest/v1/users/getProfile)
- Keep mail, credentials, search indexes, application diagnostics, and queued content on the device. Hypermail sends mailbox data to Google as required for Gmail operations. Encrypt persistent mail data, including indexes, journals, and staged attachments. Scrub logs of tokens, message content, headers, addresses, subject lines, and search terms. Ensure temporary attachment files are cleaned up and app-managed mail storage is excluded from backups.
- Treat HTML and attachments as untrusted. Render sanitized HTML in an isolated, non-scriptable viewer, block remote resources by default, and fetch remote images only after explicit user action for that message. Display the destination before opening an external link from a message. Gate attachment opening or exporting on an explicit user action.
- `gmail.modify` is a restricted scope. Google documents a verification exception for personal use. Start with a desktop OAuth client in the owner's Google Cloud project. If using External Testing mode, add the owner's Gmail address as a test user, expect seven-day refresh token expiry, and verify that reconnect preserves work. Workspace administrators can still restrict access. Reassess Google verification, branding, and data policy if the audience expands. [Restricted-scope verification](https://developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification), [OAuth app states](https://developers.google.com/identity/protocols/oauth2/production-readiness/overview), [Google token expiry](https://developers.google.com/identity/protocols/oauth2#expiration)

### Mailbox sync and write recovery

1. **Bootstrap.** Read a starting mailbox history ID from `users.getProfile`, fetch labels and a first page of up to 50 inbox conversations, and render rows as metadata arrives. Fetch the open conversation first and prefetch recent bodies within the request budget. Render cached data immediately at subsequent launches and load older messages and attachments on demand. Set initial cache targets at up to 30 days of recent inbox metadata and up to 500 recently used or prefetched bodies, with a 1 GB soft cap for evictable content. Preserve pending work during eviction.
2. **Reconcile.** After the first snapshot, replay paginated `history.list` changes from the starting history ID to cover mail arriving during bootstrap. Persist the latest successfully applied history ID only after the corresponding changes commit locally. Deduplicate by Gmail IDs and use one sync coordinator for the account. A history `404` triggers a bounded resnapshot that reconciles removals and labels for the cached scope while preserving local drafts and mutations. [Gmail sync guide](https://developers.google.com/workspace/gmail/api/guides/sync)
3. **Poll.** Attempt incremental sync on launch, foregrounding, wake, reconnection, and manual refresh. Start at 15 seconds for a foreground, active account and 60 seconds when the app is running but inactive. Pause while offline or asleep. Coalesce overlapping triggers, honor rate-limit responses, and use jittered backoff. Gmail push uses Cloud Pub/Sub, and Google recommends polling for installed clients. New-mail notifications, if enabled, follow successful polls while the app is running. [Gmail push guidance](https://developers.google.com/workspace/gmail/api/guides/push), [Gmail API error handling](https://developers.google.com/workspace/gmail/api/guides/handle-errors)
4. **Write.** Store each pending operation durably before displaying its optimistic effect. Reconcile against Gmail's latest state and replay idempotent mutations where safe. Treat draft creation and sending as non-idempotent operations. Persist operation state and correlation metadata before submission, verify whether Gmail preserves a client-generated RFC Message-ID for matching Sent mail, and use a conservative manual recovery state whenever the result is unknown. A missing draft alone is insufficient to establish that it was sent. [Gmail drafts lifecycle](https://developers.google.com/workspace/gmail/api/guides/drafts)

Use metadata-only requests for list hydration where practical and prioritize interactive actions over backfill. Check polling, onboarding bursts, and body fetches against Gmail's user and project quotas during personal use. [Gmail API quotas](https://developers.google.com/workspace/gmail/api/guides/quotas)

### Device availability and later workflows

Gmail receives writes when Hypermail can reach Google. Mail and drafts already confirmed by Gmail remain available in Gmail web and mobile. Hypermail's local snippets, cache, and pending operations belong to the current Mac. When Hypermail is quit or the Mac is asleep, polling and send submission resume when the app is running on an awake Mac with a connection.

A later snooze feature can hide a conversation from Hypermail's inbox views until a specified instant and then surface it in a local Reminders view. It leaves Gmail's Inbox state intact. New inbound mail can resurface a snoozed thread as soon as the next sync observes it. For an optional follow-up reminder conditioned on no reply, check Gmail history after reconnection before declaring it due. Store the intended time as an absolute instant and show it in the user's current time zone. Evaluate overdue reminders on launch and wake.

Gmail web offers scheduling. The public Gmail REST send and draft send methods submit immediately. A future local send-later feature must say that the Mac needs to be awake, the app running, and Google reachable at the scheduled time. Its missed-time policy needs a product decision before implementation. [Gmail web schedule send](https://support.google.com/mail/answer/9214606?co=GENIE.Platform%3DDesktop), [Gmail REST methods](https://developers.google.com/workspace/gmail/api/reference/rest)

## Personal use acceptance and delivery

Review the first build on the owner's Mac using real Gmail for the core flow and controlled messages for mutation and recovery checks. Record cold and warm runs separately, measure foreground freshness on a stable connection, and use local, redacted timings. The following targets define readiness for daily personal use.

| Measure | V1 target |
| --- | --- |
| Reopen cached inbox and interact | p95 within 1.5 seconds from warm launch |
| Open an already-cached thread, switch views, or apply visible triage feedback | p95 within 100 ms of input for each action |
| Display first cached search results | p95 within 150 ms of input becoming stable |
| First account gets a usable inbox page | p95 within 15 seconds after OAuth completion, measured with controlled network and healthy Gmail responses |
| Foreground freshness | p95 within 25 seconds from a controlled Gmail-side change to visible local reconciliation under healthy conditions |
| Triage usability | The owner can triage 20 threads across Important and Other from the keyboard with predictable list restoration and selection |
| Mail integrity | Zero lost committed drafts, automatic duplicate sends, or cross-account access in tested failure scenarios |

### Delivery sequence

1. **First working build.** Build the split inbox, full-thread view, and command palette as native screens. Validate the keyboard loop with sample mail, then prove browser OAuth and loopback in the macOS build, connect the owner's Gmail account, and run the same flow with real conversations. Confirm the look and feel before expanding the feature set.
2. **Daily-use build.** Add durable incremental sync, expanded command coverage, search, compose, drafts, attachments, and send recovery. Verify both split membership changes and Mark Done round trips against Gmail. Complete the acceptance checks for interrupted sign-in, expired history, rapid action and undo, external changes, dropped send responses, relaunch, sleep and wake, and VoiceOver.
3. **Daily use on the owner's Mac.** Install the local build and review performance and reliability during normal use. Use the owner's experience to prioritize smarter splitting, additional accounts, and the remaining Superhuman workflows.

## Open product decisions

| Decision | Working assumption and decision point |
| --- | --- |
| Account switching | Start with one connected Gmail account. Add switching when the owner needs simultaneous connections. Each new account starts with Important and Other. |
| Importance improvements | V1 uses Gmail's `IMPORTANT` label. Use real triage patterns to decide whether a later release should add rules, feedback, or an on-device classifier. |
| Scheduling expectations | Consider local reminders and decide what should happen when a scheduled send misses its intended time. |
| Future distribution | Revisit onboarding, supported hardware, packaging, and Google verification if the owner decides to share Hypermail. |
