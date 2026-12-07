import Foundation
import Intents
import UniformTypeIdentifiers
import UserNotifications

/// Tells you a show has published, without a server knowing anything about you.
@MainActor
enum NewEpisodeNotifier {
    /// Asks once, when somebody turns the setting on.
    static func requestAuthorization() async -> Bool {
        let centre = UNUserNotificationCenter.current()
        let settings = await centre.notificationSettings()

        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            // Only Settings can undo this; asking again does nothing at all.
            return false
        default:
            return (try? await centre.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        }
    }

    static var isAuthorized: Bool {
        get async {
            switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
            case .authorized, .provisional, .ephemeral: true
            default: false
            }
        }
    }

    /// One notification per show per sweep, never one per episode.
    static func announce(_ episodes: [Episode], for podcast: Podcast) {
        guard let newest = episodes.max(by: { $0.publishedAt < $1.publishedAt }) else { return }

        let title = podcast.title
        let body = episodes.count == 1
            ? newest.title
            : "\(newest.title) and \(episodes.count - 1) more"
        // Grouped by show, so several shows publishing overnight stack per show
        // rather than as one undifferentiated pile.
        let thread = podcast.feedURL
        // One pending notification per show: a second sweep before the first was
        // read should replace it rather than add to it.
        let identifier = "new-episodes-\(podcast.feedURL)"
        let episodeID = newest.id

        let stored = storedCover(for: podcast)

        // The cover goes in the icon's place if it can, and on the side if it
        // cannot. Never both: it is one picture, and twice in one banner reads
        // as a mistake.
        let draft = Self.content(title: title, body: body, thread: thread,
                                 episodeID: episodeID, cover: nil)
        let asMessage = Self.message(draft, show: title, showID: thread,
                                     episodeID: episodeID, cover: stored)

        let cover = asMessage == nil ? stored.flatMap { cover(from: $0) } : nil
        let coverFile = cover?.file
        let request = UNNotificationRequest(
            identifier: identifier,
            content: asMessage ?? Self.content(title: title, body: body, thread: thread,
                                               episodeID: episodeID, cover: cover?.attachment),
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request) { error in
            guard let error else {
#if DEBUG || PERF_LOGGING
                let note = "alert posted for \(title), \(coverFile == nil ? "no cover" : "with cover")"
                Task { @MainActor in Diagnostics.log(note) }
#endif
                return
            }

            // The system takes ownership of an attachment only when it schedules
            // the request, so a refusal leaves the copy sitting in tmp. Nothing
            // else here ever cleans that directory.
            if let coverFile { try? FileManager.default.removeItem(at: coverFile) }

            // A refused attachment does not cost the picture, it costs the whole notification:
            // Apple's rule is that a request whose attachment is corrupt, invalid or of an
            // unsupported type is simply not scheduled.
            if coverFile != nil {
                let plain = UNNotificationRequest(
                    identifier: identifier,
                    content: Self.content(title: title, body: body, thread: thread,
                                          episodeID: episodeID, cover: nil),
                    trigger: nil
                )
                UNUserNotificationCenter.current().add(plain)
            }

#if DEBUG || PERF_LOGGING
            let note = "alert REFUSED for \(title): \(error.localizedDescription)"
                + (coverFile == nil ? "" : " — retried without the cover")
            Task { @MainActor in Diagnostics.log(note) }
#endif
        }
        BackgroundActivity.countAlert()
    }

    /// Assembled from pieces rather than copied from the first attempt, so the
    /// retry below can build its own without reaching back into a content object
    /// made on another actor.
    private nonisolated static func content(
        title: String,
        body: String,
        thread: String,
        episodeID: String,
        cover: UNNotificationAttachment?
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = thread
        content.userInfo = ["episodeID": episodeID]
        if let cover { content.attachments = [cover] }
        return content
    }

    /// The same alert, told as a message from the show.
    private static func message(
        _ draft: UNMutableNotificationContent,
        show: String,
        showID: String,
        episodeID: String,
        cover: URL?
    ) -> UNNotificationContent? {
        let avatar = cover
            .flatMap { try? Data(contentsOf: $0) }
            .map { INImage(imageData: $0) }

        let sender = INPerson(
            personHandle: INPersonHandle(value: showID, type: .unknown),
            nameComponents: nil,
            displayName: show,
            image: avatar,
            contactIdentifier: nil,
            customIdentifier: showID
        )
        let intent = INSendMessageIntent(
            recipients: nil,
            outgoingMessageType: .outgoingMessageText,
            content: draft.body,
            speakableGroupName: nil,
            // Stable per show, so episodes of one show read as one conversation.
            conversationIdentifier: showID,
            serviceName: nil,
            sender: sender,
            attachments: nil
        )

        // Donated because Apple's own flow donates before updating, and identified so it can be
        // taken back: `INInteraction.delete(with:)` on this group is what unfollowing a show should
        // eventually call, since a donation that outlives the reason for…
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        interaction.identifier = "\(showID)#\(episodeID)"
        interaction.groupIdentifier = showID
        interaction.donate(completion: nil)

        return try? draft.updating(from: intent)
    }

    /// A cover ready to be attached, and the file it was copied to.
    private struct Cover {
        let attachment: UNNotificationAttachment
        let file: URL
    }

    /// The show's cover, as something the notification can carry.
    private static func storedCover(for podcast: Podcast) -> URL? {
        guard let artwork = podcast.artworkImageURL else { return nil }

        let sizes = [ArtworkCache.fullPixels, ArtworkCache.thumbnailPixels, ArtworkCache.rowPixels]
        return sizes
            .lazy
            .map { ArtworkCache.diskURL(for: artwork, maxPixelSize: $0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func cover(from stored: URL) -> Cover? {
        // The cache names its files `.img`, which is not a type iOS recognises;
        // an attachment it cannot identify is refused. Both disk paths write
        // JPEG, so the extension and the hint below are the truth about it.
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("cover-\(UUID().uuidString).jpg")
        guard (try? FileManager.default.copyItem(at: stored, to: copy)) != nil else { return nil }

        guard let attachment = try? UNNotificationAttachment(
            identifier: "cover",
            url: copy,
            options: [UNNotificationAttachmentOptionsTypeHintKey: UTType.jpeg.identifier]
        ) else {
            try? FileManager.default.removeItem(at: copy)
            return nil
        }
        return Cover(attachment: attachment, file: copy)
    }
}
