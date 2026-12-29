import MTGCore
import SwiftUI

/// A card to open, and the list it was opened from.
struct CardRoute: Hashable {
    let id: UUID
    let ids: [UUID]
}

/// Full-screen cards. Swiping sideways goes through the list the card was opened from.
struct CardPager: View {
    let route: CardRoute

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var current: UUID?

    init(route: CardRoute) {
        self.route = route
        _current = State(initialValue: route.id)
    }

    var body: some View {
        // Cards can leave the collection while this is open, for example by being combined with another.
        let owned = Set(store.entries.map(\.id))
        let ids = route.ids.filter(owned.contains)
        CardPages(ids: ids, current: Binding(get: { current.map { AnyHashable($0) } }, set: { current = $0?.base as? UUID })) { id in
            guard let id = id.base as? UUID else { return AnyView(EmptyView()) }
            return AnyView(CardDetailView(id: id, onGone: { dismiss() }).environment(store))
        }
            .ignoresSafeArea()
            .background(Color(.systemGroupedBackground))
            .toolbarBackground(.visible, for: .tabBar) // otherwise the card shows through it
            .navigationTitle(current.flatMap(store.entry)?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if ids.count > 1, let current, let index = ids.firstIndex(of: current) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Text("\(index + 1) of \(ids.count)").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
    }
}

/// UIKit's page control: it creates pages only as they are needed, and copes with pages that scroll vertically.
struct CardPages: UIViewControllerRepresentable {
    let ids: [AnyHashable]
    @Binding var current: AnyHashable?
    /// Makes the page for a card, including its environment.
    let content: (AnyHashable) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pages = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        pages.dataSource = context.coordinator
        pages.delegate = context.coordinator
        if let current { pages.setViewControllers([context.coordinator.page(current)], direction: .forward, animated: false) }
        return pages
    }

    func updateUIViewController(_ pages: UIPageViewController, context: Context) {
        let hasChanged = context.coordinator.parent.ids != ids
        context.coordinator.parent = self
        // Setting the open page again makes the control forget the neighbours it had prepared.
        if hasChanged, let open = pages.viewControllers { pages.setViewControllers(open, direction: .forward, animated: false) }
    }

    final class Page: UIHostingController<AnyView> {
        var id: AnyHashable?
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: CardPages

        init(_ parent: CardPages) { self.parent = parent }

        func page(_ id: AnyHashable) -> Page {
            let page = Page(rootView: parent.content(id))
            page.id = id
            return page
        }

        private func neighbour(of controller: UIViewController, offset: Int) -> UIViewController? {
            guard let id = (controller as? Page)?.id, let index = parent.ids.firstIndex(of: id),
                  parent.ids.indices.contains(index + offset) else { return nil }
            return page(parent.ids[index + offset])
        }

        func pageViewController(_ pages: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? {
            neighbour(of: controller, offset: -1)
        }

        func pageViewController(_ pages: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? {
            neighbour(of: controller, offset: 1)
        }

        func pageViewController(_ pages: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            if completed { parent.current = (pages.viewControllers?.first as? Page)?.id }
        }
    }
}

/// The picture shown while long-pressing a card in the list.
struct CardPreview: View {
    let entry: CollectionEntry

    var body: some View {
        AsyncImage(url: entry.normalImage) { $0.resizable().scaledToFit() } placeholder: {
            RoundedRectangle(cornerRadius: 12).fill(.quaternary).overlay { Text(entry.name).font(.headline) }
        }
        .frame(width: 280, height: 280 * 88 / 63)
    }
}

struct CardDetailView: View {
    let id: UUID
    /// Called when this card has left the collection.
    let onGone: () -> Void

    @Environment(CollectionStore.self) private var store
    @AppStorage("currency") private var currency = Currency.usd
    @State private var confirmingDelete = false
    @State private var isMoving = false
    @State private var isChangingSome = false

    var body: some View {
        if let entry = store.entry(id) {
            // Reads fall back to this copy while the screen closes after a delete.
            let binding = Binding(get: { store.entry(id) ?? entry }, set: { store.update($0) })
            Form {
                Section {
                    AsyncImage(url: entry.normalImage) { $0.resizable().scaledToFit() } placeholder: {
                        RoundedRectangle(cornerRadius: 12).fill(.quaternary).aspectRatio(63 / 88, contentMode: .fit)
                    }
                    .frame(maxWidth: 280)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .accessibilityLabel("Picture of \(entry.name)")
                }
                Section("Your copies") {
                    Stepper("Quantity: \(entry.quantity)", value: binding.quantity, in: 1...9999)
                    Picker("Finish", selection: binding.finish) {
                        ForEach(entry.availableFinishes, id: \.self) { Text($0.label) }
                    }
                    Picker("Condition", selection: binding.condition) {
                        ForEach(Condition.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    Picker("Language", selection: binding.language) {
                        ForEach(CardLanguage.all, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    if entry.quantity > 1 {
                        Button("Change just some copies…") { isChangingSome = true }
                    }
                    Button { isMoving = true } label: {
                        LabeledContent("Kept in", value: store.library.location(entry.locationID)?.name ?? "No binder")
                    }
                    .accessibilityHint("Moves copies to a binder")
                    let decks = store.library.decks.filter { $0.quantity(of: entry.name) > 0 }.map(\.name)
                    if !decks.isEmpty { LabeledContent("Used in", value: decks.formatted()) }
                    TextField("Notes", text: binding.notes, axis: .vertical)
                }
                Section {
                    ForEach(entry.availableFinishes, id: \.self) { finish in
                        LabeledContent(finish.label) {
                            PriceText(price: entry.prices.price(for: finish, in: currency), currency: currency)
                        }
                    }
                } header: {
                    Text("Prices")
                } footer: {
                    Text("From Scryfall, \(entry.pricesUpdatedAt.formatted(date: .abbreviated, time: .shortened)). Prices don't account for condition or language.")
                }
                Section("Card") {
                    LabeledContent("Type", value: entry.typeLine)
                    LabeledContent("Set", value: "\(entry.setName) (\(entry.setCode.uppercased()))")
                    LabeledContent("Collector number", value: entry.collectorNumber)
                    LabeledContent("Rarity", value: entry.rarity.capitalized)
                    if let url = entry.scryfallURI { Link("View on Scryfall", destination: url) }
                }
                Button("Remove from collection", role: .destructive) { confirmingDelete = true }
                    .confirmationDialog("Remove \(entry.name) from your collection?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                        Button("Remove", role: .destructive) {
                            store.delete([id])
                            onGone()
                        }
                    }
            }
            .sheet(isPresented: $isChangingSome) { ChangeCopiesView(entry: entry) }
            .sheet(isPresented: $isMoving) {
                MoveView(ids: [id]) { _ in
                    // The stack may have merged into another one, leaving nothing to show here.
                    if store.entry(id) == nil { onGone() }
                }
            }
        } else {
            ContentUnavailableView("This card is no longer in your collection", systemImage: "square.stack")
        }
    }
}
