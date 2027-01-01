import AppKit
import CryptoKit
import SQLite3
import Testing
@testable import BetterCmdTab

@Suite("Browser favicon reads")
struct BrowserFaviconCacheTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    @Test("Chromium shares the largest selected bitmap across pages, keeping different icons distinct")
    func chromiumSharedBitmaps() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let pages = (0..<64).map { "https://example.test/\($0)" }
        let rows = pages.enumerated().map { "('\($1)', \($0 % 2 + 1))" }.joined(separator: ",")
        try database(root.appendingPathComponent("Favicons"), sql: chromiumSchema + """
            INSERT INTO icon_mapping VALUES \(rows);
            INSERT INTO favicon_bitmaps VALUES
                (1, 1, 16, \(try blob(16))), (2, 1, 32, \(try blob(32))), (3, 2, 16, \(try blob(16)));
            """)

        let result = BrowserFaviconCache.loadChromiumResult(urls: pages, dataDirectory: root)
        #expect(result.complete)
        #expect(result.images.count == pages.count)
        #expect(Set(result.images.values.map { ObjectIdentifier($0.image) }).count == 2)
        for (index, page) in pages.enumerated() {
            let icon = try #require(result.images[page])
            let edge = index.isMultiple(of: 2) ? 32 : 16
            #expect(icon.image.size.width == CGFloat(edge))
            #expect(icon.cost >= edge * edge * 4)
        }
    }

    @Test("Chromium shares identical bytes even when bitmap row IDs are reused or change")
    func chromiumReusedBitmapIDs() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let pages = (0..<5).map { "https://example.test/\($0)" }
        let rows = pages.enumerated().map { "('\($1)', \($0 + 1))" }.joined(separator: ",")
        let same = try blob(16)
        // Shadow SQLite's rowid to simulate the same ID returning different
        // bytes between queries, without relying on concurrent writer timing.
        try database(root.appendingPathComponent("Favicons"), sql: """
            CREATE TABLE icon_mapping (page_url TEXT, icon_id INTEGER);
            CREATE TABLE favicons (id INTEGER PRIMARY KEY);
            CREATE TABLE favicon_bitmaps (rowid INTEGER, icon_id INTEGER, width INTEGER, image_data BLOB);
            INSERT INTO favicons VALUES (1), (2), (3), (4), (5);
            INSERT INTO icon_mapping VALUES \(rows);
            INSERT INTO favicon_bitmaps VALUES
                (1, 1, 16, \(same)), (1, 2, 16, \(try blob(16, fill: 128))), (2, 3, 16, \(same)),
                (1, 4, 16, X'00'), (3, 5, 16, X'00');
            """)

        let result = BrowserFaviconCache.loadChromiumResult(urls: pages, dataDirectory: root)
        #expect(result.complete)
        #expect(result.images.count == 3)
        let first = try #require(result.images[pages[0]])
        let changed = try #require(result.images[pages[1]])
        #expect(first.image !== changed.image)
        #expect(result.images[pages[2]]?.image === first.image)
        #expect(result.images[pages[3]] == nil)
        #expect(result.images[pages[4]] == nil)
    }

    @Test("Chromium IDs are local to a profile and an invalid largest image allows fallback")
    func chromiumProfilePriority() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let first = "https://example.test/first"
        let fallback = "https://example.test/fallback"
        try database(root.appendingPathComponent("Profile 1/Favicons"), sql: chromiumSchema + """
            INSERT INTO icon_mapping VALUES ('\(first)', 1), ('\(fallback)', 2);
            INSERT INTO favicon_bitmaps VALUES
                (1, 1, 32, \(try blob(32))), (2, 2, 16, \(try blob(16))), (3, 2, 64, X'00');
            """)
        try database(root.appendingPathComponent("Default/Favicons"), sql: chromiumSchema + """
            INSERT INTO icon_mapping VALUES ('\(first)', 1), ('\(fallback)', 1);
            INSERT INTO favicon_bitmaps VALUES (1, 1, 24, \(try blob(24)));
            """)
        let state = #"{"profile":{"last_used":"Profile 1","last_active_profiles":["Default"]}}"#
        try Data(state.utf8).write(to: root.appendingPathComponent("Local State"))

        let result = BrowserFaviconCache.loadChromiumResult(urls: [first, fallback], dataDirectory: root)
        #expect(result.complete)
        #expect(result.images[first]?.image.size.width == 32)
        #expect(result.images[fallback]?.image.size.width == 24)
    }

    @Test("Safari shares equal bytes after slash fallback, prefers exact matches and rereads files next batch")
    func safariSharedFiles() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let db = root.appendingPathComponent("favicons.db")
        let page = "https://example.test/page"
        let other = "https://example.test/other"
        try database(db, sql: """
            CREATE TABLE page_url (url TEXT PRIMARY KEY, uuid TEXT);
            INSERT INTO page_url VALUES ('\(page)', 'one'), ('\(other)', 'one'), ('\(other)/', 'two');
            """)
        func icon(_ uuid: String) -> URL { safariIcon(uuid, in: root) }
        try png(16).write(to: icon("one"))
        try png(32).write(to: icon("two"))
        let pages = [page, page + "/", other, other + "/"]
        let result = BrowserFaviconCache.loadSafariResult(urls: pages, databaseURL: db, iconsURL: root)
        #expect(result.complete)
        #expect(result.images.count == pages.count)
        let shared = try #require(result.images[page])
        #expect(shared.image.size.width == 16)
        #expect(result.images[page + "/"]?.image === shared.image)
        #expect(result.images[other]?.image === shared.image)
        #expect(result.images[other]?.cost == shared.cost)
        #expect(result.images[other + "/"]?.image.size.width == 32)

        try Data([0]).write(to: icon("one"))
        let next = BrowserFaviconCache.loadSafariResult(urls: pages, databaseURL: db, iconsURL: root)
        #expect(next.complete)
        #expect(next.images.count == 1)
        #expect(next.images[other + "/"]?.image.size.width == 32)
    }

    @Test("Missing and malformed Safari files recover without retrying unrelated page misses")
    func safariFileRecovery() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let bundleID = "com.apple.safari"
        let directory = root.appendingPathComponent("Library/Safari/Favicon Cache")
        let icons = directory.appendingPathComponent("favicons")
        let db = directory.appendingPathComponent("favicons.db")
        let urls = (0..<3).map { "https://example.test/\(root.lastPathComponent)/\($0)" }
        try database(db, sql: """
            CREATE TABLE page_url (url TEXT PRIMARY KEY, uuid TEXT);
            INSERT INTO page_url VALUES ('\(urls[0])', 'one'), ('\(urls[1])', 'two');
            """)
        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        try Data([0]).write(to: safariIcon("two", in: icons))
        let first = BrowserFaviconCache.loadSafariResult(urls: urls, databaseURL: db, iconsURL: icons)
        #expect(first.complete)
        #expect(first.retryableURLs == Set(urls.prefix(2)))

        let requests = (urls + [urls[0] + "#fragment"]).map {
            BrowserFaviconCache.Request(bundleID: bundleID, url: $0)
        }
        func image(_ index: Int) -> NSImage? {
            BrowserFaviconCache.image(forKey: BrowserFaviconCache.key(bundleID: bundleID, url: urls[index]))
        }
        BrowserFaviconCache.load(requests, home: root)
        #expect(image(0) == nil)
        #expect(image(1) == nil)
        try png(16).write(to: safariIcon("one", in: icons))
        try png(32).write(to: safariIcon("two", in: icons))
        try database(db, sql: "INSERT INTO page_url VALUES ('\(urls[2])', 'one')")
        BrowserFaviconCache.load(requests, home: root)
        #expect(image(0)?.size.width == 16)
        #expect(image(1)?.size.width == 32)
        #expect(image(2) == nil)
    }

    @Test("Repeated Safari file failures back off per page and retry after the delay")
    func safariFileBackoff() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let bundleID = "com.apple.safari"
        let directory = root.appendingPathComponent("Library/Safari/Favicon Cache")
        let icons = directory.appendingPathComponent("favicons")
        let page = "https://example.test/\(root.lastPathComponent)"
        let other = page + "/other"
        try database(directory.appendingPathComponent("favicons.db"), sql: """
            CREATE TABLE page_url (url TEXT PRIMARY KEY, uuid TEXT);
            INSERT INTO page_url VALUES ('\(page)', 'one'), ('\(other)', 'one');
            """)
        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        let file = safariIcon("one", in: icons)
        let requests = [page, page + "#fragment"].map { BrowserFaviconCache.Request(bundleID: bundleID, url: $0) }
        let both = requests + [BrowserFaviconCache.Request(bundleID: bundleID, url: other)]
        func image(_ url: String) -> NSImage? {
            BrowserFaviconCache.image(forKey: BrowserFaviconCache.key(bundleID: bundleID, url: url))
        }

        BrowserFaviconCache.load(requests, home: root, now: 10)
        try Data([0]).write(to: file)
        BrowserFaviconCache.load(both, home: root, now: 11)
        try png(16).write(to: file)
        BrowserFaviconCache.load(both, home: root, now: 12)
        #expect(image(page) == nil)
        #expect(image(other)?.size.width == 16)
        BrowserFaviconCache.load(requests, home: root, now: 16)
        #expect(image(page)?.size.width == 16)
    }

    @Test("Safari reopens the same icon file within a batch")
    func safariFileReplacement() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("icon")
        var batch = BrowserFaviconCache.IconBatch()
        #expect(batch.icon(at: file) == nil)
        let original = try png(16)
        try original.write(to: file)
        let loaded = batch.icon(at: file)
        let first = try #require(loaded)
        #expect(first.image.size.width == 16)
        try png(32).write(to: file, options: .atomic)
        #expect(batch.icon(at: file)?.image.size.width == 32)
        try Data([0]).write(to: file)
        #expect(batch.icon(at: file) == nil)
        try original.write(to: file)
        #expect(batch.icon(at: file)?.image === first.image)
    }

    @Test("Oversized and overflow inputs skip storage while earlier exact matches still hit")
    func decodeBatchLimits() {
        func attempts(_ payloads: [Data]) -> Int {
            var batch = BrowserFaviconCache.IconBatch()
            var count = 0
            for data in payloads {
                _ = batch.icon(for: data) {
                    count += 1
                    return nil
                }
            }
            return count
        }

        let oversized = Data(count: 64 * 1024 + 1)
        #expect(attempts([oversized, oversized]) == 2)
        let large = (0...16).map { Data(repeating: UInt8($0), count: 64 * 1024) }
        #expect(attempts(large + [large[0], large[16]]) == 18)
        let small = (0...128).map { Data([UInt8($0)]) }
        #expect(attempts(small + [small[0], small[128]]) == 130)
    }

    @Test("A database locked during a write does not leave a cached miss")
    func lockedDatabase() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let bundleID = "com.google.chrome"
        let page = "https://example.test/\(root.lastPathComponent)"
        let request = BrowserFaviconCache.Request(bundleID: bundleID, url: page)
        let key = BrowserFaviconCache.key(bundleID: bundleID, url: page)
        let directory = try #require(BrowserFaviconCache.chromiumDirectory(bundleID: bundleID, home: root))
        let db = directory.appendingPathComponent("Default/Favicons")
        try database(db, sql: chromiumSchema + """
            INSERT INTO icon_mapping VALUES ('\(page)', 1);
            INSERT INTO favicon_bitmaps VALUES (1, 1, 16, \(try blob(16)));
            BEGIN EXCLUSIVE;
            DELETE FROM favicon_bitmaps;
            """) {
            BrowserFaviconCache.load([request], home: root)
            #expect(BrowserFaviconCache.image(forKey: key) == nil)
        }
        BrowserFaviconCache.load([request], home: root)
        #expect(BrowserFaviconCache.image(forKey: key)?.size.width == 16)
    }

    private func safariIcon(_ uuid: String, in directory: URL) -> URL {
        let name = Insecure.MD5.hash(data: Data(uuid.utf8)).map { String(format: "%02X", $0) }.joined()
        return directory.appendingPathComponent(name)
    }

    private let chromiumSchema = """
        CREATE TABLE icon_mapping (page_url TEXT, icon_id INTEGER);
        CREATE TABLE favicons (id INTEGER PRIMARY KEY);
        CREATE TABLE favicon_bitmaps (id INTEGER PRIMARY KEY, icon_id INTEGER, width INTEGER, image_data BLOB);
        INSERT INTO favicons VALUES (1), (2);
        """

    private func database(_ url: URL, sql: String, whileOpen: () -> Void = {}) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        try #require(sqlite3_open(url.path, &db) == SQLITE_OK)
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        whileOpen()
    }

    private func blob(_ size: Int, fill: UInt8 = 255) throws -> String {
        "X'" + (try png(size, fill: fill)).map { String(format: "%02X", $0) }.joined() + "'"
    }

    private func png(_ size: Int, fill: UInt8 = 255) throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.bitmapData?.initialize(repeating: fill, count: rep.bytesPerRow * size)
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}
