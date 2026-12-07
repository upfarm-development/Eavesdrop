import CloudKit
import Foundation
import SwiftData
import UIKit

/// Wakes the app when a show somewhere has published, so the sweep that posts new episode alerts
/// runs on something better than iOS's own timing.
@MainActor
enum NewEpisodePush {
    /// The container the library already syncs through.
    private static let containerID = "iCloud.com.example.eavesdrop"

    private static let recordType = "Pulse"

    /// Versioned, because a subscription is stored on Apple's servers and outlives any number of
    /// app updates.
    private static let subscriptionID = "eavesdrop-pulse-v1"

    /// Matched by the predicate below and written by the poller.
    private static let channel = "all"

    /// Set once the subscription is known to be on the server.
    private static let registeredKey = "newEpisodePushRegistered"

    private static var database: CKDatabase {
        CKContainer(identifier: containerID).publicCloudDatabase
    }

    // MARK: - Registration

    /// Brings the server into line with the setting, at launch and whenever it changes.
    static func reconcile(notifyingEnabled: Bool) async {
        notifyingEnabled ? await enable() : await disable()
    }

    /// The same, working the answer out for itself.
    static func reconcile(context: ModelContext) async {
        await reconcile(notifyingEnabled: anyAlertsEnabled(in: context))
    }

    /// Whether anything on this device could still post an alert.
    private static func anyAlertsEnabled(in context: ModelContext) -> Bool {
        if AppSettings.current(in: context).notifyNewEpisodes { return true }

        var descriptor = FetchDescriptor<Podcast>(
            predicate: #Predicate { $0.overrideNotifyNewEpisodes == true }
        )
        // One is enough to answer the question.
        descriptor.fetchLimit = 1
        return ((try? context.fetchCount(descriptor)) ?? 0) > 0
    }

    private static func enable() async {
        // Ask the server whether this device is subscribed *here*, rather than trusting the local
        // flag on its own.
        if UserDefaults.standard.bool(forKey: registeredKey) {
            do {
                _ = try await database.subscription(for: subscriptionID)
                return
            } catch let error as CKError where error.code == .unknownItem {
                // Flagged here, subscribed nowhere. The interesting case, and
                // worth a line: it is what moving between build channels looks
                // like from inside the app.
                Diagnostics.log("push: flagged but not subscribed in this environment — subscribing again")
            } catch {
                // Offline, or signed out. Neither is an answer, so leave the
                // flag alone and ask again next launch rather than write a
                // second subscription over one that may be perfectly good.
                Diagnostics.log("push: could not check the pulse subscription — \(error.localizedDescription)")
                return
            }
        }

        let subscription = CKQuerySubscription(
            recordType: recordType,
            predicate: NSPredicate(format: "channel == %@", channel),
            subscriptionID: subscriptionID,
            options: [.firesOnRecordCreation]
        )

        let info = CKSubscription.NotificationInfo()
        // Silent.
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info

        do {
            _ = try await database.save(subscription)
            UserDefaults.standard.set(true, forKey: registeredKey)
            Diagnostics.log("push: pulse subscription saved")
        } catch let error as CKError where error.code == .serverRejectedRequest {
            // Almost always the record type not existing yet — the schema is created by the first
            // write from the poller, not from here.
            Diagnostics.log("push: rejected — does the Pulse record type exist? \(error.localizedDescription)")
        } catch let error as CKError where error.code == .notAuthenticated {
            // No iCloud account. Not an error to report and not worth retrying
            // now: the flag stays unset, so the next launch tries again, and
            // signing in is the only thing that changes the answer.
            Diagnostics.log("push: no iCloud account, pulse subscription deferred")
        } catch {
            Diagnostics.log("push: pulse subscription failed — \(error.localizedDescription)")
        }
    }

    private static func disable() async {
        guard UserDefaults.standard.bool(forKey: registeredKey) else { return }
        do {
            _ = try await database.deleteSubscription(withID: subscriptionID)
            UserDefaults.standard.set(false, forKey: registeredKey)
            Diagnostics.log("push: pulse subscription removed")
        } catch {
            // Left flagged as registered on purpose. A delete that failed means
            // the subscription may well still be there, and clearing the flag
            // would lose the only record that it is.
            Diagnostics.log("push: pulse subscription removal failed — \(error.localizedDescription)")
        }
    }

    // MARK: - Receiving

    /// Whether an incoming push is the pulse rather than somebody else's.
    static func subscriptionDescription(_ userInfo: [AnyHashable: Any]) -> String {
        guard let info = userInfo as? [String: NSObject],
              let notification = CKNotification(fromRemoteNotificationDictionary: info)
        else { return "unreadable" }
        return notification.subscriptionID ?? "no subscription id"
    }

    static func isPulse(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard let info = userInfo as? [String: NSObject],
              let notification = CKNotification(fromRemoteNotificationDictionary: info)
        else { return false }
        return notification.subscriptionID == subscriptionID
    }
}
