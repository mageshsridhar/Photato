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
    @Environment(\.openURL) private var openURL

    @State private var filter: InsightsFilter = .all
    @State private var selectedPost: PublishedInstagramPost?
    @State private var selectedScheduledPost: ScheduledInstagramPost?
    @State private var isShowingInstagramSettings = false
    @State private var pendingRemovePost: PublishedInstagramPost?
    @State private var pendingCancelSchedule: ScheduledInstagramPost?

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

            if store.instagramAccount == nil && store.publishedPosts.isEmpty && store.upcomingScheduledPosts.isEmpty {
                disconnectedEmptyState
            } else if store.publishedPosts.isEmpty && store.upcomingScheduledPosts.isEmpty {
                connectedEmptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if !store.upcomingScheduledPosts.isEmpty {
                            scheduledQueueSection
                        }

                        if !store.publishedPosts.isEmpty {
                            summarySection
                        }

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

                        if !filteredPosts.isEmpty {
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
        .navigationDestination(isPresented: $isShowingInstagramSettings) {
            InstagramSettingsView(store: store)
        }
        .navigationDestination(item: $selectedScheduledPost) { scheduled in
            let current = store.scheduledPosts.first(where: { $0.id == scheduled.id }) ?? scheduled
            ScheduledPostDetailView(
                store: store,
                scheduledPost: current,
                localPhoto: matchingLocalPhoto(for: current),
                galleryStore: store.galleryStore
            )
        }
        .navigationDestination(item: $selectedPost) { post in
            let current = store.publishedPosts.first(where: { $0.id == post.id }) ?? post
            PublishedPostDetailView(
                store: store,
                post: current,
                localPhoto: matchingLocalPhoto(for: current),
                galleryStore: store.galleryStore,
                isRefreshing: store.isRefreshingInsights,
                onRefresh: {
                    Task { await store.refreshInsights(importFromInstagram: false) }
                }
            )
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
        .confirmationDialog(
            "Cancel Scheduled Post?",
            isPresented: Binding(
                get: { pendingCancelSchedule != nil },
                set: { if !$0 { pendingCancelSchedule = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let scheduled = pendingCancelSchedule {
                Button("Cancel Schedule", role: .destructive) {
                    Task {
                        try? await store.cancelScheduledPost(id: scheduled.id)
                    }
                    pendingCancelSchedule = nil
                }
                Button("Keep", role: .cancel) {
                    pendingCancelSchedule = nil
                }
            }
        } message: {
            Text("This cancels the scheduled Instagram post and deletes its staged photos from Backblaze B2.")
        }
        .task {
            if store.schedulerAccount != nil {
                await store.refreshScheduledPosts()
            }
        }
    }

    private var scheduledQueueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Scheduled", systemImage: "calendar.badge.clock")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text("\(store.upcomingScheduledPosts.count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: Capsule())

                Spacer()

                if store.isSyncingSchedules {
                    ProgressView().controlSize(.small)
                }
            }

            LazyVStack(spacing: 10) {
                ForEach(store.upcomingScheduledPosts) { item in
                    Button {
                        selectedScheduledPost = item
                    } label: {
                        ScheduledPostQueueCard(
                            post: item,
                            localPhoto: matchingLocalPhoto(for: item),
                            galleryStore: store.galleryStore
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            selectedScheduledPost = item
                        } label: {
                            Label("Edit Schedule", systemImage: "pencil")
                        }

                        Button {
                            Task {
                                _ = try? await store.publishScheduledPostNow(id: item.id)
                            }
                        } label: {
                            Label("Publish Now", systemImage: "paperplane")
                        }

                        Divider()

                        Button(role: .destructive) {
                            pendingCancelSchedule = item
                        } label: {
                            Label("Cancel Scheduled Post", systemImage: "trash")
                        }
                    }
                }
            }
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: store.upcomingScheduledPosts.map(\.id))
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
        matchingLocalPhoto(sourcePhotoIDs: post.sourcePhotoIDs, sourcePostID: post.sourcePostID)
    }

    private func matchingLocalPhoto(for scheduled: ScheduledInstagramPost) -> FramedPhoto? {
        matchingLocalPhoto(sourcePhotoIDs: scheduled.sourcePhotoIDs, sourcePostID: scheduled.sourcePostID)
    }

    private func matchingLocalPhoto(sourcePhotoIDs: [UUID], sourcePostID: UUID?) -> FramedPhoto? {
        for photoID in sourcePhotoIDs {
            if let item = store.items.first(where: { $0.id == photoID }) {
                return item
            }
        }
        if let postID = sourcePostID,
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

                HStack(spacing: 0) {
                    CompactMetricCell(icon: "eye", label: "Views", value: insights.views)
                    CompactMetricCell(icon: "person.2", label: "Reach", value: insights.reach)
                    CompactMetricCell(icon: "heart", label: "Likes", value: insights.likes)
                    CompactMetricCell(icon: "bubble.right", label: "Comments", value: insights.comments)
                    CompactMetricCell(icon: "bookmark", label: "Saves", value: insights.saved)
                    CompactMetricCell(icon: "arrowshape.turn.up.right", label: "Shares", value: insights.shares)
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
                case .empty:
                    ZStack {
                        Rectangle().fill(.quaternary)
                        ProgressView().controlSize(.small)
                    }
                default:
                    ZStack {
                        Rectangle().fill(.quaternary)
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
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
    let icon: String
    let label: String
    let value: Int

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value.formatted(.number.notation(.compactName)))
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value.formatted()) \(label)")
    }
}

private struct PublishedPostDetailView: View {
    @Bindable var store: PhotatoStore
    let post: PublishedInstagramPost
    let localPhoto: FramedPhoto?
    let galleryStore: GalleryStore
    let isRefreshing: Bool
    let onRefresh: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    @State private var comments: [InstagramComment] = []
    @State private var isLoadingComments = false
    @State private var commentsError: String?
    @State private var aura: PhotoAuraPalette = .neutralWarm

    private var cardSurface: Color {
        colorScheme == .dark ? Color(white: 0.11) : Color.white
    }

    private var cardStroke: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06)
    }

    var body: some View {
        ZStack {
            AmbientPhotoAuraBackground(palette: aura)
                .opacity(0.65)
                .animation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true), value: aura)

            ScrollView {
                VStack(spacing: 22) {
                    heroHeader
                    if let insights = post.insights {
                        reachSpotlightCard(insights)
                        interactionsGrid(insights)
                    } else {
                        pendingInsightsCard
                    }
                    commentsCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 36)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .refreshable {
                onRefresh()
                await loadComments()
            }
        }
        .navigationTitle("Post Insights")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let permalink = post.permalink, let url = URL(string: permalink) {
                    Button {
                        openURL(url)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .accessibilityLabel("Open on Instagram")
                    .help("Open on Instagram")
                }

                Button {
                    onRefresh()
                    Task { await loadComments() }
                } label: {
                    if isRefreshing || isLoadingComments {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(isRefreshing || isLoadingComments)
                .accessibilityLabel("Refresh Insights & Comments")
            }
        }
        .task(id: post.id) {
            loadLocalAura()
            await loadComments()
        }
    }

    private var heroHeader: some View {
        VStack(spacing: 14) {
            Group {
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
                        case .empty:
                            ZStack {
                                Rectangle().fill(.quaternary)
                                ProgressView().controlSize(.small)
                            }
                        default:
                            ZStack {
                                Rectangle().fill(.quaternary)
                                Image(systemName: "photo")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } else {
                    ZStack {
                        Rectangle().fill(.quaternary)
                        Image(systemName: "photo")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .frame(width: 196)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .background {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.18), radius: 18, y: 10)
            }

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text("@\(post.username)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text("·")
                        .foregroundStyle(.tertiary)

                    Text(post.formatLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    if post.publishedFromPhotato {
                        Text("Photato")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                }

                Text(post.publishedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if !post.caption.isEmpty {
                    Text(post.caption)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .frame(maxWidth: 420)
                        .padding(.top, 2)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func reachSpotlightCard(_ insights: InstagramPostInsights) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Views", systemImage: "eye")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(insights.views.formatted())
                        .font(.system(size: 30, weight: .bold, design: .default).monospacedDigit())
                        .foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Divider()
                    .frame(height: 42)
                    .opacity(0.5)

                VStack(alignment: .leading, spacing: 4) {
                    Label("Reach", systemImage: "person.2")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(insights.reach.formatted())
                        .font(.system(size: 30, weight: .bold, design: .default).monospacedDigit())
                        .foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            let interactionSum = max(insights.totalInteractions, insights.likes + insights.comments + insights.saved + insights.shares)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Interactions")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Spacer()

                    if let rate = insights.engagementRate {
                        Text("\(String(format: "%.1f", rate * 100))% engagement")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }

                    Text(interactionSum.formatted())
                        .font(.footnote.weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                }

                InteractionBreakdownBar(
                    likes: insights.likes,
                    comments: insights.comments,
                    saves: insights.saved,
                    shares: insights.shares
                )
            }
        }
        .padding(18)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 1)
        }
    }

    private func interactionsGrid(_ insights: InstagramPostInsights) -> some View {
        let columns = [GridItem(.adaptive(minimum: 140), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 12) {
            DetailMetricTile(title: "Likes", value: insights.likes, icon: "heart.fill", tint: .pink)
            DetailMetricTile(title: "Comments", value: insights.comments, icon: "bubble.right.fill", tint: .blue)
            DetailMetricTile(title: "Saves", value: insights.saved, icon: "bookmark.fill", tint: .orange)
            DetailMetricTile(title: "Shares", value: insights.shares, icon: "arrowshape.turn.up.right.fill", tint: .teal)
        }
    }

    private var pendingInsightsCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "chart.bar")
                .foregroundStyle(.secondary)
            Text("Pull down or tap refresh to load Instagram insights.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(16)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 1)
        }
    }

    private var commentsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Comments", systemImage: "bubble.left.and.bubble.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                if !comments.isEmpty {
                    Text("\(comments.count)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }

                Spacer()

                if isLoadingComments {
                    ProgressView().controlSize(.small)
                }
            }

            if isLoadingComments && comments.isEmpty {
                Text("Loading comments…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else if let commentsError {
                Text(commentsError)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if comments.isEmpty {
                Text("No comments yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(comments.enumerated()), id: \.element.id) { index, comment in
                        if index > 0 {
                            Divider().opacity(0.45)
                        }
                        CommentRowView(comment: comment, isReply: false)
                        ForEach(comment.replies) { reply in
                            CommentRowView(comment: reply, isReply: true)
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 1)
        }
    }

    private func loadLocalAura() {
        guard let localPhoto else { return }
        let key = "\(localPhoto.id.uuidString)-\(localPhoto.updatedAt.timeIntervalSince1970)"
        if let cached = ThumbnailCache.shared.aura(forKey: key) {
            aura = cached
        }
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

private struct DetailMetricTile: View {
    let title: String
    let value: Int
    let icon: String
    let tint: Color

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.13), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(value.formatted())
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(.primary)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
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

private struct InteractionBreakdownBar: View {
    let likes: Int
    let comments: Int
    let saves: Int
    let shares: Int

    private var segments: [(Color, Int)] {
        [
            (.pink, likes),
            (.blue, comments),
            (.orange, saves),
            (.teal, shares)
        ].filter { $0.1 > 0 }
    }

    private var total: Int {
        max(1, likes + comments + saves + shares)
    }

    var body: some View {
        GeometryReader { proxy in
            let available = max(0, proxy.size.width - CGFloat(max(0, segments.count - 1)) * 3)
            HStack(spacing: 3) {
                if segments.isEmpty {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                } else {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                        let width = max(6, available * CGFloat(segment.1) / CGFloat(total))
                        Capsule()
                            .fill(segment.0.opacity(0.85))
                            .frame(width: width)
                    }
                }
            }
        }
        .frame(height: 7)
        .accessibilityHidden(true)
    }
}

private struct CommentRowView: View {
    let comment: InstagramComment
    let isReply: Bool

    private var initial: String {
        String(comment.username.prefix(1)).uppercased()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if isReply {
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: 2)
                    .padding(.leading, 12)
            }

            Circle()
                .fill(Color.primary.opacity(0.09))
                .frame(width: isReply ? 24 : 28, height: isReply ? 24 : 28)
                .overlay {
                    Text(initial)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("@\(comment.username)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text(comment.timestamp.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    Spacer()

                    if comment.likeCount > 0 {
                        HStack(spacing: 2) {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.pink.opacity(0.8))
                            Text("\(comment.likeCount)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Text(comment.text)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ScheduledPostQueueCard: View {
    let post: ScheduledInstagramPost
    let localPhoto: FramedPhoto?
    let galleryStore: GalleryStore

    @Environment(\.colorScheme) private var colorScheme

    private var statusColor: Color {
        switch post.status {
        case .scheduled: .orange
        case .publishing: .blue
        case .published: .green
        case .failed: .red
        }
    }

    private var statusTitle: String {
        switch post.status {
        case .scheduled: "Scheduled"
        case .publishing: "Publishing…"
        case .published: "Published"
        case .failed: "Failed"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let localPhoto {
                    ThumbnailImageView(
                        url: galleryStore.thumbnailURL(for: localPhoto),
                        cacheKey: "\(localPhoto.id.uuidString)-\(localPhoto.updatedAt.timeIntervalSince1970)"
                    )
                } else {
                    ZStack {
                        Rectangle().fill(.quaternary)
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 54, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 6, height: 6)
                        Text(statusTitle)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(statusColor)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(statusColor.opacity(0.12), in: Capsule())

                    Text(post.formatLabel)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: Capsule())

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }

                Label(
                    post.scheduledAt.formatted(date: .abbreviated, time: .shortened),
                    systemImage: "clock"
                )
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)

                if let error = post.lastError, post.status == .failed {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else {
                    Text(post.caption.isEmpty ? "No caption" : post.caption)
                        .font(.caption)
                        .foregroundStyle(post.caption.isEmpty ? .tertiary : .secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(14)
        .background(
            colorScheme == .dark ? Color(white: 0.11) : Color.white,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    post.status == .failed
                        ? Color.red.opacity(0.35)
                        : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06),
                    lineWidth: 1
                )
        }
    }
}

private struct ScheduledPostDetailView: View {
    @Bindable var store: PhotatoStore
    let scheduledPost: ScheduledInstagramPost
    let localPhoto: FramedPhoto?
    let galleryStore: GalleryStore

    @Environment(\.dismiss) private var dismiss
    @State private var scheduledDate: Date
    @State private var caption: String
    @State private var isSaving = false
    @State private var isPublishingNow = false
    @State private var isCancelling = false
    @State private var isConfirmingCancel = false
    @State private var actionError: String?

    init(
        store: PhotatoStore,
        scheduledPost: ScheduledInstagramPost,
        localPhoto: FramedPhoto?,
        galleryStore: GalleryStore
    ) {
        self.store = store
        self.scheduledPost = scheduledPost
        self.localPhoto = localPhoto
        self.galleryStore = galleryStore
        _scheduledDate = State(initialValue: scheduledPost.scheduledAt)
        _caption = State(initialValue: scheduledPost.caption)
    }

    private var isBusy: Bool {
        isSaving || isPublishingNow || isCancelling
    }

    private var hasChanges: Bool {
        abs(scheduledDate.timeIntervalSince(scheduledPost.scheduledAt)) > 30
            || caption.trimmingCharacters(in: .whitespacesAndNewlines) != scheduledPost.caption.trimmingCharacters(in: .whitespacesAndNewlines)
            || scheduledPost.status == .failed
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Group {
                        if let localPhoto {
                            ThumbnailImageView(
                                url: galleryStore.thumbnailURL(for: localPhoto),
                                cacheKey: "\(localPhoto.id.uuidString)-\(localPhoto.updatedAt.timeIntervalSince1970)"
                            )
                        } else {
                            ZStack {
                                Rectangle().fill(.quaternary)
                                Image(systemName: "photo")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(width: 56, height: 75)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        Text("@\(scheduledPost.username)")
                            .font(.subheadline.weight(.semibold))
                        Text("\(scheduledPost.formatLabel) · \(scheduledPost.stagedFiles.count) \(scheduledPost.stagedFiles.count == 1 ? "photo" : "photos") staged")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(scheduledPost.status == .failed ? "Failed to publish" : "Scheduled via Cloudflare Worker")
                            .font(.caption)
                            .foregroundStyle(scheduledPost.status == .failed ? .red : .orange)
                    }
                }
                .padding(.vertical, 4)

                if let err = scheduledPost.lastError, scheduledPost.status == .failed {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section("Schedule") {
                DatePicker(
                    "Publish Date",
                    selection: $scheduledDate,
                    in: Date().addingTimeInterval(60)...,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .disabled(isBusy)
            }

            Section {
                TextEditor(text: $caption)
                    .frame(minHeight: 110)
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

            if let actionError {
                Section {
                    Label(actionError, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    saveChanges()
                } label: {
                    HStack {
                        Spacer()
                        if isSaving {
                            ProgressView().controlSize(.small)
                            Text("Saving…")
                        } else {
                            Text(scheduledPost.status == .failed ? "Reschedule & Retry" : "Save Changes")
                                .font(.subheadline.weight(.semibold))
                        }
                        Spacer()
                    }
                }
                .disabled(isBusy || !hasChanges || caption.count > 2200)

                Button {
                    publishNow()
                } label: {
                    HStack {
                        Spacer()
                        if isPublishingNow {
                            ProgressView().controlSize(.small)
                            Text("Publishing Now…")
                        } else {
                            Image(systemName: "paperplane.fill")
                            Text("Publish Now")
                                .font(.subheadline.weight(.semibold))
                        }
                        Spacer()
                    }
                }
                .disabled(isBusy)
            }

            Section {
                Button(role: .destructive) {
                    isConfirmingCancel = true
                } label: {
                    HStack {
                        Spacer()
                        if isCancelling {
                            ProgressView().controlSize(.small)
                            Text("Cancelling…")
                        } else {
                            Label("Cancel Scheduled Post", systemImage: "trash")
                        }
                        Spacer()
                    }
                }
                .disabled(isBusy)
            } footer: {
                Text("Cancelling removes the job from your Cloudflare Worker and deletes its staged JPEGs from Backblaze B2.")
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("Scheduled Post")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .confirmationDialog(
            "Cancel Scheduled Post?",
            isPresented: $isConfirmingCancel,
            titleVisibility: .visible
        ) {
            Button("Cancel Schedule", role: .destructive) {
                cancelSchedule()
            }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("This cancels the scheduled Instagram post and deletes its staged photos from Backblaze B2.")
        }
    }

    private func saveChanges() {
        isSaving = true
        actionError = nil
        let targetDate = scheduledDate
        let targetCaption = caption
        Task {
            defer { isSaving = false }
            do {
                _ = try await store.updateScheduledPost(
                    id: scheduledPost.id,
                    scheduledAt: targetDate,
                    caption: targetCaption
                )
                dismiss()
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func publishNow() {
        isPublishingNow = true
        actionError = nil
        Task {
            defer { isPublishingNow = false }
            do {
                _ = try await store.publishScheduledPostNow(id: scheduledPost.id)
                dismiss()
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func cancelSchedule() {
        isCancelling = true
        actionError = nil
        Task {
            defer { isCancelling = false }
            do {
                try await store.cancelScheduledPost(id: scheduledPost.id)
                dismiss()
            } catch {
                actionError = error.localizedDescription
            }
        }
    }
}
