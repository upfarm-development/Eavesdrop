import SwiftUI

/// Makes a grouped list obey True Black.
private struct TrueBlackSurface: ViewModifier {
    @Environment(\.appSettings) private var settings
    @Environment(\.colorScheme) private var colorScheme

    private var isOn: Bool {
        colorScheme == .dark && (settings?.trueBlackDark ?? false)
    }

    func body(content: Content) -> some View {
        if isOn {
            content
                .scrollContentBackground(.hidden)
                .background(Color.black.ignoresSafeArea())
                .listRowBackground(Color(white: 0.055))
        } else {
            content
        }
    }
}

extension View {
    /// Applied to every settings list, so one switch reaches all of them.
    func trueBlackSurface() -> some View {
        modifier(TrueBlackSurface())
    }
}
