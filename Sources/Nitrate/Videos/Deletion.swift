import SwiftUI

/// A video or a damaged folder the user wants to delete, and how that is done.
struct Deletion {
    let name: String
    let run: () async throws -> Void
}

extension View {
    /// Asks once, then deletes. Says so when that fails.
    func asks(for deletion: Binding<Deletion?>) -> some View {
        modifier(DeletionDialogs(deletion: deletion))
    }
}

private struct DeletionDialogs: ViewModifier {
    @Binding var deletion: Deletion?
    @Local private var failure: (name: String, reason: String)?

    func body(content: Content) -> some View {
        content
            .alert(
                "Delete “\(deletion?.name ?? "")”?",
                isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion
            ) { deletion in
                Button("Delete", role: .destructive) { delete(deletion) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The video’s folder and everything in it will move to the Trash.")
            }
            .alert(
                "Couldn’t delete “\(failure?.name ?? "")”",
                isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }), presenting: failure
            ) { _ in
            } message: {
                Text($0.reason)
            }
    }

    private func delete(_ deletion: Deletion) {
        Task {
            do {
                try await deletion.run()
            } catch {
                failure = (deletion.name, error.localizedDescription)
            }
        }
    }
}
