import DadBodCore
import SwiftUI

/// Every exercise: search by name or nickname, group by body part, movement, type, role or
/// equipment, sort, and tap one to fix its tags, rename it or merge a duplicate into another.
struct ExercisesView: View {
    enum Grouping: String, CaseIterable, Identifiable {
        case bodyPart, movement, kind, role, equipment, none
        var id: String { rawValue }
        var title: String {
            switch self {
            case .bodyPart: "Body part"
            case .movement: "Push / pull"
            case .kind: "Weighted / bodyweight / timed"
            case .role: "Warm-up / main / accessory"
            case .equipment: "Equipment"
            case .none: "No groups"
            }
        }
        var short: String {
            switch self {
            case .bodyPart: "Body part"
            case .movement: "Movement"
            case .kind: "Type"
            case .role: "Role"
            case .equipment: "Equipment"
            case .none: "All"
            }
        }
        var tagGroup: TagGroup? {
            switch self {
            case .bodyPart: .bodyPart
            case .movement: .movement
            case .role: .role
            case .equipment: .equipment
            case .kind, .none: nil
            }
        }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case name, uses, recent
        var id: String { rawValue }
        var title: String {
            switch self {
            case .name: "A to Z"
            case .uses: "Most used"
            case .recent: "Recently done"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @AppStorage("exercises.grouping") private var grouping: Grouping = .bodyPart
    @AppStorage("exercises.sort") private var sort: Sort = .name
    @State private var all: [ExerciseListing] = []
    @State private var search = ""
    /// One value of the current grouping to show alone, from the chips.
    @State private var only: String?
    @State private var editing: ExerciseListing?
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        List {
            chips
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

            if loaded && filtered.isEmpty {
                Text(search.isEmpty ? "No exercises here yet." : "No exercise matches “\(search)”.")
                    .foregroundStyle(.secondary)
            }
            ForEach(sections, id: \.key) { section in
                Section {
                    ForEach(section.items) { ex in
                        Button { editing = ex } label: { row(ex) }
                            .buttonStyle(.plain)
                    }
                } header: {
                    if grouping != .none { ScoreboardHeader(title: "\(section.title) · \(section.items.count)") }
                }
            }
        }
        .navigationTitle("Exercises")
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search names and nicknames")
        .autocorrectionDisabled()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Group by", selection: $grouping) {
                        ForEach(Grouping.allCases) { g in Text(g.title).tag(g) }
                    }
                    Picker("Sort", selection: $sort) {
                        ForEach(Sort.allCases) { s in Text(s.title).tag(s) }
                    }
                } label: {
                    Label("Group and sort", systemImage: "line.3.horizontal.decrease.circle")
                }
            }
        }
        .onChange(of: grouping) { only = nil }
        .refreshable { await load() }
        .task(id: model.changes) { await load() }
        .sheet(item: $editing) { ex in
            ExerciseDetailSheet(exercise: ex, all: all) { await load() }
        }
        .errorAlert($error)
    }

    // MARK: Filtering, grouping, sorting

    private var filtered: [ExerciseListing] {
        all.filter { $0.matches(search) && (only == nil || value(of: $0) == only) }
    }

    /// The grouping value of one exercise ("legs", "weight"...), "" when it isn't tagged yet.
    private func value(of ex: ExerciseListing) -> String {
        switch grouping {
        case .kind: ex.kind.rawValue
        case .none: ""
        default: grouping.tagGroup.flatMap { ex.tags[$0] } ?? ""
        }
    }

    private var values: [String] {
        switch grouping {
        case .kind: ExerciseKind.allCases.map(\.rawValue)
        case .none: []
        default: grouping.tagGroup?.values ?? []
        }
    }

    private func label(_ v: String) -> String {
        if v.isEmpty { return "Not tagged yet" }
        if grouping == .kind { return ExerciseKind(rawValue: v)?.label ?? v }
        return TagGroup.label(v)
    }

    private struct ExerciseSection { var key: String; var title: String; var items: [ExerciseListing] }

    private var sections: [ExerciseSection] {
        let items = sorted(filtered)
        guard grouping != .none else { return [ExerciseSection(key: "all", title: "All", items: items)] }
        let order = values + [""]
        return order.compactMap { v in
            let these = items.filter { value(of: $0) == v }
            return these.isEmpty ? nil : ExerciseSection(key: v.isEmpty ? "_none" : v, title: label(v), items: these)
        }
    }

    private func sorted(_ list: [ExerciseListing]) -> [ExerciseListing] {
        switch sort {
        case .name: list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .uses: list.sorted { ($0.uses, $1.name) > ($1.uses, $0.name) }
        case .recent: list.sorted { ($0.lastDone ?? "", $1.name) > ($1.lastDone ?? "", $0.name) }
        }
    }

    // MARK: Views

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(grouping == .none ? "All \(all.count)" : "All", on: only == nil) { only = nil }
                ForEach(values, id: \.self) { v in
                    chip(label(v), on: only == v) { only = only == v ? nil : v }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(on ? .semibold : .regular))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(on ? AnyShapeStyle(Theme.goldGradient) : AnyShapeStyle(.quaternary), in: Capsule())
                .foregroundStyle(on ? .black : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func row(_ ex: ExerciseListing) -> some View {
        HStack(spacing: 12) {
            Image(systemName: ex.kind.systemImage).foregroundStyle(Theme.gold).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(ex.name).font(.body.weight(.medium))
                let tags = TagGroup.allCases.compactMap { g in ex.tags[g].map(TagGroup.label) }
                Text(tags.isEmpty ? "No tags yet" : tags.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if ex.uses > 0 {
                Text("\(ex.uses) sets").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    private func load() async {
        do { all = try await model.backend.exerciseList(); loaded = true }
        catch { self.error = model.handle(error) }
    }
}

/// One exercise: its name, how it's logged, its tags, and merging it into another.
struct ExerciseDetailSheet: View {
    let exercise: ExerciseListing
    let all: [ExerciseListing]
    var saved: () async -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind = ExerciseKind.weight
    @State private var tags = ExerciseTags()
    @State private var mergeTarget: ExerciseListing?
    @State private var choosingTarget = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $name).autocorrectionDisabled()
                }
                Section {
                    Picker("Logged as", selection: $kind) {
                        ForEach(ExerciseKind.allCases, id: \.self) { k in Label(k.label, systemImage: k.systemImage).tag(k) }
                    }
                } footer: {
                    Text("The usual way. A single workout can still log it another way, from the … on its card.")
                }
                Section("Tags") {
                    ForEach(TagGroup.allCases) { g in
                        Picker(g.title, selection: Binding(get: { tags[g] ?? "" }, set: { tags[g] = $0.isEmpty ? nil : $0 })) {
                            Text("Not set").tag("")
                            ForEach(g.values, id: \.self) { v in Text(TagGroup.label(v)).tag(v) }
                        }
                    }
                }
                if !exercise.aliases.isEmpty {
                    Section("Also written as") {
                        Text(exercise.aliases.sorted().joined(separator: ", ")).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Button { choosingTarget = true } label: {
                        Label("Merge into another exercise…", systemImage: "arrow.triangle.merge")
                    }
                } footer: {
                    Text("For duplicates: \(exercise.uses) logged sets and every workout that uses “\(exercise.name)” move to the exercise you pick, and this one goes away. Its name keeps working when you write workouts.")
                }
            }
            .navigationTitle(exercise.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(working || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(isPresented: $choosingTarget) {
                MergeTargetPicker(from: exercise, all: all) { target in
                    choosingTarget = false
                    mergeTarget = target
                }
            }
            .confirmationDialog("Merge exercises?", isPresented: Binding(get: { mergeTarget != nil }, set: { if !$0 { mergeTarget = nil } }), titleVisibility: .visible) {
                if let t = mergeTarget {
                    Button("Merge into \(t.name)", role: .destructive) { Task { await merge(into: t) } }
                }
            } message: {
                if let t = mergeTarget {
                    Text("“\(exercise.name)” becomes “\(t.name)”. This can't be undone.")
                }
            }
            .onAppear {
                name = exercise.name
                kind = exercise.kind
                tags = exercise.tags
            }
            .errorAlert($error)
        }
    }

    private func save() async {
        working = true
        defer { working = false }
        do {
            let newName = name.trimmingCharacters(in: .whitespaces)
            if newName != exercise.name || kind != exercise.kind {
                _ = try await model.backend.updateExercise(id: exercise.id, name: newName != exercise.name ? newName : nil,
                                                          kind: kind != exercise.kind ? kind : nil)
            }
            if tags != exercise.tags { _ = try await model.backend.updateTags(exerciseId: exercise.id, tags: tags) }
            await saved()
            dismiss()
        } catch { self.error = model.handle(error) }
    }

    private func merge(into target: ExerciseListing) async {
        working = true
        defer { working = false }
        do {
            _ = try await model.backend.mergeExercise(id: exercise.id, into: target.id)
            model.changes += 1
            await saved()
            dismiss()
        } catch { self.error = model.handle(error) }
    }
}

/// Pick the exercise a duplicate should become.
struct MergeTargetPicker: View {
    let from: ExerciseListing
    let all: [ExerciseListing]
    var picked: (ExerciseListing) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List(all.filter { $0.id != from.id && $0.matches(search) }) { ex in
                Button { picked(ex) } label: {
                    HStack {
                        Label(ex.name, systemImage: ex.kind.systemImage)
                        Spacer()
                        if ex.uses > 0 { Text("\(ex.uses) sets").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .tint(.primary)
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find the one to keep")
            .navigationTitle("Merge “\(from.name)” into")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                // Start with the first word of the name, where duplicates usually share it.
                search = String(from.name.split(separator: " ").first ?? "")
            }
        }
    }
}
