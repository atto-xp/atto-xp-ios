import UIKit

/// First REAL UIKit counter view. It can be embedded in a native iOS app.
/// This is native Swift UI code, not yet an AttoLang-compiled guest.
@MainActor
public final class AttoXPCounterViewController: UIViewController {
    public private(set) var count: Int = 0
    private let countLabel = UILabel()
    private let incrementButton = UIButton(type: .system)
    private let decrementButton = UIButton(type: .system)
    private let resetButton = UIButton(type: .system)

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        countLabel.font = .preferredFont(forTextStyle: .largeTitle)
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.textAlignment = .center
        countLabel.accessibilityIdentifier = "attoxp.counter.value"

        incrementButton.setTitle("+", for: .normal)
        decrementButton.setTitle("−", for: .normal)
        resetButton.setTitle("Reset", for: .normal)
        incrementButton.accessibilityIdentifier = "attoxp.counter.increment"
        decrementButton.accessibilityIdentifier = "attoxp.counter.decrement"
        resetButton.accessibilityIdentifier = "attoxp.counter.reset"

        incrementButton.addTarget(self, action: #selector(incrementTapped),
                                  for: .touchUpInside)
        decrementButton.addTarget(self, action: #selector(decrementTapped),
                                  for: .touchUpInside)
        resetButton.addTarget(self, action: #selector(resetTapped),
                              for: .touchUpInside)

        let buttons = UIStackView(arrangedSubviews: [
            decrementButton, incrementButton, resetButton
        ])
        buttons.axis = .horizontal
        buttons.spacing = 24
        buttons.distribution = .fillEqually

        let stack = UIStackView(arrangedSubviews: [countLabel, buttons])
        stack.axis = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo:
                view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo:
                view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 340)
        ])
        refresh()
    }

    /// Host-only UI-thread action. An AttoLang actor must eventually submit
    /// a bounded, validated data-only transaction through the native bridge.
    @discardableResult
    public func applyDelta(_ delta: Int) -> Bool {
        guard delta >= -1000000, delta <= 1000000,
              count + delta >= -1000000, count + delta <= 1000000
        else { return false }
        count += delta
        if isViewLoaded { refresh() }
        return true
    }

    @objc private func incrementTapped() { _ = applyDelta(1) }
    @objc private func decrementTapped() { _ = applyDelta(-1) }
    @objc private func resetTapped() {
        count = 0
        if isViewLoaded { refresh() }
    }

    private func refresh() {
        countLabel.text = String(count)
        countLabel.accessibilityLabel = "Counter: \(count)"
    }
}
