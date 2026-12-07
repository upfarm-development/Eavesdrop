import SwiftUI
import UIKit

/// One choice of app icon: the mark at one of three sizes.
struct AppIconChoice: Identifiable, Hashable {
    /// The asset name, and what `setAlternateIconName` is given. Nil is the icon
    /// the app ships with, which iOS has no name for.
    var assetName: String?
    var title: String

    var id: String { assetName ?? "default" }

    /// The names of the preview image sets.
    var previewLight: String
    var previewDark: String

    /// The grounds this exact icon is drawn on, for anything painting itself to match.
    var groundLight: UInt32 { 0xF1E8E1 }
    var groundDark: UInt32 { 0x191F44 }

    func preview(dark: Bool) -> String { dark ? previewDark : previewLight }
    func ground(dark: Bool) -> UInt32 { dark ? groundDark : groundLight }

    /// Whether text laid over the ground needs to be dark.
    func isLightGround(dark: Bool) -> Bool {
        let ground = ground(dark: dark)
        func channel(_ shift: UInt32) -> Double { Double((ground >> shift) & 0xff) / 255 }
        return Color.isLight(red: channel(16), green: channel(8), blue: channel(0))
    }
}

/// The mark, at each size it is being tried at.
struct AppIconGroup: Identifiable {
    var title: String
    var choices: [AppIconChoice]

    var id: String { title }

    static let all: [AppIconGroup] = [
        AppIconGroup(title: "Size", choices: [
            // 100 is the one the app ships with, so it has no alternate name —
            // iOS calls the primary icon nothing at all.
            AppIconChoice(assetName: nil, title: "100%",
                          previewLight: "IconPreview-100-Light",
                          previewDark: "IconPreview-100-Dark"),
            AppIconChoice(assetName: "AppIcon-105", title: "105%",
                          previewLight: "IconPreview-105-Light",
                          previewDark: "IconPreview-105-Dark"),
            AppIconChoice(assetName: "AppIcon-110", title: "110%",
                          previewLight: "IconPreview-110-Light",
                          previewDark: "IconPreview-110-Dark")
        ])
    ]

    /// Every name the app can actually set, for spotting one it no longer can.
    static let knownNames: Set<String> = Set(all.flatMap { $0.choices.compactMap(\.assetName) })

    /// What a stored/reported icon name resolves to.
    static func resolve(named name: String?) -> AppIconChoice {
        let resolved = name.flatMap { knownNames.contains($0) ? $0 : nil }
        for group in all {
            if let match = group.choices.first(where: { $0.assetName == resolved }) { return match }
        }
        // Unreachable: the primary has a nil name and is in the first group.
        return all[0].choices[0]
    }

    /// The icon iOS is showing, whatever it is.
    @MainActor
    static func current() -> AppIconChoice {
        resolve(named: UIApplication.shared.alternateIconName)
    }
}

/// Picks the icon on the home screen.
struct AppIconPicker: View {
    @State private var current = UIApplication.shared.alternateIconName
    @State private var failure: String?

    /// How wide the grid actually is, rather than how wide the window is.
    @State private var gridWidth: CGFloat = 0

    /// Two across on a phone, three where there is room.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 16), count: gridWidth >= 640 ? 3 : 2)
    }

    /// The name iOS will actually be showing.
    private var selection: String? {
        guard let current, AppIconGroup.knownNames.contains(current) else { return nil }
        return current
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(AppIconGroup.all) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(group.title)
                            .font(.headline)
                            .padding(.horizontal, Metrics.gutter)

                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(group.choices) { choice in
                                Button {
                                    select(choice)
                                } label: {
                                    tile(choice)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, Metrics.gutter)
                    }
                }

                if let failure {
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, Metrics.gutter)
                }

                Text("Each icon is a pair. The one in front is what you get in light mode, the one behind in dark, and iOS swaps them with the rest of the phone — that part is not a setting. Changing the icon shows an alert from iOS; that is the system asking, not the app, and it cannot be turned off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 24)
            }
            .padding(.top, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
        .background { AmbientBackground() }
        .navigationTitle("App Icon")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func tile(_ choice: AppIconChoice) -> some View {
        let isCurrent = choice.assetName == selection

        return VStack(spacing: 6) {
            artwork(choice, isCurrent: isCurrent)

            Text(choice.title)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .contentShape(.rect)
        .animation(.snappy(duration: 0.2), value: isCurrent)
    }

    /// The pair, one behind the other.
    private func artwork(_ choice: AppIconChoice, isCurrent: Bool) -> some View {
        Color.clear
            .aspectRatio(1.72, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    let front = proxy.size.height
                    let back = front * 0.92

                    ZStack(alignment: .topLeading) {
                        Image(choice.previewDark)
                            .resizable()
                            .frame(width: back, height: back)
                            .clipShape(.rect(cornerRadius: back * 0.22))
                            .overlay {
                                RoundedRectangle(cornerRadius: back * 0.22)
                                    .strokeBorder(.white.opacity(0.22), lineWidth: 0.5)
                            }
                            .offset(x: front * 0.80, y: front * 0.05)

                        Image(choice.previewLight)
                            .resizable()
                            .frame(width: front, height: front)
                            .clipShape(.rect(cornerRadius: front * 0.22))
                            .overlay {
                                RoundedRectangle(cornerRadius: front * 0.22)
                                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
                            }
                            // Lifts the front icon off the one behind it, which
                            // matters most where the two colourways are close.
                            .shadow(color: .black.opacity(0.16), radius: 3, x: -1, y: 1)
                    }
                    // Sized to the whole cell so the ring can go round the pair.
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                    .overlay {
                        if isCurrent {
                            RoundedRectangle(cornerRadius: front * 0.30)
                                .strokeBorder(Color.appAccent, lineWidth: 3)
                                .padding(-5)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if isCurrent {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(.white, Color.appAccent)
                                .offset(x: 3, y: 3)
                        }
                    }
                }
            }
    }

    private func select(_ choice: AppIconChoice) {
        guard choice.assetName != selection else { return }
        guard UIApplication.shared.supportsAlternateIcons else {
            failure = "This iPhone will not change app icons."
            return
        }

        UIApplication.shared.setAlternateIconName(choice.assetName) { error in
            Task { @MainActor in
                if let error {
                    failure = error.localizedDescription
                } else {
                    failure = nil
                }
                // Read back rather than assume: a refusal leaves the old icon in
                // place, and a tick on the one that failed would be a lie.
                current = UIApplication.shared.alternateIconName
            }
        }
    }
}
