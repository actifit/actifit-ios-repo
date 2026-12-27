//
//  ShrinkThenWrapLabelTests.swift
//  ActifitTests
//

import XCTest
import UIKit

/// The dashboard @name label (ShrinkThenWrapLabel.swift): the size search, and the real label
/// with Hive's longest names at narrow widths.
final class ShrinkThenWrapLabelTests: XCTestCase {

    /// Text that is 10pt wide per point of font size (a 20pt font is 200pt wide).
    private func linear(_ size: CGFloat) -> CGFloat { return size * 10 }

    func testFitsAtFullSizeWhenThereIsRoom() {
        let r = ShrinkThenWrapLabel.fit(fullSize: 20, minimumSize: 11, available: 250, width: linear)
        XCTAssertEqual(r.size, 20)
        XCTAssertFalse(r.twoLines)
    }

    func testShrinksToTheLargestHalfPointThatFits() {
        // 20pt is 200 wide; 150 fits 15pt exactly.
        let r = ShrinkThenWrapLabel.fit(fullSize: 20, minimumSize: 11, available: 150, width: linear)
        XCTAssertEqual(r.size, 15)
        XCTAssertFalse(r.twoLines)
        // 154 still only fits 15pt: 15.5pt is 155 wide.
        XCTAssertEqual(ShrinkThenWrapLabel.fit(fullSize: 20, minimumSize: 11, available: 154, width: linear).size, 15)
    }

    func testWrapsAtTheMinimumWhenEvenThatIsTooWide() {
        let r = ShrinkThenWrapLabel.fit(fullSize: 20, minimumSize: 11, available: 100, width: linear)
        XCTAssertEqual(r.size, 11)
        XCTAssertTrue(r.twoLines)
    }

    func testNeverGrowsAFontAlreadyBelowTheMinimum() {
        let r = ShrinkThenWrapLabel.fit(fullSize: 9, minimumSize: 11, available: 50, width: linear)
        XCTAssertEqual(r.size, 9)
        XCTAssertTrue(r.twoLines)
    }

    /// Small text is looser than a straight scale-down predicts, so the first estimate can be
    /// too large: the search must measure and step down from it.
    func testStepsDownWhenTheLinearEstimateIsTooWide() {
        // Each point below 20 saves only 8 of width instead of 10. Linear says 180 fits 18pt,
        // but 18pt is 184 wide; 17.5pt (180) is the largest that fits.
        let loose: (CGFloat) -> CGFloat = { 200 - (20 - $0) * 8 }
        let r = ShrinkThenWrapLabel.fit(fullSize: 20, minimumSize: 11, available: 180, width: loose)
        XCTAssertEqual(r.size, 17.5)
        XCTAssertFalse(r.twoLines)
    }

    func testResultAlwaysFitsOrWrapsAtTheMinimum() {
        let font = UIFont.systemFont(ofSize: 20, weight: .bold)
        let names = ["@a", "@mcfarhat", "@mynewtestsample", "@wwwwwwwwwwwwwwww", "@iiiiiiiiiiiiiiii"]
        for name in names {
            let string = name as NSString
            let measure: (CGFloat) -> CGFloat = { ceil(string.size(withAttributes: [.font: font.withSize($0)]).width) }
            for available in stride(from: CGFloat(60), through: 400, by: 7) {
                let r = ShrinkThenWrapLabel.fit(fullSize: 20, minimumSize: 11, available: available, width: measure)
                XCTAssertGreaterThanOrEqual(r.size, 11, "\(name) at \(available)")
                XCTAssertLessThanOrEqual(r.size, 20, "\(name) at \(available)")
                if r.twoLines {
                    XCTAssertEqual(r.size, 11, "\(name) at \(available) wraps only at the minimum")
                    XCTAssertGreaterThan(measure(11), available, "\(name) at \(available)")
                } else {
                    XCTAssertLessThanOrEqual(measure(r.size), available, "\(name) at \(available)")
                }
            }
        }
    }

    /// The real label, laid out at the widths the header gives a 16-character name.
    func testLabelNeverTruncatesALongName() {
        for width in [CGFloat(90), 120, 160, 220, 300] {
            let label = ShrinkThenWrapLabel(frame: CGRect(x: 0, y: 0, width: width, height: 60))
            label.font = .systemFont(ofSize: 20, weight: .bold)
            label.text = "@wwwwwwwwwwwwwwww"
            label.layoutIfNeeded()
            let used = ceil(("@wwwwwwwwwwwwwwww" as NSString).size(withAttributes: [.font: label.font!]).width)
            XCTAssertGreaterThanOrEqual(label.font.pointSize, 11, "width \(width)")
            if label.numberOfLines == 1 {
                XCTAssertLessThanOrEqual(used, width, "width \(width): one line must fit")
                XCTAssertEqual(label.lineBreakMode, .byTruncatingTail)
            } else {
                XCTAssertEqual(label.numberOfLines, 0, "width \(width)")
                XCTAssertEqual(label.lineBreakMode, .byCharWrapping, "width \(width): wraps, never cuts")
                XCTAssertEqual(label.font.pointSize, 11, "width \(width)")
            }
        }
    }

    func testLabelRefitsWhenTheTextOrWidthChanges() {
        let label = ShrinkThenWrapLabel(frame: CGRect(x: 0, y: 0, width: 160, height: 60))
        label.font = .systemFont(ofSize: 20, weight: .bold)
        label.text = "@wwwwwwwwwwwwwwww"
        label.layoutIfNeeded()
        let shrunk = label.font.pointSize
        XCTAssertLessThan(shrunk, 20)

        label.text = "@a"
        label.layoutIfNeeded()
        XCTAssertEqual(label.font.pointSize, 20, "a short name goes back to the full size")

        label.text = "@wwwwwwwwwwwwwwww"
        label.layoutIfNeeded()
        XCTAssertEqual(label.font.pointSize, shrunk)
        label.frame.size.width = 400
        label.layoutIfNeeded()
        XCTAssertGreaterThan(label.font.pointSize, shrunk, "a wider header fits a larger size")
    }
}
