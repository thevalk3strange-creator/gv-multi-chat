import GVMultiChatCore
import SwiftUI

struct MainWindowView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(viewModel: viewModel)

            Divider()

            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.sidebarMode)
        .navigationTitle(viewModel.selectedAccount?.name ?? "GV MultiChat")
        .navigationSubtitle(subtitleText)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    viewModel.toggleSidebar()
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .help(viewModel.sidebarMode.isCompact ? "Expand Channels Sidebar (Cmd+\\)" : "Compact Channels Sidebar (Cmd+\\)")
                .accessibilityLabel(viewModel.sidebarMode.isCompact ? "Expand Channels Sidebar" : "Compact Channels Sidebar")

                Button {
                    viewModel.goBackSelectedAccount()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(!viewModel.selectedNavigationState.canGoBack)
                .help("Back (Cmd+[)")

                Button {
                    viewModel.goForwardSelectedAccount()
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(!viewModel.selectedNavigationState.canGoForward)
                .help("Forward (Cmd+])")

                Button {
                    viewModel.reloadSelectedAccount()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(viewModel.selectedAccount == nil)
                .help("Reload Active Channel (Cmd+R)")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if let issue = viewModel.notificationSettingsIssue {
                    Button {
                        viewModel.openSystemNotificationSettings()
                    } label: {
                        Label(issue.toolbarTitle, systemImage: "bell.badge.slash")
                            .foregroundStyle(.orange)
                    }
                    .help("\(issue.statusMessage) Click to open macOS Notification Settings.")
                }

                Button {
                    Task {
                        _ = await viewModel.sleepAllIdleTabs()
                    }
                } label: {
                    Image(systemName: "zzz")
                        .foregroundStyle(viewModel.sleepingTabCount > 0 ? Color.accentColor : Color.secondary)
                }
                .disabled(viewModel.accounts.isEmpty)
                .help("Sleep All Idle Tabs (Cmd+Shift+Z) · Awake: \(viewModel.activeLoadedTabCount), Sleeping: \(viewModel.sleepingTabCount)")
                .accessibilityLabel("Sleep All Idle Tabs")

                Menu {
                    Text("Awake: \(viewModel.activeLoadedTabCount) · Sleeping: \(viewModel.sleepingTabCount)")

                    Divider()

                    Button {
                        Task {
                            _ = await viewModel.sleepAllIdleTabs()
                        }
                    } label: {
                        Label("Sleep All Idle Tabs", systemImage: "moon.zzz.fill")
                    }
                    .disabled(viewModel.accounts.isEmpty)

                    if let account = viewModel.selectedAccount {
                        if viewModel.isSleeping(accountID: account.id) {
                            Button {
                                viewModel.wakeAccount(id: account.id, select: true)
                            } label: {
                                Label("Wake \(account.name)", systemImage: "bolt.fill")
                            }
                        } else {
                            Button {
                                viewModel.sleepAccount(id: account.id, manual: true)
                            } label: {
                                Label("Sleep \(account.name) (Free RAM)", systemImage: "moon.zzz")
                            }
                        }
                    }

                    Divider()

                    Toggle(
                        "Idle Auto-Sleep",
                        isOn: Binding(
                            get: { viewModel.idleAutoSleepEnabled },
                            set: { viewModel.setIdleAutoSleepEnabled($0) }
                        )
                    )

                    Menu("Sleep After (\(viewModel.idleSleepTimeout.shortLabel))") {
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
                } label: {
                    Image(systemName: viewModel.idleAutoSleepEnabled ? "moon.zzz.fill" : "moon.zzz")
                        .foregroundStyle(viewModel.idleAutoSleepEnabled ? Color.accentColor : Color.secondary)
                }
                .menuIndicator(.hidden)
                .help(
                    viewModel.idleAutoSleepEnabled
                        ? "RAM Saver · Idle Auto-Sleep: ON (\(viewModel.idleSleepTimeout.shortLabel)) — \(viewModel.sleepingTabCount) sleeping"
                        : "RAM Saver · Idle Auto-Sleep: OFF — Click to sleep idle tabs or configure"
                )
                .accessibilityLabel("Tab Sleep and RAM Saver")

                Button {
                    viewModel.toggleAutoPauseInactiveMedia()
                } label: {
                    Image(systemName: viewModel.autoPauseInactiveMedia ? "pause.circle.fill" : "play.circle")
                        .foregroundStyle(viewModel.autoPauseInactiveMedia ? Color.accentColor : Color.secondary)
                }
                .help(
                    viewModel.autoPauseInactiveMedia
                        ? "Auto-Pause Inactive Media: ON (Cmd+Shift+P) — Click to allow background playback"
                        : "Auto-Pause Inactive Media: OFF (Cmd+Shift+P) — Click to auto-pause audio/video when switching tabs"
                )
                .accessibilityLabel(
                    viewModel.autoPauseInactiveMedia
                        ? "Auto-Pause Inactive Media On"
                        : "Auto-Pause Inactive Media Off"
                )

                if let account = viewModel.selectedAccount {
                    if account.template.supportsYouTubeAdBlock {
                        Button {
                            viewModel.toggleYouTubeAdBlock(accountID: account.id)
                        } label: {
                            Image(systemName: account.adBlockEnabled ? "shield.fill" : "shield.slash")
                                .foregroundStyle(account.adBlockEnabled ? Color.accentColor : Color.secondary)
                        }
                        .help(
                            account.adBlockEnabled
                                ? "YouTube Ad-Block: ON — Click to disable for \(account.name)"
                                : "YouTube Ad-Block: OFF — Click to enable for \(account.name)"
                        )
                        .accessibilityLabel(
                            account.adBlockEnabled
                                ? "YouTube Ad-Block On"
                                : "YouTube Ad-Block Off"
                        )
                    }

                    Button {
                        viewModel.toggleMute(accountID: account.id)
                    } label: {
                        Image(systemName: account.isMuted ? "bell.slash.fill" : "bell.fill")
                    }
                    .help(account.isMuted ? "Unmute Notifications" : "Mute Notifications")

                    Button {
                        viewModel.editingAccount = account
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .help("Edit Account")

                    Button {
                        viewModel.openSelectedAccountInBrowser()
                    } label: {
                        Image(systemName: "safari")
                    }
                    .help("Open Current Page in Default Browser")
                }

                Button {
                    viewModel.isAddingAccount = true
                } label: {
                    Image(systemName: "plus")
                }
                .help("Add Account (Cmd+N)")
            }
        }
        .sheet(isPresented: $viewModel.isAddingAccount) {
            AccountEditorSheet(mode: .add) { name, template, urlString, colorHex, isMuted, allowBackgroundAudio, adBlockEnabled, keepAliveInBackground in
                viewModel.addAccount(
                    name: name,
                    template: template,
                    urlString: urlString,
                    colorHex: colorHex,
                    isMuted: isMuted,
                    allowBackgroundAudio: allowBackgroundAudio,
                    adBlockEnabled: adBlockEnabled,
                    keepAliveInBackground: keepAliveInBackground
                )
            }
        }
        .sheet(item: $viewModel.editingAccount) { account in
            AccountEditorSheet(mode: .edit(account)) { name, template, urlString, colorHex, isMuted, allowBackgroundAudio, adBlockEnabled, keepAliveInBackground in
                viewModel.updateAccount(
                    id: account.id,
                    name: name,
                    template: template,
                    urlString: urlString,
                    colorHex: colorHex,
                    isMuted: isMuted,
                    allowBackgroundAudio: allowBackgroundAudio,
                    adBlockEnabled: adBlockEnabled,
                    keepAliveInBackground: keepAliveInBackground
                )
            }
        }
        .sheet(
            isPresented: Binding(
                get: { !viewModel.popupStack.isEmpty },
                set: { isPresented in
                    if !isPresented {
                        viewModel.dismissPopup()
                    }
                }
            )
        ) {
            if let popup = viewModel.activePopup {
                PopupWebSheet(session: popup) {
                    viewModel.dismissPopup(id: popup.id)
                }
            }
        }
        .confirmationDialog(
            "Remove Account?",
            isPresented: Binding(
                get: { viewModel.accountPendingDeletion != nil },
                set: { if !$0 { viewModel.accountPendingDeletion = nil } }
            ),
            presenting: viewModel.accountPendingDeletion
        ) { account in
            Button("Remove & Clear Session Data", role: .destructive) {
                viewModel.removeAccount(id: account.id, clearSessionData: true)
                viewModel.accountPendingDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                viewModel.accountPendingDeletion = nil
            }
        } message: { account in
            Text("This removes \"\(account.name)\" from the sidebar and clears its isolated WebKit cookies and storage.")
        }
    }

    private var detailPane: some View {
        ZStack(alignment: .bottom) {
            if let account = viewModel.selectedAccount {
                VStack(spacing: 0) {
                    if viewModel.selectedNavigationState.isLoading {
                        ProgressView(value: max(0.05, viewModel.selectedNavigationState.estimatedProgress))
                            .progressViewStyle(.linear)
                            .frame(height: 2)
                    }

                    WebViewContainerView(account: account, viewModel: viewModel)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay {
                            if viewModel.isSelectedAccountManuallySlept {
                                SleepingTabPlaceholderView(
                                    account: account,
                                    lastURL: viewModel.lastKnownURLs[account.id]
                                ) {
                                    viewModel.wakeAccount(id: account.id, select: true)
                                }
                            } else if let errorMessage = viewModel.selectedNavigationState.lastError,
                                      !viewModel.selectedNavigationState.isLoading {
                                ContentUnavailableView {
                                    Label("Unable to Load \(account.name)", systemImage: "wifi.exclamationmark")
                                } description: {
                                    Text(errorMessage)
                                } actions: {
                                    Button("Retry") {
                                        viewModel.reloadSelectedAccount(bypassCache: true)
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                                .background(.background)
                            }
                        }
                }
            } else {
                ContentUnavailableView {
                    Label("No Chat Accounts", systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text("Add a Zalo, Zalo OA, Messenger, Lark, Pancake, or custom chat account to begin.")
                } actions: {
                    Button("Add Account") {
                        viewModel.isAddingAccount = true
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            VStack(spacing: 8) {
                if let fallback = viewModel.quickReplyFallbackBanner {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "shield.lefthalf.filled")
                            .foregroundStyle(.orange)
                            .font(.system(size: 16))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Quick Reply paused for \(fallback.accountName)")
                                .font(.caption.weight(.semibold))
                            Text(fallback.reasonMessage)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Text("“\(fallback.replyText)”")
                                .font(.caption)
                                .lineLimit(2)
                                .foregroundStyle(.primary)
                        }

                        Spacer(minLength: 8)

                        Button("Copy Reply") {
                            viewModel.copyQuickReplyFallback()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button {
                            viewModel.dismissQuickReplyFallback()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Dismiss")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(maxWidth: 580)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(.orange.opacity(0.35), lineWidth: 1)
                    )
                    .shadow(radius: 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if let banner = viewModel.statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "arrow.down.circle.fill")
                            .foregroundStyle(banner.isError ? .red : .accentColor)
                        Text(banner.message)
                            .font(.caption)
                            .lineLimit(2)

                        if let actionTitle = banner.actionTitle, let actionKind = banner.actionKind {
                            Button(actionTitle) {
                                viewModel.performBannerAction(actionKind)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 4)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.bottom, 16)
            .padding(.horizontal, 16)
        }
    }

    private var subtitleText: String {
        guard let account = viewModel.selectedAccount else { return "" }
        let host = viewModel.selectedNavigationState.currentURL?.host
            ?? account.url?.host
            ?? account.template.displayName
        return "\(account.template.displayName) · \(host)"
    }
}
