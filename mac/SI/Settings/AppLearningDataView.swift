import AppKit
import SwiftUI

struct AppLearningDataView: View {
    @Bindable var browser: AppLearningDataBrowser
    let name: String
    let icon: NSImage?
    @State private var pendingDeletion: AppLearningDataBrowser.Deletion?
    @State private var confirmsDeletion = false
    @ScaledMetric private var iconSize = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let icon {
                    Image(nsImage: icon).resizable().scaledToFit()
                        .frame(width: iconSize, height: iconSize).accessibilityHidden(true)
                } else {
                    Image(systemName: "app").resizable().scaledToFit().foregroundStyle(.secondary)
                        .frame(width: iconSize, height: iconSize).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.title2.bold())
                    Text(L10n.format("%ld words · %ld word grams", browser.wordCount, browser.gramCount))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if let updated = browser.updated {
                    VStack(alignment: .trailing) {
                        Text("Last Updated").font(.caption).foregroundStyle(.secondary)
                        Text(updated, format: .dateTime.year().month().day().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Picker("Data Type", selection: $browser.kind) {
                Text("Vocabulary (.silex)").tag(AppLearningDataKind.words)
                Text("Word Grams (.sigram)").tag(AppLearningDataKind.grams)
            }
            .pickerStyle(.segmented).disabled(browser.isDeleting || browser.settings.isClearing)
            HStack {
                TextField("Search words or readings", text: $browser.search).textFieldStyle(.roundedBorder)
                Picker("Sort by Count", selection: $browser.ascending) {
                    Text("Most Frequent First").tag(false)
                    Text("Least Frequent First").tag(true)
                }
                .labelsHidden()
                .frame(width: 200)
            }
            .disabled(browser.isDeleting || browser.settings.isClearing)
            Table(browser.entries, selection: $browser.selection) {
                TableColumn("Text") { entry in Text(verbatim: entry.text).help(entry.text) }
                TableColumn("Reading") { entry in Text(verbatim: entry.reading).foregroundStyle(.secondary).help(entry.reading) }
                TableColumn("Order") { entry in Text(entry.words.count, format: .number) }.width(60)
                TableColumn("Observations") { entry in Text(entry.count, format: .number).monospacedDigit() }.width(min: 100, ideal: 120)
            }
            .disabled(browser.isBusy)
            .overlay {
                if browser.isLoading { ProgressView("Opening app data…") }
                else if browser.entries.isEmpty {
                    ContentUnavailableView("No App Data", systemImage: "text.magnifyingglass",
                                           description: Text("Try another search or refresh saved data."))
                }
            }
            if let error = browser.errorMessage { Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button("Previous") { Task { await browser.previous() } }.disabled(!browser.hasPrevious || browser.isBusy)
                Button("Next") { Task { await browser.next() } }.disabled(!browser.hasNext || browser.isBusy)
                Text(L10n.format("Showing %ld–%ld of %ld", browser.entries.isEmpty ? 0 : browser.offset + 1,
                                 browser.offset + browser.entries.count, browser.total))
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Refresh") { Task { await browser.refresh() } }.disabled(browser.isBusy)
                Button("Delete Selected…", role: .destructive, action: confirmDeletion)
                    .disabled(browser.deletion == nil || browser.isBusy)
                    .confirmationDialog("Delete selected app data?", isPresented: $confirmsDeletion, presenting: pendingDeletion) { deletion in
                        Button("Delete", role: .destructive) { Task { await browser.delete(deletion) } }
                        Button("Cancel", role: .cancel) {}
                    } message: { deletion in
                        Text(verbatim: deletion.entry.text)
                        if deletion.kind == .words {
                            Text("Deleting this word also deletes every word gram that references it. Future app samples can learn it again.")
                        } else {
                            Text("Only this word gram is deleted; vocabulary and other grams are kept. Future app samples can learn it again.")
                        }
                    }
            }
            Text("Counts are learning observations, not candidate selections. Search and paging use a fixed snapshot; Refresh opens the latest saved data.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .frame(minWidth: 760, minHeight: 480)
        .environment(\.locale, L10n.locale)
        .task(id: browser.query) { await browser.searchPage() }
        .onChange(of: browser.settings.dataRevision) { browser.savedDataChanged() }
    }

    private func confirmDeletion() {
        pendingDeletion = browser.deletion
        confirmsDeletion = pendingDeletion != nil
    }
}
