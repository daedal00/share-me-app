import SwiftUI
import ShareMeKit
import StoreKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ProStore.self) private var store
    @Environment(DeepReader.self) private var deepReader
    @State private var paywall: PaywallReason?
    @Environment(InstagramInbox.self) private var instagram
    @Environment(\.modelContext) private var context
    @State private var weekly = AppConfig.weeklyReminder
    @State private var weeklyFailed = false
    @State private var managing = false
    @State private var connecting = false
    @State private var bringing = false
    @State private var telling = false
    @Environment(SavesImport.self) private var saves

    var body: some View {
        NavigationStack {
            Form {
                if Features.isOn(.pro) || store.isPro { Section {
                    if store.isPro {
                        LabeledContent("\(AppInfo.name) Pro", value: "Active")
                        Button("Manage Subscription") { managing = true }.foregroundStyle(Color.ink)
                    } else {
                        Button { paywall = .settings } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(AppInfo.name) Pro").font(.headline).foregroundStyle(Color.ink)
                                    Text(Self.proSummary).font(.subheadline).foregroundStyle(Color.inkSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .accessibilityIdentifier("proRow")
                        Button("Restore Purchases") { Task { await store.restore() } }.foregroundStyle(Color.ink)
                    }
                } footer: {
                    if let remaining = deepReader.remaining, !store.isPro { Text("\(remaining) free Deep Reads left this month.") }
                } }

                if instagram.isAvailable {
                    Section {
                        Button { connecting = true } label: {
                            LabeledContent {
                                Text(instagram.isConnected ? "@\(instagram.username ?? "")" : "Off")
                            } label: {
                                Text("Instagram").foregroundStyle(Color.ink)
                            }
                        }
                        .accessibilityIdentifier("instagramRow")
                    } footer: {
                        Text("Save a post’s link by sending it to our account.")
                    }
                }

                InviteSetting()
                if Features.isOn(.instagramImport) {
                    Section {
                        Button { bringing = true } label: { BringSavesRow(job: saves.job) }.accessibilityIdentifier("bringSavesRow")
                    } footer: {
                        Text("From the file Instagram gives you when you ask for it.")
                    }
                }

                if Features.isOn(.dailyPick) { DailyPickSettings(hasWeekly: weekly && Features.isOn(.weeklyReminder)) }

                if Features.isOn(.weeklyReminder) { Section {
                    Toggle("Weekly Reminder", isOn: Binding(get: { weekly }, set: setWeekly)).switchStyle()
                } footer: {
                    Text(weeklyFailed ? "Notifications are off for \(AppInfo.name). You can turn them on in the Settings app."
                         : "One notification on Thursdays with a few saves worth opening. It stops if you stay away.")
                } }

                Section("How to Save") { HowToRow() }

                Section("Search From the Lock Screen") {
                    Text("Touch and hold your lock screen and tap Customize. Then add \(AppInfo.name) under the time.")
                        .font(.subheadline)
                        .foregroundStyle(Color.inkSecondary)
                        .accessibilityIdentifier("lockScreenRow")
                }

                // Without an address to write to, there's nobody to tell.
                if AppConfig.supportEmail != nil {
                    Section {
                        Button { telling = true } label: {
                            Text("Tell Us").foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .accessibilityIdentifier("tellUsRow")
                    } footer: {
                        Text("Write to us by email. You’ll see what’s included before you send it.").foregroundStyle(Color.inkSecondary)
                    }
                }

                Section {
                    NavigationLink("Reading & Privacy") { ReadingSettings() }
                    Link(destination: AppConfig.termsURL) { LinkRow(text: "Terms of Use") }
                    if let privacy = AppConfig.privacyURL { Link(destination: privacy) { LinkRow(text: "Privacy Policy") } }
                }

                Section {
                    #if DEBUG
                    NavigationLink("Features") { FeatureSettings() }
                    #endif
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
            .paywallSheet($paywall)
            .sheet(isPresented: $connecting) { ConnectInstagramView() }
            .sheet(isPresented: $bringing) { BringSavesView() }
            .sheet(isPresented: $telling) { TellUsSheet() }
            .manageSubscriptionsSheet(isPresented: $managing)
            .alert("\(AppInfo.name) Pro", isPresented: Binding(get: { paywall == nil && store.message != nil }, set: { if !$0 { store.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.message ?? "")
            }
        }
    }
}

extension SettingsView {
    private static var proSummary: String {
        let recipes = Features.isOn(.groceries) ? "Extras for recipes: scaling and one grocery list" : "Extras for recipes: scaling"
        return Features.isOn(.deepRead) && AppConfig.hostedURL != nil ? "\(recipes). Also automatic Deep Read" : recipes
    }

    private func setWeekly(_ on: Bool) {
        weekly = on
        Task {
            weeklyFailed = await !Reminders.setWeekly(on, in: context)
            weekly = AppConfig.weeklyReminder
        }
    }
}

#if DEBUG
/// For testers: try the app with parts of it hidden, whatever the server says. Not in App Store builds.
private struct FeatureSettings: View {
    var body: some View {
        let features = Features.shared
        Form {
            Section {
                ForEach(Feature.allCases, id: \.self) { feature in
                    Picker(feature.title, selection: Binding(get: { features.set.local[feature] }, set: { features.override(feature, $0) })) {
                        Text("Default (\(FeatureSet(build: features.set.build, hosted: features.set.hosted, own: features.set.own).isOn(feature) ? "On" : "Off"))").tag(Bool?.none)
                        Text("On").tag(Bool?.some(true))
                        Text("Off").tag(Bool?.some(false))
                    }
                }
            } footer: {
                Text("Only in development builds. Default follows the server.")
            }
        }
        .navigationTitle("Features")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif

/// Where reading happens, in plain words, and the switches that change it.
private struct ReadingSettings: View {
    @Environment(\.modelContext) private var context
    @Environment(DeepReader.self) private var deepReader
    @Environment(InboxProcessor.self) private var processor
    @State private var asking = false
    @State private var useAppleIntelligence = AppConfig.useAppleIntelligence
    @State private var serverURL = AppConfig.ownServerURL?.absoluteString ?? ""
    @State private var token = AppConfig.ownServerToken ?? ""

    private var urlIsValid: Bool { serverURL.isEmpty || AppConfig.serverURL(serverURL) != nil }

    var body: some View {
        Form {
            Section("When You Save") {
                Text("Your iPhone opens a saved link to read its page and get its picture, so that site, and the one that keeps the picture, can see the visit. A link found in a picture you shared is opened when you open that save. Places are looked up and drawn with Apple Maps.")
                    .font(.callout)
            }

            Section {
                Toggle("Apple Intelligence", isOn: $useAppleIntelligence).switchStyle()
                    .onChange(of: useAppleIntelligence) { _, on in AppConfig.useAppleIntelligence = on }
            } footer: {
                Text("\(AppInfo.name) reads posts on your iPhone. On an iPhone with Apple Intelligence, that helps with captions that are hard to follow, also on your iPhone.")
            }

            if deepReader.isAvailable, let reader = deepReader.reader {
                Section {
                    Toggle("Let AI Read Posts", isOn: Binding(get: { deepReader.isAllowed }, set: { on in
                        // Turning it on asks the full question first.
                        if on { asking = true } else { deepReader.answer(false, for: reader) }
                    }))
                    .switchStyle()
                    .accessibilityIdentifier("aiReading")
                } header: {
                    Text("Deep Read")
                } footer: {
                    Text(Self.explanation(of: reader))
                }
            }

            if AppConfig.hostedURL != nil, Features.isOn(.instagram) {
                Section("Instagram") {
                    Text("If you connect Instagram, posts you send to \(AppInfo.name)’s account wait on \(ServerClient.usesOwnServer ? "your" : "our") server until this iPhone picks them up, for up to 30 days, and are then deleted.")
                        .font(.callout)
                }
            }

            if Features.isOn(.suggestions) {
                Section("Sponsored Suggestions") {
                    Text("Your iPhone downloads one list that’s the same for everyone and picks from it here. What you save is never sent to advertisers or used to build a profile. If you open a suggestion, the advertiser’s site can see that visit, as with any link.")
                        .font(.callout)
                }
            }

            Section("Watching Posts Here") {
                Text("When you play a post in \(AppInfo.name), it comes straight from Instagram, TikTok or YouTube, which can see that it was viewed. You’re not signed in there, and nothing is kept afterwards.")
                    .font(.callout)
            }

            Section {
                TextField("https://", text: $serverURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Access token", text: $token)
            } header: {
                Text("Your Own Server")
            } footer: {
                if urlIsValid {
                    Text("For people who run their own \(AppInfo.name) server. Once you allow it under Deep Read, posts that can’t be read on your iPhone are sent there automatically.")
                } else {
                    Text("Enter a full address starting with https://.").foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Reading & Privacy")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $asking) {
            if let reader = deepReader.reader { AIQuestionView(reader: reader) { processor.readWaiting(in: context) } }
        }
        .onDisappear {
            guard urlIsValid else { return }
            AppConfig.ownServerURL = AppConfig.serverURL(serverURL)
            AppConfig.ownServerToken = token.trimmingCharacters(in: .whitespaces)
            Task { await Features.shared.refresh() }
        }
    }
}

extension ReadingSettings {
    private static func explanation(of reader: AIReader) -> String {
        let question = AIQuestion(for: reader)
        var parts = ["While this is off, nothing is sent to be read.", "What’s sent: \(question.what)", "Who gets it: \(question.who)", "When: \(question.when)"]
        if reader == .shareMe {
            parts.append("Our server keeps what it finds on a public page for up to 30 days, so the next person to save that post gets it instantly. When it has to use the text your iPhone sent, it keeps the result for up to 7 days and gives it only to someone who sends the same link and the same text.")
        }
        return parts.joined(separator: "\n\n")
    }
}

private struct BringSavesRow: View {
    let job: SavesImport.Job?

    var body: some View {
        HStack {
            Text("Bring Your Instagram Saves").foregroundStyle(Color.ink)
            Spacer()
            if let job, !job.isFinished { Text("\(job.done) of \(job.total)").monospacedDigit().foregroundStyle(Color.inkSecondary) }
            Chevron()
        }
        .contentShape(.rect)
    }
}

/// Leads out of the app.
private struct LinkRow: View {
    let text: String

    var body: some View {
        HStack {
            Text(text).foregroundStyle(Color.ink)
            Spacer()
            Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSecondary).accessibilityHidden(true)
        }
        .contentShape(.rect)
    }
}

private struct HowToRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tap Share on a post or a page, then pick \(AppInfo.name) from the app row.")
            Text("If only the link comes across, open it here and add the text with a screenshot or a paste.")
            Text("You can also share a screenshot from Photos.")
        }
        .font(.callout)
        .padding(.vertical, 4)
    }
}
