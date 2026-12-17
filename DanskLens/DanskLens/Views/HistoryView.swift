import SwiftData
import SwiftUI

/// "History & Sheet": search, filter, correct and export everything logged.
struct HistoryView: View {
    enum DateFilter: String, CaseIterable, Identifiable {
        case all = "All time"
        case today = "Today"
        case week = "7 days"
        case month = "30 days"
        var id: String { rawValue }

        var cutoff: Date? {
            let calendar = Calendar.current
            switch self {
            case .all: return nil
            case .today: return calendar.startOfDay(for: .now)
            case .week: return calendar.date(byAdding: .day, value: -7, to: .now)
            case .month: return calendar.date(byAdding: .day, value: -30, to: .now)
            }
        }
    }

    enum SortOrder: String, CaseIterable, Identifiable {
        case recent = "Last seen"
        case added = "Date added"
        case alphabetical = "A → Å"
        case mostScanned = "Most scanned"
        var id: String { rawValue }
    }

    @Query(sort: \ScanEntry.lastSeen, order: .reverse) private var entries: [ScanEntry]

    @State private var searchText = ""
    @State private var categoryFilter: ItemCategory?
    @State private var dateFilter: DateFilter = .all
    @State private var sortOrder: SortOrder = .recent
    @State private var shareFile: ShareableFile?
    @State private var isExporting = false
    @State private var exportError: String?
    @State private var showsDeleteAllConfirmation = false

    private var filtered: [ScanEntry] {
        var result = entries

        if let cutoff = dateFilter.cutoff {
            result = result.filter { $0.lastSeen >= cutoff }
        }
        if let categoryFilter {
            result = result.filter { $0.category == categoryFilter }
        }
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !needle.isEmpty {
            result = result.filter {
                $0.danishText.lowercased().contains(needle)
                    || $0.englishText.lowercased().contains(needle)
                    || $0.notes.lowercased().contains(needle)
                    || $0.storeName.lowercased().contains(needle)
            }
        }

        switch sortOrder {
        case .recent: result.sort { $0.lastSeen > $1.lastSeen }
        case .added: result.sort { $0.dateAdded > $1.dateAdded }
        case .alphabetical: result.sort { $0.danishText.localizedCaseInsensitiveCompare($1.danishText) == .orderedAscending }
        case .mostScanned: result.sort { $0.timesScanned > $1.timesScanned }
        }
        return result
    }

    var body: some View {
        List {
            Section {
                exportRow
            }

            Section {
                Picker("Date", selection: $dateFilter) {
                    ForEach(DateFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        FilterChip(title: "All", isOn: categoryFilter == nil) { categoryFilter = nil }
                        ForEach(ItemCategory.allCases) { category in
                            FilterChip(
                                title: category.rawValue,
                                systemImage: category.symbolName,
                                isOn: categoryFilter == category
                            ) {
                                categoryFilter = (categoryFilter == category) ? nil : category
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 0))
            } header: {
                Text("Filter")
            }

            Section {
                if filtered.isEmpty {
                    ContentUnavailableView(
                        entries.isEmpty ? "Nothing logged yet" : "No matches",
                        systemImage: entries.isEmpty ? "camera.viewfinder" : "magnifyingglass",
                        description: Text(entries.isEmpty
                            ? "Point the camera at a Danish label and words will appear here."
                            : "Try a different search or filter.")
                    )
                } else {
                    ForEach(filtered) { entry in
                        NavigationLink {
                            EntryDetailView(entry: entry)
                        } label: {
                            EntryRow(entry: entry)
                        }
                    }
                    .onDelete(perform: delete)
                }
            } header: {
                HStack {
                    Text("\(filtered.count) of \(entries.count) words")
                    Spacer()
                    Text("Total scans: \(entries.reduce(0) { $0 + $1.timesScanned })")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("History & Sheet")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search Danish, English, notes, store")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort by", selection: $sortOrder) {
                        ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Divider()
                    Button(role: .destructive) {
                        showsDeleteAllConfirmation = true
                    } label: {
                        Label("Delete all entries", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
            }
            ToolbarItem(placement: .topBarLeading) { EditButton() }
        }
        .sheet(item: $shareFile) { file in
            ShareSheet(items: [file.url])
        }
        .alert("Delete every entry?", isPresented: $showsDeleteAllConfirmation) {
            Button("Delete all", role: .destructive) { StorageManager.shared.deleteAll() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This clears the database. Any spreadsheet you already exported to Files or iCloud Drive stays where it is.")
        }
        .alert("Export failed", isPresented: .init(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    private var exportRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: ExcelExporter.isUsingICloud ? "icloud.fill" : "folder.fill")
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ExcelExporter.workbookName)
                        .font(.subheadline.weight(.semibold))
                    Text(ExcelExporter.isUsingICloud
                         ? "iCloud Drive › DanskLens"
                         : "On My iPhone › DanskLens")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 10) {
                Button {
                    export(format: .excel)
                } label: {
                    Label("Export / Share Excel Sheet", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isExporting || entries.isEmpty)

                Button {
                    export(format: .csv)
                } label: {
                    Image(systemName: "doc.plaintext")
                }
                .buttonStyle(.bordered)
                .disabled(isExporting || entries.isEmpty)
                .accessibilityLabel("Export CSV")
            }

            if isExporting {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.vertical, 4)
    }

    private func export(format: StorageManager.ExportFormat) {
        isExporting = true
        Task {
            defer { isExporting = false }
            do {
                shareFile = ShareableFile(url: try await StorageManager.shared.exportMasterSheet(format: format))
            } catch {
                exportError = error.localizedDescription
            }
        }
    }

    private func delete(at offsets: IndexSet) {
        let doomed = offsets.map { filtered[$0] }
        StorageManager.shared.delete(doomed)
    }
}

// MARK: - Rows

private struct EntryRow: View {
    let entry: ScanEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(entry.danishText)
                    .font(.headline)
                    .lineLimit(2)
                Spacer(minLength: 4)
                if entry.timesScanned > 1 {
                    Text("×\(entry.timesScanned)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            Text(entry.englishText.isEmpty ? "—" : entry.englishText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            HStack(spacing: 8) {
                Label(entry.category.rawValue, systemImage: entry.category.symbolName)
                Text(entry.lastSeen, format: .dateTime.day().month().hour().minute())
                if !entry.storeName.isEmpty {
                    Text(entry.storeName).lineLimit(1)
                }
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}

private struct FilterChip: View {
    let title: String
    var systemImage: String?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(isOn ? Color.accentColor : Color(.secondarySystemFill), in: Capsule())
            .foregroundStyle(isOn ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}
