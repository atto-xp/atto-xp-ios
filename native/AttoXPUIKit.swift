// UIKit adapter: AttoXP nodes as real UIStackView, UILabel, UIButton, UISwitch
// and UISlider.
import UIKit

private final class AXPButton: UIButton {
    var token = axp_ui_handle_v1()
}

/// A tap flips a UISwitch by itself. guestIsOn is what the guest last said, so
/// the tap can be undone until the guest answers.
private final class AXPSwitch: UISwitch {
    var token = axp_ui_handle_v1()
    private(set) var guestIsOn = false

    func show(_ text: String) -> Bool {
        guard text == "0" || text == "1" else { return false }
        guestIsOn = text == "1"
        setOn(guestIsOn, animated: window != nil)
        return true
    }
}

/// Runs from 0 to max - min, because UISlider holds a Float, which is exact for
/// AXP_UI_MAX_SLIDER_STEPS but not for every Int64.
private final class AXPSlider: UISlider {
    var token = axp_ui_handle_v1()
    private(set) var guest = axp_wire_slider()

    var picked: Int64 { guest.min + Int64(value.rounded()) }

    func show(_ text: String) -> Bool {
        var parsed = axp_wire_slider()
        let bytes = Array(text.utf8)
        guard axp_wire_parse_slider(bytes, bytes.count, &parsed) != 0 else { return false }
        guest = parsed
        maximumValue = Float(parsed.max - parsed.min)
        // Leave the thumb under the finger; letting go puts it back.
        if !isTracking { showGuestValue() }
        return true
    }

    func showGuestValue() { value = Float(guest.value - guest.min) }

    // UISlider moves by a share of its range, which rounds to nothing on a short
    // slider and skips values on a long one. VoiceOver moves by one here.
    override func accessibilityIncrement() { step(1) }
    override func accessibilityDecrement() { step(-1) }
    private func step(_ delta: Float) {
        value += delta // UISlider keeps it in range
        sendActions(for: .valueChanged)
    }
}

private var app: OpaquePointer?
private var views = [UIView?](repeating: nil, count: Int(AXP_UI_MAX_NODES) + 1)
private var rootContainer: UIView?

