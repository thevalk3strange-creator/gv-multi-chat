import GVMultiChatCore
import SwiftUI

struct SidebarView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $viewModel.selectedAccountID) {
                Section("Channels") {
                    ForEach(viewModel.accounts) { account in
                        let index = viewModel.accounts.firstIndex(where: { $0.id == account.id }) ?? 0
                        AccountRowView(
                            account: account,
                            shortcutIndex: index < 9 ? index + 1 : nil,
                            unreadCount: viewModel.unreadCount(for: account.id),
                            isSelected: viewModel.selectedAccountID == account.id
                        )
                        .tag(account.id)
                        .contextMenu {
                            Button("Reload") {
                                viewModel.selectAccount(id: account.id)
                                viewModel.reloadSelectedAccount()
                            }
                            Button(account.isMuted ? "Unmute Notifications" : "Mute Notifications") {
                                viewModel.toggleMute(accountID: account.id)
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
                    Text("\(viewModel.totalUnreadCount)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.red))
                        .help("Total unread messages")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.bar)
        }
        .navigationSplitViewColumnWidth(min: 205, ideal: 235, max: 300)
    }
}

private struct AccountRowView: View {
    let account: ChatAccount
    let shortcutIndex: Int?
    let unreadCount: Int
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(hex: account.colorHex).gradient)
                    .frame(width: 28, height: 28)

                Text(account.template.shortBadgeText)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(account.name)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .lineLimit(1)

                    if account.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }

                Text(account.template.displayName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if unreadCount > 0 {
                Text(unreadCount > 99 ? "99+" : "\(unreadCount)")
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
