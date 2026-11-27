//
//  Lyrics+Quality.swift
//  LyricsX - https://github.com/ddddxxx/LyricsX
//
//  This Source Code Form is subject to the terms of the Mozilla Public
//  License, v. 2.0. If a copy of the MPL was not distributed with this
//  file, You can obtain one at https://mozilla.org/MPL/2.0/.
//

import Foundation
import LyricsCore

// Scoring: weighted sum of title / artist / duration similarity, each in 0...1.
// (The previous formula multiplied the factors under a cube root, so one near-perfect factor
// dominated, and the +0.1 translation bonus outweighed an exact artist match.)
// Duration weighs a lot: lyrics from a different cut (live, MV, edit) are timed wrong even when
// title and artist match.
private let titleWeight = 0.40
private let artistWeight = 0.25
private let durationWeight = 0.35
private let translationBonus = 0.02
private let inlineTimeTagBonus = 0.02

extension Lyrics {
    
    public var quality: Double {
        if let quality = metadata.quality {
            return quality
        }
        var quality: Double
        if isNonSongContent {
            quality = 0
        } else {
            quality = titleWeight * titleScore + artistWeight * artistScore + durationWeight * durationScore
            if metadata.hasTranslation {
                quality += translationBonus
            }
            if metadata.attachmentTags.contains(.timetag) {
                quality += inlineTimeTagBonus
            }
        }
        metadata.quality = quality
        return quality
    }
    
    /// Whether these lyrics are a good enough match to be applied automatically (without the user
    /// picking them). Wrong lyrics are worse than none:
    /// - the title must match;
    /// - when both durations are known they must be within 5 s (otherwise the timing is off);
    /// - when a duration is unknown, the artist must match instead.
    /// (Artist names are often written differently — translated, romanized — so a matching
    /// duration is enough without a matching artist.)
    public var isGoodEnoughForAutoSelection: Bool {
        guard !isNonSongContent, titleScore >= 0.75 else { return false }
        if let dt = durationDifference {
            return dt < 5
        }
        return artistScore >= 0.6
    }
    
    /// Seconds between these lyrics' song length and the playing track's, if both are known.
    var durationDifference: TimeInterval? {
        guard let duration = length, duration > 0,
              let searchDuration = metadata.request?.duration, searchDuration > 0 else { return nil }
        return abs(searchDuration - duration)
    }
    
    /// Talk shows, audiobooks etc. that some sources (QQ Music) return for keyword searches.
    private var isNonSongContent: Bool {
        let text = [idTags[.title], idTags[.album]].compactMap { $0 }.joined(separator: " ")
        return ["(节目)", "（节目）", "节目)", "有声书", "(有声"].contains { text.contains($0) }
    }
    
    public func isMatched() -> Bool {
        guard let artist = idTags[.artist],
            let title = idTags[.title] else {
            return false
        }
        switch metadata.request?.searchTerm {
        case let .info(searchTitle, searchArtist)?:
            return title.isCaseInsensitiveSimilar(to: searchTitle)
                && artist.isCaseInsensitiveSimilar(to: searchArtist)
        case let .keyword(keyword)?:
            return title.isCaseInsensitiveSimilar(to: keyword)
                && artist.isCaseInsensitiveSimilar(to: keyword)
        case nil:
            return false
        }
    }
    
    /// 0...1. Titles are compared after removing track numbers, bracketed notes and "feat." parts.
    var titleScore: Double {
        guard let title = idTags[.title] else { return 0.5 }
        switch metadata.request?.searchTerm {
        case let .info(searchTitle, _)?:
            return nameSimilarity(normalizedTitle(title), normalizedTitle(searchTitle))
        case let .keyword(keyword)?:
            let t = normalizedTitle(title)
            return !t.isEmpty && normalized(keyword).contains(t) ? 0.9 : similarity(s1: title, in: keyword)
        case nil:
            return 0.5
        }
    }
    
    /// 0...1. Multiple artists ("A 和 B", "A & B", "A feat. B") are split; the best pair counts.
    var artistScore: Double {
        guard let artist = idTags[.artist], !artist.isEmpty else { return 0.5 }
        let ours = splitArtists(artist)
        switch metadata.request?.searchTerm {
        case let .info(_, searchArtist)?:
            var theirs = splitArtists(searchArtist)
            if let all = metadata.request?.userInfo["artist"] {
                theirs += splitArtists(all)
            }
            guard !theirs.isEmpty, !ours.isEmpty else { return 0.5 }
            return ours.flatMap { a in theirs.map { nameSimilarity(a, $0) } }.max() ?? 0
        case let .keyword(keyword)?:
            let k = normalized(keyword)
            return ours.contains { !$0.isEmpty && k.contains($0) } ? 1 : similarity(s1: artist, in: keyword)
        case nil:
            return 0.5
        }
    }
    
