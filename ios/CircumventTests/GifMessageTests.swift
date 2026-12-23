import XCTest
import FirebaseFirestore
@testable import Circumvent

final class GifMessageTests: XCTestCase {
    private let gifURL = "https://static.klipy.com/ii/935d/14/af/um0L4dFH.gif"

    private func data(gif: Any?) -> [String: Any] {
        var data: [String: Any] = ["senderId": "a", "type": "text", "text": "GIF", "createdAt": Date()]
        data["gif"] = gif
        return data
    }

    private func message(gif: Any?) -> Message {
        FirestoreMapper.message(id: "m", chatId: "c", data: data(gif: gif))!
    }

    func testMapsGifAndRoundTrips() {
        let gif = GifAttachment(url: gifURL, width: 498, height: 280, title: "Hello")
        let mapped = message(gif: GifMessage.fields(for: gif))
        XCTAssertEqual(mapped.gif, gif)
        XCTAssertTrue(mapped.isGif)
        XCTAssertFalse(mapped.isMedia)
        XCTAssertEqual(MessageHelpers.previewText(for: mapped), "GIF")
    }

    func testBadGifFallsBackToText() {
        for bad: [String: Any] in [
            ["url": "https://evil.example/a.gif", "width": 1, "height": 1],
            ["url": "http://static.klipy.com/a.gif", "width": 1, "height": 1],
            ["url": "https://static.klipy.com.evil.com/a.gif", "width": 1, "height": 1],
            ["url": "https://evil.com/x.klipy.com/a.gif", "width": 1, "height": 1],
            ["url": gifURL, "width": 0, "height": 1],
            ["url": gifURL]
        ] {
            let mapped = message(gif: bad)
            XCTAssertFalse(mapped.isGif, "\(bad)")
            XCTAssertEqual(MessageHelpers.previewText(for: mapped), "GIF")
        }
        XCTAssertTrue(GifMessage.isAllowedURL("https://static1.klipy.com/a.gif?delivery=a%2Fb&x=1"))
    }

    func testGifCanBeDeletedAndReactedToButNotEditedOrCopied() {
        let mapped = message(gif: ["url": gifURL, "width": 10, "height": 10])
        XCTAssertNil(MessageHelpers.copyableText(for: mapped))
        XCTAssertFalse(MessageEditing.canEdit(mapped, currentUid: "a"))
        XCTAssertTrue(MessageDeletion.canDelete(mapped, currentUid: "a"))
        XCTAssertTrue(MessageDeletion.canReact(to: mapped))
        XCTAssertTrue(MessageDeletion.clearedFields.contains(GifMessage.field))
    }

    func testDeletedGifShowsNothing() {
        var fields = data(gif: ["url": gifURL, "width": 10, "height": 10])
        fields["deleted"] = true
        let mapped = FirestoreMapper.message(id: "m", chatId: "c", data: fields)
        XCTAssertNil(mapped?.gif)
        XCTAssertEqual(mapped?.isGif, false)
    }

    func testDecodesKlipyPageAndSkipsUnusableEntries() throws {
        let json = """
        {"result":true,"data":{"data":[
          {"id":8041071659142944,"slug":"hello","title":" Hello ","type":"gif","file":{
            "hd":{"gif":{"url":"https://static.klipy.com/hd.gif","width":498,"height":498,"size":4001918}},
            "md":{"gif":{"url":"https://static.klipy.com/md.gif","width":300,"height":300,"size":9}},
            "sm":{"gif":{"url":"https://static.klipy.com/sm.gif","width":100,"height":100,"size":9}},
            "xs":{"webp":{"url":"https://static.klipy.com/xs.webp","width":50,"height":50,"size":9}}}},
          {"type":"ad","content":"<html></html>","width":300,"height":50},
          {"id":2,"slug":"only-hd","title":"","type":"gif","file":{
            "hd":{"gif":{"url":"https://static.klipy.com/b.gif","width":10,"height":20}}}}
        ],"current_page":1,"per_page":24,"has_next":true}}
        """
        let page = try KlipyResponse.decode(Data(json.utf8))
        XCTAssertTrue(page.hasNext)
        XCTAssertEqual(page.results.map(\.id), ["hello", "only-hd"])
        XCTAssertEqual(page.results[0].full.url, "https://static.klipy.com/md.gif")
        XCTAssertEqual(page.results[0].preview.url, "https://static.klipy.com/sm.gif")
        XCTAssertEqual(page.results[0].full.title, "Hello")
        XCTAssertEqual(page.results[1].preview.url, "https://static.klipy.com/b.gif")
        XCTAssertNil(page.results[1].full.title)
        XCTAssertThrowsError(try KlipyResponse.decode(Data(#"{"result":false}"#.utf8)))
    }

    /// Without the key in Info.plist the GIF button is hidden.
    func testAppHasKlipyKey() {
        XCTAssertNotNil(KlipyClient.shared)
    }

    func testRequestURLs() throws {
        let trending = try XCTUnwrap(KlipyClient.url(apiKey: "KEY", query: "  ", page: 1))
        XCTAssertEqual(trending.path, "/api/v1/KEY/gifs/trending")
        let search = try XCTUnwrap(KlipyClient.url(apiKey: "KEY", query: "a+b & c", page: 2)).absoluteString
        XCTAssertTrue(search.hasPrefix("https://api.klipy.com/api/v1/KEY/gifs/search?page=2&"), search)
        XCTAssertTrue(search.contains("content_filter=high"), search)
        XCTAssertTrue(search.hasSuffix("q=a%2Bb%20%26%20c"), search)
    }

    func testGridKeepsOrderAndBalancesColumns() {
        func result(_ id: String, height: Int) -> GifResult {
            let gif = GifAttachment(url: gifURL, width: 100, height: height)
            return GifResult(id: id, preview: gif, full: gif)
        }
        let columns = GifGrid.columns([
            result("1", height: 300), result("2", height: 100), result("3", height: 100), result("4", height: 200)
        ])
        XCTAssertEqual(columns.left.map(\.id), ["1"])
        XCTAssertEqual(columns.right.map(\.id), ["2", "3", "4"])
    }
}
