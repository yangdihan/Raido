import Foundation
import MusicKit

struct PlaylistSummary: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let songCount: Int?
    let descriptionText: String?
    let curatorName: String?
    let isAppleEditorial: Bool
    let catalogID: String?

    init(
        id: String,
        name: String,
        songCount: Int?,
        descriptionText: String? = nil,
        curatorName: String? = nil,
        isAppleEditorial: Bool = false,
        catalogID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.songCount = songCount
        self.descriptionText = descriptionText
        self.curatorName = curatorName
        self.isAppleEditorial = isAppleEditorial
        self.catalogID = catalogID
    }
}

struct PlaylistCatalogMetadata {
    let descriptionText: String?
    let curatorName: String?
    let isAppleEditorial: Bool
}

struct SongSummary: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let artist: String
    let composer: String?
    let genres: [String]
    let album: String
    let duration: TimeInterval
    let playbackStoreID: String
    let isCloudItem: Bool
}

enum SongMetadataNormalizer {
    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let allowedCharacters = CharacterSet.letters.union(.decimalDigits)

    static func normalize(_ value: String) -> String {
        let compatible = value.precomposedStringWithCompatibilityMapping
        let folded = compatible.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: locale
        )
        let words = folded.unicodeScalars.map { scalar in
            allowedCharacters.contains(scalar) ? Character(String(scalar)) : " "
        }
        return String(words).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

struct SongIdentity: Hashable, CustomStringConvertible {
    private enum Storage: Hashable {
        case appleMusicID(String)
        case normalizedMetadata(title: String, artist: String)
    }

    private let storage: Storage

    init(_ song: SongSummary) {
        let stableID = song.id.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stableID.isEmpty {
            storage = .appleMusicID(stableID)
        } else {
            storage = .normalizedMetadata(
                title: SongMetadataNormalizer.normalize(song.title),
                artist: SongMetadataNormalizer.normalize(song.artist)
            )
        }
    }

    var description: String {
        switch storage {
        case .appleMusicID(let id):
            "id:\(id)"
        case .normalizedMetadata(let title, let artist):
            "metadata:\(title)|\(artist)"
        }
    }
}

struct CollectionSongMatch {
    let index: Int
    let method: String
}

enum CollectionSongMatcher {
    static func match(_ playingSong: SongSummary, in songs: [SongSummary]) -> CollectionSongMatch? {
        let playingIDs = Set([playingSong.id, playingSong.playbackStoreID].filter { !$0.isEmpty })
        for (index, song) in songs.enumerated() {
            let candidateIDs = Set([song.id, song.playbackStoreID].filter { !$0.isEmpty })
            if !playingIDs.isDisjoint(with: candidateIDs) {
                return CollectionSongMatch(index: index, method: playingSong.id == song.id ? "MusicKit ID" : "播放目录 ID")
            }
        }

        let title = SongMetadataNormalizer.normalize(playingSong.title)
        let artist = SongMetadataNormalizer.normalize(playingSong.artist)
        let album = SongMetadataNormalizer.normalize(playingSong.album)
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        let titleArtistMatches = songs.enumerated().filter {
            SongMetadataNormalizer.normalize($0.element.title) == title
                && SongMetadataNormalizer.normalize($0.element.artist) == artist
        }
        let exactAlbumMatches = titleArtistMatches.filter {
            SongMetadataNormalizer.normalize($0.element.album) == album
        }
        if let first = exactAlbumMatches.first {
            return CollectionSongMatch(index: first.offset, method: "歌名＋艺人＋专辑")
        }
        if titleArtistMatches.count == 1, let only = titleArtistMatches.first {
            return CollectionSongMatch(index: only.offset, method: "唯一的歌名＋艺人")
        }
        return nil
    }
}

struct DJTransitionKey: Hashable, CustomStringConvertible {
    let currentSong: SongIdentity
    let nextSong: SongIdentity

    init(currentSong: SongSummary, nextSong: SongSummary) {
        self.currentSong = SongIdentity(currentSong)
        self.nextSong = SongIdentity(nextSong)
    }

    var description: String {
        "\(currentSong)->\(nextSong)"
    }
}

struct ProviderDiagnostics: Equatable {
    var authorizationStatus: String
    var subscriptionStatus: String
    var mediaPlayerAuthorizationStatus: String?
    var mediaPlayerPlaylistCount: Int?
    var mediaPlayerSongCount: Int?
    var lastErrorMessage: String?
    var recoverySuggestion: String?

