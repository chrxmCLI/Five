<div align="center">

<img src="docs/assets/icon.png" width="84" height="84" alt="">

# Five for OpenTodo Read

**An independent iPhone client for [OpenTodo Read](https://github.com/OpenTodoApp/OpenTodoRead).**

The OpenTodo team built Read, the self-hosted service that collects your feeds and picks five stories for you. Five brings that reading list to your iPhone with a native SwiftUI reader, offline access and widgets.

[Try the demo](#try-the-app) &nbsp; / &nbsp; [Connect a server](#connect-a-server) &nbsp; / &nbsp; [Install on iPhone](#install-on-iphone) &nbsp; / &nbsp; [Contribute](CONTRIBUTING.md)

</div>

![Five’s sample library showing Feeds, reading progress in Your 5 and a full article](docs/assets/overview.png)

## Try the app

Open `ReadMobile.xcodeproj` on a Mac with Xcode 26 or newer. Select the **ReadMobile** scheme, choose an iPhone simulator running iOS 18 or later and press **Run**. The project includes the Swift package, an English and German sample library and all four app icons. No account or signing team is needed for the simulator.

- **Start with Your 5.** Open a story, go back and watch the remaining reading time change. Your server selects the stories when connected.
- **Set one aside.** Tap the clock in an article to choose tonight, the weekend or a time of your own.
- **Read offline.** The app caches stories for later. Highlight passages and save notes when connected. The sample library resets on launch.

## Connect a server

1. Open your Read web app and create a token for this iPhone under **Settings → Tokens**.
2. On **Feeds**, tap the gear and scroll to **OpenTodo Read**.
3. Enter the HTTPS origin of a server you trust, such as `https://read.example.org`, and the token. Tap **Connect**. A port is optional. Leave out paths, embedded credentials, queries and fragments.

Five connects directly to your server through the Read API under `/api/v1`. Configure OPML imports, optional AI summaries and task automation on your server. The app sends your preferred language. The server chooses the output language based on its capabilities and settings.

**Check your task rules first.** Saving a story for later can create an OpenTodo task, and opening that story can complete it. The offline library and pending edits are excluded from device backups. Sync pending edits before signing out or switching phones. Sign out before connecting to another server.

## Install on iPhone

The app is distributed as source. For a physical device, create a local signing configuration from the repository root.

```sh
cp -n Config/Example.xcconfig Config/Local.xcconfig
open ReadMobile.xcodeproj
```

Set your developer team and a unique app identifier in `Config/Local.xcconfig`. In your Apple developer account, register the shared App Group for the app, widget and share extension. Its default name is `group.` followed by your app identifier. Set `READER_GROUP_ID` in the same file if you use a different group. Select your iPhone and run the **ReadMobile** scheme.

The widget shows the latest picks on the Home Screen or Lock Screen. Share a web page from Safari and open Five to review a suggested feed before subscribing.

## Privacy and development

The app stores the token in the device Keychain. The widget and share extension share a summary of the picks and the last shared address. Neither extension has access to the token. See [data boundaries and security reporting](SECURITY.md).

Run `swift test` on macOS 15 or newer for the package tests. Run **Product → Test** on an iPhone simulator for the UI tests. The [contributing guide](CONTRIBUTING.md) explains the project structure, how to regenerate the Xcode project and what to include in a pull request.

## AI-assisted development

I used AI tools to help write, test and review the Swift code for Five. The app works without an AI provider. If you request an article summary, Five sends the request to your own OpenTodo Read server, which uses the provider you configured there.

## License and credits

Original client code is available under the [MIT License](LICENSE). The third-party assets below retain their respective licenses.

- [Phosphor Icons 2.1.1](https://github.com/phosphor-icons/core) are included under their [MIT license](App/Phosphor-LICENSE.txt).
- The camera and nighttime street scenes are AI-generated illustrations for the fictional sample articles.
- Four sample photographs are used under the [Unsplash License](https://unsplash.com/license). Credit goes to NASA for the [Bubble Nebula](https://unsplash.com/photos/rTZW4f02zY8), Nastuh Abootalebi for the [office hallway](https://unsplash.com/photos/hallway-between-glass-panel-doors-yWwob8kwOCk) and Luca Bravo for the [boathouse](https://unsplash.com/photos/zAjdgNXsMeg) and [forest lake](https://unsplash.com/photos/ESkw2ayO2As).
