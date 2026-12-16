import SwiftUI

struct ArtlistBrowseFilter: Hashable, Sendable {
    var text = ""
    var group: Int64?
    var rating = "all"
    var sort = "recent"

    var query: [URLQueryItem] {
        var items = [URLQueryItem]()
        if !text.isEmpty { items.append(.init(name: "q", value: text)) }
        if let group { items.append(.init(name: "groupId", value: String(group))) }
        if rating != "all" { items.append(.init(name: "rating", value: rating)) }
        if sort != "recent" || !text.isEmpty { items.append(.init(name: "sort", value: sort)) }
        return items
    }
}

struct ArtlistGroup: Decodable, Identifiable, Hashable {
    let id: Int64
    let name: String
    let isNsfw: Bool
    let artlistCount: Int?
}

extension ArtlistAPI {
    func groups(uid: Int64) async throws -> [ArtlistGroup] {
        struct Response: Decodable { let groups: [ArtlistGroup] }
        let response: Response = try await request("v1/artlists/groups", uid: uid)
        return response.groups
    }

    func saveGroup(uid: Int64, id: Int64?, name: String, nsfw: Bool) async throws -> ArtlistGroup {
        struct Body: Encodable { let name: String; let isNsfw: Bool }
        return try await request("v1/artlists/groups" + (id.map { "/\($0)" } ?? ""), uid: uid,
                                 method: id == nil ? "POST" : "PATCH",
                                 body: JSONEncoder().encode(Body(name: name, isNsfw: nsfw)))
    }

    func assign(_ group: Int64, list: Int64, uid: Int64, restriction: Int) async throws -> Artlist {
        try await request("v1/artlists/\(list)/group", uid: uid, restriction: restriction,
                          method: "PUT", body: JSONEncoder().encode(["groupId": group]))
    }

    struct BatchResult: Decodable {
        let addedCount: Int
        let limitReached: Bool
    }

    func addBatch(_ works: [Illust], uid: Int64, id: Int64, restriction: Int) async throws -> BatchResult {
        do {
            return try await request("v1/artlists/\(id)/works/batch", uid: uid, restriction: restriction,
                                     method: "POST", body: JSONEncoder().encode(["illusts": works]))
        } catch let error as ArtlistFailure where error.status == 413 && works.count > 1 {
            let split = works.count / 2
            let first = try await addBatch(Array(works.prefix(split)), uid: uid, id: id, restriction: restriction)
            if first.limitReached { return first }
            let second = try await addBatch(Array(works.dropFirst(split)), uid: uid, id: id, restriction: restriction)
            return BatchResult(addedCount: first.addedCount + second.addedCount, limitReached: second.limitReached)
        }
    }
}

