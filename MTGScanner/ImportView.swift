import MTGCore
import SwiftUI
import UniformTypeIdentifiers

/// Picks a file, looks its cards up, and shows what was found before anything is added.
struct ImportView: View {
    private enum Step {
        case pick
        case lookingUp(done: Int, total: Int)
        case review(found: [ImportedCard], problems: [String])
        case backup(Library)
    }

    /// Where cards go unless the file says otherwise.
    @State var destination: UUID?

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.pick
    @State private var isPicking = false
    @State private var errorMessage: String?
    @State private var lookup: Task<Void, Never>?
    @State private var replacesAll = false
    @State private var confirmingReplace = false

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .pick: pick
                case .lookingUp(let done, let total):
                    ProgressView(value: Double(done), total: Double(max(total, 1))) {
                        Text("Looking up cards")
                    } currentValueLabel: {
                        Text("\(done) of \(total) lines")
                    }
                    .padding(32)
                case .review(let found, let problems): review(found, problems)
                case .backup(let library): restore(library)
                }
            }
            .navigationTitle("Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.json, .commaSeparatedText, .tabSeparatedText, .plainText, .text]) { result in
            do { try read(result.get()) } catch { errorMessage = error.localizedDescription }
        }
        .onDisappear { lookup?.cancel() }
        #if DEBUG
        .onAppear {
            // Lets the UI test skip the system file picker.
            if case .pick = step, let text = ProcessInfo.processInfo.environment["IMPORT_TEXT"] { start(Data(text.utf8)) }
        }
        #endif
    }

    private var pick: some View {
        ContentUnavailableView {
            Label("Import cards from a file", systemImage: "square.and.arrow.down")
        } description: {
            Text(errorMessage ?? "Choose a backup, CSV file or text list from this app, or from most other card apps. Imported cards count as cards you own.")
        } actions: {
            Button("Choose file") { isPicking = true }.buttonStyle(.borderedProminent)
        }
    }

    private func restore(_ backup: Library) -> some View {
        Form {
            Section("In this backup") {
                LabeledContent("Cards", value: "\(backup.entries.cardCount)")
                LabeledContent("Binders", value: "\(backup.locations.count)")
                LabeledContent("Decks", value: "\(backup.decks.count)")
            }
            Section {
                Button("Restore this backup", role: .destructive) { confirmingReplace = true }
                    .confirmationDialog("Replace everything in the app?", isPresented: $confirmingReplace, titleVisibility: .visible) {
                        Button("Replace everything", role: .destructive) {
                            store.restore(backup)
                            dismiss()
                        }
                    } message: {
                        Text("Your current \(cardCountText(store.entries.cardCount)), binders and decks will be removed. This can't be undone.")
                    }
            } footer: {
                Text("This replaces your cards, binders and decks with the ones in the backup.")
            }
        }
    }

    private func review(_ found: [ImportedCard], _ problems: [String]) -> some View {
        let count = found.reduce(0) { $0 + $1.row.quantity }
        let guesses = found.filter { !$0.isExactPrinting }
        let hasLocations = found.contains { $0.row.locationName != nil }
        let needsDestination = found.contains { $0.row.locationName == nil }

        return Form {
            Section {
                LabeledContent("Cards found", value: "\(count)")
                if needsDestination && !store.locations.isEmpty {
                    LocationPicker(title: hasLocations ? "Put the rest in" : "Put them in", selection: $destination)
                }
                if !store.entries.isEmpty {
                    Toggle("Replace my whole collection", isOn: $replacesAll)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if hasLocations { Text("Binders and decks named in the file will be created if you don't have them.") }
                    if !store.entries.isEmpty {
                        Text(replacesAll
                            ? "Your current \(cardCountText(store.entries.cardCount)) will be removed. Use this to restore a backup."
                            : "These cards are added to the ones you have. If you already have them in the app, they'll be counted twice.")
                    }
                }
            }
            Section {
                Button(replacesAll ? "Replace collection" : "Add \(cardCountText(count))", role: replacesAll ? .destructive : nil) {
                    if replacesAll { confirmingReplace = true } else { finish(found) }
                }
                .disabled(found.isEmpty)
                .confirmationDialog("Replace your whole collection?", isPresented: $confirmingReplace, titleVisibility: .visible) {
                    Button("Replace collection", role: .destructive) { finish(found) }
                } message: {
                    Text("\(cardCountText(store.entries.cardCount)) will be removed and \(count) added. This can't be undone.")
                }
            }
            if !problems.isEmpty {
                Section {
                    ForEach(Array(problems.enumerated()), id: \.offset) { Text($0.element) }
                } header: {
                    Text("Not found, won't be added")
                }
            }
            if !guesses.isEmpty {
                Section {
                    ForEach(Array(guesses.enumerated()), id: \.offset) { _, item in
                        LabeledContent(item.card.name, value: item.card.setName)
                    }
                } header: {
                    Text("Printing not certain")
                } footer: {
                    Text("The file didn't identify the exact printing, so one was chosen. Its price may differ from yours.")
                }
            }
        }
    }

    private func read(_ url: URL) throws {
        // Files from outside the app need permission for the time they are read.
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        start(try Data(contentsOf: url))
    }

    private func start(_ data: Data) {
        if let backup = CollectionFile.backup(from: data) { return step = .backup(backup) }
        do {
            let parsed = try CollectionImporter.parse(data)
            let total = parsed.rows.count
            errorMessage = nil
            step = .lookingUp(done: 0, total: total)
            lookup = Task {
                do {
                    let result = try await store.client.resolve(parsed.rows) { remaining in
                        await MainActor.run { step = .lookingUp(done: total - remaining, total: total) }
                    }
                    step = .review(found: result.found, problems: parsed.unreadable + result.missing.map(\.summary))
                } catch {
                    guard !Task.isCancelled else { return }
                    errorMessage = "The cards couldn't be looked up. \(error.localizedDescription)"
                    step = .pick
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func finish(_ found: [ImportedCard]) {
        store.edit {
            $0.add(found, to: destination, replacingAll: replacesAll)
            $0.convertDeckLocations()
        }
        dismiss()
    }
}
