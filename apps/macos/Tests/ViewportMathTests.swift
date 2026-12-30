import XCTest
@testable import NotBoringScreenshot

final class ViewportMathTests: XCTestCase {
    private func sample() -> ViewportMath {
        ViewportMath.fit(imageSize: CGSize(width: 2000, height: 1000), scale: 2, viewSize: CGSize(width: 800, height: 600))
    }

    func testFitNeverUpscalesBeyondHundredPercent() {
        let vm = ViewportMath.fit(imageSize: CGSize(width: 200, height: 100), scale: 2, viewSize: CGSize(width: 800, height: 600))
        XCTAssertEqual(vm.zoom, 0.5)
    }

    func testFitShrinksLargeImagesInsidePadding() {
        let vm = ViewportMath.fit(imageSize: CGSize(width: 4000, height: 2000), scale: 1, viewSize: CGSize(width: 848, height: 648), padding: 24)
        XCTAssertEqual(vm.zoom, 0.2, accuracy: 1e-9)
        // Centred: the image's left edge sits at the padding.
        XCTAssertEqual(vm.viewRect(fromImage: CGRect(x: 0, y: 0, width: 4000, height: 2000)).minX, 24, accuracy: 1e-9)
        XCTAssertEqual(vm.viewRect(fromImage: CGRect(x: 0, y: 0, width: 4000, height: 2000)).midY, 324, accuracy: 1e-9)
    }

    // MARK: How an editor opens

    private let view = CGSize(width: 1048, height: 648)

    func testAVeryLongImageOpensAtItsStart() {
        // At most 100%, though the view is wider.
        let tall = ViewportMath.opening(content: CGRect(x: 0, y: 0, width: 1200, height: 16_384), scale: 2, viewSize: view)
        XCTAssertEqual(tall.zoom, 0.5)
        XCTAssertEqual(tall.viewRect(fromImage: tall.content).minY, 24); XCTAssertEqual(tall.viewRect(fromImage: tall.content).midX, 524)
        // Else as wide as the view.
        let large = ViewportMath.opening(content: CGRect(x: 0, y: 0, width: 4000, height: 16_384), scale: 1, viewSize: view)
        XCTAssertEqual(large.zoom, 0.25); XCTAssertEqual(large.viewRect(fromImage: large.content).minX, 24)
        let wide = ViewportMath.opening(content: CGRect(x: 0, y: 0, width: 16_384, height: 800), scale: 1, viewSize: view)
        XCTAssertEqual(wide.zoom, 0.75)
        XCTAssertEqual(wide.viewRect(fromImage: wide.content).minX, 24); XCTAssertEqual(wide.viewRect(fromImage: wide.content).midY, 324)
    }

    func testAnythingElseOpensWhole() {
        for (size, scale) in [(CGSize(width: 2880, height: 1800), 2.0), (CGSize(width: 1200, height: 4000), 2), (CGSize(width: 8000, height: 6000), 1),
                              (CGSize(width: 20, height: 10), 1)] {
            let content = CGRect(origin: .zero, size: size)
            XCTAssertEqual(ViewportMath.opening(content: content, scale: scale, viewSize: view), .fit(content: content, scale: scale, viewSize: view), "\(size)")
        }
    }

    /// The least zoom is no reason to leave out a part of it.
    func testTheLongestImageCanBeFitted() {
        var vm = ViewportMath.fit(imageSize: CGSize(width: 1200, height: 16_384), scale: 1, viewSize: view)
        XCTAssertEqual(vm.viewRect(fromImage: vm.content).minY, 24, accuracy: 1e-6)
        XCTAssertEqual(vm.zoom, 600 / 16_384, accuracy: 1e-9)
        let fitted = vm.zoom
        vm.zoom(by: 0.5, around: .zero)
        XCTAssertEqual(vm.zoom, fitted, accuracy: 1e-9, "no smaller than that")
        vm.zoom(by: 1.1, around: .zero)
        XCTAssertEqual(vm.zoom, fitted * 1.1, accuracy: 1e-9, "and up from there without a jump")
    }

    func testViewToImageRoundTrip() {
        let vm = sample()
        let p = CGPoint(x: 123.5, y: 77.25)
        let back = vm.viewRect(fromImage: CGRect(origin: vm.imagePoint(fromView: p), size: .zero)).origin
        XCTAssertEqual(back.x, p.x, accuracy: 1e-9)
        XCTAssertEqual(back.y, p.y, accuracy: 1e-9)
    }

    func testZoomKeepsThePointUnderTheCursorFixed() {
        var vm = sample()
        let c = CGPoint(x: 300, y: 200)
        let before = vm.imagePoint(fromView: c)
        vm.zoom(by: 2, around: c)
        let after = vm.imagePoint(fromView: c)
        XCTAssertEqual(after.x, before.x, accuracy: 1e-9)
        XCTAssertEqual(after.y, before.y, accuracy: 1e-9)
        XCTAssertEqual(vm.zoom, sample().zoom * 2, accuracy: 1e-12)
    }

