// An app that is an Atto process, on an iPhone. It may have several screens: each one it
// opens is pushed on top of the others, and the Back button or a swipe closes it. The app
// keeps its data in Library/Application Support of its own container.
import UIKit

final class AXPProcessHost: NSObject, UINavigationControllerDelegate {
    static let shared = AXPProcessHost()

    let navigation = UINavigationController()
    private var process: OpaquePointer?
    private var screens: [AXPScreen] = [] // the open ones; the last one is on top
    private var shown: [AXPScreen] = []   // those that UIKit was last asked to show
    private var sources: [DispatchSourceRead] = []
    private var blocked: DispatchSourceWrite?
    private var smoke = axp_screen_smoke()
    private var timer: Timer?
    private static let stopped: Int32 = 143 // the exit code after a stop, see AttoAppHostV1.h

    var top: AXPScreen? { screens.last }
    /// Whether the newest screen is in front, and nothing moves.
    var settled: Bool {
        navigation.transitionCoordinator == nil && screens.last?.controller === navigation.topViewController
            && screens.last?.view.window != nil
    }

    func start() {
        navigation.delegate = self
        var host = axp_process_host_v1()
        host.struct_size = UInt32(MemoryLayout<axp_process_host_v1>.size)
        host.open_screen = { _, name, title, adapter in
            MainActor.assumeIsolated {
                AXPProcessHost.shared.open(String(cString: name!), title: String(cString: title!), adapter!)
            }
        }
        host.opened = { _, screen, app in screenAt(screen).app = app }
        host.focus_screen = { _, screen in
            MainActor.assumeIsolated { AXPProcessHost.shared.bringToFront(screenAt(screen)) }
        }
        host.close_screen = { _, screen in
            MainActor.assumeIsolated { AXPProcessHost.shared.close(screenAt(screen)) }
        }
        host.log = { _, line, length in
            FileHandle.standardError.write(Data(bytes: line!, count: length) + Data("\n".utf8))
        }
        host.events_waiting = { _, _ in MainActor.assumeIsolated { AXPProcessHost.shared.eventsWaiting() } }

        let environment = ProcessInfo.processInfo.environment
        let folder = environment["AXP_DATA"]
            ?? NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true)[0]
        guard axp_atto_app_start_with_data(&host, folder, &process) == AXP_UI_OK else {
            print("AXP_SMOKE FAIL start")
            exit(1)
        }
        for file in [axp_atto_app_output(process), axp_atto_app_errors(process)] {
            let source = DispatchSource.makeReadSource(fileDescriptor: file, queue: .main)
            source.setEventHandler { [weak self] in self?.run() }
            source.activate()
            sources.append(source)
        }
        if environment["AXP_SMOKE"] != nil {
            axp_screen_smoke_begin(&smoke, axp_screen_smoke_linked())
            timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.smokeTick() }
            }
        }
    }

    private func run() {
        if let process, axp_atto_app_run(process) == 0 { end(quitting: false) }
    }

    /// The app reads more slowly than the user acts.
    private func eventsWaiting() {
        guard let process, blocked == nil else { return }
        let input = axp_atto_app_blocked_input(process)
        if input < 0 { return }
        let source = DispatchSource.makeWriteSource(fileDescriptor: input, queue: .main)
        source.setEventHandler { [weak self] in
            self?.blocked?.cancel()
            self?.blocked = nil
            self?.run()
        }
        source.activate()
        blocked = source
    }

    /// `quitting`: iOS ends the app, and its process is stopped for that.
    func end(quitting: Bool) {
        guard let process else { return }
        for source in sources { source.cancel() }
        sources = []
        blocked?.cancel()
        blocked = nil
        // iOS gives an app about five seconds.
        var code = axp_atto_app_stop(process, 4000)
        self.process = nil
        if quitting && code == Self.stopped { code = 0 }
        if let timer {
            timer.invalidate()
            code = axp_screen_smoke_ended(&smoke, code) == AXP_SMOKE_PASS ? 0 : 1
            var line = [CChar](repeating: 0, count: 1024)
            axp_screen_smoke_report(&smoke, "ios-sim", &line, line.count)
            print(String(cString: line))
            fflush(stdout)
        }
        exit(code < 0 ? 1 : code)
    }

    // ---- screens ----

    private func open(_ name: String, title: String, _ adapter: UnsafeMutablePointer<axp_adapter_v1>) -> axp_ui_result {
        let screen = AXPScreen(name: name, title: title)
        screens.append(screen)
        adapter.pointee.struct_size = UInt32(MemoryLayout<axp_adapter_v1>.size)
        adapter.pointee.ctx = Unmanaged.passUnretained(screen).toOpaque() // `screens` keeps it
        adapter.pointee.is_ui_thread = { _ in Thread.isMainThread ? 1 : 0 }
        adapter.pointee.create_node = createNode
        adapter.pointee.set_text = setText
        adapter.pointee.remove_node = removeNode
        adapter.pointee.committed = committed
        adapter.pointee.quarantined = quarantined
        showScreens()
        return AXP_UI_OK
    }

    private func bringToFront(_ screen: AXPScreen) {
        guard let at = screens.firstIndex(where: { $0 === screen }) else { return }
        screens.append(screens.remove(at: at))
        showScreens()
    }

    private func close(_ screen: AXPScreen) {
        screen.app = nil
        // It may still be seen while it slides away, and then its controls do nothing.
        screens.removeAll { $0 === screen }
        showScreens()
    }

    /// Lets UIKit show the open screens. While a screen slides in or out it has to wait.
    private func showScreens() {
        smokeTypingIn = 0
        if let moving = navigation.transitionCoordinator {
            moving.animate(alongsideTransition: nil) { _ in
                DispatchQueue.main.async { AXPProcessHost.shared.showScreens() }
            }
            return
        }
        if !missing.isEmpty { // the user has just gone back: the app hears of that first
            closeMissingSoon()
            return
        }
        let wanted = screens.map(\.controller)
        shown = screens
        if wanted != navigation.viewControllers {
            navigation.setViewControllers(wanted, animated: !navigation.viewControllers.isEmpty && !wanted.isEmpty)
        }
    }

    func navigationController(_ navigation: UINavigationController, didShow controller: UIViewController, animated: Bool) {
        if !missing.isEmpty { closeMissingSoon() }
    }

    /// Screens that the user has left with Back or a swipe.
    private var missing: [AXPScreen] { shown.filter { !navigation.viewControllers.contains($0.controller) } }

    /// Not at once, because this may be inside a callback of the app's process.
    private func closeMissingSoon() {
        DispatchQueue.main.async { [self] in
            let gone = missing
            shown.removeAll { screen in gone.contains { $0 === screen } }
            for screen in gone where screens.contains(where: { $0 === screen }) {
                if let process { axp_process_close_screen(axp_atto_app_process(process), pointer(screen)) }
            }
            showScreens()
        }
    }

    // ---- the test that uses the app ----

    private func smokeTick() {
        var driver = axp_screen_driver()
        driver.widgets = axp_smoke_driver(ctx: nil, press: smokePress, read_text: smokeRead, ready: smokeReady,
                                          pick: smokePick, type: smokeType)
        driver.screen = { _, name in
            let name = String(cString: name!)
            return AXPProcessHost.shared.screens.first { $0.name == name }.map(pointer)
        }
        driver.close = { _, screen in MainActor.assumeIsolated { AXPProcessHost.shared.goBack(from: screenAt(screen)) } }
        let before = smoke.step
        let status = axp_screen_smoke_tick(&smoke, &driver)
        if smoke.step != before { takePicture(smoke.step) }
        if status == AXP_SMOKE_FAIL { end(quitting: false) }
    }

    /// What Back does. The first screen has no Back: there it is as if iOS took the screen away.
    private func goBack(from screen: AXPScreen) {
        if screen === screens.last && screens.count > 1 {
            navigation.popViewController(animated: true)
        } else if let process {
            axp_process_close_screen(axp_atto_app_process(process), pointer(screen))
        }
    }

    /// AXP_SCREENSHOT names a folder: one picture after each step.
    private func takePicture(_ step: Int) {
        guard let folder = ProcessInfo.processInfo.environment["AXP_SCREENSHOT"],
              let window = Delegate.shared.window else { return }
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try? picture.write(to: URL(fileURLWithPath: folder).appendingPathComponent(String(format: "%03d.png", step)))
    }
}

private func screenAt(_ screen: UnsafeMutableRawPointer?) -> AXPScreen {
    Unmanaged<AXPScreen>.fromOpaque(screen!).takeUnretainedValue()
}
private func pointer(_ screen: AXPScreen) -> UnsafeMutableRawPointer {
    Unmanaged.passUnretained(screen).toOpaque()
}
