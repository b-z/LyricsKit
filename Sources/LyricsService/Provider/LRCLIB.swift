//
//  LRCLIB.swift
//  LyricsX - https://github.com/ddddxxx/LyricsX
//
//  This Source Code Form is subject to the terms of the Mozilla Public
//  License, v. 2.0. If a copy of the MPL was not distributed with this
//  file, You can obtain one at https://mozilla.org/MPL/2.0/.
//

import Foundation
import LyricsCore
import CXShim
import CXExtensions

// LRCLIB: free, open lyrics database with time-synced lyrics. https://lrclib.net/docs
private let lrclibSearchBaseURLString = "https://lrclib.net/api/search?"
private let lrclibUserAgent = "LyricsX (https://github.com/ddddxxx/LyricsX)"

struct LRCLIBResponseItem: Decodable {
    let id: Int
    let trackName: String?
    let artistName: String?
    let albumName: String?
    let duration: Double?
    let instrumental: Bool?
    let syncedLyrics: String?
}

extension LyricsProviders {
    public final class LRCLIB {
        public init() {}
    }
}

extension LyricsProviders.LRCLIB: _LyricsProvider {

    public struct LyricsToken {
        let value: LRCLIBResponseItem
    }

    public static let service: LyricsProviders.Service? = .lrclib

    private func searchPublisher(_ parameter: [String: Any]) -> AnyPublisher<[LRCLIBResponseItem], Never> {
        let url = URL(string: lrclibSearchBaseURLString + parameter.stringFromHttpParameters)!
        var req = URLRequest(url: url)
        req.setValue(lrclibUserAgent, forHTTPHeaderField: "User-Agent")
        return sharedURLSession.cx.dataTaskPublisher(for: req)
            .map(\.data)
            .decode(type: [LRCLIBResponseItem].self, decoder: JSONDecoder().cx)
            .replaceError(with: [])
            .eraseToAnyPublisher()
    }

    public func lyricsSearchPublisher(request: LyricsSearchRequest) -> AnyPublisher<LyricsToken, Never> {
        let keyword = ["q": request.searchTerm.description]
        let first: AnyPublisher<[LRCLIBResponseItem], Never>
        switch request.searchTerm {
        case let .info(title: title, artist: artist):
            // Exact fields first; fall back to free-text search (handles "feat." or translated names).
            first = searchPublisher(["track_name": title, "artist_name": artist])
                .flatMap { items -> AnyPublisher<[LRCLIBResponseItem], Never> in
                    items.contains { $0.syncedLyrics != nil }
                        ? Just(items).eraseToAnyPublisher()
                        : self.searchPublisher(keyword)
                }
                .eraseToAnyPublisher()
        case .keyword:
            first = searchPublisher(keyword)
        }
        let duration = request.duration
        return first
            .map { items -> [LyricsToken] in
                let synced = items.filter { $0.syncedLyrics?.isEmpty == false && $0.instrumental != true }
                guard duration > 0 else { return synced.map(LyricsToken.init) }
                // Same recording usually differs by ≤ 2 s; closest duration first so `limit` keeps the best ones.
                return synced
                    .sorted { abs(($0.duration ?? .infinity) - duration) < abs(($1.duration ?? .infinity) - duration) }
                    .map(LyricsToken.init)
            }
            .flatMap(Publishers.Sequence.init)
            .eraseToAnyPublisher()
    }

    public func lyricsFetchPublisher(token: LyricsToken) -> AnyPublisher<Lyrics, Never> {
        let item = token.value
        guard let content = item.syncedLyrics, let lyrics = Lyrics(content) else {
            return Empty().eraseToAnyPublisher()
        }
        lyrics.idTags[.title] = item.trackName
        lyrics.idTags[.artist] = item.artistName
        lyrics.idTags[.album] = item.albumName
        if let duration = item.duration {
            lyrics.length = duration
        }
        lyrics.metadata.serviceToken = "\(item.id)"
        return Just(lyrics).eraseToAnyPublisher()
    }
}
