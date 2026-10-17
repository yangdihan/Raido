import Foundation
import MusicKit

struct PlaylistSummary: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let songCount: Int
}

struct SongSummary: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let artist: String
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
    let songsByPlaylistID: [String: [SongSummary]]
    let tracksByPlaylistID: [String: [Track]]
    let allSongCount: Int
    let diagnostics: ProviderDiagnostics
}

struct PlaybackQueueState: Equatable {
    private(set) var selectedPlaylist: PlaylistSummary?
    private(set) var songs: [SongSummary] = []
    private(set) var currentIndex = 0
    private var synchronizedCurrentSong: SongSummary?
    private var synchronizedNextSong: SongSummary?

    var currentSong: SongSummary? {
        if let synchronizedCurrentSong {
            return synchronizedCurrentSong
        }

        guard songs.indices.contains(currentIndex) else {
            return nil
        }

        return songs[currentIndex]
    }

    var nextSong: SongSummary? {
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
    }

    mutating func selectSong(_ song: SongSummary) {
        guard let index = songs.firstIndex(of: song) else {
            return
        }

        currentIndex = index
        synchronizedCurrentSong = nil
        synchronizedNextSong = nil
    }

    mutating func synchronizePlayback(currentSong: SongSummary, nextSong: SongSummary?, queueIndex: Int? = nil) {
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
    }

    mutating func clear() {
        selectedPlaylist = nil
        songs = []
        currentIndex = 0
        synchronizedCurrentSong = nil
        synchronizedNextSong = nil
    }
}

protocol MusicLibraryProvider {
    var displayName: String { get }

    func requestAccess() async -> ProviderDiagnostics
    func loadLibrary() async throws -> LibrarySnapshot
}

protocol TTSService {
    func speak(
        _ text: String,
        openRouterAPIKey: String,
        personality: DJPersonalityProfile,
        systemDuckingEnabled: Bool
    ) async throws
}
