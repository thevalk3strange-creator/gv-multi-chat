import GVMultiChatCore
import SwiftUI

struct MainWindowView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        NavigationSplitView(columnVisibility: $viewModel.columnVisibility) {
            SidebarView(viewModel: viewModel)
        } detail: {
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
                                if let errorMessage = viewModel.selectedNavigationState.lastError,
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

                if let banner = viewModel.statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "arrow.down.circle.fill")
                            .foregroundStyle(banner.isError ? .red : .accentColor)
                        Text(banner.message)
                            .font(.caption)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 4)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .navigationTitle(viewModel.selectedAccount?.name ?? "GV MultiChat")
            .navigationSubtitle(subtitleText)
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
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
                    if let account = viewModel.selectedAccount {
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
        }
        .sheet(isPresented: $viewModel.isAddingAccount) {
            AccountEditorSheet(mode: .add) { name, template, urlString, colorHex, isMuted in
                viewModel.addAccount(
                    name: name,
                    template: template,
                    urlString: urlString,
                    colorHex: colorHex,
                    isMuted: isMuted
                )
            }
        }
        .sheet(item: $viewModel.editingAccount) { account in
            AccountEditorSheet(mode: .edit(account)) { name, template, urlString, colorHex, isMuted in
                viewModel.updateAccount(
                    id: account.id,
                    name: name,
                    template: template,
                    urlString: urlString,
                    colorHex: colorHex,
                    isMuted: isMuted
                )
            }
        }
        .sheet(
            item: Binding(
                get: { viewModel.activePopup },
                set: { newValue in
                    if newValue == nil {
                        viewModel.dismissPopup()
                    }
                }
            )
        ) { popup in
            PopupWebSheet(session: popup) {
                viewModel.dismissPopup()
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

    private var subtitleText: String {
        guard let account = viewModel.selectedAccount else { return "" }
        let host = viewModel.selectedNavigationState.currentURL?.host
            ?? account.url?.host
            ?? account.template.displayName
        return "\(account.template.displayName) · \(host)"
    }
}
