# Ari for iPhone

Calls the Ari voice service at home as a real phone call: lock screen, headphones and car controls included. Only works over WireGuard or at home.

- `AriKit/`: the logic without Apple's frameworks. Test it on Linux with `swift test` from that folder.
- `App/`: the screen, the call (CallKit and LiveKit) and the Keychain.
- `project.yml`: the Xcode project, written by `xcodegen`.
- `.github/workflows/app.yml`: a push to `main` goes to TestFlight. Run it by hand on a branch to check that it builds.

The phone's key arrives in a pairing link, `ari://pair?host=<address>:8112&key=<key>`. It's never in this repo.
