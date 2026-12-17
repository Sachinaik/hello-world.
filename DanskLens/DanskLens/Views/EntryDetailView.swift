import SwiftData
import SwiftUI

/// Correct a row: fix a translation, re-categorise, add notes or a store.
struct EntryDetailView: View {
    @Bindable var entry: ScanEntry
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Danish") {
                TextField("Danish text", text: $entry.danishText, axis: .vertical)
                    .font(.headline)
            }

            Section("English") {
                TextField("English translation", text: $entry.englishText, axis: .vertical)
            }

            Section("Classification") {
                Picker("Category", selection: $entry.category) {
                    ForEach(ItemCategory.allCases) { category in
                        Label(category.rawValue, systemImage: category.symbolName).tag(category)
                    }
                }
                TextField("Location / Store", text: $entry.storeName)
                Toggle("Favourite", isOn: $entry.isFavorite)
            }

            Section("Notes") {
                TextField("Notes", text: $entry.notes, axis: .vertical)
                    .lineLimit(3...8)
            }

            Section("Record") {
                LabeledContent("Times scanned", value: "\(entry.timesScanned)")
                LabeledContent("Date added") {
                    Text(entry.dateAdded, format: .dateTime.day().month().year().hour().minute())
                }
                LabeledContent("Last seen") {
                    Text(entry.lastSeen, format: .dateTime.day().month().year().hour().minute())
                }
                LabeledContent("Captured by", value: entry.source == .tap ? "Tap to save" : "Smart auto-save")
                if !entry.engineRaw.isEmpty {
                    LabeledContent("Translated by", value: entry.engineRaw.capitalizedFirst)
                }
            }

            Section {
                Button(role: .destructive) {
                    StorageManager.shared.delete([entry])
                    dismiss()
                } label: {
                    Label("Delete this entry", systemImage: "trash")
                }
            }
        }
        .navigationTitle(entry.danishText)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { StorageManager.shared.save() }
    }
}