private func createNode(
    _ ctx: UnsafeMutableRawPointer?, _ id: UInt32, _ kind: UInt32, _ parent: UInt32,
    _ text: UnsafePointer<CChar>?, _ token: UnsafePointer<axp_ui_handle_v1>?
) -> axp_ui_result {
    MainActor.assumeIsolated {
        // Do not rely solely on the C wire validator for Swift array safety.
        guard id > 0, id <= AXP_UI_MAX_NODES,
              parent <= AXP_UI_MAX_NODES, views[Int(id)] == nil else {
            return AXP_UI_UNSUPPORTED
        }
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
        case AXP_NODE_SWITCH.rawValue:
            let toggle = AXPSwitch()
            guard toggle.show(string) else { return AXP_UI_BAD_ARGUMENT }
            if let token { toggle.token = token.pointee }
            toggle.addTarget(Delegate.shared, action: #selector(Delegate.toggled(_:)), for: .valueChanged)
            view = toggle
        case AXP_NODE_SLIDER.rawValue:
            let slider = AXPSlider()
            guard slider.show(string) else { return AXP_UI_BAD_ARGUMENT }
            if let token { slider.token = token.pointee }
            slider.isContinuous = false // report once, when the user lets go
            slider.addTarget(Delegate.shared, action: #selector(Delegate.slid(_:)), for: .valueChanged)
            slider.addTarget(Delegate.shared, action: #selector(Delegate.slideCancelled(_:)), for: .touchCancel)
            slider.widthAnchor.constraint(equalToConstant: 240).isActive = true
            view = slider
        default:
            return AXP_UI_UNSUPPORTED
        }
        // Do not publish a node slot until UIKit attachment succeeds. An
        // invalid parent must not leave a ghost node in the adapter table.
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
        views[Int(id)] = view
        return AXP_UI_OK
    }
}

private func setText(
    _ ctx: UnsafeMutableRawPointer?, _ id: UInt32, _ text: UnsafePointer<CChar>?
) -> axp_ui_result {
    MainActor.assumeIsolated {
        guard id > 0, id <= AXP_UI_MAX_NODES else { return AXP_UI_UNSUPPORTED }
        let string = text.map { String(cString: $0) } ?? ""
        switch views[Int(id)] {
        case let button as UIButton: button.setTitle(string, for: .normal)
        case let label as UILabel: label.text = string
        case let toggle as AXPSwitch: return toggle.show(string) ? AXP_UI_OK : AXP_UI_BAD_ARGUMENT
        case let slider as AXPSlider: return slider.show(string) ? AXP_UI_OK : AXP_UI_BAD_ARGUMENT
        default: return AXP_UI_UNSUPPORTED
        }
        return AXP_UI_OK
    }
}

private func removeNode(_ ctx: UnsafeMutableRawPointer?, _ id: UInt32) -> axp_ui_result {
    MainActor.assumeIsolated {
        guard id > 0, id <= AXP_UI_MAX_NODES else { return AXP_UI_UNSUPPORTED }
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
        guard id <= AXP_UI_MAX_NODES, let view = views[Int(id)], view.window != nil else { return 0 }
        switch view {
        case let button as AXPButton: button.sendActions(for: .touchUpInside)
        case let toggle as AXPSwitch:
            // What a tap ends in: the switch has already moved.
            toggle.setOn(!toggle.isOn, animated: false)
            toggle.sendActions(for: .valueChanged)
        default: return 0
        }
        return 1
    }
}

/// One step up or down is VoiceOver's action; anything else ends like a drag.
private func smokePick(_ ctx: UnsafeMutableRawPointer?, _ id: UInt32, _ picked: Int64) -> Int32 {
    MainActor.assumeIsolated {
        guard id <= AXP_UI_MAX_NODES, let slider = views[Int(id)] as? AXPSlider, slider.window != nil else { return 0 }
        switch picked - slider.guest.value {
        case 1: slider.accessibilityIncrement()
        case -1: slider.accessibilityDecrement()
        default:
            // First a drag that iOS interrupts: it goes back and reports nothing.
            let before = axp_app_pending_events(app)
            slider.value = Float(picked - slider.guest.min)
            slider.cancelTracking(with: nil)
            guard slider.picked == slider.guest.value, axp_app_pending_events(app) == before else { return 0 }
            slider.value = Float(picked - slider.guest.min)
            slider.sendActions(for: .valueChanged)
        }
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
        case let toggle as AXPSwitch: string = toggle.isOn ? "1" : "0"
        case let slider as AXPSlider: string = "\(slider.picked) \(slider.guest.min) \(slider.guest.max)"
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
    private var driver = axp_smoke_driver(ctx: nil, press: smokePress, read_text: smokeRead, ready: smokeReady, pick: smokePick)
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
        // Allocate an origin before registering native C callbacks. This
        // non-dereferenced opaque ctx value follows the original app's
        // callback even if malloc later reuses the exact same C address.
        let callbackOrigin = AXPDrainFence.shared.reserveOrigin()
        adapter.ctx = callbackOrigin.flatMap { UnsafeMutableRawPointer(bitPattern: $0) }
        adapter.is_ui_thread = { _ in Thread.isMainThread ? 1 : 0 }
        adapter.post_drain = { originCtx, target in
            // Pointer equality alone is insufficient: an old callback may
            // arrive only after the native allocator reuses its old address.
            // Validate the origin carried in C's adapter ctx atomically with
            // address and lifetime before minting a queued drain ticket.
            guard let originCtx, let target,
                  let ticket = AXPDrainFence.shared.ticket(
                      address: UInt(bitPattern: target),
                      origin: UInt(bitPattern: originCtx))
            else { return }
            DispatchQueue.main.async {
                // Always recheck on the UI queue: shutdown may have destroyed
                // the allocation, or malloc may have recycled the same address.
                guard AXPDrainFence.shared.accepts(ticket) else { return }
                _ = axp_app_drain(OpaquePointer(bitPattern: ticket.address))
            }
        }
        adapter.create_node = createNode
        adapter.set_text = setText
        adapter.remove_node = removeNode
        adapter.quarantined = quarantined

        var created: OpaquePointer?
        // Failure to reserve a nonwrapping origin is terminal for admission.
        var status = callbackOrigin == nil ? AXP_UI_BAD_ARGUMENT :
            axp_app_create(axp_guest_linked(), &adapter, &created)
        if status == AXP_UI_OK {
            if let created, let callbackOrigin,
               AXPDrainFence.shared.bind(address: UInt(bitPattern: created),
                                        origin: callbackOrigin) {
                app = created
                status = axp_app_start(created)
                if status != AXP_UI_OK {
                    // Even a failed guest start may already have posted a drain.
                    // Revoke first, then close and reclaim on the UI thread.
                    app = nil
                    _ = AXPDrainFence.shared.revoke(address: UInt(bitPattern: created))
                    _ = axp_app_close(created)
                    axp_app_destroy(created)
                }
            } else {
                if let created { axp_app_destroy(created) }
                status = AXP_UI_BAD_ARGUMENT
            }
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
        guard let app, let button = sender as? AXPButton,
              button.window != nil else { return }
        axp_app_press(app, button.token)
    }

    // The guest decides whether the switch or slider moves, so put it back first.
    @objc fileprivate func toggled(_ sender: UISwitch) {
        guard let app, let toggle = sender as? AXPSwitch, toggle.window != nil,
              toggle.isOn != toggle.guestIsOn else { return }
        toggle.setOn(toggle.guestIsOn, animated: false)
        axp_app_press(app, toggle.token)
    }

    @objc fileprivate func slid(_ sender: UISlider) {
        guard let app, let slider = sender as? AXPSlider, slider.window != nil else { return }
        let picked = slider.picked
        slider.showGuestValue()
        if picked != slider.guest.value { axp_app_press_slider(app, slider.token, picked) }
    }

    /// A gesture or an alert can interrupt a drag. UISlider then reports nothing
    /// and leaves the thumb where the finger was.
    @objc fileprivate func slideCancelled(_ sender: UISlider) {
        (sender as? AXPSlider)?.showGuestValue()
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
        timer?.invalidate()
        timer = nil
        guard let current = app else { return }
        app = nil
        // Must precede close/destroy so already-queued callbacks never
        // dereference a freed C app or a reused allocation.
        _ = AXPDrainFence.shared.revoke(address: UInt(bitPattern: current))
        _ = axp_app_close(current)
        for index in views.indices {
            views[index]?.removeFromSuperview()
            views[index] = nil
        }
        axp_app_destroy(current)
    }
}
