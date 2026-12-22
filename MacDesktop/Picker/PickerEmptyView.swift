import AppKit

/// Explains a page without stickers and leads to the library when that helps.
@MainActor
final class PickerEmptyView: NSStackView {
    private let openLibrary: () -> Void

    init(state: PickerModel.EmptyState, openLibrary: @escaping () -> Void) {
        self.openLibrary = openLibrary
        super.init(frame: .zero)
        orientation = .vertical
        spacing = 12
        let label = NSTextField(wrappingLabelWithString: Self.text(for: state))
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        addArrangedSubview(label)
        switch state {
        case .loading, .noRecents: break
        case .unavailable, .noPacks, .emptyPack:
            addArrangedSubview(NSButton(title: "앱 열기", target: self, action: #selector(open)))
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func text(for state: PickerModel.EmptyState) -> String {
        switch state {
        case .loading: "스티커를 불러오는 중…"
        case .unavailable(let problem): problem
        case .noPacks: "아직 스티커가 없어요. 앱에서 팩을 추가해 주세요."
        case .noRecents: "최근 사용한 스티커가 없어요. 전체에서 골라 보세요."
        case .emptyPack: "받은 스티커가 없어요. 앱에서 팩을 확인해 주세요."
        }
    }

    @objc private func open() { openLibrary() }
}
