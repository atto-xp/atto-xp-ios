// UIKit adapter: AttoXP nodes as real UIStackView, UILabel, UIButton, UISwitch,
// UISlider and UITextField.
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

/// One line of text. The user's typing stays as it is; only a new revision from
/// the guest replaces it.
final class AXPField: UITextField, UITextFieldDelegate {
    var token = axp_ui_handle_v1()
    let field: Int64 // names the field, also when its node is rebuilt
    private var revision: Int64 = -1
    private var unsent = false

    init(field: Int64) {
        self.field = field
        super.init(frame: .zero)
        borderStyle = .roundedRect
        font = .preferredFont(forTextStyle: .body)
        adjustsFontForContentSizeCategory = true
        delegate = self
        addTarget(self, action: #selector(report), for: [.editingChanged, .editingDidEnd])
        widthAnchor.constraint(equalToConstant: 240).isActive = true
    }
    required init?(coder: NSCoder) { nil }

    func show(_ string: String) -> Bool {
        Array(string.utf8).withUnsafeBufferPointer { bytes in
            var parsed = axp_wire_field()
            guard axp_wire_parse_field(bytes.baseAddress, bytes.count, &parsed) != 0 else { return false }
            let label = String(decoding: UnsafeBufferPointer(start: parsed.label, count: parsed.label_len), as: UTF8.self)
            placeholder = label
            accessibilityLabel = label
            if parsed.revision != revision {
                revision = parsed.revision
                text = String(decoding: UnsafeBufferPointer(start: parsed.contents, count: parsed.contents_len), as: UTF8.self)
                unsent = false
            }
            return true
        }
    }

    /// Sends the whole text. While an input method is composing, text the runtime
    /// refuses waits until the word is finished.
    @objc func report() {
        guard let app = AXPScreen.around(self)?.app else { return }
        if markedTextRange == nil { tidy() }
        let bytes = Array((text ?? "").utf8CString)
        unsent = axp_app_edit(app, token, revision, bytes, bytes.count - 1) == AXP_UI_QUOTA
    }
    func reportAgain() { if unsent { report() } }

    /// For a press elsewhere, which must see the text the user sees.
    func finish() {
        if markedTextRange != nil { unmarkText() }
        report()
    }

    /// Pasted line breaks and control characters become spaces, and text that is
    /// too long is cut after a whole character.
    private func tidy() {
        let typed = text ?? ""
        var kept = ""
        var size = 0
        for character in typed {
            let bytes = Array(character.utf8)
            let next = axp_wire_valid_line(bytes, bytes.count) != 0 ? character : " "
            size += next.utf8.count
            if size > Int(AXP_UI_MAX_FIELD_BYTES) { break }
            kept.append(next)
        }
        if kept == typed { return }
        let cursor = selectedTextRange.map { offset(from: beginningOfDocument, to: $0.start) }
        text = kept
        if let cursor, let place = position(from: beginningOfDocument, offset: cursor) {
            selectedTextRange = textRange(from: place, to: place)
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        // This Enter belongs to the input method.
        if markedTextRange != nil {
            finish()
            return false
        }
        report()
        if let app = AXPScreen.around(self)?.app { axp_app_press(app, token) }
        resignFirstResponder()
        return false
    }
}

#if !AXP_APP_PROCESS
private let onlyScreen = AXPScreen(name: "", title: nil)
#endif
/// The screen that an adapter call is about.
private func screenOf(_ ctx: UnsafeMutableRawPointer?) -> AXPScreen {
#if AXP_APP_PROCESS
    Unmanaged<AXPScreen>.fromOpaque(ctx!).takeUnretainedValue()
#else
    onlyScreen
#endif
}

func createNode(
    _ ctx: UnsafeMutableRawPointer?, _ id: UInt32, _ kind: UInt32, _ parent: UInt32,
    _ text: UnsafePointer<CChar>?, _ token: UnsafePointer<axp_ui_handle_v1>?
) -> axp_ui_result {
    MainActor.assumeIsolated {
        let screen = screenOf(ctx)
        // Do not rely solely on the C wire validator for Swift array safety.
        guard id > 0, id <= AXP_UI_MAX_NODES,
              parent <= AXP_UI_MAX_NODES, screen.nodes[Int(id)] == nil else {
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
        case AXP_NODE_FIELD.rawValue:
            guard let app = screen.app, let token else { return AXP_UI_BAD_ARGUMENT }
            let number = axp_app_field(app, token.pointee)
            let field = screen.parked?.field == number ? screen.parked! : AXPField(field: number)
            if field === screen.parked { screen.parked = nil }
            field.token = token.pointee
            guard field.show(string) else { return AXP_UI_BAD_ARGUMENT }
            view = field
        default:
            return AXP_UI_UNSUPPORTED
        }
        // Do not publish a node slot until UIKit attachment succeeds. An
        // invalid parent must not leave a ghost node in the adapter table.
        if parent == 0 {
            screen.showRoot(view)
        } else if let stack = screen.nodes[Int(parent)] as? UIStackView {
            stack.addArrangedSubview(view)
        } else {
            return AXP_UI_UNSUPPORTED
        }
        screen.nodes[Int(id)] = view
        return AXP_UI_OK
    }
}

func setText(
    _ ctx: UnsafeMutableRawPointer?, _ id: UInt32, _ text: UnsafePointer<CChar>?
) -> axp_ui_result {
    MainActor.assumeIsolated {
        guard id > 0, id <= AXP_UI_MAX_NODES else { return AXP_UI_UNSUPPORTED }
        let string = text.map { String(cString: $0) } ?? ""
        switch screenOf(ctx).nodes[Int(id)] {
        case let button as UIButton: button.setTitle(string, for: .normal)
        case let label as UILabel: label.text = string
        case let toggle as AXPSwitch: return toggle.show(string) ? AXP_UI_OK : AXP_UI_BAD_ARGUMENT
        case let slider as AXPSlider: return slider.show(string) ? AXP_UI_OK : AXP_UI_BAD_ARGUMENT
        case let field as AXPField: return field.show(string) ? AXP_UI_OK : AXP_UI_BAD_ARGUMENT
        default: return AXP_UI_UNSUPPORTED
        }
        return AXP_UI_OK
    }
}

func removeNode(_ ctx: UnsafeMutableRawPointer?, _ id: UInt32) -> axp_ui_result {
    MainActor.assumeIsolated {
        guard id > 0, id <= AXP_UI_MAX_NODES else { return AXP_UI_UNSUPPORTED }
        let screen = screenOf(ctx)
        if let field = screen.nodes[Int(id)] as? AXPField, field.isFirstResponder {
            // Moving it inside the window keeps it focused, also if its parent goes.
            screen.view.addSubview(field)
            screen.parked = field
        } else {
            screen.nodes[Int(id)]?.removeFromSuperview()
        }
        screen.nodes[Int(id)] = nil
        return AXP_UI_OK
    }
}

func committed(_ ctx: UnsafeMutableRawPointer?, _ revision: UInt64) {
    MainActor.assumeIsolated {
        let screen = screenOf(ctx)
        screen.parked?.removeFromSuperview()
        screen.parked = nil
        for case let field as AXPField in screen.nodes { field.reportAgain() }
        screen.keepFieldVisible(keyboardTop: Delegate.shared.keyboardTop, evenIfUnmoved: false)
    }
}

func quarantined(_ ctx: UnsafeMutableRawPointer?, _ why: axp_ui_result) {
    MainActor.assumeIsolated {
        let screen = screenOf(ctx)
        screen.parked?.removeFromSuperview()
        screen.parked = nil
        let label = UILabel()
        label.text = "This app stopped (error \(why.rawValue))."
        label.frame = CGRect(x: 24, y: 80, width: 320, height: 24)
        screen.view.addSubview(label)
    }
}

func smokePress(_ ctx: UnsafeMutableRawPointer?, _ id: UInt32) -> Int32 {
    MainActor.assumeIsolated {
        guard let view = screenOf(ctx).node(id), view.window != nil else { return 0 }
        switch view {
        case let button as AXPButton: button.sendActions(for: .touchUpInside)
        case let toggle as AXPSwitch:
            // What a tap ends in: the switch has already moved.
            toggle.setOn(!toggle.isOn, animated: false)
            toggle.sendActions(for: .valueChanged)
        case let field as AXPField: _ = field.textFieldShouldReturn(field)
        default: return 0
        }
        return 1
    }
}

/// One step up or down is VoiceOver's action; anything else ends like a drag.
func smokePick(_ ctx: UnsafeMutableRawPointer?, _ id: UInt32, _ picked: Int64) -> Int32 {
    MainActor.assumeIsolated {
        guard let slider = screenOf(ctx).node(id) as? AXPSlider, slider.window != nil else { return 0 }
        let app = screenOf(ctx).app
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

/// 0 when a screen came or went, which may have taken the focus.
var smokeTypingIn: Int64 = 0
private var composing = false
private var timesKeyboardHid = 0

/// Goes on typing like a user, without touching the focus or the cursor. Text that
/// isn't ASCII goes in the way an input method does it, and stays unfinished until
/// the next call, so a field that was rebuilt in between must still be composing.
/// Typing what is already there only ends the word, as a tap elsewhere in the field does.
func smokeType(_ ctx: UnsafeMutableRawPointer?, _ id: UInt32, _ text: UnsafePointer<CChar>?) -> Int32 {
    MainActor.assumeIsolated {
        guard let text, let field = screenOf(ctx).node(id) as? AXPField, field.window != nil else { return 0 }
        let wanted = String(cString: text)
        if smokeTypingIn != field.field || field.text == "" {
            guard field.becomeFirstResponder() else { return 0 }
            smokeTypingIn = field.field
            composing = false
            timesKeyboardHid = 0
        }
        guard field.isFirstResponder, timesKeyboardHid == 0,
              composing == (field.markedTextRange != nil) else { return 0 }
        let onlyEndsWord = composing && field.text == wanted
        field.unmarkText()
        if onlyEndsWord {
            composing = false
            return field.markedTextRange == nil ? 1 : 0
        }
        for _ in 0..<300 where !wanted.hasPrefix(field.text ?? "") { field.deleteBackward() }
        for character in wanted.dropFirst((field.text ?? "").count) {
            field.unmarkText()
            if character.isASCII {
                field.insertText(String(character))
            } else {
                field.setMarkedText(String(character), selectedRange: NSRange(location: 1, length: 0))
            }
        }
        composing = field.markedTextRange != nil
        return field.text == wanted ? 1 : 0
    }
}

func smokeRead(
    _ ctx: UnsafeMutableRawPointer?, _ id: UInt32, _ out: UnsafeMutablePointer<CChar>?, _ capacity: Int
) -> Int32 {
    MainActor.assumeIsolated {
        // A screen under another one is in no window, and goes on changing.
        guard let out, let view = screenOf(ctx).node(id), AXPScreen.around(view) != nil else { return 0 }
        let string: String?
        switch view {
        case let button as UIButton: string = button.title(for: .normal)
        case let label as UILabel: string = label.text
        case let toggle as AXPSwitch: string = toggle.isOn ? "1" : "0"
        case let slider as AXPSlider: string = "\(slider.picked) \(slider.guest.min) \(slider.guest.max)"
        case let field as AXPField: string = field.text
        default: string = nil
        }
        guard let bytes = string?.utf8CString, bytes.count <= capacity else { return 0 }
        bytes.withUnsafeBufferPointer { out.update(from: $0.baseAddress!, count: bytes.count) }
        return 1
    }
}

func smokeReady(_ ctx: UnsafeMutableRawPointer?) -> Int32 {
    MainActor.assumeIsolated {
        guard UIApplication.shared.applicationState == .active,
              let window = Delegate.shared.window, window.isKeyWindow else { return 0 }
#if AXP_APP_PROCESS
        return AXPProcessHost.shared.settled ? 1 : 0
#else
        return 1
#endif
    }
}

@main
final class Delegate: UIResponder, UIApplicationDelegate {
    static var shared: Delegate!
    var window: UIWindow?
    private(set) var keyboardTop = CGFloat.infinity
#if !AXP_APP_PROCESS
    private var smoke = axp_smoke()
    private var driver = axp_smoke_driver(ctx: nil, press: smokePress, read_text: smokeRead, ready: smokeReady, pick: smokePick, type: smokeType)
    private var timer: Timer?
#endif

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        Delegate.shared = self
        let window = UIWindow(frame: UIScreen.main.bounds)
#if AXP_APP_PROCESS
        window.rootViewController = AXPProcessHost.shared.navigation
#else
        window.rootViewController = onlyScreen.controller
#endif
        window.makeKeyAndVisible()
        self.window = window
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardMoved(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardHides(_:)),
            name: UIResponder.keyboardWillHideNotification, object: nil)
#if AXP_APP_PROCESS
        AXPProcessHost.shared.start()
#else
        startGuest()
#endif
        return true
    }

#if !AXP_APP_PROCESS
    private func startGuest() {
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
        adapter.committed = committed
        adapter.quarantined = quarantined

        var created: OpaquePointer?
        // Failure to reserve a nonwrapping origin is terminal for admission.
        var status = callbackOrigin == nil ? AXP_UI_BAD_ARGUMENT :
            axp_app_create(axp_guest_linked(), &adapter, &created)
        if status == AXP_UI_OK {
            if let created, let callbackOrigin,
               AXPDrainFence.shared.bind(address: UInt(bitPattern: created),
                                        origin: callbackOrigin) {
                onlyScreen.app = created
                status = axp_app_start(created)
                if status != AXP_UI_OK {
                    // Even a failed guest start may already have posted a drain.
                    // Revoke first, then close and reclaim on the UI thread.
                    onlyScreen.app = nil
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
    }
#endif

    @objc fileprivate func pressed(_ sender: UIButton) {
        guard let button = sender as? AXPButton, button.window != nil,
              let screen = AXPScreen.around(button), let app = screen.app else { return }
        screen.focusedField?.finish()
        axp_app_press(app, button.token)
    }

    // The guest decides whether the switch or slider moves, so put it back first.
    @objc fileprivate func toggled(_ sender: UISwitch) {
        guard let toggle = sender as? AXPSwitch, toggle.window != nil,
              let screen = AXPScreen.around(toggle), let app = screen.app, toggle.isOn != toggle.guestIsOn else { return }
        toggle.setOn(toggle.guestIsOn, animated: false)
        screen.focusedField?.finish()
        axp_app_press(app, toggle.token)
    }

    @objc fileprivate func slid(_ sender: UISlider) {
        guard let slider = sender as? AXPSlider, slider.window != nil,
              let screen = AXPScreen.around(slider), let app = screen.app else { return }
        let picked = slider.picked
        slider.showGuestValue()
        screen.focusedField?.finish()
        if picked != slider.guest.value { axp_app_press_slider(app, slider.token, picked) }
    }

    /// A gesture or an alert can interrupt a drag. UISlider then reports nothing
    /// and leaves the thumb where the finger was.
    @objc fileprivate func slideCancelled(_ sender: UISlider) {
        (sender as? AXPSlider)?.showGuestValue()
    }

    @objc private func keyboardMoved(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        keyboardTop = frame.minY
        keepFieldVisible()
    }
    @objc private func keyboardHides(_ note: Notification) {
        timesKeyboardHid += 1
        keyboardTop = .infinity
        keepFieldVisible()
    }

    private func keepFieldVisible() {
#if AXP_APP_PROCESS
        let screen = AXPProcessHost.shared.top
#else
        let screen: AXPScreen? = onlyScreen
#endif
        screen?.keepFieldVisible(keyboardTop: keyboardTop, evenIfUnmoved: true)
    }

#if !AXP_APP_PROCESS
    private func smokeTick() {
        let status = axp_smoke_tick(&smoke, onlyScreen.app, &driver)
        if status == AXP_SMOKE_RUNNING { return }
        timer?.invalidate()
        let capacity = 512
        var line = [CChar](repeating: 0, count: capacity)
        axp_smoke_report(&smoke, onlyScreen.app, "ios-sim", &line, capacity)
        print(String(cString: line))
        fflush(stdout)
        // Leaves the final screen up long enough for `simctl io screenshot`.
        let code: Int32 = status == AXP_SMOKE_PASS ? 0 : 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { exit(code) }
    }
#endif

    func applicationWillTerminate(_ application: UIApplication) {
#if AXP_APP_PROCESS
        AXPProcessHost.shared.end(quitting: true)
#else
        timer?.invalidate()
        timer = nil
        guard let current = onlyScreen.app else { return }
        onlyScreen.app = nil
        // Must precede close/destroy so already-queued callbacks never
        // dereference a freed C app or a reused allocation.
        _ = AXPDrainFence.shared.revoke(address: UInt(bitPattern: current))
        _ = axp_app_close(current)
        onlyScreen.clear()
        axp_app_destroy(current)
#endif
    }
}
