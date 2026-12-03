# Hypermail

Hypermail is a native personal macOS Gmail client. The first working build covers Gmail sign-in, the Important and Other inbox splits, full-window threads, search, and keyboard triage. It connects directly to Google and keeps its mailbox cache encrypted on the Mac. See [the PRD](PRD.md) for the daily-use roadmap.

## Run on your Mac

Use Xcode 16 or later on macOS 15 or later. Open `Hypermail.xcodeproj`, select the **Hypermail** scheme and **My Mac**, then run it. **Try the sample inbox** opens a fictional mailbox without a Google account. Explore both splits, open a conversation, mark it Done, and undo it.

To build from Terminal on the Mac:

```sh
xcodebuild -project Hypermail.xcodeproj -scheme Hypermail -configuration Debug build
```

## Connect Gmail

1. In your Google Cloud project, enable the **Gmail API** and configure **Google Auth Platform** for the project.
2. For a personal Gmail account, choose an **External** audience in **Testing** and add your Gmail address as a test user. For a managed Workspace account, use a project and app configuration your administrator permits.
3. Under **Clients**, create a **Desktop app** client and download its JSON. Keep the JSON on your Mac.
4. In Hypermail, choose **Add Gmail Account**, select the downloaded JSON, and complete the Google consent flow in your browser. The app uses `openid` to identify the account and `gmail.modify` to read mail and change Gmail labels. Credentials are stored in macOS Keychain.

Testing refresh tokens that include Gmail scopes expire after seven days. Use **Reconnect Gmail** with the same account to restore access to syncing. [Google desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app), [Google token expiration](https://developers.google.com/identity/protocols/oauth2#expiration)

## Inbox and keyboard

| Keys | Action |
| --- | --- |
| ⌘K | Find a command or open the shortcuts guide |
| G then I / G then O | Go to Important or Other |
| J / K | Move to the next or previous conversation |
| Return / Escape | Open the selected thread or go back |
| E / Shift–E | Mark Done or return an archived conversation to the inbox |
| U / S | Toggle read status or star |
| X / Shift–J / Shift–K | Select or extend the selection |
| Z | Undo the last successful triage action within ten seconds |
| / | Search the cache and Gmail |

A thread belongs to Important when a current inbox message carries Gmail’s importance label. Other holds the remaining inbox threads. Mark Done removes Gmail inbox membership while retaining the messages. You can still find the conversation in **Done**, **All Mail**, or search.

The build reads message bodies as plain text. Triage writes require an active Gmail connection. Compose, sending, attachment opening, and durable offline writes are part of the daily-use milestone.

## Check the shared code

Run `swift test` from the repo root with Swift 6. The tests use fixture responses and do not contact Gmail.
