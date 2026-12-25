import GVMultiChatCore
import SwiftUI

struct AccountEditorSheet: View {
    enum Mode {
        case add
        case edit(ChatAccount)

        var title: String {
            switch self {
            case .add: return "Add Chat Account"
            case .edit: return "Edit Account"
            }
        }

        var actionLabel: String {
            switch self {
            case .add: return "Add Account"
            case .edit: return "Save Changes"
            }
        }
    }

    let mode: Mode
    let onSave: (
        _ name: String,
        _ template: ChannelTemplate,
        _ urlString: String,
        _ colorHex: String,
        _ isMuted: Bool,
        _ allowBackgroundAudio: Bool,
        _ adBlockEnabled: Bool,
        _ keepAliveInBackground: Bool
    ) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var template: ChannelTemplate
    @State private var name: String
    @State private var urlString: String
    @State private var colorHex: String
    @State private var isMuted: Bool
    @State private var allowBackgroundAudio: Bool
    @State private var adBlockEnabled: Bool
    @State private var keepAliveInBackground: Bool
    @State private var didCustomizeBackgroundAudio: Bool = false
    @State private var didCustomizeAdBlock: Bool = false
    @State private var searchQuery: String = ""
    @State private var validationError: String?

    init(
        mode: Mode,
        onSave: @escaping (
            _ name: String,
            _ template: ChannelTemplate,
            _ urlString: String,
            _ colorHex: String,
            _ isMuted: Bool,
            _ allowBackgroundAudio: Bool,
            _ adBlockEnabled: Bool,
            _ keepAliveInBackground: Bool
        ) -> Void
    ) {
        self.mode = mode
        self.onSave = onSave

        switch mode {
        case .add:
            let envTemplateRaw = ProcessInfo.processInfo.environment["GVMULTICHAT_ADD_SHEET_TEMPLATE"] ?? ""
            let initial = ChannelTemplate(rawValue: envTemplateRaw) ?? ChannelTemplate.zalo
            _template = State(initialValue: initial)
            _name = State(initialValue: initial.displayName)
            _urlString = State(initialValue: initial.defaultURL.absoluteString)
            _colorHex = State(initialValue: initial.defaultColorHex)
            _isMuted = State(initialValue: false)
            _allowBackgroundAudio = State(initialValue: initial.defaultAllowBackgroundAudio)
            _adBlockEnabled = State(initialValue: initial.supportsYouTubeAdBlock)
            _keepAliveInBackground = State(initialValue: initial.defaultKeepAliveInBackground)
            _searchQuery = State(initialValue: envTemplateRaw == "youtubeMusic" ? "YouTube" : "")
        case .edit(let account):
            _template = State(initialValue: account.template)
            _name = State(initialValue: account.name)
            _urlString = State(initialValue: account.urlString)
            _colorHex = State(initialValue: account.colorHex)
            _isMuted = State(initialValue: account.isMuted)
            _allowBackgroundAudio = State(initialValue: account.allowBackgroundAudio)
            _adBlockEnabled = State(initialValue: account.adBlockEnabled)
            _keepAliveInBackground = State(initialValue: account.keepAliveInBackground)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ChannelLogoView(
                    template: template,
                    url: AccountURLValidator.normalizedURL(from: urlString),
                    colorHex: colorHex,
                    size: 32,
                    debounceFaviconFetch: true
                )
                Text(mode.title)
                    .font(.title3.weight(.semibold))
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Channel")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    TextField("Search channels...", text: $searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 210)
                }

                ScrollView {
                    if ChannelCategory.allCases.allSatisfy({ filteredTemplates(in: $0).isEmpty }) {
                        ContentUnavailableView(
                            "No Matching Channels",
                            systemImage: "magnifyingglass",
                            description: Text("Try a different name or select Custom Website.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 200)
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(ChannelCategory.allCases) { category in
                                let items = filteredTemplates(in: category)
                                if !items.isEmpty {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(category.displayName)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)

                                        LazyVGrid(
                                            columns: [
                                                GridItem(.adaptive(minimum: 126), spacing: 8)
                                            ],
                                            spacing: 8
                                        ) {
                                            ForEach(items) { item in
                                                Button {
                                                    selectTemplate(item)
                                                } label: {
                                                    HStack(spacing: 8) {
                                                        ChannelLogoView(
                                                            template: item,
                                                            url: item.defaultURL,
                                                            colorHex: item.defaultColorHex,
                                                            size: 22
                                                        )
                                                        Text(item.displayName)
                                                            .font(.system(size: 12, weight: template == item ? .semibold : .regular))
                                                            .lineLimit(1)
                                                        Spacer(minLength: 0)
                                                    }
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 6)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                            .fill(template == item ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.08))
                                                    )
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                            .strokeBorder(template == item ? Color.accentColor : Color.clear, lineWidth: 1.5)
                                                    )
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(8)
                    }
                }
                .frame(height: 220)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            Form {
                TextField("Account Name", text: $name)

                TextField("URL", text: $urlString)
                    .onChange(of: urlString) { _, _ in
                        validationError = nil
                    }

                if template == .custom {
                    LabeledContent("Fallback Badge Color") {
                        HStack(spacing: 8) {
                            ForEach(AccountColorPalette.presets, id: \.hex) { preset in
                                Button {
                                    colorHex = preset.hex
                                } label: {
                                    Circle()
                                        .fill(Color(hex: preset.hex))
                                        .frame(width: 20, height: 20)
                                        .overlay {
                                            if colorHex.caseInsensitiveCompare(preset.hex) == .orderedSame {
                                                Circle()
                                                    .strokeBorder(.white, lineWidth: 2)
                                                    .padding(1)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                                .help(preset.name)
                            }
                        }
                    }
                }

                Toggle("Mute desktop notifications", isOn: $isMuted)

                Toggle("Allow background audio when switching tabs", isOn: Binding(
                    get: { allowBackgroundAudio },
                    set: {
                        allowBackgroundAudio = $0
                        didCustomizeBackgroundAudio = true
                    }
                ))
                    .help("Keep music or audio playing when leaving this tab (enabled by default for YouTube Music & SoundCloud), even when Auto-Pause Inactive Media is enabled.")

                if template.supportsYouTubeAdBlock {
                    Toggle("Block & auto-skip YouTube ads", isOn: Binding(
                        get: { adBlockEnabled },
                        set: {
                            adBlockEnabled = $0
                            didCustomizeAdBlock = true
                        }
                    ))
                        .help("Filter YouTube/YouTube Music ad requests with WebKit Content Rules, hide promoted banners, and auto-skip video ads.")
                }

                Toggle("Keep alive in background (prevent auto-sleep)", isOn: $keepAliveInBackground)
                    .help("Preload on launch and prevent idle auto-sleep for real-time notifications. Turn off for social/media tabs to save RAM. Muted accounts always lazy-load and can auto-sleep.")

                if isMuted && keepAliveInBackground {
                    Text("Muted accounts skip startup preload and can auto-sleep while idle to save RAM.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            if let validationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Text("Each account uses an isolated cookie & login session.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(mode.actionLabel) {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private func filteredTemplates(in category: ChannelCategory) -> [ChannelTemplate] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let templates = ChannelTemplate.templates(in: category)
        guard !query.isEmpty else { return templates }
        return templates.filter {
            $0.displayName.lowercased().contains(query)
                || $0.defaultURL.absoluteString.lowercased().contains(query)
        }
    }

    private func selectTemplate(_ newValue: ChannelTemplate) {
        let oldValue = template
        template = newValue
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty || trimmedName == oldValue.displayName {
            name = newValue == .custom ? "" : newValue.displayName
        }
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedURL.isEmpty || trimmedURL == "https://" || trimmedURL == oldValue.defaultURL.absoluteString {
            urlString = newValue == .custom ? "https://" : newValue.defaultURL.absoluteString
        }
        if colorHex.caseInsensitiveCompare(oldValue.defaultColorHex) == .orderedSame {
            colorHex = newValue.defaultColorHex
        }
        if !didCustomizeBackgroundAudio {
            if case .add = mode {
                allowBackgroundAudio = newValue.defaultAllowBackgroundAudio
            } else if !oldValue.defaultAllowBackgroundAudio && newValue.defaultAllowBackgroundAudio {
                allowBackgroundAudio = true
            }
        }
        if !didCustomizeAdBlock {
            if case .add = mode {
                adBlockEnabled = newValue.supportsYouTubeAdBlock
            } else if !oldValue.supportsYouTubeAdBlock && newValue.supportsYouTubeAdBlock {
                adBlockEnabled = true
            }
        }
        if keepAliveInBackground == oldValue.defaultKeepAliveInBackground {
            keepAliveInBackground = !isMuted && newValue.defaultKeepAliveInBackground
        }
    }

    private func submit() {
        guard let validURL = AccountURLValidator.normalizedURL(from: urlString) else {
            validationError = "Please enter a valid http:// or https:// URL."
            return
        }
        let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(
            resolvedName.isEmpty ? template.displayName : resolvedName,
            template,
            validURL.absoluteString,
            colorHex,
            isMuted,
            allowBackgroundAudio,
            template.supportsYouTubeAdBlock ? adBlockEnabled : false,
            keepAliveInBackground
        )
        dismiss()
    }
}
