// UIKit adapter: AttoXP nodes as real UIStackView, UILabel and UIButton.
import UIKit

private final class AXPButton: UIButton {
    var token = axp_ui_handle_v1()
}

private var app: OpaquePointer?
private var views = [UIView?](repeating: nil, count: Int(AXP_UI_MAX_NODES) + 1)
private var rootContainer: UIView?

private func createNode(
    _ ctx: UnsafeMutableRawPointer?, _ id: UInt32, _ kind: UInt32, _ parent: UInt32,
    _ text: UnsafePointer<CChar>?, _ token: UnsafePointer<axp_ui_handle_v1>?
) -> axp_ui_result {
    MainActor.assumeIsolated {
        let string = text.map { String(cString: $0) } ?? ""
        let view: UIView
        switch kind {
        case AXP_NODE_COLUMN.rawValue, AXP_NODE_ROW.rawValue:
            let stack = UIStackView()
            stack.axis = kind == AXP_NODE_COLUMN.rawValue ? .vertical : .horizontal
            stack.alignment = kind == AXP_NODE_COLUMN.rawValue ? .leading : .center
            stack.spacing = 12
            view = stack
        case AXP_NODE_TEXT.rawValue:
            let label = UILabel()
            label.numberOfLines = 0
            label.text = string
            view = label
        case AXP_NODE_BUTTON.rawValue:
            let button = AXPButton(type: .system)
            button.setTitle(string, for: .normal)
            if let token { button.token = token.pointee }
            button.addTarget(Delegate.shared, action: #selector(Delegate.pressed(_:)), for: .touchUpInside)
            view = button
        default:
            return AXP_UI_UNSUPPORTED
        }
        views[Int(id)] = view
        if parent == 0 {
            guard let container = rootContainer else { return AXP_UI_UNSUPPORTED }
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
            let guide = container.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: guide.topAnchor, constant: 24),
                view.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
                view.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -24),
            ])
        } else if let stack = views[Int(parent)] as? UIStackView {
            stack.addArrangedSubview(view)
        } else {
            return AXP_UI_UNSUPPORTED
        }
        return AXP_UI_OK
    }
}

private func setText(
    _ ctx: UnsafeMutableRawPointer?, _ id: UInt32, _ text: UnsafePointer<CChar>?
) -> axp_ui_result {
    MainActor.assumeIsolated {
        let string = text.map { String(cString: $0) } ?? ""
        switch views[Int(id)] {
        case let button as UIButton: button.setTitle(string, for: .normal)
        case let label as UILabel: label.text = string
        default: return AXP_UI_UNSUPPORTED
        }
        return AXP_UI_OK
    }
}

private func removeNode(_ ctx: UnsafeMutableRawPointer?, _ id: UInt32) -> axp_ui_result {
    MainActor.assumeIsolated {
        views[Int(id)]?.removeFromSuperview()
        views[Int(id)] = nil
        return AXP_UI_OK
    }
}

private func quarantined(_ ctx: UnsafeMutableRawPointer?, _ why: axp_ui_result) {
    MainActor.assumeIsolated {
        guard let container = rootContainer else { return }
        let label = UILabel()
        label.text = "This app stopped (error \(why.rawValue))."
        label.frame = CGRect(x: 24, y: 80, width: 320, height: 24)
        container.addSubview(label)
    }
}

private func smokePress(_ ctx: UnsafeMutableRawPointer?, _ id: UInt32) -> Int32 {
    MainActor.assumeIsolated {
        guard id <= AXP_UI_MAX_NODES, let button = views[Int(id)] as? AXPButton, button.window != nil else { return 0 }
        button.sendActions(for: .touchUpInside)
        return 1
    }
}

private func smokeRead(
    _ ctx: UnsafeMutableRawPointer?, _ id: UInt32, _ out: UnsafeMutablePointer<CChar>?, _ capacity: Int
) -> Int32 {
    MainActor.assumeIsolated {
        guard id <= AXP_UI_MAX_NODES, let out else { return 0 }
        guard views[Int(id)]?.window != nil else { return 0 }
        let string: String?
        switch views[Int(id)] {
        case let button as UIButton: string = button.title(for: .normal)
        case let label as UILabel: string = label.text
        default: string = nil
        }
        guard let bytes = string?.utf8CString, bytes.count <= capacity else { return 0 }
        bytes.withUnsafeBufferPointer { out.update(from: $0.baseAddress!, count: bytes.count) }
        return 1
    }
}

private func smokeReady(_ ctx: UnsafeMutableRawPointer?) -> Int32 {
    MainActor.assumeIsolated {
        guard UIApplication.shared.applicationState == .active,
              let window = rootContainer?.window, window.isKeyWindow else { return 0 }
        return 1
    }
}

@main
final class Delegate: UIResponder, UIApplicationDelegate {
    static var shared: Delegate!
    var window: UIWindow?
    private var smoke = axp_smoke()
    private var driver = axp_smoke_driver(ctx: nil, press: smokePress, read_text: smokeRead, ready: smokeReady)
    private var timer: Timer?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        Delegate.shared = self
        let controller = UIViewController()
        controller.view.backgroundColor = .systemBackground
        rootContainer = controller.view
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window

        var adapter = axp_adapter_v1()
        adapter.struct_size = UInt32(MemoryLayout<axp_adapter_v1>.size)
        adapter.is_ui_thread = { _ in Thread.isMainThread ? 1 : 0 }
        adapter.post_drain = { _, target in
            let address = Int(bitPattern: target)
            DispatchQueue.main.async { _ = axp_app_drain(OpaquePointer(bitPattern: address)) }
        }
        adapter.create_node = createNode
        adapter.set_text = setText
        adapter.remove_node = removeNode
        adapter.quarantined = quarantined

        var created: OpaquePointer?
        var status = axp_app_create(axp_guest_linked(), &adapter, &created)
        if status == AXP_UI_OK {
            app = created
            status = axp_app_start(created)
        }
        let smokeRequested = ProcessInfo.processInfo.environment["AXP_SMOKE"] != nil
        if status != AXP_UI_OK {
            print("AXP_SMOKE FAIL start status=\(status.rawValue)")
            fflush(stdout)
            if smokeRequested { exit(1) }
        } else if smokeRequested {
            axp_smoke_begin(&smoke, axp_smoke_linked())
            timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.smokeTick() }
            }
        }
        return true
    }

    @objc fileprivate func pressed(_ sender: UIButton) {
        guard let app, let button = sender as? AXPButton else { return }
        axp_app_press(app, button.token)
    }

    private func smokeTick() {
        let status = axp_smoke_tick(&smoke, app, &driver)
        if status == AXP_SMOKE_RUNNING { return }
        timer?.invalidate()
        let capacity = 512
        var line = [CChar](repeating: 0, count: capacity)
        axp_smoke_report(&smoke, app, "ios-sim", &line, capacity)
        print(String(cString: line))
        fflush(stdout)
        // Leaves the final screen up long enough for `simctl io screenshot`.
        let code: Int32 = status == AXP_SMOKE_PASS ? 0 : 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { exit(code) }
    }

    func applicationWillTerminate(_ application: UIApplication) {
        guard let current = app else { return }
        axp_app_close(current)
        for index in views.indices {
            views[index]?.removeFromSuperview()
            views[index] = nil
        }
        axp_app_destroy(current)
        app = nil
    }
}
