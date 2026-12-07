import SwiftData
import SwiftUI
import UserNotifications
import UIKit

@main
struct EavesdropApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    private let container: ModelContainer
    private let storeMode: StoreMode

    init() {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        (container, storeMode) = Self.makeContainer(schema: schema)
#if DEBUG || PERF_LOGGING
        Diagnostics.begin("store=\(storeMode.rawValue)")
#endif
        // Registration has to happen before launch completes.
        BackgroundRefresh.register(container: container)

#if DEBUG || PERF_LOGGING
        Task { @MainActor in FrameWatch.startIfRequested() }

        // Nothing was listening for this, so the one warning iOS gives before it
        // starts ending apps went unanswered. The decoded covers are the largest
        // thing the app holds that it can simply let go of.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            ArtworkCache.shared.releaseMemory()
            MainActor.assumeIsolated {
                Diagnostics.log("memory warning; released artwork. " + Diagnostics.footprint())
            }
        }
#endif

#if DEBUG
        // Set SIMULATE_BG_REFRESH in the environment to drive a real background
        // wake on a device (devicectl forwards DEVICECTL_CHILD_-prefixed vars).
        // Delayed so registration and the scene are fully up first.
        if ProcessInfo.processInfo.environment["SIMULATE_BG_REFRESH"] != nil {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                BackgroundRefresh.simulateLaunch()
            }
        }

        let seeding = container
        MainActor.assumeIsolated { LatestSeed.runIfRequested(container: seeding) }
#endif
    }

    /// CloudKit when there's an iCloud account and a provisioned container, on-disk local
    /// otherwise, and in-memory only if the store is unopenable.
    private static let syncedTypes: [any PersistentModel.Type] =
        [Podcast.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self]

    /// The episode cache, rebuilt from feeds and never sent anywhere.
    private static let localTypes: [any PersistentModel.Type] = [Episode.self]

    private static func makeContainer(schema: Schema) -> (ModelContainer, StoreMode) {
        // xctest launches this app to host the test bundle, so this runs alongside every test's own
        // throwaway container in the same process.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            let memory = ModelConfiguration("xctest-host", schema: schema, isStoredInMemoryOnly: true)
            return ((try? ModelContainer(for: schema, configurations: [memory]))!, .memory)
        }

        let syncedSchema = Schema(syncedTypes)
        let localSchema = Schema(localTypes)

        if FileManager.default.ubiquityIdentityToken != nil {
            let cloud = ModelConfiguration(
                "synced",
                schema: syncedSchema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .automatic
            )
            let cache = ModelConfiguration(
                "cache",
                schema: localSchema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .none
            )
            if let container = try? ModelContainer(for: schema, configurations: cloud, cache) {
                return (container, .cloudKit)
            }
        }

        let localSynced = ModelConfiguration(
            "synced",
            schema: syncedSchema,
            isStoredInMemoryOnly: false,
            cloudKitDatabase: .none
        )
        let localCache = ModelConfiguration(
            "cache",
            schema: localSchema,
            isStoredInMemoryOnly: false,
            cloudKitDatabase: .none
        )
        if let container = try? ModelContainer(for: schema, configurations: localSynced, localCache) {
            return (container, .local)
        }

        // Last resort so the app still launches; SyncCoordinator surfaces this
        // state in Settings rather than letting it fail silently.
        let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return ((try? ModelContainer(for: schema, configurations: [memory]))!, .memory)
    }

    var body: some Scene {
        WindowGroup {
            RootView(storeMode: storeMode)
        }
        .modelContainer(container)
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    private let notifications = NotificationPresenter()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // A background launch (BGAppRefreshTask, a silent push, iOS regenerating a snapshot)
        // reaches this with applicationState == .background and no scene ever drawn.
        Diagnostics.log("launch: applicationState=\(application.applicationState.rawValue)")
        // Without a delegate, iOS drops any notification that arrives while the app is open —
        // silently, with nothing in the log to say so.
        UNUserNotificationCenter.current().delegate = notifications
        // Required before any CloudKit subscription can deliver anything.
        application.registerForRemoteNotifications()
        return true
    }

    /// iOS has issued a push token for this install.
    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let prefix = deviceToken.prefix(4).map { String(format: "%02x", $0) }.joined()
        Diagnostics.log("push: apns token issued, \(deviceToken.count) bytes, \(prefix)…")
    }

    /// And when it does not.
    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        Diagnostics.log("push: apns registration failed — \(error.localizedDescription)")
    }

    /// A silent push, from one of two places.
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        guard NewEpisodePush.isPulse(userInfo) else {
            // Logged, quietly, because the difference between "no push arrived" and "a push arrived
            // and was not recognised as ours" is invisible otherwise, and the two have nothing in
            // common as faults.
            Diagnostics.log("push: not ours, left to CloudKit (\(NewEpisodePush.subscriptionDescription(userInfo)))")
            completionHandler(.noData)
            return
        }

        Diagnostics.log("push: pulse received, sweeping")
        BackgroundActivity.began(kind: .push)

        guard let container = BackgroundRefresh.registeredContainer else {
            completionHandler(.failed)
            return
        }

        // The same sweep the timed wake runs, at the same priority and for the same reason — nobody
        // is watching this one either.
        Task(priority: .utility) { @MainActor in
            let finished = await BackgroundRefresh.sweep(container: container)
            BackgroundActivity.ended(finished: finished)
            completionHandler(finished ? .newData : .failed)
        }
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            DownloadManager.shared.backgroundCompletionHandler = completionHandler

            // iOS launches the app to say that a download has finished, and when it does no scene
            // is drawn, so the place the download manager is normally set up — the root view's
            // first task — never runs.
            if !DownloadManager.shared.isConfigured,
               let container = BackgroundRefresh.registeredContainer {
                DownloadManager.shared.configure(context: ModelContext(container))
            }
        }
    }
}

/// Lets notifications show themselves while the app is in the foreground.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
