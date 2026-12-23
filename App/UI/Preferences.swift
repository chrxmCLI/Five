import SwiftUI
import ReadCore
import UserNotifications

struct PreferencesView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("home.icons") private var iconStyle = "duotone"
    @AppStorage("reader.oled") private var oled = false
    @AppStorage("direct") private var direct = false
    @AppStorage("fiveStyle") private var style = 2
    @AppStorage(IconBadge.key) private var badge = IconBadge.unread
    @State private var badgesDenied = false
    @State private var address = ""
    @State private var token = ""
    @State private var error: String?
    @State private var busy = false
    @State private var confirm = false
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            Form {
                AppIconSelection()
                Section("Startseite") {
                    Toggle("Direkt in Heute starten", isOn: $direct)
                    Picker("Deine 5", selection: $style) {
                        Text("Aus").tag(0)
                        Text("Als Zeile").tag(1)
                        Text("Als Aufmacher").tag(2)
                    }
                }
                Section {
                    Picker("Number on the app icon", selection: $badge) {
                        ForEach(IconBadge.allCases) { Text($0.name).tag($0) }
                    }
                    if badgesDenied, badge != .off, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        Link("Allow in iPhone Settings", destination: url)
                    }
                } footer: {
                    if badgesDenied, badge != .off { Text("App icon badges are turned off.") }
                }
                .onChange(of: badge) { model.updateBadge() }
                .task {
                    let settings = await UNUserNotificationCenter.current().notificationSettings()
                    badgesDenied = settings.authorizationStatus == .denied || settings.badgeSetting == .disabled
                }
                Section {
                    NavigationLink { TimelineSettings() } label: { Label("Article list", systemImage: "list.bullet") }
                    NavigationLink { SwipeSettings() } label: { Label("Swipe actions", systemImage: "hand.draw") }
                    NavigationLink { IconPicker(style: $iconStyle) } label: { Label("Home icons", systemImage: "square.grid.2x2") }
                    Toggle(isOn: $oled) { Label("OLED black", systemImage: "moon.fill") }
                } header: { Text("Darstellung") } footer: {
                    Text("OLED black uses a pure black background in the reader, even in light mode.")
                }
                Section {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Link(destination: url) { Label("App language", systemImage: "globe") }
                    }
                }
                Section {
                    if model.unreadableSession {
                        Button("Reset saved connection", role: .destructive) { confirmReset = true }
                            .disabled(busy)
                            .confirmationDialog("Delete the saved connection and local data?",
                                                isPresented: $confirmReset, titleVisibility: .visible) {
                                Button("Delete local data", role: .destructive) {
                                    run { try model.resetUnreadableSession() }
                                }
                            } message: {
                                Text("Unsynced changes will be lost. Your server data will stay intact.")
                            }
                    } else if model.demo {
                        TextField("Server URL", text: $address, prompt: Text(verbatim: "https://read.example.org"))
                            .keyboardType(.URL).textContentType(.URL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("server-address")
                            .disabled(busy)
                        SecureField("Read-Token", text: $token)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("server-token")
                            .disabled(busy)
                        Button("Verbinden") {
                            run { try await model.connect(address: address, token: token) }
                        }
                        .accessibilityIdentifier("connect")
                        .disabled(busy || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } else {
                        if let server = model.client?.baseURL {
                            Link(server.absoluteString, destination: server)
                        }
                        if let issue = model.issue {
                            Label(issue, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        } else { Label("Verbunden", systemImage: "checkmark.circle.fill") }
                        if model.pending > 0 { Text("Ausstehende Änderungen: \(model.pending)") }
                        Button("Abmelden", role: .destructive) { confirm = true }
                            .disabled(busy)
                    }
                    if busy { ProgressView() }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                } header: { Text("OpenTodo Read") } footer: {
                    if model.unreadableSession {
                        Text("The saved connection is unreadable. Reset it before signing in again.")
                    } else if model.demo {
                        Text("Du siehst lokale Beispiele. Erstelle für dieses iPhone in Read unter Settings → Tokens einen eigenen Token. Er bleibt im Schlüsselbund dieses Geräts.")
                    } else {
                        Text("Quellenimport, KI und die Verbindung zu OpenTodo verwaltest du auf der Website. Beim Abmelden wird die lokale Kopie gelöscht.")
                    }
                }
            }
            .navigationTitle("Einstellungen")
            .toolbar { Button("Fertig") { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
            .confirmationDialog("Lokale Lesedaten entfernen?", isPresented: $confirm, titleVisibility: .visible, presenting: model.pending) { pending in
                Button("Abmelden", role: .destructive) { run { try await model.disconnect(discarding: pending) } }
            } message: { pending in
                if pending > 0 { Text("\(pending) changes have not reached Read yet and will be lost.") }
            }
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await action(); token = ""; dismiss() }
            catch { self.error = error.localizedDescription }
        }
    }
}

