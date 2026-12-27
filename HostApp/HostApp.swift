import SwiftUI

@main
struct HostApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            HostMenu(model: delegate.model, showWindow: delegate.showWindow)
        } label: {
            Image(systemName: delegate.model.deviceName == nil ? "display" : "display.and.arrow.down")
        }
    }
}

private struct HostMenu: View {
    @Bindable var model: HostModel
    let showWindow: () -> Void

    var body: some View {
        Text(model.deviceName.map { "\($0) 연결됨" } ?? (model.isSharing ? "iPhone 연결 안 됨" : "공유 꺼짐"))
        if model.deviceName != nil {
            Button("연결 끊기") { model.disconnect() }
        }
        Divider()
        Toggle("공유", isOn: $model.isSharing)
        Button("설정 및 QR 코드…", action: showWindow)
        Divider()
        Button("종료") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = HostModel()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if model.needsSetup { showWindow() }
        model.updater.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    /// Ends the session first so that no mouse button stays pressed.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.stop {
            DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }

    func showWindow() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: HostView(model: model)))
            window.title = "Remote Controller Host"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
