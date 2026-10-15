import Foundation
import MediaPlayer
import MusicKit

struct NativeMusicKitProvider: MusicLibraryProvider {
    let displayName = "Native MusicKit"

    func requestAccess() async -> ProviderDiagnostics {
        let authorizationStatus = await MusicAuthorization.request()
        let mediaPlayerAuthorizationStatus = await requestMediaPlayerAuthorization()

        return ProviderDiagnostics(
            authorizationStatus: authorizationStatus.displayName,
            subscriptionStatus: "Unknown",
            mediaPlayerAuthorizationStatus: mediaPlayerAuthorizationStatus.displayName,
            mediaPlayerPlaylistCount: nil,
            mediaPlayerSongCount: nil,
            lastErrorMessage: authorizationStatus == .authorized ? nil : "MusicKit access has not been granted.",
            recoverySuggestion: nil
        )
    }

    func loadLibrary() async throws -> LibrarySnapshot {
        guard MusicAuthorization.currentStatus == .authorized else {
            return LibrarySnapshot(
                playlists: [],
                songsByPlaylistID: [:],
                tracksByPlaylistID: [:],
                allSongCount: 0,
                diagnostics: ProviderDiagnostics(
                    authorizationStatus: MusicAuthorization.currentStatus.displayName,
                    subscriptionStatus: "Unknown",
                    mediaPlayerAuthorizationStatus: MPMediaLibrary.authorizationStatus().displayName,
                    mediaPlayerPlaylistCount: nil,
                    mediaPlayerSongCount: nil,
                    lastErrorMessage: "MusicKit access has not been granted.",
                    recoverySuggestion: nil
                )
            )
        }

        do {
            let diagnostics = try await diagnostics()
            let library = try await fetchLibrary()

            return LibrarySnapshot(
                playlists: library.playlists,
                songsByPlaylistID: library.songsByPlaylistID,
                tracksByPlaylistID: library.tracksByPlaylistID,
                allSongCount: try await fetchSongCount(),
                diagnostics: diagnostics
            )
        } catch {
            return LibrarySnapshot(
                playlists: [],
                songsByPlaylistID: [:],
                tracksByPlaylistID: [:],
                allSongCount: 0,
                diagnostics: ProviderDiagnostics(
                    authorizationStatus: MusicAuthorization.currentStatus.displayName,
                    subscriptionStatus: "Unknown",
                    mediaPlayerAuthorizationStatus: MPMediaLibrary.authorizationStatus().displayName,
                    mediaPlayerPlaylistCount: MPMediaQuery.playlists().collections?.count ?? 0,
                    mediaPlayerSongCount: MPMediaQuery.songs().items?.count ?? 0,
                    lastErrorMessage: userFacingMessage(for: error),
                    recoverySuggestion: recoverySuggestion(for: error)
                )
            )
        }
    }

