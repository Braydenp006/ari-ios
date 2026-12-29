# Apple's SwiftNIO SSH, with keyboard-interactive login

[swift-nio-ssh](https://github.com/apple/swift-nio-ssh) 0.15.5 (`e5c5ca7`), only its library. Apache License 2.0, see `LICENSE.txt`.

**What's different:** FreeBSD and some others take a password only as "keyboard-interactive" (RFC 4256), which Apple's library can't do. This adds [pull request 242](https://github.com/apple/swift-nio-ssh/pull/242), fitted to 0.15.5, without setting memory aside for as many prompts as the other side claims to have.

**When there's a new version:** if it has keyboard-interactive, delete this folder and point `AriKit/Package.swift` at Apple's again. If not, do the same to the new one. Look now and then: security fixes don't arrive here by themselves.
