import SwiftUI
import ReadCore

@main
struct ReadMobileApp: App {
    @State private var model = LibraryModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.boot() }
                .onChange(of: phase) { old, new in
                    if old == .inactive && new == .active { Task { await model.activate() } }
                    if new == .background { BackgroundRefresh.schedule() }
                }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            BackgroundRefresh.schedule()
            await model.refreshInBackground()
        }
    }
}

struct RootView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @AppStorage("direct") private var direct = false
    @State private var path: [Shelf] = []
    @State private var started = false
    @State private var settings = false
    @State private var addFeed = false
    @State private var link: AppLink?
    @State private var shared: SharedAddress?
    @State private var waiting: SharedAddress?

    private struct SharedAddress: Identifiable {
        let id = UUID()
        let value: String
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.ready {
                    HomeView(settings: $settings, addFeed: $addFeed)
                } else { ProgressView() }
            }
            .navigationDestination(for: Shelf.self) { shelf in Timeline(shelf: shelf) }
        }
        .onChange(of: model.ready, initial: true) { _, ready in
            guard ready else { return }
            if !started {
                started = true
                if direct { path = [.today] }
            }
            follow()
        }
        .onOpenURL { url in
            link = AppLink(url)
            follow()
        }
        .onChange(of: phase) { _, now in
            if now == .active, model.ready { offerShared() }
        }
        .sheet(isPresented: $settings, onDismiss: presentWaiting) { PreferencesView() }
        .sheet(isPresented: $addFeed, onDismiss: presentWaiting) { AddFeedView() }
        .sheet(item: $shared, onDismiss: presentWaiting) { AddFeedView(address: $0.value) }
        .alert("Hinweis", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") { model.problem = nil }
        } message: { Text(model.problem ?? "") }
    }

    private func follow() {
        guard model.ready else { return }
        switch link {
        case .five: path = [.five]
        case .article(let id):
            model.requested = id
            path = [.five]
        case nil: break
        }
        link = nil
        offerShared()
    }

    /// Pick up the address when the user returns from the share sheet.
    private func offerShared() {
        guard let value = AppGroup.takeAddress() else { return }
        waiting = SharedAddress(value: value)
        if settings || addFeed || shared != nil {
            settings = false
            addFeed = false
            shared = nil
        } else { presentWaiting() }
    }

    private func presentWaiting() {
        guard let next = waiting else { return }
        waiting = nil
        shared = next
    }
}
