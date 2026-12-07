import CarPlay
import SwiftData
import UIKit

/// The CarPlay screen, which is a second scene in this same process rather than a second app.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?

    func templateApplicationScene(
        _ scene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = interfaceController
        interfaceController.delegate = self

        Task { @MainActor in
            let open: (CPTemplate) -> Void = { [weak self] template in self?.push(template) }
            configureNowPlaying(open: open)
            let root = CarPlayTabs.root(open: open)
            interfaceController.setRootTemplate(root, animated: true, completion: nil)
        }
    }

    func templateApplicationScene(
        _ scene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        // Held weakly by nothing else, so dropping it here is what lets the scene
        // go. The header says the scene retains the controller, not the other way
        // round — keeping a reference past disconnect leaks the whole tree.
        self.interfaceController = nil
    }

    /// The two buttons on the car's player.
    @MainActor
    private func configureNowPlaying(open: @escaping (CPTemplate) -> Void) {
        let player = CPNowPlayingTemplate.shared
        let rate = CPNowPlayingPlaybackRateButton { _ in
            PlayerEngine.shared.setRate(CarPlayAudioSettings.nextSpeed(after: PlayerEngine.shared.rate))
        }
        let audio = CPNowPlayingImageButton(image: UIImage(systemName: "slider.horizontal.3") ?? UIImage()) { _ in
            open(CarPlayAudioSettings.template())
        }
        player.updateNowPlayingButtons([rate, audio])
    }

    @MainActor
    private func push(_ template: CPTemplate) {
        // Now Playing is a singleton, and pushing it a second time stacks another
        // copy that has to be popped twice to get back to the list. Playing one
        // episode after another from the car is exactly how that happens.
        guard interfaceController?.topTemplate !== template else { return }
        interfaceController?.pushTemplate(template, animated: true, completion: nil)
    }
}

extension CarPlaySceneDelegate: CPInterfaceControllerDelegate {}
