import SwiftUI
import UIKit

/// Body copy that collapses to a few lines with the expand control sitting at the end of the last
/// line, instead of on a line of its own.
struct ExpandableText: View {
    var text: String
    var lineLimit: Int = 3
    var textStyle: UIFont.TextStyle = .subheadline

    @State private var isExpanded = false
    @State private var width: CGFloat = 0
    @State private var collapsed: String?

    private var font: Font { Font(UIFont.preferredFont(forTextStyle: textStyle)) }

    var body: some View {
        content
            .font(font)
            .foregroundStyle(.secondary)
            // A hard cap as well as a measured one: if UIKit's measurement ever
            // runs a shade generous, the collapsed text truncates rather than
            // spilling onto a fourth line.
            .lineLimit(isExpanded ? nil : lineLimit)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture {
                guard collapsed != nil else { return }
                withAnimation(.snappy(duration: 0.25)) { isExpanded.toggle() }
            }
            .accessibilityAddTraits(collapsed == nil ? [] : .isButton)
            .accessibilityHint(collapsed == nil ? "" : (isExpanded ? "Collapses the description" : "Expands the description"))
            // Measured on a full-width backdrop rather than the text itself, so
            // re-cutting the string can't feed back into the measurement.
            .background {
                Color.clear
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measure(width: $0) }
            }
            .onChange(of: text) { _, _ in measure(width: width, force: true) }
    }

    private var content: Text {
        guard let collapsed else { return Text(text) }
        // Interpolated rather than concatenated with `+`, which iOS 26 deprecates.
        // The body goes in as an interpolation argument, not as part of the format
        // string, so a description containing a % is still safe.
        return isExpanded
            ? Text("\(text)  \(control("less"))")
            : Text("\(collapsed)… \(control("more"))")
    }

    private func control(_ label: String) -> Text {
        Text(label)
            .foregroundStyle(Color.appAccent)
            .fontWeight(.semibold)
    }

    private func measure(width newWidth: CGFloat, force: Bool = false) {
        guard newWidth > 0, force || abs(newWidth - width) > 0.5 else { return }
        width = newWidth
        collapsed = Self.collapse(text, to: newWidth, lines: lineLimit, style: textStyle)
    }

    /// The longest prefix that fits in `lines` lines once "… more" is appended, or
    /// nil when the whole string already fits and no control is needed.
    private static func collapse(_ text: String, to width: CGFloat, lines: Int, style: UIFont.TextStyle) -> String? {
        let regular = UIFont.preferredFont(forTextStyle: style)
        // The control renders semibold. Measuring it in the body weight under-reads
        // its width, which is enough to push it onto a line of its own. Bold runs a
        // shade wider than semibold, so any error is in the safe direction.
        let emphasised = UIFont(
            descriptor: regular.fontDescriptor.withSymbolicTraits(.traitBold) ?? regular.fontDescriptor,
            size: regular.pointSize
        )
        // Half a line of slack absorbs the small difference between UIKit's
        // measurement and SwiftUI's own layout.
        let maxHeight = regular.lineHeight * (CGFloat(lines) + 0.5)

        func height(_ attributed: NSAttributedString) -> CGFloat {
            attributed.boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            ).height
        }

        func plain(_ string: String) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [.font: regular])
        }

        func withControl(_ string: String) -> NSAttributedString {
            let result = NSMutableAttributedString(string: string + "… ", attributes: [.font: regular])
            result.append(NSAttributedString(string: "more", attributes: [.font: emphasised]))
            return result
        }

        guard height(plain(text)) > maxHeight else { return nil }

        let characters = Array(text)
        var low = 0
        var high = characters.count

        while low < high {
            let mid = (low + high + 1) / 2
            if height(withControl(String(characters[0..<mid]))) <= maxHeight {
                low = mid
            } else {
                high = mid - 1
            }
        }

        // Back off to a word boundary so the ellipsis doesn't land mid-word, then keep dropping
        // words until the control shares the last line rather than wrapping under it.
        var prefix = String(characters[0..<low])
        let halfLine = regular.lineHeight * 0.5

        while let boundary = prefix.lastIndex(where: \.isWhitespace) {
            prefix = String(prefix[..<boundary]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prefix.isEmpty else { break }
            if height(withControl(prefix)) <= height(plain(prefix)) + halfLine { break }
        }

        prefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix.isEmpty ? nil : prefix
    }
}
