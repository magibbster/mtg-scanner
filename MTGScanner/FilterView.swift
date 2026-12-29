import MTGCore
import SwiftUI

struct FilterView: View {
    @Binding var query: CollectionQuery
    let currency: Currency
    let entries: [CollectionEntry]
    let showsLocations: Bool

    @Environment(CollectionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingPrice: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("Color") {
                    ForEach(CardColor.allCases, id: \.self) { color in
                        Toggle(isOn: $query.colors.contains(color)) { HStack { ColorDot(color: color, size: 16); Text(color.label) } }
                    }
                    Toggle(isOn: $query.includeColorless) { HStack { ColorDot(color: nil, size: 16); Text("Colorless") } }
                }
                Section("Price in \(currency.rawValue)") {
                    TextField("Lowest", value: $query.minPrice, format: .number)
                    TextField("Highest", value: $query.maxPrice, format: .number)
                }
                .keyboardType(.decimalPad)
                .focused($editingPrice)
                Section {
                    if showsLocations && !store.locations.isEmpty {
                        choices("Kept in", places, $query.locations)
                    }
                    choices("Rarity", CollectionQuery.rarityOrder.map { ($0, $0.capitalized) }, $query.rarities)
                    choices("Type", CollectionQuery.cardTypes.map { ($0, $0) }, $query.types)
                    choices("Set", ownedSets, $query.setCodes)
                    choices("Finish", Finish.allCases.map { ($0, $0.label) }, $query.finishes)
                    choices("Condition", Condition.allCases.map { ($0, $0.rawValue) }, $query.conditions)
                    choices("Language", ownedLanguages, $query.languages)
                }
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear") { query.clearFilters() }.disabled(query.activeFilterCount == 0)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        editingPrice = false // commits a price that is still being typed
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { editingPrice = false }
                }
            }
        }
    }

    private var places: [(UUID?, String)] {
        [(nil, "Not in a binder")] + store.locations.sortedByName.map { ($0.id, $0.name) }
    }

    /// Also those already chosen, so that they can be turned off after the last card in them is gone.
    private var ownedLanguages: [(String, String)] {
        Set(entries.map(\.language)).union(query.languages)
            .map { ($0, CardLanguage.name(for: $0)) }
            .sorted { $0.1 < $1.1 }
    }

    private var ownedSets: [(String, String)] {
        Dictionary(entries.map { ($0.setCode, $0.setName) }, uniquingKeysWith: { first, _ in first })
            .map { ($0.key, $0.value) }
            .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    private func choices<T: Hashable>(_ title: String, _ options: [(T, String)], _ selection: Binding<Set<T>>) -> some View {
        NavigationLink {
            List(options, id: \.0) { option in
                Toggle(option.1, isOn: selection.contains(option.0))
            }
            .navigationTitle(title)
        } label: {
            LabeledContent(title, value: selection.wrappedValue.isEmpty ? "Any" : "\(selection.wrappedValue.count) selected")
        }
    }
}

private extension Binding {
    /// Whether the set contains this value, as a switch.
    func contains<T: Hashable>(_ element: T) -> Binding<Bool> where Value == Set<T> {
        Binding<Bool>(
            get: { wrappedValue.contains(element) },
            set: { isOn in
                if isOn { wrappedValue.insert(element) } else { wrappedValue.remove(element) }
            })
    }
}
