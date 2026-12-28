import UIKit

/// The size of the iPhone's screen in pixels, held upright.
enum DeviceScreen {
    static var size: CGSize {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // Started from the Control Center, the app may have no window yet; then any recent size will do.
        return scenes.first?.screen.nativeBounds.size ?? CGSize(width: 1206, height: 2622)
    }
}
