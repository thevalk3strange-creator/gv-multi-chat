import AppKit
import GVMultiChatCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var viewModel: AppViewModel?
    private var appNapActivity: NSObjectProtocol?
    private var windowVisibilityObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        appNapActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Keep GV MultiChat web channels connected for real-time desktop notifications"
        )
        viewModel?.notificationBridge.configure()
        registerWindowVisibilityObservers()
    }

    private func registerWindowVisibilityObservers() {
        guard windowVisibilityObservers.isEmpty else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.viewModel?.updateWindowVisibilityForMedia()
                }
            }
            windowVisibilityObservers.append(token)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        viewModel?.notificationBridge.refreshNotificationSettings()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            Self.restoreMainWindowIfPresent()
        }
        return true
    }

    static func restoreMainWindowIfPresent() {
        let candidates = NSApp.windows.filter { $0.canBecomeMain && !($0 is NSPanel) }
        for window in candidates {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        for token in windowVisibilityObservers {
            NotificationCenter.default.removeObserver(token)
        }
        windowVisibilityObservers.removeAll()
        if let appNapActivity {
            ProcessInfo.processInfo.endActivity(appNapActivity)
            self.appNapActivity = nil
        }
        viewModel?.stopBackgroundTasks()
        viewModel?.notificationBridge.flushDedupStore()
        viewModel?.webViewPool.teardownAll()
    }
}

@main
struct GVMultiChatApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var viewModel = AppViewModel(
        userDefaults: {
            if let suite = ProcessInfo.processInfo.environment["GVMULTICHAT_DEFAULTS_SUITE"],
               !suite.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return UserDefaults(suiteName: suite) ?? .standard
            }
            return .standard
        }()
    )

    var body: some Scene {
        WindowGroup("GV MultiChat") {
            MainWindowView(viewModel: viewModel)
                .frame(minWidth: 920, minHeight: 620)
                .onAppear {
                    appDelegate.viewModel = viewModel
                    viewModel.notificationBridge.configure()
                    viewModel.runVerificationProbeIfRequested()
                }
        }
        .defaultSize(width: 1240, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Account...") {
                    viewModel.isAddingAccount = true
                }
                .keyboardShortcut("n", modifiers: .command)
            }

            CommandGroup(replacing: .sidebar) {
                Button(viewModel.sidebarMode.isCompact ? "Expand Channels Sidebar" : "Compact Channels Sidebar") {
                    viewModel.toggleSidebar()
                }
                .keyboardShortcut("\\", modifiers: .command)
            }

            CommandMenu("Channels") {
                Button("Reload Active Channel") {
                    viewModel.reloadSelectedAccount(bypassCache: false)
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel.selectedAccount == nil)

                Button("Hard Reload Active Channel") {
                    viewModel.reloadSelectedAccount(bypassCache: true)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(viewModel.selectedAccount == nil)

                Divider()

                Button("Back") {
                    viewModel.goBackSelectedAccount()
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!viewModel.selectedNavigationState.canGoBack)

                Button("Forward") {
                    viewModel.goForwardSelectedAccount()
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!viewModel.selectedNavigationState.canGoForward)

                Button(viewModel.selectedAccount?.isMuted == true ? "Unmute Active Channel" : "Mute Active Channel") {
                    if let id = viewModel.selectedAccountID {
                        viewModel.toggleMute(accountID: id)
                    }
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(viewModel.selectedAccount == nil)

                Toggle(
                    "Auto-Pause Inactive Media",
                    isOn: Binding(
                        get: { viewModel.autoPauseInactiveMedia },
                        set: { viewModel.setAutoPauseInactiveMedia($0) }
                    )
                )
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Toggle(
                    "Facebook Feed & Story Notifications",
                    isOn: Binding(
                        get: { viewModel.allowFacebookNonMessageNotifications },
                        set: { viewModel.setAllowFacebookNonMessageNotifications($0) }
                    )
                )

                Button(
                    viewModel.selectedAccount?.allowBackgroundAudio == true
                        ? "Pause Active Channel Media When Inactive"
                        : "Allow Background Audio for Active Channel"
                ) {
                    if let id = viewModel.selectedAccountID {
                        viewModel.toggleAllowBackgroundAudio(accountID: id)
                    }
                }
                .disabled(viewModel.selectedAccount == nil)

                if let selected = viewModel.selectedAccount, selected.template.supportsYouTubeAdBlock {
                    Button(
                        selected.adBlockEnabled
                            ? "Disable YouTube Ad-Block for Active Channel"
                            : "Enable YouTube Ad-Block for Active Channel"
                    ) {
                        viewModel.toggleYouTubeAdBlock(accountID: selected.id)
                    }
                }

                Divider()

                Button("Sleep All Idle Tabs") {
                    Task {
                        _ = await viewModel.sleepAllIdleTabs()
                    }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(viewModel.accounts.isEmpty)

                if let selectedID = viewModel.selectedAccountID {
                    if viewModel.isSleeping(accountID: selectedID) {
                        Button("Wake Active Tab") {
                            viewModel.wakeAccount(id: selectedID, select: true)
                        }
                    } else {
                        Button("Sleep Active Tab (Free RAM)") {
                            viewModel.sleepAccount(id: selectedID, manual: true)
                        }
                    }
                }

                Toggle(
                    "Idle Auto-Sleep",
                    isOn: Binding(
                        get: { viewModel.idleAutoSleepEnabled },
                        set: { viewModel.setIdleAutoSleepEnabled($0) }
                    )
                )

                Menu("Idle Sleep Timeout (\(viewModel.idleSleepTimeout.shortLabel))") {
                    ForEach(IdleSleepTimeout.allCases) { option in
                        Button {
                            viewModel.setIdleSleepTimeout(option)
                        } label: {
                            if viewModel.idleSleepTimeout == option {
                                Label(option.displayLabel, systemImage: "checkmark")
                            } else {
                                Text(option.displayLabel)
                            }
                        }
                    }
                }
                .disabled(!viewModel.idleAutoSleepEnabled)

                Button(
                    viewModel.selectedAccount?.keepAliveInBackground == true
                        ? "Allow Idle Auto-Sleep for Active Channel"
                        : "Keep Active Channel Alive (Prevent Auto-Sleep)"
                ) {
                    if let id = viewModel.selectedAccountID {
                        viewModel.toggleKeepAliveInBackground(accountID: id)
                    }
                }
                .disabled(viewModel.selectedAccount == nil)

                Divider()
                Toggle(
                    "Web Inspector (Safari Develop)",
                    isOn: Binding(
                        get: { viewModel.webInspectorEnabled },
                        set: { viewModel.setWebInspectorEnabled($0) }
                    )
                )
                Button("Send Test Notification") {
                    viewModel.sendTestNotification()
                }

                Divider()

                ForEach(1...9, id: \.self) { index in
                    Button("Switch to Channel \(index)") {
                        viewModel.selectAccount(atOneBasedIndex: index)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index)")), modifiers: .command)
                    .disabled(index > viewModel.accounts.count)
                }
            }
        }
    }
}
