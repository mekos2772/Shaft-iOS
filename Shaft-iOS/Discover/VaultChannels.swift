import SwiftUI

struct VaultChannel: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var name = ""
    var tags: [String] = []
    var excludeAI = false
}

@MainActor @Observable
final class VaultChannelStore {
    private(set) var items: [VaultChannel] = []
    private(set) var owner: Int64 = -1
    private let defaults: UserDefaults
    private let uid: () -> Int64
    private var key: String { "vault.channels.\(owner)" }

    init(defaults: UserDefaults = .standard, uid: @escaping () -> Int64 = BookmarkMirrorService.loggedInUid) {
        self.defaults = defaults
        self.uid = uid
        reload()
    }

    func reload() {
        owner = uid()
        items = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([VaultChannel].self, from: $0) } ?? []
    }

    static func clean(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return Array(tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
            VaultQuery.validText($0, limit: 128) && !VaultPolicy.withheld($0) &&
            !MuteStore.shared.isTagNameMuted($0) && seen.insert($0).inserted
        }.prefix(12))
    }

    @discardableResult
    func save(_ value: VaultChannel) -> Bool {
        guard owner == uid() else { return false }
        reload()
        var channel = value
        channel.tags = Self.clean(value.tags)
        guard let first = channel.tags.first else { return false }
        let name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        channel.name = String((name.isEmpty ? first : name).prefix(32))
        if let i = items.firstIndex(where: { $0.id == value.id }) { items[i] = channel }
        else if items.count < 30 { items.insert(channel, at: 0) }
        else { return false }
        defaults.set(try? JSONEncoder().encode(items), forKey: key)
        return true
    }

    func delete(_ value: VaultChannel) {
        guard owner == uid() else { return }
        reload()
        items.removeAll { $0.id == value.id }
        defaults.set(try? JSONEncoder().encode(items), forKey: key)
    }

    static var suggestions: [String] {
        clean(PinnedTagsStore.shared.tags.map(\.name) + SearchHistoryStore.shared.entries.filter { $0.kind == .keyword }.map(\.keyword))
    }
}