    static let empty = ProviderDiagnostics(
        authorizationStatus: "Unknown",
        subscriptionStatus: "Unknown",
        mediaPlayerAuthorizationStatus: nil,
        mediaPlayerPlaylistCount: nil,
        mediaPlayerSongCount: nil,
        lastErrorMessage: nil,
        recoverySuggestion: nil
    )
}

struct LibrarySnapshot {
    let playlists: [PlaylistSummary]
    let artists: [PlaylistSummary]
    let albumsByArtistID: [String: [PlaylistSummary]]
    let diagnostics: ProviderDiagnostics
}

struct LoadedCollection {
    let summary: PlaylistSummary
    let tracks: [Track]
    let songs: [SongSummary]
}

struct PlaybackQueueState: Equatable {
    private(set) var selectedPlaylist: PlaylistSummary?
    private(set) var songs: [SongSummary] = []
    private(set) var currentIndex = 0
    private var synchronizedCurrentSong: SongSummary?
    private var synchronizedNextSong: SongSummary?
    private var playbackItemUnavailable = false

    var hasPlaybackSynchronization: Bool {
        synchronizedCurrentSong != nil || playbackItemUnavailable
    }

    var currentSong: SongSummary? {
        if playbackItemUnavailable { return nil }
        if let synchronizedCurrentSong {
            return synchronizedCurrentSong
        }

        guard songs.indices.contains(currentIndex) else {
            return nil
        }

        return songs[currentIndex]
    }

    var nextSong: SongSummary? {
        if playbackItemUnavailable { return nil }
        if synchronizedCurrentSong != nil {
            return synchronizedNextSong
        }

        let nextIndex = currentIndex + 1

        guard songs.indices.contains(nextIndex) else {
            return nil
        }

        return songs[nextIndex]
    }

    mutating func selectPlaylist(_ playlist: PlaylistSummary, songs newSongs: [SongSummary]) {
        selectedPlaylist = playlist
        songs = newSongs
        currentIndex = 0
        synchronizedCurrentSong = nil
        synchronizedNextSong = nil
        playbackItemUnavailable = false
    }

    mutating func selectSong(_ song: SongSummary) {
        guard let index = songs.firstIndex(of: song) else {
            return
        }

        currentIndex = index
        synchronizedCurrentSong = nil
        synchronizedNextSong = nil
        playbackItemUnavailable = false
    }

    mutating func synchronizePlayback(currentSong: SongSummary, nextSong: SongSummary?, queueIndex: Int? = nil) {
        playbackItemUnavailable = false
        synchronizedCurrentSong = currentSong
        synchronizedNextSong = nextSong

        if let queueIndex,
           songs.indices.contains(queueIndex),
           SongIdentity(songs[queueIndex]) == SongIdentity(currentSong) {
            currentIndex = queueIndex
        } else if let index = songs.firstIndex(where: { SongIdentity($0) == SongIdentity(currentSong) }) {
            currentIndex = index
        }
    }

    mutating func clearPlaybackSynchronization() {
        synchronizedCurrentSong = nil
        synchronizedNextSong = nil
        playbackItemUnavailable = false
    }

    mutating func markPlaybackItemUnavailable() {
        synchronizedCurrentSong = nil
        synchronizedNextSong = nil
        playbackItemUnavailable = true
    }

    mutating func clear() {
        selectedPlaylist = nil
        songs = []
        currentIndex = 0
        synchronizedCurrentSong = nil
        synchronizedNextSong = nil
        playbackItemUnavailable = false
    }
}

protocol MusicLibraryProvider {
    var displayName: String { get }

    func requestAccess() async -> ProviderDiagnostics
    func loadLibrary() async throws -> LibrarySnapshot
    func loadCollection(_ collection: PlaylistSummary) async throws -> LoadedCollection
    func catalogPlaylistMetadata(for playlist: PlaylistSummary) async -> PlaylistCatalogMetadata?
}

protocol TTSService {
    func speak(
        _ text: String,
        openRouterAPIKey: String,
        personality: DJPersonalityProfile,
        systemDuckingEnabled: Bool
    ) async throws
}
