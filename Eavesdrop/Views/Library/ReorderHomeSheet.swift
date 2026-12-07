import SwiftUI

/// Reorders the bands Home is built from — Pinned, Folders and the rest of the
/// podcasts — rather than the items inside them.
struct ReorderHomeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appSettings) private var settings
    @Environment(LibraryStore.self) private var library

    @State private var sections: [HomeSection] = []
    @State private var didLoad = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(sections) { section in
                        Label(section.label, systemImage: section.symbol)
                    }
                    .onMove { from, to in
                        sections.move(fromOffsets: from, toOffset: to)
                        apply()
                    }
                } footer: {
                    Text("Sections you have nothing in are skipped, so an empty Pinned band won't take up space at the top.")
                }
            }
            // The sheet exists only to reorder, so making people tap Edit first
            // would be pure ceremony.
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Home Sections")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                guard !didLoad else { return }
                didLoad = true
                sections = settings?.homeSections ?? HomeSection.allCases
            }
        }
    }

    private func apply() {
        settings?.homeSections = sections
        library.save()
    }
}
