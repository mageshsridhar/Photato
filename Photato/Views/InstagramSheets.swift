import PhotatoCore
import SwiftUI

/// Native compose sheet for publishing a single 3:4 print or multi-photo Post carousel directly to Instagram.
struct InstagramComposeSheet: View {
    @Bindable var store: PhotatoStore
    let includeAllPostSlides: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var caption = ""
    @State private var isShowingSettings = false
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

    var body: some View {
        NavigationStack {
            Group {
                if !store.isInstagramReady {
                    setupPrompt
                } else {
                    composeForm
                }
            }
            .navigationTitle(isCarousel ? "Post Carousel" : "Post to Instagram")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(store.isPublishingToInstagram)
                }

                if store.isInstagramReady {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            isShowingSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .disabled(store.isPublishingToInstagram)
                        .accessibilityLabel("Instagram Connection Settings")
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 440)
        #endif
        .sheet(isPresented: $isShowingSettings) {
            InstagramSettingsSheet(store: store)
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

            Button {
                isShowingSettings = true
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
                    .frame(minHeight: 110)
                    .disabled(store.isPublishingToInstagram)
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

            if let publishError {
                Section {
                    Label(publishError, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section {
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
                .disabled(store.isPublishingToInstagram || caption.count > 2200)
                .accessibilityIdentifier("publishToInstagramButton")
            } footer: {
                Text("Photos are temporarily uploaded to your Backblaze B2 bucket so Instagram can fetch them, then deleted automatically.")
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
    }
}

/// Keychain-backed setup sheet for connecting 1 Instagram account + 1 free Backblaze B2 staging bucket.
struct InstagramSettingsSheet: View {
    @Bindable var store: PhotatoStore
    @Environment(\.dismiss) private var dismiss

    @State private var igTokenDraft = ""
    @State private var igAccountIDDraft = ""
    @State private var b2KeyIDDraft = ""
    @State private var b2AppKeyDraft = ""
    @State private var b2BucketNameDraft = ""

    @State private var isVerifyingIG = false
    @State private var isVerifyingB2 = false
    @State private var igMessage: String?
    @State private var igIsError = false
    @State private var b2Message: String?
    @State private var b2IsError = false

    var body: some View {
        NavigationStack {
            Form {
                instagramSection
                backblazeSection
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle("Instagram Publishing")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 500)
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
                    TextField("Account ID", text: $igAccountIDDraft, prompt: Text("e.g. 17841461554739005"))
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
        } footer: {
            Text("Credentials are stored only in this device's Apple Keychain and never written to your iCloud sync folder.")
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
}
