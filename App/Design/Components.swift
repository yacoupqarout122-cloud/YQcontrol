// Added for YQcontrol (2026).

import SwiftUI

/// A charcoal card with the moving ribbon behind its content.
struct DarkCard<Content: View>: View {
    var radius: CGFloat = 28
    var loudness: Loudness?
    /// Fainter lines, for cards with small text all over.
    var isCalm = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .foregroundStyle(.white)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Theme.card)
                    .overlay {
                        WaveField(color: .white.opacity(isCalm ? 0.17 : 0.32), loudness: loudness)
                            // Fainter behind the words, which begin on the left.
                            .mask(LinearGradient(colors: [.white.opacity(0.25), .white], startPoint: .leading, endPoint: .trailing))
                            .clipShape(.rect(cornerRadius: radius, style: .continuous))
                    }
                    .shadow(color: .black.opacity(0.16), radius: 18, y: 10)
            }
    }
}

extension View {
    /// A white card with a soft shadow.
    func paperCard(radius: CGFloat = 22, fill: Color = Theme.paper) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(fill)
                .shadow(color: Color(red: 0.2, green: 0.27, blue: 0.42).opacity(0.09), radius: 16, y: 7)
        }
    }
}

/// An icon on a round disc.
struct IconDisc: View {
    let symbol: String
    var size: CGFloat = 46
    var fill = Color.white
    var tint = Theme.coal

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(tint)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: size, height: size)
            .background(fill, in: .circle)
            .accessibilityHidden(true)
    }
}

/// The app's mark: a finger's touch and its ring.
struct BrandMark: View {
    var size: CGFloat = 46
    /// The dot on the ring, lit while iCTRL is on.
    var isLit: Bool

    var body: some View {
        ZStack {
            Circle().strokeBorder(Theme.ring, lineWidth: size * 0.075)
            Circle().fill(.white).frame(width: size * 0.4, height: size * 0.4)
            Circle()
                .fill(isLit ? Theme.tint(for: .done) : Color(white: 0.55))
                .frame(width: size * 0.24, height: size * 0.24)
                .overlay { Circle().stroke(Theme.card, lineWidth: size * 0.06) }
                .offset(x: size * 0.33, y: -size * 0.33)
        }
        .frame(width: size, height: size)
        .animation(.smooth, value: isLit)
    }
}

/// The date or subject over a large title, at the top of a page.
struct PageTitle<Trailing: View>: View {
    let kicker: String
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(kicker)
                    .font(.yq(14, .medium, relativeTo: .subheadline))
                    .foregroundStyle(Theme.quiet)
                Text(title)
                    .font(.yq(30, .bold, relativeTo: .largeTitle))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.top, 18)
    }
}

struct SectionTitle: View {
    let title: String
    var action: (title: String, run: () -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.yq(20, .bold, relativeTo: .title3))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let action {
                Button(action.title, action: action.run)
                    .font(.yq(13, .semibold, relativeTo: .footnote))
                    .foregroundStyle(Theme.quiet)
                    .buttonStyle(PressStyle())
                    .frame(minHeight: 32)
            }
        }
    }
}

/// A few choices side by side.
struct Segments<Value: Hashable>: View {
    let options: [Value]
    let title: (Value) -> String
    @Binding var chosen: Value

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.self) { option in
                let isChosen = chosen == option
                Button {
                    withAnimation(.smooth(duration: 0.35)) { chosen = option }
                } label: {
                    Text(title(option))
                        .font(.yq(13, .semibold, relativeTo: .footnote))
                        .foregroundStyle(isChosen ? Theme.onSolid : Theme.quiet)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isChosen ? Theme.solid : Theme.mist, in: .rect(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(12)
        .sensoryFeedback(.selection, trigger: chosen)
    }
}

/// The round mark of a row that can be chosen.
struct ChoiceMark: View {
    let isChosen: Bool

    var body: some View {
        ZStack {
            Circle().strokeBorder(isChosen ? .clear : Theme.faint, lineWidth: 2)
            if isChosen {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Theme.onSolid)
                    .frame(width: 26, height: 26)
                    .background(Theme.solid, in: .circle)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: 26, height: 26)
    }
}

/// One line of a settings card: icon, words, and something on the right.
struct SettingRow<Trailing: View>: View {
    let symbol: String
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            IconDisc(symbol: symbol, size: 40, fill: Theme.mist, tint: Theme.ink)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.yq(15, .semibold))
                    .foregroundStyle(Theme.ink)
                if let detail {
                    Text(detail)
                        .font(.yq(12, .medium, relativeTo: .caption))
                        .foregroundStyle(Theme.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(.rect)
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Theme.faint)
            .accessibilityHidden(true)
    }
}

/// Rows on one white card, under a title.
struct SettingGroup<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: title)
            VStack(spacing: 0) { content }
                .paperCard()
            if let note {
                Text(note)
                    .font(.yq(12, .medium, relativeTo: .caption))
                    .foregroundStyle(Theme.quiet)
                    .padding(.horizontal, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct RowDivider: View {
    var body: some View {
        Rectangle().fill(Theme.faint.opacity(0.35)).frame(height: 1).padding(.leading, 70)
    }
}

/// The filled button of the design.
struct SolidButtonStyle: ButtonStyle {
    var fill = Theme.solid
    var text = Theme.onSolid

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.yq(14, .semibold))
            .foregroundStyle(text)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(fill, in: .rect(cornerRadius: 15, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.snappy(duration: 0.22), value: configuration.isPressed)
    }
}
