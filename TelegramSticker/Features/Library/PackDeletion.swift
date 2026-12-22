import SwiftUI

struct PackDeletion {
    let ids: Set<String>
    let title: String
    let message: String
    /// Asked for with the buttons of edit mode. Deleting any other pack leaves the selection alone.
    let endsEditing: Bool

    init(ids: Set<String>, packs: [PackManifestV1], endsEditing: Bool = false) {
        self.ids = ids
        self.endsEditing = endsEditing
        let scope = LibraryChangeJournal.cloudKitConfigured && LibrarySyncService.shared.enabled ? "모든 기기에서 " : ""
        title = scope + (ids.count == 1 ? "이 팩을 삭제할까요?" : "팩 \(ids.count)개를 삭제할까요?")
        let names = packs.filter { ids.contains($0.id) }.map(\.title)
        message = names.isEmpty ? ids.sorted().joined(separator: ", ")
            : names.count > 3 ? names.prefix(3).joined(separator: ", ") + " 외 \(names.count - 3)개" : names.joined(separator: ", ")
    }
}

extension View {
    /// Attached to the whole screen, never to a row or toolbar button: dismissing a popover
    /// anchored inside the sidebar leaves the next pack without its navigation title.
    func packDeletionAlert(_ deletion: Binding<PackDeletion?>, delete: @escaping (PackDeletion) -> Void) -> some View {
        alert(deletion.wrappedValue?.title ?? "", isPresented: Binding(get: { deletion.wrappedValue != nil },
            set: { if !$0 { deletion.wrappedValue = nil } }), presenting: deletion.wrappedValue) { value in
            Button("삭제", role: .destructive) {
                // A download may have started while this was open. Waiting for it would lock the list.
                if LibraryActivity.shared.allowsDirectChange { delete(value) }
            }
            Button("취소", role: .cancel) {}
        } message: { Text($0.message) }
    }
}
