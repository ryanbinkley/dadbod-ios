import DadBodCore
import SwiftUI

/// One tap to switch whose workouts or lifts are showing: a row of names for a trainer and their clients.
struct PersonChips: View {
    let me: Me
    @Binding var selection: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(me.people) { p in
                    let name = p.id == me.user.id ? "Me" : p.displayName
                    let on = p.id == selection
                    Button { selection = p.id } label: {
                        Text(name)
                            .font(.subheadline.weight(on ? .semibold : .regular))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: Capsule())
                            .foregroundStyle(on ? .black : .primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("Show \(name)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
    }
}
