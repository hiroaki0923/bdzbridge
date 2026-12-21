import SwiftUI

/// As wide as a page of prose, or a bar's one control, goes where the window is wider than this: about a
/// comfortable line of text at the default text size. Nothing narrower is touched: an iPhone, a sheet.
enum Readable {
    static let width: CGFloat = 672
}

extension View {
    /// A row in a list is tapped anywhere along it, not only on the words. A plain button's hit area is
    /// its content, so a row of short text leaves the rest of the line dead and the tap does nothing,
    /// which reads as the app ignoring you.
    func rowHitArea() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    /// A row's lines each as tall as its words need. At the accessibility sizes a list gives a stack of texts
    /// that wrap less height than that: under a title on two lines, the line of small print is cut to one.
    func rowLinesInFull() -> some View {
        fixedSize(horizontal: false, vertical: true)
    }

    /// A small button's tap area grown `inset` points on every side, towards the 44 a finger needs, without
    /// moving it or anything beside it: the area reaches into the space around the button. For the ones drawn
    /// smaller than that -- a tick box, a zoom button -- which otherwise answer only to a tap on the glyph.
    func hitArea(growingBy inset: CGFloat) -> some View {
        hitArea(horizontal: inset, vertical: inset)
    }

    /// The same, grown by different amounts across and up and down. For a button in a strip not much taller
    /// than it: an area reaching past the strip's edge would take the taps meant for the row under it, so up
    /// and down it goes no further than the strip's own padding.
    func hitArea(horizontal: CGFloat, vertical: CGFloat) -> some View {
        padding(.horizontal, horizontal).padding(.vertical, vertical)
            .contentShape(Rectangle())
            .padding(.horizontal, -horizontal).padding(.vertical, -vertical)
    }
}

extension Text {
    /// What stands between the pieces of a row's line of small print, now that the line is one text: two
    /// spaces, about the six points they had between them as views side by side.
    static var rowGap: Text { Text(verbatim: "  ") }
}

extension Color {
    /// The orange of the words and marks that say a programme is reserved, waiting to be sent, or clashing
    /// with another. The system orange is about 2.2:1 against white, too faint for what is often the only
    /// sign on a row that it is reserved. In light mode this is the shade iOS itself switches to under
    /// Increase Contrast; in dark mode the system's own, which already stands out against black.
    static let legibleOrange = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemOrange.resolvedColor(with: traits)
            : UIColor(red: 201 / 255, green: 52 / 255, blue: 0, alpha: 1)
    })
}

/// A station's logo set inside a line of text rather than beside it, so that the logo and the words wrap as one
/// line: as a row of separate views, each is squeezed into a column of its own at a large text size.
/// Decorative: the channel's name follows it, and is what VoiceOver reads.
@MainActor
enum InlineLogo {
    /// The logo, `height` points tall, or nil when the station has none. Plenty have none: the recorder only
    /// has the ones it has been sent.
    static func text(_ png: Data?, height: CGFloat) -> Text? {
        guard let png, let image = UIImage(data: png)?.cgImage else { return nil }
        return text(image, height: height)
    }

    /// The logo, or as much blank space when there is none, for a list that lines up what follows it.
    static func holdingSpace(_ png: Data?, height: CGFloat) -> Text {
        text(png, height: height) ?? blank.map { text($0, height: height) } ?? Text("")
    }

    /// A clear image the shape of a logo, which the recorder sends at 64 by 36.
    private static let blank: CGImage? = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36), format: format).image { _ in }.cgImage
    }()

    private static func text(_ image: CGImage, height: CGFloat) -> Text {
        // An image in a line of text stands on the baseline like a letter, and one as tall as the line then
        // sits above the words beside it. A fifth of its height lower centres it on them.
        Text(Image(decorative: image, scale: CGFloat(image.height) / height).renderingMode(.original))
            .baselineOffset(-height / 5)
    }
}
