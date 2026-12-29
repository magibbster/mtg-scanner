import MTGCore
import SwiftUI

/// Changes some copies in a stack, such as the one foil among four regular cards.
struct ChangeCopiesView: View {
    let entry: CollectionEntry

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var copies = 1
    @State private var finish: Finish
    @State private var condition: Condition
    @State private var language: String

    init(entry: CollectionEntry) {
        self.entry = entry
        _finish = State(initialValue: entry.finish)
        _condition = State(initialValue: entry.condition)
        _language = State(initialValue: entry.language)
    }

    private var isChanged: Bool {
        finish != entry.finish || condition != entry.condition || language != entry.language
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper("Copies to change: \(copies) of \(entry.quantity)", value: $copies, in: 1...max(1, entry.quantity))
                }
                Section {
                    Picker("New finish", selection: $finish) {
                        ForEach(entry.availableFinishes, id: \.self) { Text($0.label) }
                    }
                    Picker("New condition", selection: $condition) {
                        ForEach(Condition.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    Picker("New language", selection: $language) {
                        ForEach(CardLanguage.all, id: \.code) { Text($0.name).tag($0.code) }
                    }
                } footer: {
                    if entry.availableFinishes.count == 1 {
                        Text("This printing only comes in one finish: \(entry.availableFinishes[0].label.lowercased()).")
                    }
                }
            }
            .navigationTitle(entry.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Change") {
                        store.edit { $0.change(entry.id, copies: copies, finish: finish, condition: condition, language: language) }
                        dismiss()
                    }
                    .disabled(!isChanged)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
