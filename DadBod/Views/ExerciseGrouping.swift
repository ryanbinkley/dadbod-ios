import DadBodCore
import SwiftUI

/// How a list of exercises is split into sections: by one of the tags, by how it's logged, or not at all.
/// Shared by the Exercise list and the Progress tab.
enum ExerciseGrouping: String, CaseIterable, Identifiable {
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

    var tagGroup: TagGroup? {
        switch self {
        case .bodyPart: .bodyPart
        case .movement: .movement
        case .role: .role
        case .equipment: .equipment
        case .kind, .none: nil
        }
    }

    /// The section an exercise falls in ("legs", "weight"...), "" when it isn't tagged yet.
    func value(kind: ExerciseKind, tags: ExerciseTags?) -> String {
        switch self {
        case .kind: kind.rawValue
        case .none: ""
        default: tagGroup.flatMap { tags?[$0] } ?? ""
        }
    }

    /// Every section, in order.
    var values: [String] {
        switch self {
        case .kind: ExerciseKind.allCases.map(\.rawValue)
        case .none: []
        default: tagGroup?.values ?? []
        }
    }

    func label(_ v: String) -> String {
        if v.isEmpty { return "Not tagged yet" }
        if self == .kind { return ExerciseKind(rawValue: v)?.label ?? v }
        return TagGroup.label(v)
    }

    struct Section<Item> {
        var key: String
        var title: String
        var items: [Item]
    }

    /// Splits already-sorted items into sections, in the grouping's order, untagged ones last.
    func sections<Item>(_ items: [Item], value: (Item) -> String) -> [Section<Item>] {
        guard self != .none else { return items.isEmpty ? [] : [Section(key: "all", title: "All", items: items)] }
        return (values + [""]).compactMap { v in
            let these = items.filter { value($0) == v }
            return these.isEmpty ? nil : Section(key: v.isEmpty ? "_none" : v, title: label(v), items: these)
        }
    }
}

/// A row of chips to show one section alone ("Legs", "Push"...), or all of them.
struct GroupChips: View {
    let grouping: ExerciseGrouping
    @Binding var only: String?
    var total: Int

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All \(total)", on: only == nil) { only = nil }
                ForEach(grouping.values, id: \.self) { v in
                    chip(grouping.label(v), on: only == v) { only = only == v ? nil : v }
                }
            }
            .padding(.vertical, 2)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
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
}
