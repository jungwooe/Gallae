import SwiftUI

// MARK: - Tactile Selection ButtonStyle (Spring Physics + Reduce Motion)

struct TactileSelectionButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.12)
                    : .spring(response: 0.28, dampingFraction: 0.68),
                value: configuration.isPressed
            )
    }
}

extension ButtonStyle where Self == TactileSelectionButtonStyle {
    static var tactileSelection: TactileSelectionButtonStyle { .init() }
}

// MARK: - Apple HIG Section Container (순수 톤 계층, 불필요한 테두리·그림자 배제)

struct SetupSectionContainer<Content: View>: View {
    let title: String
    let subtitle: String
    let isCompleted: Bool
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)

                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if isCompleted {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.accentColor)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 4)
            .animation(
                reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.7),
                value: isCompleted
            )

            content
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
        }
        .accessibilityElement(children: .contain)
    }
}
