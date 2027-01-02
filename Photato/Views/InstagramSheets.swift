import PhotatoCore
import SwiftUI

private enum InstagramComposeMode: String, CaseIterable, Identifiable {
    case postNow = "Post Now"
    case schedule = "Schedule"
    var id: String { rawValue }
}

/// Native pushed compose view for publishing or scheduling a single 3:4 print or multi-photo Post carousel to Instagram.
struct InstagramComposeView: View {
    @Bindable var store: PhotatoStore
    let includeAllPostSlides: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mode: InstagramComposeMode = .postNow
    @State private var caption = ""
    @State private var scheduledDate: Date = Self.defaultScheduledDate()
    @State private var publishError: String?

    private var slideItems: [FramedPhoto] {
        if includeAllPostSlides && store.isEditingPost && store.activePostItems.count > 1 {
            return store.activePostItems
        }
        return []
    }

    private var isCarousel: Bool {
        slideItems.count > 1
    }

    private var slideCount: Int {
        isCarousel ? slideItems.count : 1
    }

    private var isBusy: Bool {
        store.isPublishingToInstagram || store.isSchedulingPost
    }

    private var minScheduleDate: Date {
        Date().addingTimeInterval(2 * 60)
    }

    private static func defaultScheduledDate() -> Date {
        let cal = Calendar.current
        let nextHour = cal.date(byAdding: .hour, value: 1, to: Date()) ?? Date().addingTimeInterval(3600)
        var comps = cal.dateComponents([.year, .month, .day, .hour], from: nextHour)
        comps.minute = 0
        comps.second = 0
        let rounded = cal.date(from: comps) ?? nextHour
        return rounded.timeIntervalSinceNow < 15 * 60
            ? (cal.date(byAdding: .hour, value: 1, to: rounded) ?? nextHour)
            : rounded
    }