struct ArtlistGroupManager: View {
    let uid: Int64
    @Binding var groups: [ArtlistGroup]
    @State private var editing: ArtlistGroup?
    @State private var removing: ArtlistGroup?
    @State private var name = ""
    @State private var nsfw = false
    @State private var error = ""
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var language
    private var copy: ArtlistCopy { .init(tag: language.activeTag) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(copy.text("artlist_group_manage_subtitle")).font(.footnote).foregroundStyle(.secondary)
                    TextField(copy.text("artlist_group_name_hint"), text: $name)
                    Toggle(copy.text("artlist_group_type_nsfw_title"), isOn: $nsfw)
                    Button(copy.text(editing == nil ? "artlist_group_create" : "artlist_group_edit")) {
                        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard (1...30).contains(value.unicodeScalars.count) else { error = copy.text("artlist_group_name_required"); return }
                        guard !groups.contains(where: { $0.name == value && $0.id != editing?.id }) else {
                            error = copy.text("artlist_group_duplicate_error"); return
                        }
                        guard editing != nil || groups.count < 50 else { error = copy.text("artlist_group_limit_error"); return }
                        mutate { _ = try await ArtlistAPI().saveGroup(uid: uid, id: editing?.id, name: value, nsfw: nsfw) }
                    }
                    if editing != nil { Button(language.t(.actionCancel)) { reset() } }
                    if !error.isEmpty { Text(error).foregroundStyle(.red) }
                }
                if groups.isEmpty {
                    Section(copy.text("artlist_group_preset_title")) {
                        Text(copy.text("artlist_group_preset_desc")).font(.footnote)
                        Button(copy.text("artlist_group_preset_action")) {
                            mutate {
                                for flag in [false, true] {
                                    let key = flag ? "artlist_group_preset_nsfw_name" : "artlist_group_preset_sfw_name"
                                    _ = try await ArtlistAPI().saveGroup(uid: uid, id: nil, name: copy.text(key), nsfw: flag)
                                }
                            }
                        }
                    }
                }
                ForEach(groups) { group in
                    HStack {
                        Button {
                            editing = group
                            name = group.name
                            nsfw = group.isNsfw
                        } label: {
                            VStack(alignment: .leading) {
                                Text(group.name)
                                Text(copy.format("artlist_group_count_meta", String(group.artlistCount ?? 0),
                                                 copy.text(group.isNsfw ? "artlist_rating_nsfw" : "artlist_rating_sfw"))).font(.caption)
                            }
                        }
                        Spacer()
                        Button(role: .destructive) { removing = group } label: { Image(systemName: "trash") }
                    }.buttonStyle(.borderless)
                }
            }.disabled(busy).overlay { if busy { ProgressView() } }
                .navigationTitle(copy.text("artlist_group_manage")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button { dismiss() } label: { Image(systemName: "checkmark") } } }
                .confirmationDialog(copy.format("artlist_group_delete_confirm", removing?.name ?? ""),
                                    isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                    titleVisibility: .visible, presenting: removing) { group in
                    Button(copy.text("artlist_group_delete"), role: .destructive) {
                        mutate {
                            let _: EmptyResponse = try await ArtlistAPI().request("v1/artlists/groups/\(group.id)", uid: uid, method: "DELETE")
                        }
                    }
                }
        }.interactiveDismissDisabled(busy)
    }

    private func reset() { editing = nil; name = ""; nsfw = false; error = "" }
    private func mutate(_ perform: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do { try await perform(); reset() }
            catch { self.error = language.t((error as? ArtlistFailure)?.message ?? .artlistNetworkError) }
            if let result = try? await ArtlistAPI().groups(uid: uid) { groups = result }
            if ArtlistChanges.shared.viewerUID == uid { ArtlistChanges.shared.revision += 1 }
        }
    }
}

struct ArtlistGroupAssignment: View {
    let list: Artlist
    let uid: Int64
    @State private var groups: [ArtlistGroup] = []
    @State private var manage = false
    @State private var busy = false
    @State private var error: LocalizedKey?
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var language
    private var copy: ArtlistCopy { .init(tag: language.activeTag) }
    var body: some View {
        NavigationStack {
            List {
                Text(copy.text("artlist_group_assign_subtitle")).font(.footnote)
                option(0, copy.text("artlist_group_ungrouped"))
                ForEach(groups) { group in option(group.id, group.name) }
                Button(copy.text("artlist_group_manage_short")) { manage = true }
                if let error { Text(language.t(error)).foregroundStyle(.red) }
            }.disabled(busy).navigationTitle(copy.text("artlist_group_assign_title"))
                .navigationBarTitleDisplayMode(.inline)
                .task {
                    do { groups = try await ArtlistAPI().groups(uid: uid) }
                    catch { self.error = .artlistNetworkError }
                }
                .sheet(isPresented: $manage) { ArtlistGroupManager(uid: uid, groups: $groups) }
        }.presentationDetents([.medium, .large])
    }

    private func option(_ id: Int64, _ name: String) -> some View {
        Button {
            busy = true
            Task {
                defer { busy = false }
                do {
                    _ = try await ArtlistAPI().assign(id, list: list.id, uid: uid, restriction: MuteStore.shared.hideR18 ? 0 : 2)
                    ArtlistChanges.shared.revision += 1
                    dismiss()
                } catch { self.error = (error as? ArtlistFailure)?.message ?? .artlistNetworkError }
            }
        } label: {
            HStack { Text(name); Spacer(); if id == list.groupId ?? 0 { Image(systemName: "checkmark") } }
        }
    }
}

