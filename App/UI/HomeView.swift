import SwiftUI
import ReadCore

struct HomeView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var filter = ""
    @State private var filtering = false
    @FocusState private var filterFocus: Bool
    @State private var showingWatchers = false
    @State private var editing: ReadSource?
    @State private var markAll: MarkAllRequest?
    @Binding var settings: Bool
    @Binding var addFeed: Bool
    @AppStorage("fiveStyle") private var style = 2
    @AppStorage("expanded") private var expanded = true
    @AppStorage("home.icons") private var iconStyle = "duotone"
    private var data: ReadSnapshot { model.snapshot }
    private var progress: FiveProgress { data.fiveProgress(extra: model.fiveExtra) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Feeds").font(.largeTitle.bold()).tracking(-0.9).accessibilityAddTraits(.isHeader)
                        Group {
                            if model.demo {
                                Button("Beispieldaten · Server verbinden") { settings = true }.buttonStyle(.plain)
                            } else if model.offline || model.issue != nil {
                                SyncStatus(offline: model.offline, issue: model.issue, pending: model.pending)
                            } else if model.syncing {
                                HStack { ProgressView().controlSize(.mini); Text("Aktualisiere …") }
                            } else if let date = data.updatedAt {
                                Text("Aktualisiert \(date, format: .relative(presentation: .named))")
                            }
                        }.font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !model.demo {
                        headerButton("Feed hinzufügen", "plus") { addFeed = true }
                    }
                }
                VStack(spacing: 0) {
                    destination(.today, "sun-horizon", .orange)
                    destination(.unread, "stack", .blue)
                    destination(.later, "clock-countdown", .purple)
                    destination(.memory, "books", .yellow)
                    if style == 1 { destination(.five, "sparkle", .mint) }
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 21))

                if style == 2, progress.total > 0 {
                    VStack(spacing: 2) {
                        HStack {
                            Text("Deine 5").foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                            Spacer()
                            NavigationLink("Alle ansehen", value: Shelf.five).frame(minHeight: 40)
                        }.font(.footnote.weight(.semibold)).padding(.horizontal, 6)
                        NavigationLink(value: Shelf.five) {
                            if let next = progress.next { Cover(article: next, progress: progress) }
                            else { FiveDoneRow(nextChoice: data.nextChoice) }
                        }.buttonStyle(.plain).accessibilityIdentifier("five")
                    }
                }
                if !model.demo {
                    Button {
                        showingWatchers = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "binoculars").foregroundStyle(.secondary)
                            Text("Gespeicherte Suchen")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 7).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                DisclosureGroup(isExpanded: $expanded) {
                    if filtering {
                        HStack {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField("Feeds durchsuchen", text: $filter).autocorrectionDisabled()
                                .focused($filterFocus).onAppear { filterFocus = true }
                            Button("Fertig") { filter = ""; filtering = false }
                        }.padding(.horizontal, 12).frame(minHeight: 44).background(.thinMaterial, in: .capsule)
                    }
                    let matches = data.sources.filter { source in
                        filter.isEmpty || [source.name, source.title, source.folder, source.siteUrl, source.url]
                            .contains { $0.localizedStandardContains(filter) }
                    }
                    let groups = Dictionary(grouping: matches, by: \.folder)
                    if matches.isEmpty { Text("Keine Feeds gefunden").foregroundStyle(.secondary).padding() }
                    VStack(spacing: 0) {
                        ForEach(groups.keys.sorted(), id: \.self) { folder in
                            if folder.isEmpty || !filter.isEmpty { sources(groups[folder] ?? []) }
                            else {
                                DisclosureGroup {
                                    sources(groups[folder] ?? [])
                                } label: {
                                    HStack {
                                        Text(folder)
                                        if groups[folder]?.contains(where: { $0.error != nil }) == true { FetchWarning() }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                    .contextMenu { markAllButton(folder, groups[folder] ?? []) }
                                }
                                .padding(.horizontal, 12).padding(.vertical, 10)
                            }
                        }
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
                } label: {
                    HStack {
                        Text("Meine Feeds").fontWeight(.semibold)
                        Spacer()
                        if expanded && !filtering {
                            Button("Feeds durchsuchen", systemImage: "magnifyingglass") { filtering = true }
                                .labelStyle(.iconOnly).frame(width: 44, height: 44)
                        }
                        Text("\(data.sources.count)").foregroundStyle(.secondary)
                    }.padding(.leading, 7).frame(minHeight: 44).contentShape(Rectangle())
                }
                .font(.callout)
                .tint(.primary)
                .onChange(of: expanded) { _, open in if !open { filter = ""; filtering = false } }
            }
            .padding(.horizontal, 20).padding(.vertical, 22)
        }
        .modifier(ReadingBar())
        .background(Color.readCanvas.ignoresSafeArea())
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: style)
        .refreshable { await model.refresh() }
        .toolbar(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button("Einstellungen", systemImage: "gearshape") { settings = true }
            }
            ToolbarItem(placement: .bottomBar) { Spacer() }
            ToolbarItem(placement: .bottomBar) {
                NavigationLink(value: Shelf.all) { Label("Search articles", systemImage: "magnifyingglass") }
            }
        }
        .sheet(isPresented: $showingWatchers) { WatchersView() }
        .sheet(item: $editing) { FeedEditor(feed: $0) }
        .confirmMarkAll($markAll) { request in Task { await model.edit(.readAll(request.articles, true)) } }
    }

    @ViewBuilder private func headerButton(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        let button = Button(action: action) {
            Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Circle())
        }.accessibilityLabel(title).buttonStyle(.plain)
        if #available(iOS 26, *) { button.glassEffect(.regular.interactive(), in: .circle) }
        else { button.background(.thinMaterial, in: Circle()) }
    }

    private func sources(_ items: [ReadSource]) -> some View {
        ForEach(items) { feed in
            let name = feed.displayName
            NavigationLink(value: Shelf.source(feed.id, name)) {
                HStack {
                    Badge(name: name)
                    Text(name).lineLimit(1)
                    if feed.error != nil { FetchWarning() }
                    Spacer()
                    if feed.unread > 0 { Text("\(feed.unread)").foregroundStyle(.secondary) }
                }.padding(.horizontal, 16).frame(minHeight: 46).contentShape(Rectangle())
            }.buttonStyle(.plain)
            .contextMenu {
                markAllButton(name, [feed])
                if !model.demo {
                    Button("Edit feed", systemImage: "pencil") { editing = feed }
                }
            }
        }
    }

    private func markAllButton(_ title: String, _ feeds: [ReadSource]) -> some View {
        let ids = Set(feeds.map(\.id))
        let request = MarkAllRequest(title, data.selection(.unread).filter { ids.contains($0.sourceId) })
        return Button("Mark all as read", systemImage: "checkmark.circle") { markAll = request }
            .disabled(request == nil)
    }

    private func destination(_ shelf: Shelf, _ icon: String, _ color: Color) -> some View {
        let items = data.selection(shelf)
        let count = switch shelf {
        case .today: items.filter { !$0.read }.count
        case .five: progress.total - progress.done
        default: items.count
        }
        return NavigationLink(value: shelf) {
            HStack(spacing: 12) {
                Image("ph-\(icon)-\(iconStyle)")
                    .resizable().scaledToFit().frame(width: 27, height: 27)
                    .foregroundStyle(scheme == .dark ? color.mix(with: .white, by: 0.31) : color.mix(with: .black, by: 0.18))
                    .accessibilityHidden(true)
                Text(shelf.name).font(.body.weight(.medium))
                Spacer()
                if count > 0 {
                    Text(count, format: .number).monospacedDigit().foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 53)
            .overlay(alignment: .top) {
                if shelf != .today { Divider().padding(.leading, 52) }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

extension Color {
    static let readCanvas = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.051, green: 0.055, blue: 0.063, alpha: 1) : .systemGroupedBackground
    })
}

struct Badge: View {
    let name: String

    var body: some View {
        Text(String(name.prefix(1)).uppercased())
            .font(.footnote.bold()).dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .foregroundStyle(.secondary)
            .frame(width: 24, height: 24)
            .background(.quaternary, in: .rect(cornerRadius: 5))
            .accessibilityHidden(true)
    }
}

private struct FetchWarning: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
            .accessibilityLabel("This feed could not be fetched.")
    }
}

struct Cover: View {
    let article: Article
    let progress: FiveProgress
    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    FiveSteps(progress: progress, tint: .white, track: .white.opacity(0.32)).frame(width: 96, height: 4)
                    Text("\(min(progress.done + 1, progress.total)) von \(progress.total)")
                    Text("\(progress.minutesLeft) min left")
                }
                .font(.caption.weight(.semibold)).monospacedDigit()
                .foregroundStyle(Color.orange.mix(with: .white, by: 0.58))
                Text(article.title).font(.system(.title2, design: .serif, weight: .bold)).lineLimit(3)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").padding(.bottom, 4).accessibilityHidden(true)
        }
        .foregroundStyle(.white).padding(18).frame(maxWidth: .infinity, minHeight: 148, alignment: .bottomLeading)
        .background {
            ZStack {
                LinearGradient(colors: [.indigo, .black], startPoint: .topTrailing, endPoint: .bottomLeading)
                StoryImage(article: article, size: .cover)
                LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .top, endPoint: .bottom)
            }.clipped()
        }
        .clipShape(.rect(cornerRadius: 20))
    }
}
