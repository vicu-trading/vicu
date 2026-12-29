import SwiftUI

struct KeyboardOverlapReader: UIViewRepresentable {
    let onChange: (Bool) -> Void

    func makeUIView(context: Context) -> Reader {
        let reader = Reader()
        reader.isUserInteractionEnabled = false
        reader.keyboardLayoutGuide.usesBottomSafeArea = false
        let overlap = UIView()
        overlap.translatesAutoresizingMaskIntoConstraints = false
        reader.addSubview(overlap)
        NSLayoutConstraint.activate([
            overlap.topAnchor.constraint(equalTo: reader.keyboardLayoutGuide.topAnchor),
            overlap.bottomAnchor.constraint(equalTo: reader.bottomAnchor),
            overlap.leadingAnchor.constraint(equalTo: reader.leadingAnchor),
            overlap.trailingAnchor.constraint(equalTo: reader.trailingAnchor)
        ])
        return reader
    }

    func updateUIView(_ reader: Reader, context: Context) {
        reader.onChange = onChange
    }

    final class Reader: UIView {
        var onChange: ((Bool) -> Void)?
        private var lastValue: Bool?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard window != nil, !bounds.isEmpty else { return }
            let covered = keyboardLayoutGuide.layoutFrame.intersects(bounds)
                && keyboardLayoutGuide.layoutFrame.height > safeAreaInsets.bottom
            guard covered != lastValue else { return }
            lastValue = covered
            DispatchQueue.main.async { [weak self] in
                guard let self, lastValue == covered, window != nil else { return }
                onChange?(covered)
            }
        }
    }
}
