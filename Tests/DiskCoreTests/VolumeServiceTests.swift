import DiskCore
import XCTest

final class VolumeServiceTests: XCTestCase {
    func testMountedVolumesIncludesRoot() {
        let volumes = VolumeService().listMountedVolumes()
        XCTAssertFalse(volumes.isEmpty, "Expected at least one mounted volume")

        let root = volumes.first { $0.isRoot }
        XCTAssertNotNil(root, "Expected root volume to be present")
        XCTAssertGreaterThan(root?.totalBytes ?? 0, 0)
    }

    func testByteFormattingProducesReadableString() {
        let zero = ByteFormatting.format(0)
        let gig = ByteFormatting.format(2_500_000_000)
        XCTAssertFalse(zero.isEmpty)
        XCTAssertTrue(gig.contains("GB") || gig.contains("G"))
    }
}