    private func requestMediaPlayerAuthorization() async -> MPMediaLibraryAuthorizationStatus {
        await withCheckedContinuation { continuation in
            MPMediaLibrary.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    private func diagnostics() async throws -> ProviderDiagnostics {
        let subscription = try await MusicSubscription.current

        return ProviderDiagnostics(
            authorizationStatus: MusicAuthorization.currentStatus.displayName,
            subscriptionStatus: [
                subscription.canPlayCatalogContent ? "Can play catalog" : "Cannot play catalog",
                subscription.hasCloudLibraryEnabled ? "Cloud library on" : "Cloud library off",
                subscription.canBecomeSubscriber ? "Can subscribe" : "Already subscribed or unavailable"
            ].joined(separator: " | "),
            mediaPlayerAuthorizationStatus: MPMediaLibrary.authorizationStatus().displayName,
            mediaPlayerPlaylistCount: MPMediaQuery.playlists().collections?.count ?? 0,
            mediaPlayerSongCount: MPMediaQuery.songs().items?.count ?? 0,
            lastErrorMessage: nil,
            recoverySuggestion: nil
        )
    }

    private func fetchLibrary() async throws -> (
        playlists: [PlaylistSummary],
        songsByPlaylistID: [String: [SongSummary]],
        tracksByPlaylistID: [String: [Track]]
    ) {
        var playlistItems: [Playlist] = []
        var offset = 0
        let pageSize = 100

        while true {
            var request = MusicLibraryRequest<Playlist>()
            request.includeOnlyDownloadedContent = false
            request.limit = pageSize
            request.offset = offset

            let response = try await request.response()
            playlistItems.append(contentsOf: response.items)

            guard response.items.count == pageSize else {
                break
            }

            offset += response.items.count
        }

        var playlists: [PlaylistSummary] = []
        var songsByPlaylistID: [String: [SongSummary]] = [:]
        var tracksByPlaylistID: [String: [Track]] = [:]

        for playlist in playlistItems {
            let detailedPlaylist = try await playlist.with([.tracks])
            let tracks = Array(detailedPlaylist.tracks ?? [])
            let songs = tracks.map(Self.songSummary)
            let playlistID = playlist.id.rawValue

            playlists.append(
                PlaylistSummary(
                    id: playlistID,
                    name: playlist.name,
                    songCount: songs.count
                )
            )
            songsByPlaylistID[playlistID] = songs
            tracksByPlaylistID[playlistID] = tracks
        }

        return (
            playlists.sorted { lhs, rhs in
                lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            },
            songsByPlaylistID,
            tracksByPlaylistID
        )
    }

    private func fetchSongCount() async throws -> Int {
        var offset = 0
        var total = 0
        let pageSize = 100

        while true {
            var request = MusicLibraryRequest<Song>()
            request.includeOnlyDownloadedContent = false
            request.limit = pageSize
            request.offset = offset

            let response = try await request.response()
            let pageCount = response.items.count

            total += pageCount

            guard pageCount == pageSize else {
                return total
            }

            offset += pageCount
        }
    }

    private static func songSummary(for track: Track) -> SongSummary {
        SongSummary(
            id: track.id.rawValue,
            title: track.title,
            artist: track.artistName,
            album: track.albumTitle ?? "Unknown Album",
            duration: track.duration ?? 0,
            playbackStoreID: Self.playbackStoreID(for: track),
            isCloudItem: true
        )
    }

    private static func playbackStoreID(for track: Track) -> String {
        guard let playParameters = track.playParameters,
              let data = try? JSONEncoder().encode(playParameters),
              let object = try? JSONSerialization.jsonObject(with: data) else {
            return track.id.rawValue
        }

        return catalogID(in: object) ?? track.id.rawValue
    }

    private static func catalogID(in object: Any) -> String? {
        if let dictionary = object as? [String: Any] {
            for (key, value) in dictionary {
                let normalizedKey = key.lowercased()
                if normalizedKey.contains("catalog") && normalizedKey.contains("id"),
                   let string = value as? String,
                   !string.isEmpty {
                    return string
                }

                if normalizedKey == "id",
                   let string = value as? String,
                   !string.hasPrefix("i."),
                   !string.isEmpty {
                    return string
                }
            }

            for value in dictionary.values {
                if let nestedID = catalogID(in: value) {
                    return nestedID
                }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let nestedID = catalogID(in: value) {
                    return nestedID
                }
            }
        }

        return nil
    }

    private func userFacingMessage(for error: Error) -> String {
        if let tokenError = error as? MusicTokenRequestError {
            switch tokenError {
            case .privacyAcknowledgementRequired:
                return "Apple Music needs a privacy acknowledgement before MusicKit can read this library."
            case .userNotSignedIn:
                return "No Apple Music account is signed in for MusicKit on this device."
            case .permissionDenied:
                return "MusicKit permission was denied."
            case .userTokenRevoked:
                return "MusicKit access was revoked for this app."
            case .developerTokenRequestFailed:
                return "MusicKit could not create a developer token for this app."
            case .userTokenRequestFailed:
                return "MusicKit could not create a user token for the signed-in Apple Music account."
            case .unknown:
                return "MusicKit returned an unknown token error."
            @unknown default:
                return "MusicKit returned a token error: \(tokenError.localizedDescription)"
            }
        }

        if let subscriptionError = error as? MusicSubscription.Error {
            switch subscriptionError {
            case .privacyAcknowledgementRequired:
                return "Apple Music needs a privacy acknowledgement before subscription and library status can be checked."
            case .permissionDenied:
                return "MusicKit permission was denied before subscription status could be checked."
            case .unknown:
                return "MusicKit could not read subscription status."
            @unknown default:
                return "MusicKit returned a subscription error: \(subscriptionError.localizedDescription)"
            }
        }

        return "MusicKit library request failed: \(error.localizedDescription)"
    }

    private func recoverySuggestion(for error: Error) -> String? {
        if let tokenError = error as? MusicTokenRequestError,
           tokenError == .privacyAcknowledgementRequired {
            return privacyAcknowledgementRecoverySuggestion
        }

        if let subscriptionError = error as? MusicSubscription.Error,
           subscriptionError == .privacyAcknowledgementRequired {
            return privacyAcknowledgementRecoverySuggestion
        }

        return nil
    }

    private var privacyAcknowledgementRecoverySuggestion: String {
        "Open the Apple Music app on this device, sign in with the Apple Music subscription account under Media & Purchases if prompted, accept any Apple Music privacy or terms screen, then return here and tap Refresh."
    }
}

private extension MusicAuthorization.Status {
    var displayName: String {
        switch self {
        case .authorized:
            "Authorized"
        case .denied:
            "Denied"
        case .notDetermined:
            "Not determined"
        case .restricted:
            "Restricted"
        @unknown default:
            "Unknown"
        }
    }
}

private extension MPMediaLibraryAuthorizationStatus {
    var displayName: String {
        switch self {
        case .authorized:
            "Authorized"
        case .denied:
            "Denied"
        case .notDetermined:
            "Not determined"
        case .restricted:
            "Restricted"
        @unknown default:
            "Unknown"
        }
    }
}
