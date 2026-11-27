import XCTest
@testable import LyricsService

let testSong = "Uprising"
let testArtist = "Muse"
let duration = 305.0
let searchReq = LyricsSearchRequest(searchTerm: .info(title: testSong, artist: testArtist), duration: duration)

final class LyricsKitTests: XCTestCase {
    
    func _test(provider: LyricsProvider) {
        var searchResultEx: XCTestExpectation? = expectation(description: "Search result: \(provider)")
        let token = provider.lyricsPublisher(request: searchReq).sink { lrc in
            searchResultEx?.fulfill()
            searchResultEx = nil
        }
        waitForExpectations(timeout: 10)
        token.cancel()
    }
    
    func testManager() {
        _test(provider: LyricsProviders.Group())
    }
    
    func testLRCLIB() {
        let provider = LyricsProviders.LRCLIB()
        var lyrics: [Lyrics] = []
        let done = expectation(description: "search finished")
        let request = LyricsSearchRequest(searchTerm: .info(title: "怪物", artist: "YOASOBI"), duration: 206)
        let cancelable = provider.lyricsPublisher(request: request)
            .collect()
            .sink { lyrics = $0; done.fulfill() }
        waitForExpectations(timeout: 20)
        cancelable.cancel()
        XCTAssertFalse(lyrics.isEmpty)
        let first = lyrics.first!
        XCTAssertGreaterThan(first.lines.count, 10)
        XCTAssertEqual(first.metadata.service, .lrclib)
        XCTAssertLessThanOrEqual(abs((first.length ?? 0) - 206), 5)
    }
    
    func testLRCLIBKeywordFallback() {
        let provider = LyricsProviders.LRCLIB()
        var lyrics: [Lyrics] = []
        let done = expectation(description: "search finished")
        // 歌手名写成别的形式，精确字段搜不到时应退回关键词搜索
        let request = LyricsSearchRequest(searchTerm: .info(title: "青花瓷", artist: "Jay Chou 周杰伦"), duration: 0)
        let cancelable = provider.lyricsPublisher(request: request)
            .collect()
            .sink { lyrics = $0; done.fulfill() }
        waitForExpectations(timeout: 20)
        cancelable.cancel()
        XCTAssertFalse(lyrics.isEmpty)
    }
    
    func testQualityIsNeverNaN() {
        // Exact title + different artist spelling used to give NaN.
        let lrc = Lyrics("[00:01.00]a\n[00:02.00]b")!
        lrc.idTags[.title] = "La Vie simplement"
        lrc.idTags[.artist] = "Mickaël Miro"
        lrc.length = 186
        lrc.metadata.request = LyricsSearchRequest(searchTerm: .info(title: "La Vie simplement", artist: "Mickael Miro"), duration: 186)
        XCTAssertFalse(lrc.quality.isNaN)
        XCTAssertGreaterThan(lrc.quality, 0.5)
    }
    
    private func candidate(_ title: String, _ artist: String, _ length: Double, translation: Bool = false,
                           request: LyricsSearchRequest) -> Lyrics {
        let lrc = Lyrics(translation ? "[00:01.00]a\n[tr:zh-Hans]甲\n[00:02.00]b" : "[00:01.00]a\n[00:02.00]b")!
        lrc.idTags[.title] = title
        lrc.idTags[.artist] = artist
        lrc.length = length
        lrc.metadata.request = request
        return lrc
    }
    
    func testExactArtistBeatsTranslationBonus() {
        let req = LyricsSearchRequest(searchTerm: .info(title: "Moon River", artist: "David Davidson"), duration: 160)
        let other = candidate("Moon River", "Andrea Ross", 158, translation: true, request: req)
        let right = candidate("11. Moon River", "David Davidson", 160, request: req)
        XCTAssertGreaterThan(right.quality, other.quality)
        XCTAssertTrue(right.isGoodEnoughForAutoSelection)
    }
    
    func testUnrelatedResultsAreNotAutoSelected() {
        let req = LyricsSearchRequest(searchTerm: .info(title: "Nevertheless", artist: "Yaffle和Friday Night Plans"), duration: 200)
        let show = candidate("Light和night该怎么区分？ (节目)", "卡卡课堂Jessica", 300, request: req)
        let poem = candidate("韦礼安读《Love and the Gentle Heart》(节目)", "遇见诗", 300, request: req)
        XCTAssertEqual(show.quality, 0)
        XCTAssertFalse(show.isGoodEnoughForAutoSelection)
        XCTAssertFalse(poem.isGoodEnoughForAutoSelection)
        // A different song with the same artist is not good enough either.
        XCTAssertFalse(candidate("Another Song", "Yaffle", 200, request: req).isGoodEnoughForAutoSelection)
    }
    
    func testMultipleArtistsAreSplit() {
        let req = LyricsSearchRequest(searchTerm: .info(title: "Nevertheless", artist: "Yaffle和Friday Night Plans"), duration: 200)
        let right = candidate("Nevertheless", "Friday Night Plans", 201, request: req)
        XCTAssertEqual(right.artistScore, 1)
        XCTAssertTrue(right.isGoodEnoughForAutoSelection)
    }
    
    func testTranslatedArtistAcceptedWhenDurationMatches() {
        let req = LyricsSearchRequest(searchTerm: .info(title: "혜화동", artist: "动物园"), duration: 216)
        XCTAssertTrue(candidate("혜화동", "Zoo", 217, request: req).isGoodEnoughForAutoSelection)
        XCTAssertFalse(candidate("혜화동", "Zoo", 256, request: req).isGoodEnoughForAutoSelection)
    }
    
    func testTitleNormalization() {
        XCTAssertEqual(normalizedTitle("11. Moon River"), "moonriver")
        XCTAssertEqual(normalizedTitle("Moon River (Remastered 2009)"), "moonriver")
        XCTAssertEqual(normalizedTitle("La Vie Simplement - Live"), "laviesimplement")
        XCTAssertEqual(normalizedTitle("Café feat. Someone"), "cafe")
        XCTAssertEqual(splitArtists("Yaffle和Friday Night Plans"), ["yaffle", "fridaynightplans"])
        XCTAssertEqual(splitArtists("A & B feat. C"), ["a", "b", "c"])
    }
    
    func testDurationMismatchIsNotAutoSelected() {
        let req = LyricsSearchRequest(searchTerm: .info(title: "Moon River", artist: "David Davidson"), duration: 160)
        let live = candidate("Moon River (Live)", "David Davidson", 190, request: req)
        let album = candidate("Moon River", "David Davidson", 161, request: req)
        XCTAssertFalse(live.isGoodEnoughForAutoSelection)
        XCTAssertTrue(album.isGoodEnoughForAutoSelection)
        XCTAssertGreaterThan(album.quality, live.quality + 0.3)
        XCTAssertLessThan(live.quality, 0.7)
    }
    
    func testUnknownDurationFallsBackToArtist() {
        let req = LyricsSearchRequest(searchTerm: .info(title: "Moon River", artist: "David Davidson"), duration: 0)
        XCTAssertTrue(candidate("Moon River", "David Davidson", 190, request: req).isGoodEnoughForAutoSelection)
        XCTAssertFalse(candidate("Moon River", "Andrea Ross", 190, request: req).isGoodEnoughForAutoSelection)
    }
}