private struct IconPicker: View {
    @Binding var style: String

    var body: some View {
        List {
            option("Duotone", "duotone")
            option("Outline", "regular")
            option("Solid", "fill")
        }.navigationTitle("Home icons").navigationBarTitleDisplayMode(.inline)
    }

    private func option(_ title: LocalizedStringKey, _ key: String) -> some View {
        Button {
            style = key
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 10) {
                    Text(title).foregroundStyle(.primary)
                    HStack(spacing: 17) {
                        sample("sun-horizon", key, .orange)
                        sample("stack", key, .blue)
                        sample("clock-countdown", key, .purple)
                        sample("books", key, .yellow)
                        sample("sparkle", key, .mint)
                    }
                }
                Spacer()
                if style == key { Image(systemName: "checkmark").foregroundStyle(.blue) }
            }
            .padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityAddTraits(style == key ? .isSelected : [])
    }

    private func sample(_ name: String, _ key: String, _ tint: Color) -> some View {
        Image("ph-\(name)-\(key)").resizable().scaledToFit().frame(width: 26, height: 26)
            .foregroundStyle(tint).accessibilityHidden(true)
    }
}

private struct TimelineSettings: View {
    @AppStorage("images") var images = 0
    @AppStorage("lines") var lines = 1
    @AppStorage("titles") var titles = false
    @AppStorage("excerpt") var excerpt = false
    @AppStorage("icons") var icons = true
    @State private var example = Article(id: 1, sourceId: "preview", source: "Orbit",
        title: String(localized: "What a distant star can teach us about the birth of planets, the invisible clouds between them and the changing shape of our own solar system"),
        url: "", published: .now, summary: String(localized: "A new telescope reveals the thin layers of gas surrounding a young star."))

    var body: some View {
        Form {
            Section("Preview") {
                StoryRow(article: example, featured: false, leading: false, preview: true)
                    .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
            }
            Section {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Title lines").font(.footnote).foregroundStyle(.secondary)
                    Picker("Title lines", selection: $lines) {
                        ForEach(1...6, id: \.self) { Text(String($0)).tag($0) }
                    }.pickerStyle(.segmented).disabled(titles)
                }
                Toggle("Ganze Titel", isOn: $titles)
                Toggle("Textvorschau", isOn: $excerpt)
                Toggle("Feed initials", isOn: $icons)
                VStack(alignment: .leading, spacing: 7) {
                    Text("Artikelbilder").font(.footnote).foregroundStyle(.secondary)
                    Picker("Artikelbilder", selection: $images) {
                        Text("Aus").tag(0)
                        Text("Klein").tag(1)
                        Text("Groß").tag(2)
                    }.pickerStyle(.segmented)
                }
            } footer: {
                Text("Short titles take only the space they need. The preview adds up to two lines below the title.")
            }
        }
        .navigationTitle("Article list").navigationBarTitleDisplayMode(.inline)
    }
}

struct AddFeedView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var folder = ""
    @State private var preview: FeedPreview?
    @State private var error: String?
    @State private var busy = false

    /// An address handed over by the share extension is looked up right away.
    init(address: String = "") { _url = State(initialValue: address); shared = !address.isEmpty }
    private let shared: Bool

    var body: some View {
        NavigationStack {
            Form {
                TextField("Website oder Feed-URL", text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(busy)
                    .onChange(of: url) { _, _ in preview = nil; error = nil }
                if let preview {
                    Section {
                        Text(preview.title).font(.headline)
                        Text(preview.url).font(.footnote).foregroundStyle(.secondary)
                        if let description = preview.description { Text(description).lineLimit(4) }
                        if preview.following { Label("Bereits abonniert", systemImage: "checkmark") }
                        else { TextField("Ordner (optional)", text: $folder) }
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
                Button(preview == nil ? String(localized: "Feed suchen") : String(localized: "Abonnieren")) {
                    submit()
                }.disabled(url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy || preview?.following == true)
                if busy { ProgressView() }
            }
            .task { if shared, preview == nil { submit() } }
            .navigationTitle("Feed hinzufügen")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
        }
    }

    private func submit() {
        guard !busy else { return }
        guard let client = model.client else {
            error = String(localized: "Connect the app to Read in Settings first.")
            return
        }
        error = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                guard let preview else {
                    let result = try await client.previewSource(url: url.trimmingCharacters(in: .whitespacesAndNewlines))
                    self.preview = result
                    folder = result.folder ?? ""
                    return
                }
                try await client.addSource(url: preview.url, folder: folder)
                await model.refresh()
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
