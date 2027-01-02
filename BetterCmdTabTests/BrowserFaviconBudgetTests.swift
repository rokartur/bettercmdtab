import CoreGraphics
import Foundation
import Testing
@testable import BetterCmdTab

@Suite("Browser favicon cache budget")
struct BrowserFaviconBudgetTests {
    @Test("384 mixed-size tabs fit without raising the full-size bitmap budget")
    func mixedIcons() throws {
        let cache = BrowserFaviconCache.makeImageCache()
        let small = try cost(width: 16, height: 16)
        let medium = try cost(width: 32, height: 32)
        let large = try cost(width: 128, height: 128)

        #expect(cache.countLimit == 512)
        #expect(cache.totalCostLimit == 8 * 1024 * 1024)
        #expect(96 * small + 192 * medium + 96 * large <= cache.totalCostLimit)
        #expect(128 * large == cache.totalCostLimit)
    }

    @Test("Costs include row padding and reserve at least four bytes per pixel")
    func bitmapStride() throws {
        #expect(try cost(width: 16, height: 7, bytesPerRow: 128) == 128 * 7)
        #expect(try cost(width: 32, height: 7, bytesPerRow: 32, gray: true) == 32 * 4 * 7)
    }

    private func cost(width: Int, height: Int, bytesPerRow: Int = 0, gray: Bool = false) throws -> Int {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let bitmap = try #require(context.makeImage())
        return BrowserFaviconCache.DecodedIcon(bitmap).cost
    }
}
