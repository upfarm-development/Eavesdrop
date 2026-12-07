import SwiftData
import SwiftUI

/// Shows what sorting the library into folders would do, before it does it.
struct SmartFoldersSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(LibraryStore.self) private var library

    @Query(sort: \Podcast.title) private var podcasts: [Podcast]
    @Query(sort: [SortDescriptor(\Folder.name, comparator: .localizedStandard)])
    private var folders: [Folder]

    /// Off by default, so filing done by hand survives unless it is asked for.
    @State private var includeAlreadyFoldered = false
    @State private var chosen: Set<String> = []
    @State private var didSeed = false

    private var plans: [SmartFolderPlan] {
        SmartFolders.plan(for: podcasts, includingFoldered: includeAlreadyFoldered)
    }

    private var selected: [SmartFolderPlan] {
        plans.filter { chosen.contains($0.category) }
    }

    private var movedCount: Int {
        selected.reduce(0) { $0 + $1.count }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $includeAlreadyFoldered) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Include Podcasts Already in Folders")
                            Text("Off, shows you have filed yourself stay where they are.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("Folders are made from each show's own category. A podcast belongs to one folder, so its first category is the one used.")
                }

                if plans.isEmpty {
                    Section {
                        Text(includeAlreadyFoldered
                             ? "No podcasts carry a category, so there is nothing to sort by."
                             : "Every podcast with a category is already in a folder. Turn the switch above on to sort those too.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        ForEach(plans) { plan in
                            Button {
                                toggle(plan)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: chosen.contains(plan.category)
                                          ? "checkmark.circle.fill"
                                          : "circle")
                                        .foregroundStyle(chosen.contains(plan.category)
                                                         ? Color.appAccent
                                                         : .secondary)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(plan.category)
                                        // Named rather than counted alone: two
                                        // shows is a number, "Reply All and 1
                                        // more" is a folder you can picture.
                                        Text(summary(plan))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: 0)

                                    Text("\(plan.count)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        HStack {
                            Text("Folders to create")
                            Spacer()
                            Button(chosen.count == plans.count ? "None" : "All") {
                                chosen = chosen.count == plans.count ? [] : Set(plans.map(\.category))
                            }
                            .font(.caption.weight(.semibold))
                            .textCase(nil)
                        }
                    } footer: {
                        if let biggest = plans.first, biggest.count > podcasts.count / 3 {
                            // Said plainly, because it is the thing most likely to
                            // disappoint: a category holding a third of the library
                            // makes a folder with the same problem the library had.
                            Text("“\(biggest.category)” would hold \(biggest.count) of your \(podcasts.count) podcasts — a folder that large may not help much.")
                        }
                    }
                }
            }
            .navigationTitle("Smart Folders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { create() }
                        .disabled(selected.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !selected.isEmpty {
                    Text("^[\(selected.count) folder](inflect: true), ^[\(movedCount) podcast](inflect: true) moved")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(.bar)
                }
            }
            // Everything ticked to begin with: the common case is wanting the lot,
            // and unticking two is less work than ticking seven.
            .task {
                guard !didSeed else { return }
                didSeed = true
                chosen = Set(plans.map(\.category))
            }
            .onChange(of: includeAlreadyFoldered) {
                chosen = Set(plans.map(\.category))
            }
        }
        .presentationDetents([.large])
    }

    private func summary(_ plan: SmartFolderPlan) -> String {
        guard let first = plan.podcasts.first else { return "" }
        guard plan.count > 1 else { return first.title }
        let others = plan.count - 1
        return "\(first.title) and \(others) other\(others == 1 ? "" : "s")"
    }

    private func toggle(_ plan: SmartFolderPlan) {
        if chosen.contains(plan.category) {
            chosen.remove(plan.category)
        } else {
            chosen.insert(plan.category)
        }
    }

    private func create() {
        SmartFolders.apply(selected, existing: folders, in: context)
        LibraryMetrics.shared.invalidate()
        dismiss()
    }
}

/// Takes folders apart again, keeping everything that was in them.
struct DissolveFoldersSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryStore.self) private var library

    @Query(sort: [SortDescriptor(\Folder.name, comparator: .localizedStandard)])
    private var folders: [Folder]

    @State private var chosen: Set<PersistentIdentifier> = []

    private var selected: [Folder] {
        folders.filter { chosen.contains($0.persistentModelID) }
    }

    var body: some View {
        NavigationStack {
            Form {
                if folders.isEmpty {
                    Section {
                        Text("There are no folders to dissolve.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        ForEach(folders) { folder in
                            Button {
                                toggle(folder)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: chosen.contains(folder.persistentModelID)
                                          ? "checkmark.circle.fill"
                                          : "circle")
                                        .foregroundStyle(chosen.contains(folder.persistentModelID)
                                                         ? Color.appAccent
                                                         : .secondary)

                                    Text(folder.name)

                                    Spacer(minLength: 0)

                                    Text("\(folder.podcastCount)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        HStack {
                            Text("Folders")
                            Spacer()
                            Button(chosen.count == folders.count ? "None" : "All") {
                                chosen = chosen.count == folders.count
                                    ? []
                                    : Set(folders.map(\.persistentModelID))
                            }
                            .font(.caption.weight(.semibold))
                            .textCase(nil)
                        }
                    } footer: {
                        // The reassurance is the point: "dissolve" next to a count
                        // reads like it might take the shows with it.
                        Text("The folders are removed. Every podcast in them stays in your library, unfiled.")
                    }
                }
            }
            .navigationTitle("Dissolve Folders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Dissolve", role: .destructive) {
                        for folder in selected { library.deleteFolder(folder) }
                        LibraryMetrics.shared.invalidate()
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func toggle(_ folder: Folder) {
        let id = folder.persistentModelID
        if chosen.contains(id) {
            chosen.remove(id)
        } else {
            chosen.insert(id)
        }
    }
}
