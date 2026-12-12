# Hypermail

Hypermail is a native personal macOS Gmail client. The first working build covers Gmail sign-in, the Important and Other inbox splits, full-window threads, search, and keyboard triage. It connects directly to Google and keeps its mailbox cache encrypted on the Mac. See [the PRD](PRD.md) for the daily-use roadmap.

## Run on your Mac

Use Xcode 16 or later on macOS 15 or later. Open `Hypermail.xcodeproj`, select the **Hypermail** scheme and **My Mac**, then run it. **Try the sample inbox** opens a fictional mailbox without a Google account. Explore both splits, open a conversation, mark it Done, and undo it.

To build from Terminal on the Mac:

```sh
xcodebuild -project Hypermail.xcodeproj -scheme Hypermail -configuration Debug build
```

### Run the local preview

Run `./scripts/dev-preview` in Terminal. It opens **Hypermail Preview** with sample mail and watches Swift and Xcode project files. After each save, it builds incrementally and reopens the preview. If a build fails, the previous preview stays open and the build log path appears in Terminal. Press Ctrl+C to stop the watcher and close the preview.

The preview has its own app identity and uses fictional mail. It runs alongside your regular Gmail-connected Hypermail app.

## Connect Gmail

1. In your Google Cloud project, enable the **Gmail API**. In **Google Auth Platform → Branding**, set the app name to **Hypermail** and complete the consent screen setup.
2. For a personal Gmail account, choose an **External** audience in **Testing** and add your Gmail address as a test user. For a managed Workspace account, use a project and app configuration your administrator permits.
3. Under **Data Access**, add `openid` and `https://www.googleapis.com/auth/gmail.modify`. Under **Clients**, create a **Desktop app** client and copy its Client ID. Hypermail uses the fixed loopback callback `http://127.0.0.1:8051/oauth/callback`. The Desktop app client type handles loopback redirects automatically. [Google OAuth setup](https://developers.google.com/workspace/guides/configure-oauth-consent), [Desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app)
4. Configure the client ID as shown below. In Hypermail, choose **Sign in** and grant Gmail access in your default browser. Hypermail uses `openid` to identify the account and `gmail.modify` to read mail and change Gmail labels.

Testing refresh tokens that include Gmail scopes expire after seven days. Use **Reconnect Gmail** with the same account to restore access to syncing. [Google desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app), [Google token expiration](https://developers.google.com/identity/protocols/oauth2#expiration)

### Configure Xcode builds and DMG distribution

Set the Desktop app OAuth client ID in the gitignored `Config/Google.local.xcconfig` file before building `Hypermail.xcodeproj`.

```xcconfig
HYPERMAIL_GOOGLE_CLIENT_ID = YOUR_CLIENT_ID.apps.googleusercontent.com
// HYPERMAIL_GOOGLE_CLIENT_SECRET = YOUR_CLIENT_SECRET
```

Both Debug and Release embed these values in `Hypermail.app`. Put the Release app in the DMG so recipients can use **Sign in** with the bundled client. Use a Desktop app OAuth client because anyone with the app can read the embedded values. [Google desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app)

### Configure with a `.env` file

Open `~/Library/Application Support/Hypermail/.env` in a plain-text editor. Create the folder and file if needed, then add the full OAuth Client ID from your Google **Desktop app** client.

```dotenv
HYPERMAIL_GOOGLE_CLIENT_ID=YOUR_CLIENT_ID.apps.googleusercontent.com
# HYPERMAIL_GOOGLE_CLIENT_SECRET=YOUR_CLIENT_SECRET
```

Set the optional client secret if Google requires it for token exchange. Save the file, switch back to Hypermail, and choose **Sign in**. Hypermail reads the file each time you click the button.

### Configure with launch-time environment variables

Copy the **Client ID** from your Desktop app OAuth client in Google Cloud. Launch the app with that ID, then choose **Sign in**.

```sh
open -n --env 'HYPERMAIL_GOOGLE_CLIENT_ID=YOUR_CLIENT_ID.apps.googleusercontent.com' /path/to/Hypermail.app
```

If Google needs the desktop client secret for token exchange, set `HYPERMAIL_GOOGLE_CLIENT_SECRET` as well. To pass both variables from a shell without putting the secret on the command line, export them in your shell and launch `/path/to/Hypermail.app/Contents/MacOS/Hypermail` directly. For new sign-ins, Hypermail checks the launch environment, the `.env` file, the bundled client, then the client imported into Keychain. Reconnect uses the client already associated with the account.

## Inbox and keyboard

| Keys | Action |
| --- | --- |
| ⌘K / Escape | Open or dismiss the command palette |
| G | Open the mailbox destination palette |
| T | Open Settings and view keyboard shortcuts |
| ⌘⌥← / ⌘⌥→ | Switch to Important or Other |
| ↑ / ↓ | Navigate conversations, replies, or commands in the palette |
| O / P | Move to the next or previous conversation from an open thread |
| Return / Escape | Open the selected thread or go back |
| ⌘E (thread) / E / Shift–E | Mark Done or return an archived conversation to the inbox |
| U | Mark unread and return from a thread, or toggle read status in the list |
| H | Snooze a conversation until a date and time |
| X / C | Expand or collapse all replies in an open conversation |
| Space (thread) | Expand or collapse the active message |
| S | Toggle star |
| Space / Shift–↑ / Shift–↓ | Select or extend the selection in the list |
| Z | Undo the last successful triage action within ten seconds |
| / | Search the cache and Gmail |
| N | Start a new message in your Mac’s default email app |

A thread belongs to Important when a current inbox message carries Gmail’s importance label. Other holds the remaining inbox threads. Mark Done removes Gmail inbox membership while retaining the messages. You can still find the conversation in **Done**, **All Mail**, or search.

Snoozing hides a conversation from Hypermail’s split inboxes on this Mac until the selected time. It stays findable in **All Mail** and search. Gmail’s public API has no Snooze endpoint. [Gmail API reference](https://developers.google.com/workspace/gmail/api/reference/rest)

The build reads message bodies as plain text. Triage writes require an active Gmail connection. Compose, sending, attachment opening, and durable offline writes are part of the daily-use milestone.

## Check the shared code

Run `swift test` from the repo root with Swift 6. The tests use fixture responses and do not contact Gmail.
