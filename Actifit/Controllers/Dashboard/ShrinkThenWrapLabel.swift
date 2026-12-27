//
//  ShrinkThenWrapLabel.swift
//  Actifit
//
//  UIKit only, so the logic tests (ActifitTests) compile it on its own.

import UIKit

/// A one-line label that shrinks its font to fit the width it is given, down to `minimumSize`.
/// When even that is too wide, it wraps at `minimumSize` (two lines on any iPhone, more if ever
/// needed) rather than cutting letters off. Used for the dashboard's @name, which can be 16 characters long.
final class ShrinkThenWrapLabel: UILabel {
    var minimumSize: CGFloat = 11
    private var baseFont: UIFont?
    private var fittedWidth: CGFloat = -1

    /// The size to draw at, and whether two lines are needed, in a space `available` points wide.
    /// `width(size)` measures the text at a size. Small system text is set looser than large text,
    /// so the width doesn't scale in proportion: start from the proportional guess and step down in
    /// half points until the text really fits.
    static func fit(fullSize: CGFloat, minimumSize: CGFloat, available: CGFloat,
                    width: (CGFloat) -> CGFloat) -> (size: CGFloat, twoLines: Bool) {
        let full = width(fullSize)
        guard full > available, full > 0, fullSize > minimumSize else { return (fullSize, full > available) }
        var size = min(fullSize - 0.5, floor(fullSize * available / full * 2) / 2)
        while size >= minimumSize {
            if width(size) <= available { return (size, false) }
            size -= 0.5
        }
        return (minimumSize, true)
    }

    override var font: UIFont! {
        didSet { if !fitting { baseFont = font; fittedWidth = -1; setNeedsLayout() } }
    }
    override var text: String? {
        didSet { fittedWidth = -1; setNeedsLayout() }
    }
    private var fitting = false

    override func layoutSubviews() {
        super.layoutSubviews()
        // The header pins this label to the name stack's width, so this is the space for the name.
        let available = bounds.width
        guard available > 0, abs(available - fittedWidth) > 0.5, let base = baseFont ?? font else { return }
        fittedWidth = available
        let string = (text ?? "") as NSString
        let result = ShrinkThenWrapLabel.fit(fullSize: base.pointSize, minimumSize: minimumSize, available: available) {
            ceil(string.size(withAttributes: [.font: base.withSize($0)]).width)
        }
        fitting = true
        font = base.withSize(result.size)
        fitting = false
        numberOfLines = result.twoLines ? 0 : 1   // 0: as many lines as the name needs, never clipped
        lineBreakMode = result.twoLines ? .byCharWrapping : .byTruncatingTail
        preferredMaxLayoutWidth = result.twoLines ? available : 0
        invalidateIntrinsicContentSize()
    }
}
