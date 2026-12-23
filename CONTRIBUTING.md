# Contributing

Start with the [sample library](README.md#try-the-app). You can test most reading interactions without an account. For bugs, include the app revision, device, iOS version and a short reproduction. Before implementing a large feature, open an issue describing the reading task it would improve.

## Where to make a change

- [ReadCore](Sources/ReadCore) handles the server API, article state, local storage and offline edits. Its [tests](Tests/ReadCoreTests) use fixture responses.
- [App](App) contains the SwiftUI screens, the Keychain session and the WebKit reader.
- [Widget](Widget) and [Share](Share) exchange a small snapshot or a link through [Shared](Shared). Keep authentication in the main app.

## Before opening a pull request

1. Keep the diff focused. Add a regression test for changes to request handling, caching or sync.
2. Run `swift test` on macOS. For UI changes, run **Product → Test** with the **ReadMobile** scheme on an iPhone simulator. Check English and German and use sample data in screenshots.
3. Check `git diff --check` and review what you staged. Omit local signing files, tokens, logs and real reading data.

The Xcode project is committed and opens directly. For changes to targets, build settings or the file list, edit [project.yml](project.yml), run `xcodegen generate` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.46 and commit the regenerated project alongside the spec. Personal overrides go in `Config/Local.xcconfig`.

For security concerns, see [SECURITY.md](SECURITY.md).