struct ArtlistBookmarkPicker: View {
    let list: Artlist
    let uid: Int64
    @State private var existing = Set<Int64>()
    @State private var selected: [Illust] = []
    @State private var works: [Illust] = []
    @State private var tags: [String] = []
    @State private var next: String?
    @State private var visibility = "public"
    @State private var tag = ""
    @State private var rating = "all"
    @State private var hideAdded = true
    @State private var ready = false
    @State private var loading = false
    @State private var sending = false
    @State private var confirming = false
    @State private var progress = 0
    @State private var sendingTotal = 0
    @State private var message = ""
    @State private var failure: LocalizedKey?
    @State private var generation = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var language
    private var copy: ArtlistCopy { .init(tag: language.activeTag) }
    private var capacity: Int { max(0, 1000 - max(list.workCount, existing.count)) }
    private var mute: MuteStore { .shared }
    private let api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
    private var visible: [Illust] {
        mute.filter(works).filter {
            !mute.isIllustMuted($0.id) && (!hideAdded || !existing.contains($0.id)) &&
                (rating == "all" || (rating == "nsfw") == (($0.xRestrict ?? 0) > 0))
        }
    }
    private var safe: [Illust] { selected.filter { ($0.xRestrict ?? 0) == 0 } }
    private func text(_ key: String) -> String { copy.text("artlist_bookmark_picker_" + key) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                filters
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 5)], spacing: 5) {
                        ForEach(visible) { work in tile(work) }
                    }
                    if loading { ProgressView().padding() }
                    else if let failure {
                        InlineError(message: language.t(failure)) { Task { await load(reset: !ready || next == nil) } }
                    } else {
                        if visible.isEmpty {
                            ContentUnavailableView(text(works.isEmpty ? "empty" : "empty_all_added"), systemImage: "heart")
                        }
                        if next != nil {
                            Button(text("load_more")) { Task { await load(reset: false) } }.padding()
                        }
                    }
                }
                HStack {
                    Button(text("select_page")) {
                        for work in visible where eligible(work) && selected.count < capacity && !selected.contains(where: { $0.id == work.id }) {
                            selected.append(work)
                        }
                    }
                    Button(text("deselect_all")) { selected = [] }.disabled(selected.isEmpty)
                    Spacer()
                    Text(copy.format("artlist_bookmark_picker_selected_count", String(selected.count)))
                }.font(.caption.bold())
                if !message.isEmpty { Text(message).font(.footnote) }
                Button {
                    if list.isNsfw != true && safe.count != selected.count { confirming = true } else { send(selected) }
                } label: {
                    Text(sending ? copy.format("artlist_bookmark_picker_adding", String(progress), String(sendingTotal)) :
                         copy.format("artlist_bookmark_picker_confirm", String(selected.count))).frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).disabled(selected.isEmpty || !ready)
            }.padding(.horizontal, 16).padding(.bottom, 12).disabled(sending)
                .navigationTitle(text("title")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(language.t(.actionCancel)) { dismiss() }.disabled(sending) } }
                .task(id: [visibility, tag]) { await load(reset: true) }
                .task(id: visibility) {
                    tags = []
                    let response = try? await api.userBookmarkTags(uid, restrict: visibility)
                    if !Task.isCancelled { tags = response?.bookmarkTags.compactMap(\.name) ?? [] }
                }
                .onChange(of: mute.hideR18) { _, hidden in if hidden { selected = safe; rating = "all" } }
                .onChange(of: ArtlistChanges.shared.viewerUID) { _, current in if current != uid { dismiss() } }
                .confirmationDialog(text("nsfw_guard_title"), isPresented: $confirming, titleVisibility: .visible) {
                    if !safe.isEmpty {
                        Button(copy.format("artlist_bookmark_picker_nsfw_guard_sfw_only", String(safe.count))) { send(safe) }
                    }
                    Button(copy.format("artlist_bookmark_picker_nsfw_guard_all", String(selected.count))) { send(selected) }
                } message: { Text(copy.format("artlist_bookmark_picker_nsfw_guard_msg", String(selected.count - safe.count))) }
        }.interactiveDismissDisabled(sending)
    }

    private var filters: some View {
        VStack(spacing: 8) {
            Text(copy.format("artlist_bookmark_picker_subtitle", list.name, String(capacity))).font(.footnote).foregroundStyle(.secondary)
            Picker("", selection: $visibility) {
                Text(text("public")).tag("public")
                Text(text("private")).tag("private")
            }.pickerStyle(.segmented).onChange(of: visibility) { tag = "" }
            HStack {
                Picker("", selection: $tag) {
                    Text(text("all_tags")).tag("")
                    ForEach(tags, id: \.self) { Text($0) }
                }.labelsHidden()
                if !mute.hideR18 {
                    Picker("", selection: $rating) {
                        ForEach(["all","sfw","nsfw"], id: \.self) { Text(copy.text("artlist_rating_" + $0)) }
                    }.labelsHidden()
                }
                Spacer()
                Toggle(text("hide_added"), isOn: $hideAdded).fixedSize().font(.caption)
            }
        }
    }

    private func eligible(_ work: Illust) -> Bool {
        !existing.contains(work.id) && work.visible != false && (work.restrict ?? 0) == 0 && work.isMypixivOnly != true
    }

    private func tile(_ work: Illust) -> some View {
        let picked = selected.contains { $0.id == work.id }
        let url = (work.imageUrls?.squareMedium ?? work.imageUrls?.medium).flatMap(URL.init(string:))
        return Button {
            if picked { selected.removeAll { $0.id == work.id } }
            else if selected.count < capacity { selected.append(work) }
            else { message = copy.format("artlist_bookmark_picker_capacity_reached", String(capacity)) }
        } label: {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { PixivAsyncImage(url: url, showsProgress: false).scaledToFill() }
                .overlay(alignment: .topTrailing) {
                    if eligible(work) {
                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                            .symbolRenderingMode(.palette).foregroundStyle(.white, ArtlistPalette.primary)
                            .font(.title2).shadow(radius: 3).padding(6)
                    } else {
                        Text(text(existing.contains(work.id) ? "already_in" : "unavailable"))
                            .font(.caption).padding(5).background(.regularMaterial, in: Capsule()).padding(4)
                    }
                }.clipShape(.rect(cornerRadius: 10))
        }.buttonStyle(.plain).disabled(!eligible(work)).accessibilityLabel(work.title ?? String(work.id))
            .contextMenu { ShareLink(item: URL(string: "https://www.pixiv.net/artworks/\(work.id)")!) }
                preview: { PixivAsyncImage(url: work.imageUrls?.large.flatMap(URL.init(string:)), showsProgress: false).scaledToFit() }
    }

    private func load(reset: Bool) async {
        guard uid == BookmarkMirrorService.loggedInUid(), reset || (!loading && next != nil) else { return }
        if reset { generation += 1; works = []; next = nil }
        let token = generation
        loading = true
        failure = nil
        defer { if token == generation { loading = false } }
        do {
            if !ready {
                struct IDs: Decodable { let workIds: [Int64] }
                let ids: IDs = try await ArtlistAPI().request("v1/artlists/\(list.id)/work-ids", uid: uid,
                                                            restriction: mute.hideR18 ? 0 : 2)
                guard token == generation, !Task.isCancelled else { return }
                existing = Set(ids.workIds)
                ready = true
            }
            for _ in 0...4 {
                let page: IllustResponse
                if let next { page = try await api.nextPage(next) }
                else { page = try await api.userBookmarkedIllusts(uid, restrict: visibility, tag: tag) }
                guard token == generation, !Task.isCancelled, uid == BookmarkMirrorService.loggedInUid() else { return }
                var seen = Set(works.map(\.id))
                let previous = visible.count
                works += page.illusts.filter { seen.insert($0.id).inserted }
                next = page.nextUrl == next ? nil : page.nextUrl
                if next == nil || visible.count > previous { break }
            }
        } catch {
            if token == generation && !isCancellation(error) { failure = (error as? ArtlistFailure)?.message ?? .artlistNetworkError }
        }
    }

    private func send(_ targets: [Illust]) {
        guard !sending, !targets.isEmpty else { return }
        sending = true
        progress = 0
        sendingTotal = targets.count
        message = ""
        Task {
            defer { sending = false }
            var added = 0
            do {
                for index in stride(from: 0, to: targets.count, by: 30) {
                    let chunk = Array(targets.dropFirst(index).prefix(30))
                    let result = try await ArtlistAPI().addBatch(chunk, uid: uid, id: list.id, restriction: mute.hideR18 ? 0 : 2)
                    added += result.addedCount
                    progress += chunk.count
                    if result.limitReached { break }
                }
                message = copy.format("artlist_bookmark_picker_done_mixed", String(added), String(max(0, targets.count - added)))
                selected = []
            } catch { message = language.t((error as? ArtlistFailure)?.message ?? .artlistNetworkError) }
            ArtlistChanges.shared.revision += 1
            ready = false
            await load(reset: true)
            selected.removeAll { existing.contains($0.id) }
        }
    }
}
