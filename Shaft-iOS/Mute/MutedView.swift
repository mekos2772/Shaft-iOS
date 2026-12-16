import SwiftUI

struct MutedView: View {
    @State private var store = MuteStore.shared
    @State private var section: Section = .users
    @State private var newTag: String = ""
    @State private var allow = false
    @State private var editing: String?
    @State private var conflict: String?
    @State private var duplicate = false
    private var copy: VaultCopy { .init(tag: l10n.activeTag) }
    private var current: Set<String> { allow ? store.allowedTags : store.mutedTags }
    private var opposite: Set<String> { allow ? store.mutedTags : store.allowedTags }
    @Environment(OnboardingStore.self) private var l10n

    enum Section: Hashable, CaseIterable { case users, tags }

    var body: some View {
        Group {
            List {
                if section == .users {
                    if store.mutedUserIDs.isEmpty {
                        ContentUnavailableView(l10n.t(.nothingHere), systemImage: "speaker.slash")
                    }
                    ForEach(Array(store.mutedUserIDs).sorted(), id: \.self) { id in
                        NavigationLink(value: AppRoute.userProfile(id)) {
                            HStack {
                                Text("User #\(id)")
                                Spacer()
                                Button(role: .destructive) {
                                    store.toggleUser(id)
                                } label: {
                                    Image(systemName: "speaker.wave.2")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                } else {
                    if current.isEmpty {
                        ContentUnavailableView(copy(allow ? "tag_list_allow_empty" : "tag_list_block_empty"), systemImage: allow ? "tag" : "tag.slash")
                    }
                    ForEach(current.sorted(), id: \.self) { tag in
                        HStack {
                            Button { editing = tag; newTag = tag } label: {
                                Text("#\(tag)").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Spacer()
                            Button(role: .destructive) {
                                store.changeTag(tag, to: nil, allow: allow)
                                if editing == tag { reset() }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
        .nativeScrollBar(.top) {
            VStack(spacing: 0) {
                Picker("", selection: $section) {
                    Text(l10n.t(.muteUsers)).tag(Section.users)
                    Text(l10n.t(.muteTags)).tag(Section.tags)
                }
                .pickerStyle(.segmented)
                .padding(8)

                if section == .tags {
                    Picker("", selection: $allow) {
                        Text(copy("tag_list_block")).tag(false)
                        Text(copy("tag_list_allow")).tag(true)
                    }.pickerStyle(.segmented).padding(.horizontal, 12).padding(.bottom, 8)
                    HStack {
                        TextField(allow ? copy("add_allow_tag_title") : l10n.t(.muteAddTag), text: $newTag)
                            .textFieldStyle(.roundedBorder).onSubmit(submit)
                        if editing != nil { Button(l10n.t(.actionCancel), action: reset) }
                        Button(action: submit) {
                            Image(systemName: editing == nil ? "plus.circle.fill" : "checkmark.circle.fill").font(.title2)
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 8)
                }
            }
        }
        .onChange(of: allow) { reset() }
        .onChange(of: section) { reset() }
        .alert(copy("tag_conflict_title_dup"), isPresented: $duplicate) {
            Button(l10n.t(.actionCancel), role: .cancel) {}
        } message: { Text(copy("tag_list_already_exists", newTag, copy(allow ? "tag_list_allow" : "tag_list_block"))) }
        .confirmationDialog(copy("tag_conflict_title"), isPresented: Binding(get: { conflict != nil },
                            set: { if !$0 { conflict = nil } }), titleVisibility: .visible, presenting: conflict) { name in
            Button(copy(allow ? "tag_conflict_keep_allow" : "tag_conflict_keep_block")) {
                store.changeTag(editing, to: name, allow: allow)
                reset()
            }
            Button(copy(allow ? "tag_conflict_keep_block" : "tag_conflict_keep_allow"), role: .cancel) { reset() }
        } message: { name in
            Text(copy("tag_conflict_body_cross", name, copy(allow ? "tag_list_block" : "tag_list_allow"),
                      copy(allow ? "tag_list_allow" : "tag_list_block"), name))
        }
        .navigationTitle(l10n.t(.mutedTitle))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func reset() { editing = nil; newTag = ""; conflict = nil }
    private func submit() {
        let tag = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { return }
        if current.contains(where: { $0 != editing && $0.lowercased() == tag.lowercased() }) { duplicate = true }
        else if opposite.contains(where: { $0.lowercased() == tag.lowercased() }) { conflict = tag }
        else { store.changeTag(editing, to: tag, allow: allow); reset() }
    }
}

extension View {
    func confirmTagBlock(_ name: Binding<String?>) -> some View {
        modifier(TagBlockConfirmation(conflict: name))
    }
}

private struct TagBlockConfirmation: ViewModifier {
    @Binding var conflict: String?
    @Environment(OnboardingStore.self) private var language

    func body(content: Content) -> some View {
        let copy = VaultCopy(tag: language.activeTag)
        content.confirmationDialog(copy("tag_conflict_title"),
            isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } }),
            titleVisibility: .visible, presenting: conflict) { name in
            Button(copy("tag_conflict_keep_block")) {
                MuteStore.shared.changeTag(nil, to: name, allow: false)
            }
            Button(copy("tag_conflict_keep_allow"), role: .cancel) {}
        } message: { name in Text("#" + name) }
    }
}
