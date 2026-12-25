import PageflowCore
import SwiftUI

extension Notification.Name { static let importBooks = Notification.Name("PageflowImportBooks") }

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Finder에서 "다음으로 열기"로 넘어온 파일
    func application(_ application: NSApplication, open urls: [URL]) {
        // 서재 창이 뜬 다음에 전한다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NotificationCenter.default.post(name: .importBooks, object: urls) }
    }
    func applicationWillTerminate(_ notification: Notification) { MainActor.assumeIsolated { LibraryStore.shared.flush() } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct PageflowApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @FocusedValue(\.reader) private var reader
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("서재", id: "library") { LibraryView() }
            .defaultSize(width: 1120, height: 760)
            .keyboardShortcut("1", modifiers: .command)
            .commands { commands }

        WindowGroup("책", id: "reader", for: UUID.self) { $id in
            if let id { ReaderWindow(bookID: id) }
        }
        .defaultSize(width: 1180, height: 800)
        .restorationBehavior(.disabled)

        Window("Pageflow에 관하여", id: "about") { AboutView().containerBackground(.windowBackground, for: .window) }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            .restorationBehavior(.disabled)
            .commandsRemoved()

        Settings { SettingsView() }
    }

    @CommandsBuilder private var commands: some Commands {
        CommandGroup(replacing: .appInfo) { Button("Pageflow에 관하여") { openWindow(id: "about") } }
        CommandGroup(replacing: .newItem) {
            Button("책 가져오기…") { openWindow(id: "library"); NotificationCenter.default.post(name: .importBooks, object: nil) }.keyboardShortcut("o")
        }
        CommandGroup(replacing: .help) { Link("Pageflow GitHub", destination: AppInfo.repository) }
        CommandMenu("읽기") {
            Group {
                Button("다음 쪽") { reader?.engine?.turn(1) }.keyboardShortcut(.rightArrow, modifiers: .command)
                Button("이전 쪽") { reader?.engine?.turn(-1) }.keyboardShortcut(.leftArrow, modifiers: .command)
                Button("다음 장") { reader?.engine?.chapter(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                Button("이전 장") { reader?.engine?.chapter(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Divider()
                Button("책에서 찾기") { reader?.panel = .search; reader?.showsPanel = true }.keyboardShortcut("f")
                Button("목차") { reader?.open(.toc) }.keyboardShortcut("t")
                Button("하이라이트") { reader?.open(.highlights) }.keyboardShortcut("l")
                Divider()
                Button("글자 크게") { AppSettings.shared.fontSize = min(32, AppSettings.shared.fontSize + 1) }.keyboardShortcut("+")
                Button("글자 작게") { AppSettings.shared.fontSize = max(13, AppSettings.shared.fontSize - 1) }.keyboardShortcut("-")
            }
            .disabled(reader == nil)
        }
    }
}
