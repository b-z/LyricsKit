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
}
