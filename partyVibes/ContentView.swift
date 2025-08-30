//
//  ContentView.swift
//  partyVibes
//
//  Created by Kevin Zmijewski on 8/30/25.
//

import SwiftUI
import Combine
import MediaPlayer

@MainActor
final class MusicPlayerViewModel: ObservableObject {
    enum AuthorizationState {
        case notDetermined
        case denied
        case authorized
        case restricted
    }

    @Published var authorization: AuthorizationState = .notDetermined
    @Published var songs: [MPMediaItem] = []
    @Published var nowPlayingItem: MPMediaItem?
    @Published var playbackState: MPMusicPlaybackState = .stopped
    @Published var isShuffling: Bool = true

    private let player = MPMusicPlayerController.applicationMusicPlayer
    private var hasBegunNotifications = false

    init() {
        mapAuthorization(MPMediaLibrary.authorizationStatus())
        setupPlayer()
        if authorization == .authorized {
            loadLibrary()
        }
    }

    deinit {
        if hasBegunNotifications {
            NotificationCenter.default.removeObserver(self)
            player.endGeneratingPlaybackNotifications()
        }
    }

    func requestAuthorization() async {
        let status = await MPMediaLibrary.requestAuthorization()
        mapAuthorization(status)
        if authorization == .authorized {
            loadLibrary()
        }
    }

    private func mapAuthorization(_ status: MPMediaLibraryAuthorizationStatus) {
        switch status {
        case .authorized: authorization = .authorized
        case .denied: authorization = .denied
        case .restricted: authorization = .restricted
        case .notDetermined: authorization = .notDetermined
        @unknown default: authorization = .denied
        }
    }

    private func setupPlayer() {
        player.repeatMode = .all
        // Start with system shuffle on to mirror initial isShuffling = true,
        // but we'll manage randomness ourselves in nextTrack to ensure behavior.
        player.shuffleMode = .songs
        isShuffling = player.shuffleMode != .off

        NotificationCenter.default.addObserver(self, selector: #selector(handlePlaybackStateChange), name: .MPMusicPlayerControllerPlaybackStateDidChange, object: player)
        NotificationCenter.default.addObserver(self, selector: #selector(handleNowPlayingItemChange), name: .MPMusicPlayerControllerNowPlayingItemDidChange, object: player)
        player.beginGeneratingPlaybackNotifications()
        hasBegunNotifications = true

        playbackState = player.playbackState
        nowPlayingItem = player.nowPlayingItem
    }

    private func loadLibrary() {
        // Fetch only locally available songs (exclude cloud-only items).
        let query = MPMediaQuery.songs()
        let items = query.items ?? []
        songs = items.filter { !$0.isCloudItem }
            .sorted { (a, b) in
                let artistA = a.artist ?? ""
                let artistB = b.artist ?? ""
                if artistA == artistB {
                    return (a.title ?? "") < (b.title ?? "")
                }
                return artistA < artistB
            }

        if !songs.isEmpty {
            let collection = MPMediaItemCollection(items: songs)
            player.setQueue(with: collection)
            player.shuffleMode = isShuffling ? .songs : .off
        }
    }

    func play(item: MPMediaItem? = nil) {
        if let item {
            // Ensure our queue contains all songs, then jump to selection.
            if player.nowPlayingItem == nil || songs.isEmpty {
                let collection = MPMediaItemCollection(items: songs)
                player.setQueue(with: collection)
                player.shuffleMode = isShuffling ? .songs : .off
            }
            player.nowPlayingItem = item
        }
        player.play()
    }

    func pause() {
        player.pause()
    }

    func togglePlayPause() {
        switch playbackState {
        case .playing: pause()
        default: play()
        }
    }

    func nextTrack() {
        guard !songs.isEmpty else { return }

        if isShuffling {
            // Manual random next to guarantee randomness.
            let currentID = player.nowPlayingItem?.persistentID
            let candidates = songs.filter { $0.persistentID != currentID }
            if let next = (candidates.isEmpty ? songs.randomElement() : candidates.randomElement()) {
                player.nowPlayingItem = next
                player.play()
            }
        } else {
            player.skipToNextItem()
            if playbackState != .playing {
                player.play()
            }
        }
    }

    func previousTrack() {
        // Keep standard behavior for previous.
        player.skipToPreviousItem()
        if playbackState != .playing {
            player.play()
        }
    }

    func toggleShuffle() {
        let current = player.nowPlayingItem
        isShuffling.toggle()

        if isShuffling {
            // We manage randomness in nextTrack; keep system shuffle off to avoid conflicts.
            player.shuffleMode = .off
        } else {
            // Disable shuffle and rebuild the queue in deterministic order.
            player.shuffleMode = .off

            // Rebuild queue in our sorted order and re-anchor on the current song.
            if !songs.isEmpty {
                let collection = MPMediaItemCollection(items: songs)
                player.setQueue(with: collection)

                if let current, let match = songs.first(where: { $0.persistentID == current.persistentID }) {
                    player.nowPlayingItem = match
                }
            }
        }
    }

    @objc private func handlePlaybackStateChange() {
        playbackState = player.playbackState
    }

    @objc private func handleNowPlayingItemChange() {
        nowPlayingItem = player.nowPlayingItem
    }
}

struct ContentView: View {
    @StateObject private var viewModel = MusicPlayerViewModel()

    var body: some View {
        NavigationStack {
            Group {
                switch viewModel.authorization {
                case .notDetermined:
                    RequestAccessView {
                        await viewModel.requestAuthorization()
                    }

                case .denied, .restricted:
                    AccessDeniedView()

                case .authorized:
                    if viewModel.songs.isEmpty {
                        EmptyLibraryView()
                    } else {
                        SongsListView(
                            songs: viewModel.songs,
                            nowPlaying: viewModel.nowPlayingItem,
                            onSelect: { item in
                                viewModel.play(item: item)
                            }
                        )
                    }
                }
            }
            .navigationTitle("Party Vibes")
            .toolbarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                if viewModel.authorization == .authorized && !viewModel.songs.isEmpty {
                    NowPlayingBar(
                        item: viewModel.nowPlayingItem,
                        isPlaying: viewModel.playbackState == .playing,
                        isShuffling: viewModel.isShuffling,
                        playPause: viewModel.togglePlayPause,
                        previous: viewModel.previousTrack,
                        next: viewModel.nextTrack,
                        toggleShuffle: viewModel.toggleShuffle
                    )
                    .background(.ultraThinMaterial)
                    .shadow(color: Color.black.opacity(0.1), radius: 8, y: -1)
                }
            }
        }
    }
}

// MARK: - Subviews

private struct RequestAccessView: View {
    let request: () async -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "music.note.list")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("Access Your Music")
                .font(.title2).bold()
            Text("To play songs from your device, allow access to your music library.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
            Button {
                Task { await request() }
            } label: {
                Label("Allow Music Access", systemImage: "checkmark.shield")
                    .font(.headline)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Color.accentColor))
                    .foregroundStyle(.white)
            }
            .padding(.top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}

