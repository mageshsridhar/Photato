import PhotatoCore
import SwiftUI

private enum InsightsFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case photato = "From Photato"
    var id: String { rawValue }
}

/// Dedicated Insights & Posted History tab showing tracked Photato posts and live Instagram metrics.
struct InsightsView: View {
    @Bindable var store: PhotatoStore

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var filter: InsightsFilter = .all
    @State private var selectedPost: PublishedInstagramPost?
    @State private var isShowingInstagramSettings = false
    @State private var pendingRemovePost: PublishedInstagramPost?

    private var filteredPosts: [PublishedInstagramPost] {
        switch filter {
        case .all:
            return store.publishedPosts
        case .photato:
            return store.publishedPosts.filter(\.publishedFromPhotato)
        }
    }

    private var hasBothSources: Bool {
        let fromPhotato = store.publishedPosts.contains(where: \.publishedFromPhotato)
        let imported = store.publishedPosts.contains(where: { !$0.publishedFromPhotato })
        return fromPhotato && imported
    }

    private var totalViews: Int {
        filteredPosts.reduce(0) { $0 + ($1.insights?.views ?? 0) }
    }

    private var totalReach: Int {
        filteredPosts.reduce(0) { $0 + ($1.insights?.reach ?? 0) }
    }

    private var totalLikes: Int {
        filteredPosts.reduce(0) { $0 + ($1.insights?.likes ?? 0) }
    }

    private var totalSaves: Int {
        filteredPosts.reduce(0) { $0 + ($1.insights?.saved ?? 0) }
    }

    private var lastFetchedAt: Date? {
        filteredPosts.compactMap { $0.insights?.fetchedAt }.max()
    }