    func testZoomClamps() {
        var vm = sample()
        let c = CGPoint(x: 400, y: 300)
        vm.zoom(by: 1000, around: c)
        XCTAssertEqual(vm.zoom, 8)
        vm.zoom(by: 0.00001, around: c)
        XCTAssertEqual(vm.zoom, 0.05)
    }

    func testVisibleImageRectIsClampedToImage() {
        let vm = sample()   // the whole image fits, with margins around it
        XCTAssertEqual(vm.visibleImageRect, CGRect(x: 0, y: 0, width: 2000, height: 1000))
        var zoomed = vm
        zoomed.zoom(by: 4, around: CGPoint(x: 0, y: 0))
        let r = zoomed.visibleImageRect
        XCTAssertGreaterThanOrEqual(r.minX, 0)
        XCTAssertGreaterThanOrEqual(r.minY, 0)
        XCTAssertLessThan(r.width, 2000)
    }

    func testPanKeepsSomeImageInView() {
        var vm = sample()
        vm.pan(byView: CGSize(width: 100_000, height: 100_000))
        let r = vm.viewRect(fromImage: CGRect(x: 0, y: 0, width: 2000, height: 1000))
        XCTAssertLessThanOrEqual(r.minX, vm.viewSize.width - 40 + 1e-9)
        XCTAssertLessThanOrEqual(r.minY, vm.viewSize.height - 40 + 1e-9)
        vm.pan(byView: CGSize(width: -100_000, height: -100_000))
        let s = vm.viewRect(fromImage: CGRect(x: 0, y: 0, width: 2000, height: 1000))
        XCTAssertGreaterThanOrEqual(s.maxX, 40 - 1e-9)
        XCTAssertGreaterThanOrEqual(s.maxY, 40 - 1e-9)
    }

    func testAResizeKeepsTheMiddleInTheMiddle() {
        var vm = sample()
        vm.setZoom(1, around: CGPoint(x: vm.viewSize.width / 2, y: vm.viewSize.height / 2))
        let before = vm.imagePoint(fromView: CGPoint(x: vm.viewSize.width / 2, y: vm.viewSize.height / 2))
        vm.resize(to: CGSize(width: vm.viewSize.width - 120, height: vm.viewSize.height + 60))
        let after = vm.imagePoint(fromView: CGPoint(x: vm.viewSize.width / 2, y: vm.viewSize.height / 2))
        XCTAssertEqual(after.x, before.x, accuracy: 1e-9)
        XCTAssertEqual(after.y, before.y, accuracy: 1e-9)
    }

    func testPanMovesTheImageWithTheFingers() {
        var vm = sample()
        let before = vm.viewRect(fromImage: CGRect(x: 0, y: 0, width: 1, height: 1)).origin
        vm.pan(byView: CGSize(width: 10, height: -5))
        let after = vm.viewRect(fromImage: CGRect(x: 0, y: 0, width: 1, height: 1)).origin
        XCTAssertEqual(after.x - before.x, 10, accuracy: 1e-9)
        XCTAssertEqual(after.y - before.y, -5, accuracy: 1e-9)
    }

    /// Reaching to the view's edges adds whole pixels round the same ones.
    func testTheOverlayAreaGrowsByWholePixels() {
        for percent in [0.31, 0.5, 1.0, 1.37, 3.2] {
            var vm = ViewportMath.fit(imageSize: CGSize(width: 333, height: 217), scale: 2, viewSize: CGSize(width: 801, height: 603))
            vm.setZoom(vm.actualSizeZoom * percent, around: CGPoint(x: 333, y: 211))
            let canvas = vm.overlayArea(wholeView: false, backingScale: 2)
            let whole = vm.overlayArea(wholeView: true, backingScale: 2)
            XCTAssertEqual(canvas.source, vm.visibleImageRect)
            let px = canvas.frame.width / CGFloat(canvas.width)
            let left = (canvas.frame.minX - whole.frame.minX) / px
            XCTAssertEqual(left, left.rounded(), accuracy: 0.001, "\(percent)")
            XCTAssertEqual(whole.source.width / CGFloat(whole.width), canvas.source.width / CGFloat(canvas.width), accuracy: 1e-6)
            XCTAssertLessThan(whole.frame.minX, px); XCTAssertGreaterThan(whole.frame.maxX, 801 - px)
            XCTAssertGreaterThanOrEqual(whole.frame.minX, -0.01); XCTAssertLessThanOrEqual(whole.frame.maxX, 801.01)
            let back = vm.viewRect(fromImage: whole.source)
            XCTAssertEqual(back.minX, whole.frame.minX, accuracy: 0.001); XCTAssertEqual(back.maxY, whole.frame.maxY, accuracy: 0.001)
        }
    }
}
