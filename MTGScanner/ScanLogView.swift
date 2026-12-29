import MTGCore
import SwiftUI

/// Lists what was scanned, in order, so that it can be compared with the real cards.
struct ScanLogView: View {
    let model: ScanModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(model.log.items.enumerated().reversed()), id: \.element.id) { index, item in
                        HStack(spacing: 12) {
                            Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 32, alignment: .trailing)
                            VStack(alignment: .leading) {
                                Text(item.name)
                                Text(item.printing).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                } footer: {
                    Text("The last card scanned is at the top. Starting over only resets this count. Your cards stay in your collection.")
                }
            }
            .overlay {
                if model.log.items.isEmpty { ContentUnavailableView("Nothing scanned yet", systemImage: "camera.viewfinder") }
            }
            .navigationTitle("\(model.log.items.count) scanned")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Start over") { model.log.startOver() }.disabled(model.log.items.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
