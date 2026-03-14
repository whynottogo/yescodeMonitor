import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct YesCodeMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()

    var body: some Scene {
        MenuBarExtra {
            ContentView()
                .environmentObject(store)
                .environment(\.colorScheme, store.isDarkTheme ? .dark : .light)
                .frame(width: 448)
        } label: {
            if store.showBalanceInMenuBar {
                HStack(spacing: 6) {
                    Text(store.menuBarBalanceText)
                    Image(systemName: store.menuBarSymbol)
                }
            } else {
                Image(systemName: store.menuBarSymbol)
            }
        }
        .menuBarExtraStyle(.window)
    }
}