    /// 0...1. The same recording differs by a second or two between services.
    var durationScore: Double {
        guard let dt = durationDifference else { return 0.5 }
        switch dt {
        case ..<2.5: return 1
        case ..<5: return 0.9
        case ..<10: return 0.7
        case ..<20: return 0.3
        default: return 0
        }
    }
}

// MARK: - Normalization

/// Lowercased, diacritics/width folded, only letters and digits kept.
func normalized(_ s: String) -> String {
    let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
}

private let trackNumberPrefix = try! NSRegularExpression(pattern: #"^\s*\d{1,3}\s*[.\-、:)）]\s*"#)
private let bracketed = try! NSRegularExpression(pattern: #"[(\[（【「『<].*?[)\]）】」』>]"#)
private let featPart = try! NSRegularExpression(pattern: #"\s(feat\.?|ft\.?|featuring|with)\s.*$"#, options: .caseInsensitive)
private let dashSuffix = try! NSRegularExpression(pattern: #"\s+-\s+.*$"#)

private func replacing(_ regex: NSRegularExpression, in s: String) -> String {
    return regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
}

/// "11. Moon River (Remastered) - Live feat. X" → "moonriver". Falls back to the plain
/// normalized title when stripping would leave nothing.
func normalizedTitle(_ title: String) -> String {
    var s = replacing(trackNumberPrefix, in: title)
    s = replacing(bracketed, in: s)
    s = replacing(featPart, in: s)
    s = replacing(dashSuffix, in: s)
    let n = normalized(s)
    return n.isEmpty ? normalized(title) : n
}

private let artistSeparators = try! NSRegularExpression(
    pattern: #"\s*(?:和|与|、|,|，|&|＆|/|／|;|；|\s[x×]\s|\sfeat\.?\s|\sft\.?\s|\sfeaturing\s|\swith\s|\svs\.?\s)\s*"#,
    options: .caseInsensitive)

func splitArtists(_ artist: String) -> [String] {
    let marked = artistSeparators.stringByReplacingMatches(in: artist, range: NSRange(artist.startIndex..., in: artist), withTemplate: "\u{1F}")
    return marked.split(separator: "\u{1F}").map { normalized(String($0)) }.filter { !$0.isEmpty }
}

/// 1 for equal, 0.9 when one contains the other (and is not much shorter), else edit-distance ratio.
private func nameSimilarity(_ a: String, _ b: String) -> Double {
    guard !a.isEmpty, !b.isEmpty else { return 0 }
    if a == b { return 1 }
    let (short, long) = a.count <= b.count ? (a, b) : (b, a)
    if long.contains(short) && Double(short.count) >= 0.6 * Double(long.count) { return 0.9 }
    let dist = a.distance(to: b)
    return max(0, 1 - Double(dist) / Double(max(a.count, b.count)))
}

private extension String {
    
    func distance(to other: String, substitutionCost: Int = 1, insertionCost: Int = 1, deletionCost: Int = 1) -> Int {
        var d = Array(0...other.count)
        var t = 0
        for c1 in self {
            t = d[0]
            d[0] += 1
            for (i, c2) in other.enumerated() {
                let t2 = d[i+1]
                if c1 == c2 {
                    d[i+1] = t
                } else {
                    d[i+1] = Swift.min(t + substitutionCost, d[i] + insertionCost, t2 + deletionCost)
                }
                t = t2
            }
        }
        return d.last!
    }
    
    func isCaseInsensitiveSimilar(to string: String) -> Bool {
        let s1 = lowercased()
        let s2 = string.lowercased()
        return s1.contains(s2) || s2.contains(s1)
    }
}

private func similarity(s1: String, s2: String) -> Double {
    let len = min(s1.count, s2.count)
    guard len > 0 else {
        // empty string is not considered similar to another string, even an empty string.
        return 0
    }
    let diff = min(s1.distance(to: s2, insertionCost: 0), s1.distance(to: s2, deletionCost: 0))
    return Double(len - diff) / Double(len)
}

private func similarity(s1: String, in s2: String) -> Double {
    let len = max(s1.count, s2.count)
    guard len > 0 else { return 1 }
    let diff = s1.distance(to: s2, insertionCost: 0)
    return Double(len - diff) / Double(len)
}
