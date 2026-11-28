import SwiftUI

struct SupportSettingsButton: View {
    @State private var showSettings = false

    var body: some View {
        Button("support.tab", systemImage: "gearshape") { showSettings = true }
            .labelStyle(.iconOnly)
            .accessibilityIdentifier("support-settings")
        .sheet(isPresented: $showSettings) { SupportSettingsView(showsDone: true) }
    }
}

struct SupportSettingsView: View {
    @EnvironmentObject private var languageStore: AppLanguageStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var showMailUnavailable = false
    @State private var copied = false
    private static let email = "1694463808@qq.com"
    var showsDone = false

    var body: some View {
        NavigationStack {
            List {
                Section("settings.language.section") {
                    Picker("settings.language.label", selection: $languageStore.selection) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(language.displayTitle).tag(language)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("settings-language-picker")
                }
                Section {
                    Button {
                        sendFeedback()
                    } label: {
                        Label("support.feedback", systemImage: "envelope")
                    }
                    LabeledContent("support.email", value: Self.email)
                        .textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = Self.email
                        copied = true
                    } label: {
                        Label("support.copy", systemImage: "doc.on.doc")
                    }
                } footer: {
                    Text("support.footer")
                }
            }
            .navigationTitle("support.title")
            .toolbar {
                if showsDone {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }.accessibilityIdentifier("support-settings-done")
                    }
                }
            }
            .alert("support.noMail", isPresented: $showMailUnavailable) {
                Button("support.copy") {
                    UIPasteboard.general.string = Self.email
                }
                Button("support.ok", role: .cancel) {}
            } message: {
                Text(verbatim: Self.email)
            }
            .alert("support.copied", isPresented: $copied) {
                Button("support.ok", role: .cancel) {}
            }
        }
    }

    private func sendFeedback() {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = Self.email
        components.queryItems = [URLQueryItem(name: "subject", value: AppLanguageStore.localized("support.subject"))]
        guard let url = components.url else { showMailUnavailable = true; return }
        openURL(url) { accepted in
            if !accepted { showMailUnavailable = true }
        }
    }
}
