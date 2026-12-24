# Ari for iPhone

Everything Ari in one app: Open WebUI for the chats, plus talking, Siri, notifications and approvals with Face ID. Only works over WireGuard or at home.

- `AriKit/`: the logic without Apple's frameworks. Test it on Linux with `swift test` from that folder.
- `App/`: `Talk` is the conversation (LiveKit), `Chats` the web page, `FaceKey` signs approvals, `StartTalking` is the Siri action.
- `App/PreviewView.swift` shows what Ari made, over the chat. `App/ChatsView.swift` also saves downloads from the chats page; `webui/loader.js` in the `ari` repo looks for `AriSaves` before it shows the buttons.
- `App/Look.swift` holds the colours, buttons and text box every screen uses. The desktop and dashboard are pages the server draws (`App/ServerPage.swift`).
- `NoticeExtension/` fills in a notification's real text; `ShareExtension/` is Ari in the share sheet. `Shared/` is the pairing, kept in a Keychain group all three can read.
- `project.yml`: the Xcode project, written by `xcodegen`.
- `.github/workflows/app.yml`: a push to `main` goes to TestFlight. Run it by hand on a branch to check that it builds.

The phone's key arrives in a pairing link, `ari://pair?host=<address>:8112&key=<key>`. It's never in this repo.
