import GVMultiChatCore
import SwiftUI

struct SidebarView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        Group {
            if viewModel.sidebarMode.isCompact {
                compactRail
                    .transition(.opacity)
            } else {
                expandedSidebar
                    .transition(.opacity)
            }
        }
        .frame(width: viewModel.sidebarMode.width)
        .clipped()
    }

    private var expandedSidebar: some View {
        VStack(spacing: 0) {
            List(selection: $viewModel.selectedAccountID) {
                Section("Channels") {
                    ForEach(Array(viewModel.accounts.enumerated()), id: \.element.id) { index, account in
                        let sleeping = viewModel.isSleeping(accountID: account.id)
                        AccountRowView(
                            account: account,
                            shortcutIndex: index < 9 ? index + 1 : nil,
                            unreadCount: viewModel.unreadCount(for: account.id),
                            isSelected: viewModel.selectedAccountID == account.id,
                            isSleeping: sleeping
                        )
                        .tag(account.id)
                        .help(
                            SidebarLayoutHelper.tooltip(
                                for: account,
                                oneBasedShortcutIndex: index < 9 ? index + 1 : nil,
                                unreadCount: viewModel.unreadCount(for: account.id),
                                isSleeping: sleeping
                            )
                        )
                        .contextMenu {
                            accountContextMenu(for: account, at: index)
                        }
                    }
                    .onMove { source, destination in
                        viewModel.moveAccounts(from: source, to: destination)
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            HStack(spacing: 8) {
                Button {
                    viewModel.isAddingAccount = true
                } label: {
                    Label("Add Account", systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .help("Add chat or sales account (Cmd+N)")

                if viewModel.totalUnreadCount > 0 {
                    Text(UnreadTitleParser.formatBadgeText(viewModel.totalUnreadCount))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.red))
                        .help("Total unread messages: \(viewModel.totalUnreadCount)")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    private var compactRail: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 6) {
                    ForEach(Array(viewModel.accounts.enumerated()), id: \.element.id) { index, account in
                        CompactAccountItemView(
                            account: account,
                            shortcutIndex: index < 9 ? index + 1 : nil,
                            unreadCount: viewModel.unreadCount(for: account.id),
                            isSelected: viewModel.selectedAccountID == account.id,
                            isSleeping: viewModel.isSleeping(accountID: account.id),
                            onSelect: {
                                viewModel.selectAccount(id: account.id)
                            }
                        )
                        .contextMenu {
                            accountContextMenu(for: account, at: index)
                        }
                    }
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
            }

            Divider()

            VStack(spacing: 6) {
                if viewModel.totalUnreadCount > 0 {
                    Text(UnreadTitleParser.formatBadgeText(viewModel.totalUnreadCount))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.red))
                        .help("Total unread messages: \(viewModel.totalUnreadCount)")
                }

                Button {
                    viewModel.isAddingAccount = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 32)
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Add Account (Cmd+N)")
                .accessibilityLabel("Add Account")
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
        .background(.bar)
    }

    @ViewBuilder
    private func accountContextMenu(for account: ChatAccount, at index: Int) -> some View {
        let sleeping = viewModel.isSleeping(accountID: account.id)
        if sleeping {
            Button("Wake Tab") {
                viewModel.wakeAccount(id: account.id, select: true)
            }
        } else {
            Button("Sleep Tab (Free RAM)") {
                viewModel.sleepAccount(id: account.id, manual: true)
            }
        }
        Button("Reload") {
            viewModel.selectAccount(id: account.id)
            viewModel.reloadSelectedAccount()
        }
        Divider()
        Button(account.isMuted ? "Unmute Notifications" : "Mute Notifications") {
            viewModel.toggleMute(accountID: account.id)
        }
        Button(account.allowBackgroundAudio ? "Pause Media When Inactive" : "Allow Background Audio") {
            viewModel.toggleAllowBackgroundAudio(accountID: account.id)
        }
        if account.template.supportsYouTubeAdBlock {
            Button(account.adBlockEnabled ? "Disable YouTube Ad-Block" : "Enable YouTube Ad-Block") {
                viewModel.toggleYouTubeAdBlock(accountID: account.id)
            }
        }
        Button(account.keepAliveInBackground ? "Allow Auto-Sleep When Idle" : "Keep Alive (Prevent Auto-Sleep)") {
            viewModel.toggleKeepAliveInBackground(accountID: account.id)
        }
        Button("Send Test Notification") {
            viewModel.sendTestNotification(for: account)
        }
        Button("Edit Account...") {
            viewModel.editingAccount = account
        }
        Divider()
        Button("Move Up") {
            viewModel.moveAccount(id: account.id, offset: -1)
        }
        .disabled(index == 0)
        Button("Move Down") {
            viewModel.moveAccount(id: account.id, offset: 1)
        }
        .disabled(index == viewModel.accounts.count - 1)
        Divider()
        Button("Remove Account", role: .destructive) {
            viewModel.accountPendingDeletion = account
        }
    }
}

private struct AccountRowView: View {
    let account: ChatAccount
    let shortcutIndex: Int?
    let unreadCount: Int
    let isSelected: Bool
    let isSleeping: Bool

    var body: some View {
        HStack(spacing: 10) {
            ChannelLogoView(
                template: account.template,
                url: account.url,
                colorHex: account.colorHex,
                size: 28
            )
            .opacity(isSleeping && !isSelected ? 0.68 : 1.0)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(account.name)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSleeping && !isSelected ? .secondary : .primary)
                        .lineLimit(1)

                    if isSleeping {
                        Image(systemName: "moon.zzz.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .help("Tab is sleeping to save RAM — click to wake")
                    }

                    if account.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }

                    if BackgroundMediaPolicy.allowsBackgroundAudio(for: account) {
                        Image(systemName: "waveform")
                            .font(.system(size: 10))
                            .foregroundStyle(.tint)
                            .help("Background audio allowed when switching tabs")
                    }
                }

                Text(account.template.displayName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if unreadCount > 0 {
                Text(UnreadTitleParser.formatBadgeText(unreadCount))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(account.isMuted ? Color.secondary : Color.red))
            } else if let shortcutIndex {
                Text("⌘\(shortcutIndex)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct CompactAccountItemView: View {
    let account: ChatAccount
    let shortcutIndex: Int?
    let unreadCount: Int
    let isSelected: Bool
    let isSleeping: Bool
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            ZStack(alignment: .leading) {
                if isSelected {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 3, height: 22)
                        .padding(.leading, 2)
                }

                ZStack(alignment: .topTrailing) {
                    ChannelLogoView(
                        template: account.template,
                        url: account.url,
                        colorHex: account.colorHex,
                        size: 34
                    )
                    .opacity(isSleeping && !isSelected ? 0.68 : 1.0)
                    .padding(5)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(backgroundFill)
                    )
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1.5)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if isSleeping {
                            Image(systemName: "moon.zzz.fill")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(2.5)
                                .background(Circle().fill(Color.secondary.opacity(0.92)))
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1)
                                )
                                .offset(x: 3, y: 2)
                        }
                    }

                    if unreadCount > 0 {
                        Text(UnreadTitleParser.formatBadgeText(unreadCount))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule()
                                    .fill(account.isMuted ? Color.secondary : Color.red)
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.2)
                            )
                            .offset(x: 4, y: -2)
                    } else if account.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(3)
                            .background(Circle().fill(Color.secondary))
                            .overlay(
                                Circle()
                                    .strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1)
                            )
                            .offset(x: 4, y: -2)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(width: SidebarMode.compactWidth, height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(
            SidebarLayoutHelper.tooltip(
                for: account,
                oneBasedShortcutIndex: shortcutIndex,
                unreadCount: unreadCount,
                isSleeping: isSleeping
            )
        )
        .accessibilityLabel(
            SidebarLayoutHelper.tooltip(
                for: account,
                oneBasedShortcutIndex: shortcutIndex,
                unreadCount: unreadCount,
                isSleeping: isSleeping
            )
        )
    }

    private var backgroundFill: Color {
        if isSelected {
            return Color.accentColor.opacity(0.16)
        }
        if isHovered {
            return Color.primary.opacity(0.08)
        }
        return Color.clear
    }
}