struct VaultChannels: View {
    let store: VaultChannelStore
    @Binding var editor: VaultChannel?
    @State private var removed: VaultChannel?
    @Environment(OnboardingStore.self) private var language
    @Environment(\.rankPreview) private var preview
    @Environment(\.pushRoute) private var push
    private var copy: VaultCopy { .init(tag: language.activeTag) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let pinned = VaultChannelStore.clean(PinnedTagsStore.shared.tags.map(\.name))
            let suggested = VaultChannelStore.suggestions.filter { !pinned.contains($0) }
            if !pinned.isEmpty {
                card(VaultChannel(name: copy("corpus_topic_updates_pinned_title"), tags: pinned), smart: true)
            }
            if !suggested.isEmpty {
                card(VaultChannel(name: copy("corpus_topic_updates_recent_title"), tags: suggested), smart: true)
            }
            VaultSectionTitle(title: copy("corpus_channel_section_mine")).padding(.top, 6)
            if let removed {
                HStack {
                    Text(copy("corpus_channel_deleted_toast", removed.name)).font(.footnote)
                    Spacer()
                    Button(copy("corpus_channel_undo")) { store.save(removed); self.removed = nil }
                }.task(id: removed.id) {
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled { self.removed = nil }
                }
            }
            if store.items.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "tag.fill").font(.title2).foregroundStyle(ArtlistPalette.accent)
                        .frame(width: 56, height: 56).background(ArtlistPalette.primary.opacity(0.18), in: .rect(cornerRadius: 16))
                    PlazaText(value: copy("corpus_channel_empty_title"), size: 18, weight: 700).padding(.top, 4)
                    PlazaText(value: copy("corpus_channel_empty_desc"), size: 14, color: Theme.v3Text2, lineHeight: 22)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(copy("corpus_channel_empty_cta")) { editor = VaultChannel() }
                        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).padding(.top, 6)
                }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    .padding(.horizontal, 24).padding(.vertical, 26).vaultCard()
            }
            ForEach(store.items) { channel in card(channel, smart: false) }
        }.padding(16).padding(.bottom, 78).frame(maxWidth: 720)
            .onAppear { store.reload() }
    }

    private func card(_ channel: VaultChannel, smart: Bool) -> some View {
        HStack {
            Button {
                if preview.gated { preview.open(.topic) }
                else {
                    var current = channel
                    current.tags = VaultChannelStore.clean(channel.tags)
                    if !current.tags.isEmpty { push(.vaultChannel(current)) }
                }
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    if smart {
                        HStack {
                            Text(copy("corpus_channel_smart_eyebrow")).font(.caption2.bold())
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(ArtlistPalette.primary.opacity(0.18), in: Capsule())
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.foregroundStyle(ArtlistPalette.accent)
                    }
                    PlazaText(value: channel.name, size: 16, weight: 700)
                    if !smart {
                        Text(copy("corpus_channel_count_badge", String(channel.tags.count)) +
                             (channel.excludeAI ? " · " + copy("corpus_channel_exclude_ai_badge") : ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    FlowLayout(spacing: 6) {
                        ForEach(Array(channel.tags.enumerated()), id: \.offset) { index, tag in
                            let tint = index.isMultiple(of: 2) ? ArtlistPalette.primary : Color.purple
                            Text("#" + tag).font(.caption.weight(.semibold)).lineLimit(1).foregroundStyle(Theme.v3Text1)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(tint.opacity(0.13), in: Capsule())
                                .overlay { Capsule().strokeBorder(tint.opacity(0.32)) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(PlazaPressStyle())
            if !smart {
                Menu {
                    Button(copy("corpus_channel_menu_edit")) { editor = channel }
                    Button(copy("corpus_channel_menu_rename")) { editor = channel }
                    Button(copy("corpus_channel_menu_delete"), role: .destructive) {
                        store.delete(channel)
                        removed = channel
                    }
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
            }
        }.padding(.leading, 16).padding(.trailing, smart ? 16 : 10).padding(.vertical, 14)
            .background(ArtlistPalette.primary.opacity(smart ? 0.09 : 0), in: .rect(cornerRadius: 22)).vaultCard()
            .contextMenu {
                if smart { Button(copy("corpus_channel_save_from_topic")) { editor = channel } }
            }
    }
}

struct VaultChannelEditor: View {
    let store: VaultChannelStore
    @State var channel: VaultChannel
    let suggestions: [String]
    @State private var input = ""
    @State private var error = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var language
    private var copy: VaultCopy { .init(tag: language.activeTag) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(copy("corpus_channel_editor_name_label")).font(.headline)
                    TextField(copy("corpus_channel_editor_name_hint"), text: $channel.name)
                        .padding(.horizontal, 16).frame(minHeight: 50).vaultCard()
                    HStack {
                        Text(copy("corpus_channel_editor_tags_label")).font(.headline)
                        Spacer()
                        Text(copy("corpus_channel_editor_tags_count", String(channel.tags.count), "12")).font(.caption)
                    }
                    FlowLayout(spacing: 6) {
                        ForEach(channel.tags, id: \.self) { tag in
                            Button { channel.tags.removeAll { $0 == tag }; error = "" } label: {
                                Label(tag, systemImage: "xmark")
                            }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                        }
                    }
                    HStack {
                        TextField(copy("corpus_channel_editor_tag_hint"), text: $input).textFieldStyle(.roundedBorder)
                            .onSubmit { add(input) }
                        Button(copy("corpus_channel_editor_tag_add")) { add(input) }
                    }
                    if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.red) }
                    Toggle(isOn: $channel.excludeAI) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(copy("corpus_filter_exclude_ai")).font(.subheadline.bold())
                            Text(copy("corpus_filter_ai_note")).font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(16).vaultCard()
                    Text(copy("corpus_channel_editor_suggestions")).font(.headline)
                    FlowLayout(spacing: 6) {
                        ForEach(VaultChannelStore.clean(VaultChannelStore.suggestions + suggestions), id: \.self) { tag in
                            Button("+ " + tag) { add(tag) }.disabled(channel.tags.contains(tag))
                                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                        }
                    }
                }.padding(20)
            }.background(Theme.v3Bg)
                .navigationTitle(copy(store.items.contains(where: { $0.id == channel.id }) ?
                                      "corpus_channel_editor_title_edit" : "corpus_channel_editor_title_create"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(language.t(.actionCancel)) { dismiss() } }
                }
                .safeAreaInset(edge: .bottom) {
                    Button {
                        if !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            add(input)
                            if !error.isEmpty { return }
                        }
                        if store.save(channel) { dismiss() }
                        else if VaultChannelStore.clean(channel.tags).isEmpty {
                            error = copy("corpus_channel_editor_error_empty_tags")
                        } else if store.owner != BookmarkMirrorService.loggedInUid() {
                            error = language.t(.artlistAccountChanged)
                        } else {
                            error = copy("corpus_channel_editor_tags_count", String(store.items.count), "30")
                        }
                    } label: { Text(copy("corpus_channel_editor_save")).frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).padding()
                        .disabled(store.items.count >= 30 && !store.items.contains { $0.id == channel.id })
                }
        }.presentationDetents([.large])
    }

    private func add(_ text: String) {
        let tag = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !VaultQuery.validText(tag, limit: 128) { error = copy("corpus_channel_editor_error_invalid_tag") }
        else if VaultPolicy.withheld(tag) { error = copy("corpus_channel_editor_error_withheld") }
        else if MuteStore.shared.isTagNameMuted(tag) { error = copy("corpus_channel_editor_error_muted") }
        else if channel.tags.contains(tag) { error = copy("corpus_channel_editor_error_duplicate") }
        else if channel.tags.count >= 12 { error = copy("corpus_channel_editor_error_limit", "12") }
        else {
            channel.tags.append(tag)
            error = ""
            if text == input { input = "" }
        }
    }
}

func vaultCount(_ n: Int64?) -> String {
    guard let n, n >= 0 else { return "—" }
    if n >= 100_000_000 { return String(format: "%.2f亿", Double(n) / 100_000_000) }
    if n >= 10_000 { return String(format: "%.1f万", Double(n) / 10_000) }
    if n >= 1000 { return String(format: "%.1fK", Double(n) / 1000) }
    return String(n)
}

struct VaultPanorama: View {
    let stats: VaultStats?
    let failed: Bool
    let channels: Int
    let tagCount: Int
    let create: () -> Void
    let retry: () -> Void
    @State private var window = "week"
    @Environment(OnboardingStore.self) private var language
    private var copy: VaultCopy { .init(tag: language.activeTag) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VaultSectionTitle(title: copy("corpus_stats_section_pulse"))
            VStack(alignment: .leading, spacing: 14) {
                Picker("", selection: $window) {
                    ForEach(["day","week","month"], id: \.self) { Text(copy("corpus_stats_window_" + $0)) }
                }.pickerStyle(.segmented).fixedSize()
                if let data = stats?.windows[window] {
                    HStack(spacing: 10) {
                        metric(vaultCount(data.total_events), "events")
                        metric(vaultCount(data.active_clients), "active_clients")
                    }
                    HStack(spacing: 8) {
                        ForEach(["day", "week", "month"], id: \.self) { key in
                            metric(vaultCount(stats?.windows[key]?.total_events), "window_" + key, small: true)
                        }
                    }
                    Divider()
                    if let time = stats?.last_aggregate_at, time > 0 {
                        Text(copy("corpus_stats_last_aggregate", Date(timeIntervalSince1970: Double(time) / 1000)
                            .formatted(date: .abbreviated, time: .shortened))).font(.caption)
                    }
                    Text(copy("corpus_stats_clients_note")).font(.caption).foregroundStyle(.secondary)
                } else if failed || stats != nil {
                    Text(copy("corpus_stats_unavailable")).font(.subheadline)
                    Button(copy("corpus_stats_retry"), action: retry)
                } else { ProgressView() }
            }.padding(16).vaultCard()
            VaultSectionTitle(title: copy("corpus_stats_section_workspace")).padding(.top, 12)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    metric(String(channels), "channels_count")
                    metric(String(PinnedTagsStore.shared.tags.count), "subscribed_tags")
                }
                HStack {
                    Text(copy("corpus_stats_hot_tags_loaded")).font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Text(String(tagCount)).font(.subheadline.bold())
                }.padding(12).background(ArtlistPalette.primary.opacity(0.07), in: .rect(cornerRadius: 14))
                FlowLayout(spacing: 10) {
                    NavigationLink(copy("corpus_search_entry_action_search"), value: AppRoute.vaultSearch())
                        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    Button(copy("corpus_channel_new"), action: create).buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
            }.padding(16).vaultCard()
        }.padding(16).frame(maxWidth: 720)
    }

    private func metric(_ value: String, _ key: String, small: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            PlazaText(value: value, size: small ? 15 : 21, weight: 700, color: Theme.v3Text1).minimumScaleFactor(0.7)
            PlazaText(value: copy("corpus_stats_" + key), size: small ? 11 : 12, color: Theme.v3Text2)
        }.padding(.horizontal, small ? 10 : 14).frame(maxWidth: .infinity, minHeight: small ? 56 : 78, alignment: .leading)
            .background(ArtlistPalette.primary.opacity(0.07), in: .rect(cornerRadius: small ? 12 : 16))
    }
}
