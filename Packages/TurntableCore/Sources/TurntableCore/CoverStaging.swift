import Foundation

/// How a cover reaches the label: a small picture first, so a newly picked record shows its cover at once even on a
/// slow connection, then the sharp one, swapped in smoothly. Pure logic, so it can be tested without a network.
public enum CoverStaging {
    /// The first network fetch for a label: about 100 KB, enough for the label at the usual views.
    public static let previewPixels = 512

    /// The sizes to build the label from, smallest first. `known` is the side, in pixels, of a cover already held
    /// (the search row's, say), 0 when there is none: only larger sizes are worth fetching. A target at or below
    /// the preview size is fetched in one step.
    public static func stages(sharp: Int, known: Int) -> [Int] {
        guard sharp > 0 else { return [] }
        let wanted = sharp > previewPixels ? [previewPixels, sharp] : [sharp]
        return wanted.filter { $0 > known }
    }
}
