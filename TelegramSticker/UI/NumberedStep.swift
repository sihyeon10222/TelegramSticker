import SwiftUI

struct NumberedStep<Action: View>: View {
    let number: Int
    let title: String
    let detail: String
    @ViewBuilder var action: Action

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("\(number)")
                .font(.subheadline.bold().monospacedDigit()).foregroundStyle(.tint)
                .frame(minWidth: 28, minHeight: 28)
                .background(.tint.opacity(0.12), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                action.padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }
}

extension NumberedStep where Action == EmptyView {
    init(number: Int, title: String, detail: String) {
        self.init(number: number, title: title, detail: detail) { EmptyView() }
    }
}