    var body: some View {
        Group {
            if !store.isInstagramReady {
                setupPrompt
            } else {
                composeForm
            }
        }
        .navigationTitle(
            mode == .schedule
                ? (isCarousel ? "Schedule Carousel" : "Schedule Post")
                : (isCarousel ? "Post Carousel" : "Post to Instagram")
        )
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isBusy)
        #endif
        .toolbar {
            if store.isInstagramReady {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        InstagramSettingsView(store: store)
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .disabled(isBusy)
                    .accessibilityLabel("Instagram Connection Settings")
                }
            }
        }
    }

    private var setupPrompt: some View {
        VStack(spacing: 18) {
            Image(systemName: "paperplane.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)

            VStack(spacing: 6) {
                Text("Connect Instagram & Backblaze B2")
                    .font(.headline)
                Text("Connect your Instagram Professional account and a free Backblaze B2 bucket once to publish 3:4 prints and carousels straight from Photato.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            NavigationLink {
                InstagramSettingsView(store: store)
            } label: {
                Text("Set Up Publishing…")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("openInstagramSetupButton")
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var composeForm: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    if isCarousel {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(slideItems) { item in
                                    ThumbnailImageView(
                                        url: store.galleryStore.thumbnailURL(for: item),
                                        cacheKey: "\(item.id.uuidString)-\(item.updatedAt.timeIntervalSince1970)"
                                    )
                                    .frame(width: 48, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                }
                            }
                        }
                    } else if let preview = store.previewImage {
                        Image(decorative: preview, scale: 1.0)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 48, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("@\(store.instagramAccount?.username ?? "instagram")")
                            .font(.subheadline.weight(.semibold))
                        Text(isCarousel ? "\(slideCount) photos · 1080 × 1440 carousel" : "1 photo · 1080 × 1440 feed post")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                TextEditor(text: $caption)
                    .frame(minHeight: 120)
                    .disabled(isBusy)
                    .accessibilityLabel("Instagram Caption")
            } header: {
                HStack {
                    Text("Caption")
                    Spacer()
                    Text("\(caption.count) / 2200")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(caption.count > 2200 ? .red : .secondary)
                }
            }

            Section {
                Picker("Delivery", selection: $mode) {
                    ForEach(InstagramComposeMode.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(isBusy)

                if mode == .schedule {
                    if store.isSchedulerReady {
                        DatePicker(
                            "Publish Date",
                            selection: $scheduledDate,
                            in: minScheduleDate...,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        .disabled(isBusy)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                schedulePresetChip("In 1 hr") {
                                    scheduledDate = Date().addingTimeInterval(3600)
                                }
                                schedulePresetChip("Tonight 6 PM") {
                                    scheduledDate = nextTime(hour: 18, minute: 0)
                                }
                                schedulePresetChip("Tomorrow 9 AM") {
                                    scheduledDate = tomorrowTime(hour: 9, minute: 0)
                                }
                                schedulePresetChip("Tomorrow 6 PM") {
                                    scheduledDate = tomorrowTime(hour: 18, minute: 0)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .disabled(isBusy)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Connect Cloud Scheduler to Schedule Posts", systemImage: "clock.badge.checkmark")
                                .font(.subheadline.weight(.semibold))
                            Text("Connect your free Cloudflare Worker once in Settings so scheduled posts publish automatically on time — even while your devices are asleep.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            NavigationLink {
                                InstagramSettingsView(store: store)
                            } label: {
                                Text("Set Up Cloud Scheduler…")
                                    .font(.footnote.weight(.semibold))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } header: {
                Text("When to Post")
            }

            if let publishError {
                Section {
                    Label(publishError, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section {
                if mode == .postNow {
                    Button {
                        publishError = nil
                        Task {
                            let result = await store.publishActiveToInstagram(
                                caption: caption,
                                includeAllPostSlides: includeAllPostSlides
                            )
                            switch result {
                            case .success:
                                dismiss()
                            case .failure(let error):
                                publishError = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Spacer()
                            if store.isPublishingToInstagram {
                                ProgressView()
                                    .controlSize(.small)
                                Text(store.publishStage?.displayMessage ?? "Publishing…")
                                    .font(.subheadline.weight(.semibold))
                            } else {
                                Image(systemName: "paperplane.fill")
                                Text(isCarousel ? "Publish \(slideCount) Photos" : "Publish to Instagram")
                                    .font(.subheadline.weight(.semibold))
                            }
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                    .disabled(isBusy || caption.count > 2200)
                    .accessibilityIdentifier("publishToInstagramButton")
                } else {
                    Button {
                        publishError = nil
                        let target = max(scheduledDate, minScheduleDate)
                        Task {
                            let result = await store.scheduleActivePost(
                                scheduledAt: target,
                                caption: caption,
                                includeAllPostSlides: includeAllPostSlides
                            )
                            switch result {
                            case .success:
                                dismiss()
                            case .failure(let error):
                                publishError = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Spacer()
                            if store.isSchedulingPost {
                                ProgressView()
                                    .controlSize(.small)
                                Text(store.schedulerStage?.displayMessage ?? "Scheduling…")
                                    .font(.subheadline.weight(.semibold))
                            } else {
                                Image(systemName: "calendar.badge.clock")
                                Text(isCarousel ? "Schedule \(slideCount) Photos" : "Schedule Post")
                                    .font(.subheadline.weight(.semibold))
                            }
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                    .disabled(isBusy || !store.isSchedulerReady || caption.count > 2200)
                    .accessibilityIdentifier("scheduleInstagramPostButton")
                }
            } footer: {
                if mode == .schedule {
                    Text("Photos stage in your Backblaze B2 bucket until \(scheduledDate.formatted(date: .abbreviated, time: .shortened)), when your Cloudflare Worker publishes them to Instagram and deletes the staged files automatically.")
                } else {
                    Text("Photos are temporarily uploaded to your Backblaze B2 bucket so Instagram can fetch them, then deleted automatically.")
                }
            }
        }
        .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: mode)
        #if os(macOS)
        .formStyle(.grouped)
        #endif
    }

    private func schedulePresetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func nextTime(hour: Int, minute: Int) -> Date {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: Date())
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        if let candidate = cal.date(from: comps), candidate > minScheduleDate {
            return candidate
        }
        return tomorrowTime(hour: hour, minute: minute)
    }

    private func tomorrowTime(hour: Int, minute: Int) -> Date {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) ?? Date().addingTimeInterval(86_400)
        var comps = cal.dateComponents([.year, .month, .day], from: tomorrow)
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return cal.date(from: comps) ?? tomorrow
    }
}

/// Keychain-backed navigation screen for connecting 1 Instagram account + 1 free Backblaze B2 staging bucket.
struct InstagramSettingsView: View {
    @Bindable var store: PhotatoStore

    @State private var igTokenDraft = ""
    @State private var igAccountIDDraft = ""
    @State private var b2KeyIDDraft = ""
    @State private var b2AppKeyDraft = ""
    @State private var b2BucketNameDraft = ""
    @State private var workerURLDraft = ""
    @State private var workerAPIKeyDraft = ""

    @State private var isVerifyingIG = false
    @State private var isVerifyingB2 = false
    @State private var isVerifyingScheduler = false
    @State private var igMessage: String?
    @State private var igIsError = false
    @State private var b2Message: String?
    @State private var b2IsError = false
    @State private var schedulerMessage: String?
    @State private var schedulerIsError = false

    var body: some View {
        Form {
            instagramSection
            backblazeSection
            schedulerSection
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("Instagram Publishing")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var instagramSection: some View {
        Section {
            if let ig = store.instagramAccount {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("@\(ig.username)")
                            .font(.subheadline.weight(.semibold))
                        Text(ig.apiBackend == .facebookGraph
                             ? "Connected via Meta Graph API (ID: \(ig.userID))"
                             : "Connected · Token auto-refreshes before 60 days")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if ig.apiBackend == .instagramGraph {
                    Button("Refresh Token Now") {
                        verifyRefreshIG()
                    }
                    .disabled(isVerifyingIG)
                }

                Button("Disconnect Instagram", role: .destructive) {
                    store.disconnectInstagram()
                    igMessage = nil
                }
                .disabled(isVerifyingIG)
            } else {
                LabeledContent("Access Token") {
                    SecureField("Access Token", text: $igTokenDraft, prompt: Text("EAA… or IGA…"))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .textContentType(.password)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }

                LabeledContent("Account ID") {
                    TextField("Account ID", text: $igAccountIDDraft, prompt: Text("e.g. 17841400000000000"))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }

                Button {
                    verifyAndSaveIG()
                } label: {
                    HStack {
                        Text(isVerifyingIG ? "Verifying…" : "Verify & Connect Instagram")
                        if isVerifyingIG {
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(isVerifyingIG || igTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let igMessage {
                Text(igMessage)
                    .font(.caption)
                    .foregroundStyle(igIsError ? .red : .green)
            }

            DisclosureGroup("How to get your Instagram token (free)") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Switch your photography account to Professional (Creator or Business) in Instagram Settings.")
                    Text("2. In developers.facebook.com, create an app in Development Mode and add the Instagram product.")
                    Text("3. Under App Roles → Instagram Testers, add your account and accept the invite in Instagram Settings → Website Permissions → Tester Invites.")
                    Text("4. In Instagram API Setup, generate a token for your account and paste it above. Stored securely in Apple Keychain.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            }
        } header: {
            Text("1. Instagram Account")
        }
    }

    private var backblazeSection: some View {
        Section {
            if let b2 = store.b2Account {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b2.bucketName)
                            .font(.subheadline.weight(.semibold))
                        Text("Backblaze B2 · Temporary staging (auto-deletes)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Button("Disconnect Backblaze B2", role: .destructive) {
                    store.disconnectB2()
                    b2Message = nil
                }
                .disabled(isVerifyingB2)
            } else {
                LabeledContent("Key ID") {
                    TextField("Key ID", text: $b2KeyIDDraft, prompt: Text("005…"))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }

                LabeledContent("Application Key") {
                    SecureField("Application Key", text: $b2AppKeyDraft, prompt: Text("K005…"))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .textContentType(.password)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }

                LabeledContent("Bucket Name") {
                    TextField("Bucket Name", text: $b2BucketNameDraft, prompt: Text("Optional for single-bucket key"))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }

                Button {
                    verifyAndSaveB2()
                } label: {
                    HStack {
                        Text(isVerifyingB2 ? "Verifying…" : "Verify & Connect Backblaze B2")
                        if isVerifyingB2 {
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(
                    isVerifyingB2
                        || b2KeyIDDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || b2AppKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }

            if let b2Message {
                Text(b2Message)
                    .font(.caption)
                    .foregroundStyle(b2IsError ? .red : .green)
            }

            DisclosureGroup("How to create a free Backblaze B2 bucket") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Sign up free at backblaze.com/cloud-storage (10 GB free, no card required).")
                    Text("2. Create a bucket (e.g. photato-stage) with Files in Bucket set to Public.")
                    Text("3. Go to Application Keys → Add a New Application Key, restrict it to that bucket with Read & Write access, and paste the Key ID + Application Key above.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            }
        } header: {
            Text("2. Backblaze B2 Staging")
        }
    }

    private var schedulerSection: some View {
        Section {
            if let scheduler = store.schedulerAccount {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(URL(string: scheduler.workerURL)?.host() ?? scheduler.workerURL)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("Cloudflare Worker · 24/7 exact-time scheduling")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Button("Disconnect Cloud Scheduler", role: .destructive) {
                    store.disconnectScheduler()
                    schedulerMessage = nil
                }
                .disabled(isVerifyingScheduler)
            } else {
                LabeledContent("Worker URL") {
                    TextField("Worker URL", text: $workerURLDraft, prompt: Text("https://photato-scheduler….workers.dev"))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }

                LabeledContent("API Key") {
                    SecureField("API Key", text: $workerAPIKeyDraft, prompt: Text("PHOTATO_API_KEY"))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .textContentType(.password)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }

                Button {
                    verifyAndSaveScheduler()
                } label: {
                    HStack {
                        Text(isVerifyingScheduler ? "Verifying…" : "Verify & Connect Scheduler")
                        if isVerifyingScheduler {
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(
                    isVerifyingScheduler
                        || workerURLDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || workerAPIKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }

            if let schedulerMessage {
                Text(schedulerMessage)
                    .font(.caption)
                    .foregroundStyle(schedulerIsError ? .red : .green)
            }

            DisclosureGroup("How to deploy your free Cloudflare Worker") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Create a free Cloudflare account (no credit card required for Workers + KV).")
                    Text("2. In the Photato repo's SchedulerWorker/ folder, run: npx wrangler login && npx wrangler kv namespace create SCHEDULES_KV")
                    Text("3. Copy wrangler.toml.example → wrangler.toml, paste the KV ID, set secrets (PHOTATO_API_KEY, IG_ACCESS_TOKEN, IG_USER_ID, B2_KEY_ID, B2_APP_KEY, B2_BUCKET_NAME) with npx wrangler secret put.")
                    Text("4. Run npx wrangler deploy and paste your workers.dev URL and API key above.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            }
        } header: {
            Text("3. Cloud Scheduler (Cloudflare)")
        } footer: {
            Text("All credentials are stored only in this device's Apple Keychain and never written to your iCloud sync folder.")
        }
    }

    private func verifyAndSaveIG() {
        isVerifyingIG = true
        igMessage = nil
        let token = igTokenDraft
        let accountID = igAccountIDDraft
        Task {
            defer { isVerifyingIG = false }
            do {
                let saved = try await store.verifyAndSaveInstagram(
                    accessToken: token,
                    accountIDOverride: accountID.isEmpty ? nil : accountID
                )
                igTokenDraft = ""
                igAccountIDDraft = ""
                igIsError = false
                igMessage = "Connected as @\(saved.username)"
            } catch {
                igIsError = true
                igMessage = error.localizedDescription
            }
        }
    }

    private func verifyRefreshIG() {
        isVerifyingIG = true
        igMessage = nil
        Task {
            defer { isVerifyingIG = false }
            do {
                try await store.refreshInstagramTokenIfNeeded(force: true)
                igIsError = false
                igMessage = "Token refreshed for another 60 days."
            } catch {
                igIsError = true
                igMessage = error.localizedDescription
            }
        }
    }

    private func verifyAndSaveB2() {
        isVerifyingB2 = true
        b2Message = nil
        let keyID = b2KeyIDDraft
        let appKey = b2AppKeyDraft
        let bucket = b2BucketNameDraft
        Task {
            defer { isVerifyingB2 = false }
            do {
                let saved = try await store.verifyAndSaveB2(
                    keyID: keyID,
                    applicationKey: appKey,
                    bucketName: bucket.isEmpty ? nil : bucket
                )
                b2KeyIDDraft = ""
                b2AppKeyDraft = ""
                b2BucketNameDraft = ""
                b2IsError = false
                b2Message = "Connected to bucket “\(saved.bucketName)”"
            } catch {
                b2IsError = true
                b2Message = error.localizedDescription
            }
        }
    }

    private func verifyAndSaveScheduler() {
        isVerifyingScheduler = true
        schedulerMessage = nil
        let url = workerURLDraft
        let apiKey = workerAPIKeyDraft
        Task {
            defer { isVerifyingScheduler = false }
            do {
                let health = try await store.verifyAndSaveScheduler(workerURL: url, apiKey: apiKey)
                workerURLDraft = ""
                workerAPIKeyDraft = ""
                if !health.instagramConfigured || !health.b2Configured {
                    schedulerIsError = true
                    schedulerMessage = "Connected, but Worker is missing secrets (IG: \(health.instagramConfigured ? "OK" : "Missing"), B2: \(health.b2Configured ? "OK" : "Missing"))."
                } else {
                    schedulerIsError = false
                    schedulerMessage = "Cloud Scheduler connected and ready!"
                }
            } catch {
                schedulerIsError = true
                schedulerMessage = error.localizedDescription
            }
        }
    }
}