    var body: some View {
        ZStack {
            (colorScheme == .dark ? Color(white: 0.055) : Color(red: 0.968, green: 0.965, blue: 0.958))
                .ignoresSafeArea()

            if store.instagramAccount == nil && store.publishedPosts.isEmpty {
                disconnectedEmptyState
            } else if store.publishedPosts.isEmpty {
                connectedEmptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        summarySection

                        if let error = store.insightsError {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }

                        if hasBothSources {
                            Picker("Filter", selection: $filter) {
                                ForEach(InsightsFilter.allCases) { option in
                                    Text(option.rawValue).tag(option)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }

                        LazyVStack(spacing: 14) {
                            ForEach(filteredPosts) { post in
                                Button {
                                    selectedPost = post
                                } label: {
                                    PublishedPostInsightCard(
                                        post: post,
                                        localPhoto: matchingLocalPhoto(for: post),
                                        galleryStore: store.galleryStore
                                    )
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    if let permalink = post.permalink, let url = URL(string: permalink) {
                                        Link(destination: url) {
                                            Label("Open on Instagram", systemImage: "arrow.up.right.square")
                                        }
                                    }

                                    Button(role: .destructive) {
                                        pendingRemovePost = post
                                    } label: {
                                        Label("Remove from Insights", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: filteredPosts.map(\.id))
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                    .frame(maxWidth: 780)
                    .frame(maxWidth: .infinity)
                }
                .refreshable {
                    await store.refreshInsights(importFromInstagram: false)
                }
            }
        }
        #if os(iOS)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        #else
        .navigationTitle("Insights")
        #endif
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                Text("Insights")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            .sharedBackgroundVisibility(.hidden)
            #endif

            ToolbarItemGroup(placement: .primaryAction) {
                if store.instagramAccount != nil {
                    Button {
                        Task { await store.refreshInsights(importFromInstagram: true) }
                    } label: {
                        Image(systemName: "arrow.down.circle")
                    }
                    .disabled(store.isRefreshingInsights)
                    .accessibilityLabel("Import Existing Posts from Instagram")
                    .help("Pull recent posts from @\(store.instagramAccount?.username ?? "instagram")")

                    Button {
                        Task { await store.refreshInsights(importFromInstagram: false) }
                    } label: {
                        if store.isRefreshingInsights {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(store.isRefreshingInsights)
                    .accessibilityLabel("Refresh Insights")
                } else {
                    Button {
                        isShowingInstagramSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Connect Instagram")
                }
            }
        }
        .sheet(isPresented: $isShowingInstagramSettings) {
            InstagramSettingsSheet(store: store)
        }
        .sheet(item: $selectedPost) { post in
            let current = store.publishedPosts.first(where: { $0.id == post.id }) ?? post
            PublishedPostDetailSheet(
                store: store,
                post: current,
                localPhoto: matchingLocalPhoto(for: current),
                galleryStore: store.galleryStore,
                isRefreshing: store.isRefreshingInsights,
                onRefresh: {
                    Task { await store.refreshInsights(importFromInstagram: false) }
                }
            )
            #if os(iOS)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            #endif
        }
        .confirmationDialog(
            "Remove from Insights?",
            isPresented: Binding(
                get: { pendingRemovePost != nil },
                set: { if !$0 { pendingRemovePost = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let post = pendingRemovePost {
                Button("Remove", role: .destructive) {
                    withAnimation(PhotatoMotion.spring(reduceMotion: reduceMotion)) {
                        store.removeTrackedPost(id: post.id)
                    }
                    pendingRemovePost = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingRemovePost = nil
                }
            }
        } message: {
            Text("This only removes the tracking card from Photato. Your live Instagram post is untouched.")
        }
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let username = store.instagramAccount?.username {
                    Label("@\(username)", systemImage: "camera.aperture")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let lastFetchedAt {
                    Text("Updated \(lastFetchedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            let columns = [GridItem(.adaptive(minimum: 148), spacing: 12)]
            LazyVGrid(columns: columns, spacing: 12) {
                SummaryMetricTile(title: "Views", value: totalViews, icon: "eye")
                SummaryMetricTile(title: "Reach", value: totalReach, icon: "person.2")
                SummaryMetricTile(title: "Likes", value: totalLikes, icon: "heart")
                SummaryMetricTile(title: "Saves", value: totalSaves, icon: "bookmark")
            }
        }
    }

    private var disconnectedEmptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                Text("Track Your Posts & Insights")
                    .font(.headline)
                Text("Connect your Instagram account to track everything published from Photato and view live views, reach, likes, saves, and shares.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }

            Button {
                isShowingInstagramSettings = true
            } label: {
                Text("Connect Instagram…")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var connectedEmptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "chart.bar.doc.horizontal")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                Text("No Posts Tracked Yet")
                    .font(.headline)
                Text("Posts you publish from Photato appear here automatically, or you can pull recent posts already on @\(store.instagramAccount?.username ?? "instagram").")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 310)
            }

            if let error = store.insightsError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }

            Button {
                Task { await store.refreshInsights(importFromInstagram: true) }
            } label: {
                HStack(spacing: 8) {
                    if store.isRefreshingInsights {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.down.circle.fill")
                    }
                    Text(store.isRefreshingInsights
                         ? "Pulling Posts…"
                         : "Pull Posts from @\(store.instagramAccount?.username ?? "instagram")")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(store.isRefreshingInsights)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func matchingLocalPhoto(for post: PublishedInstagramPost) -> FramedPhoto? {
        for photoID in post.sourcePhotoIDs {
            if let item = store.items.first(where: { $0.id == photoID }) {
                return item
            }
        }
        if let postID = post.sourcePostID,
           let group = store.posts.first(where: { $0.id == postID }),
           let firstID = group.photoIDs.first,
           let item = store.items.first(where: { $0.id == firstID }) {
            return item
        }
        return nil
    }
}

private struct SummaryMetricTile: View {
    let title: String
    let value: Int
    let icon: String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Text(value.formatted(.number.notation(.compactName)))
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            colorScheme == .dark ? Color(white: 0.11) : Color.white,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: 1)
        }
    }
}

private struct PublishedPostInsightCard: View {
    let post: PublishedInstagramPost
    let localPhoto: FramedPhoto?
    let galleryStore: GalleryStore

    @Environment(\.colorScheme) private var colorScheme
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    private var usesCompactMetricsGrid: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                postThumbnail
                    .frame(width: 58, height: 77)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(post.formatLabel)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())

                        if post.publishedFromPhotato {
                            Text("Photato")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }

                        Spacer()

                        Text(post.publishedAt.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Text(post.caption.isEmpty ? "No caption" : post.caption)
                        .font(.subheadline)
                        .foregroundStyle(post.caption.isEmpty ? .tertiary : .primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let rate = post.insights?.engagementRate {
                        Text("\(String(format: "%.1f", rate * 100))% engagement")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let insights = post.insights {
                Divider()
                    .opacity(0.5)

                if usesCompactMetricsGrid {
                    let metricColumns = [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ]
                    LazyVGrid(columns: metricColumns, spacing: 10) {
                        CompactMetricCell(label: "Views", value: insights.views)
                        CompactMetricCell(label: "Reach", value: insights.reach)
                        CompactMetricCell(label: "Likes", value: insights.likes)
                        CompactMetricCell(label: "Comments", value: insights.comments)
                        CompactMetricCell(label: "Saves", value: insights.saved)
                        CompactMetricCell(label: "Shares", value: insights.shares)
                    }
                } else {
                    HStack(spacing: 0) {
                        CompactMetricCell(label: "Views", value: insights.views)
                        CompactMetricCell(label: "Reach", value: insights.reach)
                        CompactMetricCell(label: "Likes", value: insights.likes)
                        CompactMetricCell(label: "Comments", value: insights.comments)
                        CompactMetricCell(label: "Saves", value: insights.saved)
                        CompactMetricCell(label: "Shares", value: insights.shares)
                    }
                }
            } else {
                Text("Pull to refresh to fetch Instagram insights.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .background(
            colorScheme == .dark ? Color(white: 0.11) : Color.white,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var postThumbnail: some View {
        if let localPhoto {
            ThumbnailImageView(
                url: galleryStore.thumbnailURL(for: localPhoto),
                cacheKey: "\(localPhoto.id.uuidString)-\(localPhoto.updatedAt.timeIntervalSince1970)"
            )
        } else if let remote = post.remoteImageURL, let url = URL(string: remote) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    Rectangle().fill(.quaternary)
                }
            }
        } else {
            ZStack {
                Rectangle().fill(.quaternary)
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct CompactMetricCell: View {
    let label: String
    let value: Int

    var body: some View {
        VStack(spacing: 2) {
            Text(value.formatted(.number.notation(.compactName)))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct PublishedPostDetailSheet: View {
    @Bindable var store: PhotatoStore
    let post: PublishedInstagramPost
    let localPhoto: FramedPhoto?
    let galleryStore: GalleryStore
    let isRefreshing: Bool
    let onRefresh: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var comments: [InstagramComment] = []
    @State private var isLoadingComments = false
    @State private var commentsError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Group {
                            if let localPhoto {
                                ThumbnailImageView(
                                    url: galleryStore.thumbnailURL(for: localPhoto),
                                    cacheKey: "\(localPhoto.id.uuidString)-\(localPhoto.updatedAt.timeIntervalSince1970)"
                                )
                            } else if let remote = post.remoteImageURL, let url = URL(string: remote) {
                                AsyncImage(url: url) { phase in
                                    if case .success(let image) = phase {
                                        image.resizable().scaledToFill()
                                    } else {
                                        Rectangle().fill(.quaternary)
                                    }
                                }
                            } else {
                                Rectangle().fill(.quaternary)
                            }
                        }
                        .frame(width: 68, height: 90)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                        VStack(alignment: .leading, spacing: 5) {
                            Text("@\(post.username)")
                                .font(.subheadline.weight(.semibold))
                            Text("\(post.formatLabel) · \(post.publishedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let rate = post.insights?.engagementRate {
                                Text("Engagement rate: \(String(format: "%.1f", rate * 100))%")
                                    .font(.caption.weight(.medium).monospacedDigit())
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    if !post.caption.isEmpty {
                        Text(post.caption)
                            .font(.subheadline)
                    }
                }

                if let insights = post.insights {
                    Section("Insights") {
                        LabeledContent("Views", value: insights.views.formatted())
                        LabeledContent("Reach", value: insights.reach.formatted())
                        LabeledContent("Likes", value: insights.likes.formatted())
                        LabeledContent("Comments", value: insights.comments.formatted())
                        LabeledContent("Saves", value: insights.saved.formatted())
                        LabeledContent("Shares", value: insights.shares.formatted())
                        LabeledContent("Total Interactions", value: insights.totalInteractions.formatted())
                    }
                }

                Section {
                    if isLoadingComments {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Loading comments…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } else if let commentsError {
                        Text(commentsError)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if comments.isEmpty {
                        Text("No comments yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(comments) { comment in
                            CommentRowView(comment: comment, isReply: false)
                            ForEach(comment.replies) { reply in
                                CommentRowView(comment: reply, isReply: true)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Comments")
                        if !comments.isEmpty {
                            Text("(\(comments.count))")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    if let permalink = post.permalink, let url = URL(string: permalink) {
                        Link(destination: url) {
                            Label("Open on Instagram", systemImage: "arrow.up.right.square")
                        }
                    }

                    Button {
                        onRefresh()
                        Task { await loadComments() }
                    } label: {
                        HStack {
                            Label("Refresh Insights & Comments", systemImage: "arrow.clockwise")
                            if isRefreshing || isLoadingComments {
                                Spacer()
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(isRefreshing || isLoadingComments)
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle("Post Insights")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: post.id) {
                await loadComments()
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 520)
        #endif
    }

    private func loadComments() async {
        guard store.instagramAccount != nil else { return }
        isLoadingComments = true
        commentsError = nil
        defer { isLoadingComments = false }
        do {
            comments = try await store.fetchComments(for: post.id)
        } catch {
            commentsError = error.localizedDescription
        }
    }
}

private struct CommentRowView: View {
    let comment: InstagramComment
    let isReply: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("@\(comment.username)")
                    .font(.caption.weight(.semibold))
                Spacer()
                if comment.likeCount > 0 {
                    Label("\(comment.likeCount)", systemImage: "heart")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(comment.timestamp.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Text(comment.text)
                .font(.subheadline)
                .foregroundStyle(.primary)
        }
        .padding(.leading, isReply ? 20 : 0)
        .padding(.vertical, 2)
    }
}
