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
    let onSave: (_ name: String, _ template: ChannelTemplate, _ urlString: String, _ colorHex: String, _ isMuted: Bool) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var template: ChannelTemplate
    @State private var name: String
    @State private var urlString: String
    @State private var colorHex: String
    @State private var isMuted: Bool
    @State private var validationError: String?

    init(
        mode: Mode,
        onSave: @escaping (_ name: String, _ template: ChannelTemplate, _ urlString: String, _ colorHex: String, _ isMuted: Bool) -> Void
    ) {
        self.mode = mode
        self.onSave = onSave

        switch mode {
        case .add:
            let initial = ChannelTemplate.zalo
            _template = State(initialValue: initial)
            _name = State(initialValue: initial.displayName)
            _urlString = State(initialValue: initial.defaultURL.absoluteString)
            _colorHex = State(initialValue: initial.defaultColorHex)
            _isMuted = State(initialValue: false)
        case .edit(let account):
            _template = State(initialValue: account.template)
            _name = State(initialValue: account.name)
            _urlString = State(initialValue: account.urlString)
            _colorHex = State(initialValue: account.colorHex)
            _isMuted = State(initialValue: account.isMuted)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(mode.title)
                .font(.title3.weight(.semibold))

            Form {
                Picker("Channel", selection: $template) {
                    ForEach(ChannelTemplate.allCases) { item in
                        Label(item.displayName, systemImage: item.symbolName)
                            .tag(item)
                    }
                }
                .onChange(of: template) { oldValue, newValue in
                    if case .add = mode {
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
                    }
                }

                TextField("Account Name", text: $name)

                TextField("URL", text: $urlString)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: urlString) { _, _ in
                        validationError = nil
                    }

                LabeledContent("Badge Color") {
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

                Toggle("Mute desktop notifications", isOn: $isMuted)
            }
            .formStyle(.grouped)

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
        .frame(width: 470)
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
            isMuted
        )
        dismiss()
    }
}
