import MTGCore
import SwiftUI

struct ExportView: View {
    /// Used in the file name.
    let name: String
    /// The cards currently visible in the list.
    let shown: [CollectionEntry]
    let all: [CollectionEntry]
    let currency: Currency

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var format: ExportFormat
    @State private var onlyShown = false
    @State private var file: ExportedFile?
    @State private var errorMessage: String?

    /// Offers a full backup if `isWholeCollection`.
    init(name: String, shown: [CollectionEntry], all: [CollectionEntry], currency: Currency, isWholeCollection: Bool) {
        self.name = name
        self.shown = shown
        self.all = all
        self.currency = currency
        formats = ExportFormat.allCases.filter { isWholeCollection || $0 != .backup }
        _format = State(initialValue: formats[0])
    }

    private let formats: [ExportFormat]
    private var entries: [CollectionEntry] { onlyShown ? shown : all }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Format", selection: $format) {
                        ForEach(formats) { Text($0.rawValue).tag($0) }
                    }
                    if shown.count != all.count && format != .backup {
                        Toggle("Only cards matching the current filters", isOn: $onlyShown)
                    }
                } footer: {
                    Text(format.explanation)
                }
                Section {
                    Button(format == .backup ? "Export backup" : "Export \(cardCountText(entries.cardCount))", systemImage: "square.and.arrow.up") { writeFile() }
                        .disabled(entries.isEmpty && format != .backup)
                } footer: {
                    if let errorMessage { Text(errorMessage) }
                }
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $file) { ShareSheet(url: $0.url).presentationDetents([.medium, .large]).ignoresSafeArea() }
        }
        .presentationDetents([.medium, .large])
    }

    private func writeFile() {
        let text = format == .backup ? CollectionExporter.backup(store.library)
            : CollectionExporter.export(entries, as: format, currency: currency, locations: store.locations)
        do {
            file = ExportedFile(url: try ExportedFile.write(text, title: name, format: format))
            errorMessage = nil
        } catch {
            errorMessage = "The file couldn't be created. \(error.localizedDescription)"
        }
    }
}

struct ExportedFile: Identifiable {
    let url: URL
    var id: URL { url }

    /// Writes a new file every time, so that two exports never have the same name.
    static func write(_ text: String, title: String, format: ExportFormat) throws -> URL {
        let folder = URL.temporaryDirectory
        let name = CollectionExporter.fileName(title, format: format) {
            FileManager.default.fileExists(atPath: folder.appending(path: $0).path)
        }
        let url = folder.appending(path: name)
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
