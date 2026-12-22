import XCTest
@testable import FlattenKit

final class ConcurrentBandsTests: XCTestCase {
    func testBandsCoverEveryIndexOnce() {
        for count in [0, 1, 2, 7, 8, 9, 15, 16, 17, 63, 64, 65, 1000, 4097] {
            for minBand in [1, 2, 8, 50] {
                var seen = [Int](repeating: 0, count: count)
                let lock = NSLock()
                concurrentBands(count, minBand: minBand) { rows in
                    lock.lock(); for i in rows { seen[i] += 1 }; lock.unlock()
                }
                XCTAssertEqual(seen, [Int](repeating: 1, count: count), "count \(count), minBand \(minBand)")
            }
        }
    }

    func testSolverWithNoRowsOrNoUnknowns() {
        XCTAssertEqual(SparseRows().solve(unknowns: 4, damping: 1, steps: 10), [0, 0, 0, 0])
        XCTAssertEqual(SparseRows().solve(unknowns: 0, damping: 1, steps: 10), [])
    }
}
