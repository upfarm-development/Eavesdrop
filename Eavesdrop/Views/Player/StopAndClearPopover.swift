import SwiftUI

/// The "stop and clear the queue?" confirmation, asked where the thumb already is.
struct StopAndClearPopover: ViewModifier {
    @Binding var isPresented: Bool
    var queued: Int
    /// The appearance the popover should draw itself in.
    var scheme: ColorScheme?
    var onConfirm: () -> Void

    func body(content: Content) -> some View {
        content.popover(
            isPresented: $isPresented,
            // Above the button, pointing down at it.
            attachmentAnchor: .point(.top),
            arrowEdge: .bottom
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Stop playback and clear the queue?")
                    .font(.subheadline.weight(.semibold))

                Text(queued == 0
                     ? "This episode will be cleared from the player."
                     : "This episode and ^[\(queued) queued episode](inflect: true) will be cleared. Playback positions are kept.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button("Cancel") { isPresented = false }
                        .buttonStyle(.bordered)

                    Button("Stop & Clear", role: .destructive) {
                        isPresented = false
                        onConfirm()
                    }
                    .buttonStyle(.borderedProminent)
                    // Red, not the accent.
                    .tint(.red)
                    .foregroundStyle(.white)
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(16)
            .frame(width: 290)
            .preferredColorScheme(scheme)
            // Without this a popover becomes a sheet on a phone, which puts the
            // question back at the bottom of the screen — half of what was wrong
            // with the dialog.
            .presentationCompactAdaptation(.popover)
        }
    }
}

extension View {
    /// Asks before wiping the player, from wherever the asking was done.
    func stopAndClearConfirmation(
        isPresented: Binding<Bool>,
        queued: Int,
        scheme: ColorScheme? = nil,
        onConfirm: @escaping () -> Void
    ) -> some View {
        modifier(
            StopAndClearPopover(
                isPresented: isPresented,
                queued: queued,
                scheme: scheme,
                onConfirm: onConfirm
            )
        )
    }
}