private struct AccessDeniedView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.slash")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("Access Denied")
                .font(.title2).bold()
            Text("Enable Music access in Settings to play songs from your library.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}

private struct EmptyLibraryView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "music.note")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("No Local Music Found")
                .font(.title2).bold()
            Text("Add songs to your device or download tracks to your library to play them here.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}

private struct SongsListView: View {
    let songs: [MPMediaItem]
    let nowPlaying: MPMediaItem?
    let onSelect: (MPMediaItem) -> Void

    var body: some View {
        List {
            ForEach(songs, id: \.persistentID) { (item: MPMediaItem) in
                Button {
                    onSelect(item)
                } label: {
                    HStack(spacing: 12) {
                        ArtworkView(item: item, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title ?? "Unknown Title")
                                .font(.headline)
                                .lineLimit(1)
                            Text(item.artist ?? "Unknown Artist")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if item.persistentID == nowPlaying?.persistentID {
                            Image(systemName: "speaker.wave.2.fill")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
    }
}

private struct NowPlayingBar: View {
    let item: MPMediaItem?
    let isPlaying: Bool
    let isShuffling: Bool
    let playPause: () -> Void
    let previous: () -> Void
    let next: () -> Void
    let toggleShuffle: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Divider()
            HStack(spacing: 12) {
                ArtworkView(item: item, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item?.title ?? "Nothing Playing")
                        .font(.subheadline).bold()
                        .lineLimit(1)
                    Text(item?.artist ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                HStack(spacing: 16) {
                    Button(action: toggleShuffle) {
                        Image(systemName: "shuffle")
                            .symbolVariant(isShuffling ? .fill : .none)
                    }
                    .tint(isShuffling ? .accentColor : .secondary)
                    .accessibilityLabel(isShuffling ? "Shuffle On" : "Shuffle Off")
                    .accessibilityValue(isShuffling ? "On" : "Off")

                    Button(action: previous) {
                        Image(systemName: "backward.fill")
                    }
                    Button(action: playPause) {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                    }
                    Button(action: next) {
                        Image(systemName: "forward.fill")
                    }
                }
                .font(.headline)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .background(.ultraThinMaterial)
    }
}

private struct ArtworkView: View {
    let item: MPMediaItem?
    let size: CGFloat

    var body: some View {
        Group {
            if let artwork = item?.artwork, let image = artwork.image(at: CGSize(width: size * 2, height: size * 2)) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .resizable()
                    .scaledToFit()
                    .padding(10)
                    .foregroundStyle(.secondary)
                    .background(Color.secondary.opacity(0.15))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

#Preview {
    ContentView()
}
