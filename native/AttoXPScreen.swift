// One screen: its widgets, and the view controller that shows them. An app that is an
// Atto process has one or more of these. Any other app has exactly one.
import UIKit

final class AXPScreen {
    let name: String
    let controller = UIViewController()
    var app: OpaquePointer?
    fileprivate(set) var view: AXPScreenView
    var nodes = [UIView?](repeating: nil, count: Int(AXP_UI_MAX_NODES) + 1)
    /// A removed field that the user is typing in. If the same commit creates it again,
    /// this view is used again: a new one would lose the cursor, the keyboard and any
    /// word the input method has not finished.
    var parked: AXPField?
    private var keptVisible = CGRect.null

    init(name: String, title: String?) {
        self.name = name
        view = AXPScreenView()
        view.screen = self
        view.backgroundColor = .systemBackground
        view.contentInsetAdjustmentBehavior = .always
        controller.view = view
        controller.title = title
    }

    /// The screen that shows this control. None for a control that a new view has taken
    /// away: if its action still comes, it does nothing.
    static func around(_ control: UIView) -> AXPScreen? {
        var above = control.superview
        while let view = above {
            if let screen = (view as? AXPScreenView)?.screen { return screen }
            above = view.superview
        }
        return nil
    }

    func node(_ id: UInt32) -> UIView? { id <= AXP_UI_MAX_NODES ? nodes[Int(id)] : nil }

    var focusedField: AXPField? {
        for case let field as AXPField in nodes where field.isFirstResponder { return field }
        return nil
    }

    /// The root node fills the width and may be longer than the screen.
    func showRoot(_ root: UIView) {
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        let content = view.contentLayoutGuide
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            root.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -24),
            content.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor),
        ])
    }

    /// Scrolls to the focused field if the keyboard covers it. After a new view it does so
    /// only if the field has moved, so that the user can look at something else meanwhile.
    func keepFieldVisible(keyboardTop: CGFloat, evenIfUnmoved: Bool) {
        guard view.window != nil else { return }
        view.layoutIfNeeded()
        let covered = max(0, view.convert(view.bounds, to: nil).maxY - keyboardTop)
        let inset = max(0, covered - view.safeAreaInsets.bottom)
        if view.contentInset.bottom != inset {
            view.contentInset.bottom = inset
            view.verticalScrollIndicatorInsets.bottom = inset
        }
        guard let field = focusedField else {
            keptVisible = .null
            return
        }
        let place = field.convert(field.bounds, to: view)
        if place == keptVisible && !evenIfUnmoved { return }
        keptVisible = place
        view.scrollRectToVisible(place.insetBy(dx: 0, dy: -12), animated: false)
    }

    func clear() {
        parked?.removeFromSuperview()
        parked = nil
        for index in nodes.indices {
            nodes[index]?.removeFromSuperview()
            nodes[index] = nil
        }
    }
}

final class AXPScreenView: UIScrollView {
    fileprivate(set) weak var screen: AXPScreen?
}
