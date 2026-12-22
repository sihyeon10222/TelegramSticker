import SwiftUI

struct PackUpdatesRequest: Identifiable {
    let id = UUID()
    /// Nil means every installed pack.
    var packIDs: Set<String>? = nil
    var checkOnOpen = false
}

struct PackUpdatesView: View {
    let request: PackUpdatesRequest
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    @State private var packs: [PackManifestV1] = []
    @State private var client: WorkerClient?
    @State private var loaded = false
    @State private var reloadGeneration = 0
    private var service: PackUpdateService { .shared }
    private var activity: LibraryActivity { .shared }
    private var updates: [PackUpdateEntry] { packs.compactMap { service.entries[$0.id] }.filter { $0.difference.hasChanges } }
    private var failed: [PackManifestV1] { packs.filter { service.errors[$0.id] != nil } }
    private var ready: [PackUpdateEntry] { updates.filter { service.errors[$0.id] == nil } }
    private var busy: Bool { service.isChecking || activity.isBusy }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(updates) { card($0) }
                    if !failed.isEmpty { failures }
                }
                .padding(16)
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
                .appMotion(updates.map(\.id) + failed.map(\.id))
            }
            .overlay { if updates.isEmpty, failed.isEmpty { placeholder } }
            .background(Color(uiColor: .systemGroupedBackground))
            .safeAreaBar(edge: .bottom) {
                if updates.count > 1 {
                    Button { router.applyUpdates(ready) } label: { Text("\(ready.count)개 모두 업데이트").frame(maxWidth: .infinity) }
                        .appButton(.primary).controlSize(.large)
                        .disabled(busy || ready.isEmpty)
                        .padding(.horizontal, 20).padding(.vertical, 12).frame(maxWidth: 560)
                }
            }
            .navigationTitle("팩 업데이트")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetCloseButton { dismiss() } }
            .refreshable { await service.check(packs: packs) }
        }
        .appSheetBackground()
        .workNotificationScreen("packUpdates")
        .onChange(of: activity.libraryChangeID) { Task { await reload() } }
        .task {
            client = .standard()
            await reload()
            if request.checkOnOpen { await service.check(packs: packs) }
        }
    }

    @ViewBuilder private var placeholder: some View {
        if service.isChecking || !loaded {
            ProgressView(service.status ?? "업데이트를 확인하고 있어요")
        } else {
            ContentUnavailableView("모두 최신이에요", systemImage: "checkmark.circle",
                                   description: Text("텔레그램에서 팩이 바뀌면 여기에 나타나요."))
        }
    }

    private func card(_ entry: PackUpdateEntry) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ButtonRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.installed.title).font(.headline)
                    Text(service.errors[entry.id] ?? entry.difference.summary).font(.subheadline)
                        .foregroundStyle(service.errors[entry.id] == nil ? Color.secondary : Color.red)
                }
            } action: {
                Button("업데이트") { router.applyUpdates([entry]) }
                    .appButton(updates.count > 1 ? .secondary : .primary).controlSize(.small)
                    .disabled(busy || service.errors[entry.id] != nil)
            }
            PackUpdateChangesView(entry: entry, client: client)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
    }

    private var failures: some View {
        VStack(alignment: .leading, spacing: 12) {
            ButtonRow {
                // The packs stay listed while they are checked again, so this has to say that it is happening.
                Text(service.status ?? "확인하지 못한 팩 \(failed.count)개").font(.headline)
            } action: {
                Button("다시 확인") { Task { await service.check(packs: failed) } }.appButton().controlSize(.small).disabled(busy)
            }
            ForEach(failed) { pack in
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack.title).font(.subheadline.weight(.semibold))
                    Text(service.errors[pack.id] ?? "").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
    }

    private func reload() async {
        reloadGeneration += 1
        let generation = reloadGeneration
        defer { loaded = true }
        // Batch installs publish repeatedly; an older read must not win.
        guard let all = try? await LibrarySnapshotLoader.shared.loadShared().snapshot.packs, generation == reloadGeneration else { return }
        packs = all.filter { $0.telegramName != nil && request.packIDs?.contains($0.id) != false }
        await service.restore(packs: all)
    }
}
