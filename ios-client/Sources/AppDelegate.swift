import UIKit
import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .allButUpsideDown

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        application.isIdleTimerDisabled = true
        return true
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }
}

enum OrientationManager {
    /// Forces strict Landscape mode (used when entering the full-screen virtual controller).
    static func lockLandscape() {
        AppDelegate.orientationLock = [.landscapeLeft, .landscapeRight]
        applyGeometryUpdate(.landscapeRight)
    }

    /// Allows Portrait or Landscape on the Home pairing screen.
    static func unlockForHome() {
        AppDelegate.orientationLock = [.portrait, .landscapeLeft, .landscapeRight]
        applyGeometryUpdate(.portrait)
    }

    private static func applyGeometryUpdate(_ preferred: UIInterfaceOrientationMask) {
        DispatchQueue.main.async {
            for scene in UIApplication.shared.connectedScenes {
                guard let windowScene = scene as? UIWindowScene else { continue }
                for window in windowScene.windows {
                    window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                }
                let prefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: preferred)
                windowScene.requestGeometryUpdate(prefs) { _ in }
            }
        }
    }
}

/// Custom UIHostingController that defers system screen-edge gestures (Home indicator, Control Center)
/// while in full-screen controller mode so fast thumb swipes near edges never minimize the app.
final class GamepadHostingController<Content: View>: UIHostingController<Content> {
    var deferSystemGestures: Bool = false {
        didSet {
            if oldValue != deferSystemGestures {
                setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                setNeedsUpdateOfHomeIndicatorAutoHidden()
            }
        }
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        deferSystemGestures
    }

    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        deferSystemGestures ? .all : []
    }
}

/// Invisible UIViewControllerRepresentable bridge to toggle edge-gesture deferral from SwiftUI.
struct SystemEdgeGestureDeferral: UIViewControllerRepresentable {
    let active: Bool

    func makeUIViewController(context: Context) -> DeferralController {
        let vc = DeferralController()
        vc.isActive = active
        return vc
    }

    func updateUIViewController(_ uiViewController: DeferralController, context: Context) {
        uiViewController.isActive = active
    }

    final class DeferralController: UIViewController {
        var isActive: Bool = false {
            didSet {
                if oldValue != isActive {
                    setNeedsUpdateOfHomeIndicatorAutoHidden()
                    setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                    parent?.setNeedsUpdateOfHomeIndicatorAutoHidden()
                    parent?.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                }
            }
        }

        override var prefersHomeIndicatorAutoHidden: Bool { isActive }
        override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { isActive ? .all : [] }
    }
}
