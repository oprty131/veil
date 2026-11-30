import CoreGraphics

/// Shared media-card sizing. Kept separate from the view so the "a 4032×3024
/// photo must never render larger than the chat card" rule is testable.
public enum MediaCardLayout {
    public static let defaultMaxWidth: CGFloat = 316
    public static let defaultMaxHeight: CGFloat = 330

    public static func fit(
        _ size: CGSize,
        maxWidth: CGFloat = defaultMaxWidth,
        maxHeight: CGFloat = defaultMaxHeight
    ) -> CGSize {
        guard size.width > 0, size.height > 0 else {
            return CGSize(width: maxWidth, height: maxWidth * 9 / 16)
        }
        var width = maxWidth
        var height = width * size.height / size.width
        if height > maxHeight {
            height = maxHeight
            width = height * size.width / size.height
        }
        return CGSize(width: max(60, width), height: max(40, height))
    }
}
