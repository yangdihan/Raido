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
                artists: [],
                albumsByArtistID: [:],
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
            async let playlistItems = fetchLibraryItems(Playlist.self)
            async let artistItems = fetchLibraryItems(Artist.self)
            async let albumItems = fetchLibraryItems(Album.self)
            let (playlists, artists, albums) = try await (playlistItems, artistItems, albumItems)
            let indexedAlbums = Self.indexAlbums(albums, artists: artists)

            return LibrarySnapshot(
                playlists: playlists.map(Self.playlistSummary).sorted {
                    $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                },
                artists: indexedAlbums.artists,
                albumsByArtistID: indexedAlbums.albumsByArtistID,
                diagnostics: diagnostics
            )
        } catch {
            return LibrarySnapshot(
                playlists: [],
                artists: [],
                albumsByArtistID: [:],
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

    func loadCollection(_ collection: PlaylistSummary) async throws -> LoadedCollection {
        if collection.id.hasPrefix("library-album:") {
            let albumID = String(collection.id.dropFirst("library-album:".count))
            var request = MusicLibraryRequest<Album>()
            request.filter(matching: \.id, equalTo: MusicItemID(albumID))
            guard let album = try await request.response().items.first else {
                throw CollectionLoadingError.notFound
            }
            let detailedAlbum = try await album.with([.tracks])
            let tracks = try await Self.allTracks(in: detailedAlbum.tracks)
            return LoadedCollection(
                summary: PlaylistSummary(
                    id: collection.id,
                    name: detailedAlbum.title,
                    songCount: detailedAlbum.trackCount,
                    descriptionText: detailedAlbum.editorialNotes?.standard
                        ?? detailedAlbum.editorialNotes?.short
                ),
                tracks: tracks,
                songs: tracks.map(Self.songSummary)
            )
        }

        var request = MusicLibraryRequest<Playlist>()
        request.filter(matching: \.id, equalTo: MusicItemID(collection.id))
        guard let playlist = try await request.response().items.first else {
            throw CollectionLoadingError.notFound
        }
        let detailedPlaylist = try await playlist.with([.tracks])
        let tracks = try await Self.allTracks(in: detailedPlaylist.tracks)
        return LoadedCollection(
            summary: PlaylistSummary(
                id: collection.id,
                name: detailedPlaylist.name,
                songCount: tracks.count,
                descriptionText: Self.descriptionText(for: detailedPlaylist)
                    ?? Self.descriptionText(for: playlist),
                curatorName: detailedPlaylist.curatorName ?? playlist.curatorName,
                isAppleEditorial: (detailedPlaylist.kind ?? playlist.kind) == .editorial,
                catalogID: Self.catalogPlaylistID(for: detailedPlaylist)
                    ?? Self.catalogPlaylistID(for: playlist)
            ),
            tracks: tracks,
            songs: tracks.map(Self.songSummary)
        )
    }

    func catalogPlaylistMetadata(for playlist: PlaylistSummary) async -> PlaylistCatalogMetadata? {
        guard let catalogID = playlist.catalogID else { return nil }
        let request = MusicCatalogResourceRequest<Playlist>(
            matching: \.id,
            equalTo: MusicItemID(catalogID)
        )
        guard let catalogPlaylist = try? await request.response().items.first,
              catalogPlaylist.id.rawValue == catalogID else { return nil }
        return PlaylistCatalogMetadata(
            descriptionText: Self.descriptionText(for: catalogPlaylist),
            curatorName: catalogPlaylist.curatorName,
            isAppleEditorial: catalogPlaylist.kind == .editorial
        )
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

    private func fetchLibraryItems<Item: MusicLibraryRequestable>(_ type: Item.Type) async throws -> [Item] {
        var items: [Item] = []
        var offset = 0
        let pageSize = 100

        while true {
            var request = MusicLibraryRequest<Item>()
            request.includeOnlyDownloadedContent = false
            request.limit = pageSize
            request.offset = offset

            let response = try await request.response()
            items.append(contentsOf: response.items)

            guard response.items.count == pageSize else {
                break
            }

            offset += response.items.count
        }
        return items
    }

    private static func allTracks(in firstBatch: MusicItemCollection<Track>?) async throws -> [Track] {
        guard var batch = firstBatch else { return [] }
        var tracks = Array(batch)
        while batch.hasNextBatch {
            try Task.checkCancellation()
            guard let next = try await batch.nextBatch(limit: 100), !next.isEmpty else { break }
            tracks.append(contentsOf: next)
            batch = next
        }
        return tracks
    }

    private static func playlistSummary(_ playlist: Playlist) -> PlaylistSummary {
        PlaylistSummary(
            id: playlist.id.rawValue,
            name: playlist.name,
            songCount: nil,
            descriptionText: descriptionText(for: playlist),
            curatorName: playlist.curatorName,
            isAppleEditorial: playlist.kind == .editorial,
            catalogID: catalogPlaylistID(for: playlist)
        )
    }

    private static func indexAlbums(
        _ albums: [Album], artists libraryArtists: [Artist]
    ) -> (artists: [PlaylistSummary], albumsByArtistID: [String: [PlaylistSummary]]) {
        var artistsByName: [String: PlaylistSummary] = [:]
        for artist in libraryArtists {
            let key = SongMetadataNormalizer.normalize(artist.name)
            artistsByName[key] = PlaylistSummary(
                id: "library-artist:\(artist.id.rawValue)",
                name: artist.name,
                songCount: nil
            )
        }
        var albumsByArtistID: [String: [PlaylistSummary]] = [:]
        for album in albums {
            let key = SongMetadataNormalizer.normalize(album.artistName)
            let artist = artistsByName[key] ?? PlaylistSummary(
                id: "library-artist:name:\(key)",
                name: album.artistName,
                songCount: nil
            )
            artistsByName[key] = artist
            albumsByArtistID[artist.id, default: []].append(PlaylistSummary(
                id: "library-album:\(album.id.rawValue)",
                name: album.title,
                songCount: album.trackCount
            ))
        }
        for artistID in albumsByArtistID.keys {
            albumsByArtistID[artistID]?.sort {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
        let artists = artistsByName.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        return (artists, albumsByArtistID)
    }

    private enum CollectionLoadingError: LocalizedError {
        case notFound

        var errorDescription: String? {
            "The selected Apple Music collection is no longer in the library."
        }
    }

    private static func songSummary(for track: Track) -> SongSummary {
        let composer: String?
        switch track {
        case .song(let song): composer = song.composerName
        case .musicVideo: composer = nil
        @unknown default: composer = nil
        }
        return SongSummary(
            id: track.id.rawValue,
            title: track.title,
            artist: track.artistName,
            composer: composer,
            genres: track.genreNames,
            album: track.albumTitle ?? "Unknown Album",
            duration: track.duration ?? 0,
            playbackStoreID: Self.playbackStoreID(for: track),
            isCloudItem: true
        )
    }

    private static func descriptionText(for playlist: Playlist) -> String? {
        for candidate in [playlist.standardDescription, playlist.shortDescription].compactMap({ $0 }) {
            var text = candidate.replacingOccurrences(
                of: #"(?i)<br\s*/?>|</p>"#,
                with: "\n",
                options: .regularExpression
            )
            text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            for (entity, decoded) in [
                ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"),
                ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")
            ] {
                text = text.replacingOccurrences(of: entity, with: decoded)
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return nil
    }

    private static func catalogPlaylistID(for playlist: Playlist) -> String? {
        let candidates = [playlist.id.rawValue, playlist.url?.lastPathComponent].compactMap { $0 }
        if let id = candidates.first(where: { $0.hasPrefix("pl.") }) { return id }
        guard let playParameters = playlist.playParameters,
              let data = try? JSONEncoder().encode(playParameters),
              let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return catalogPlaylistID(in: object)
    }

    private static func catalogPlaylistID(in object: Any) -> String? {
        if let dictionary = object as? [String: Any] {
            for (key, value) in dictionary {
                if key.lowercased() == "catalogid",
                   let id = value as? String,
                   id.hasPrefix("pl.") { return id }
            }
            for value in dictionary.values {
                if let id = catalogPlaylistID(in: value) { return id }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let id = catalogPlaylistID(in: value) { return id }
            }
        }
        return nil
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
