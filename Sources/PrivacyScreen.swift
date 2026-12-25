import SwiftUI
import UIKit

// Cover the window, including full-screen presentations and sheets, before iOS takes its snapshot.
struct PrivacyScreen: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = WindowReference(frame: .zero)
        view.isUserInteractionEnabled = false
        context.coordinator.host = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    // A full-screen cover can detach the presenting view from its window.
    final class WindowReference: UIView {
        weak var presentationWindow: UIWindow?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { presentationWindow = window }
        }
    }

    final class Coordinator: NSObject {
        weak var host: WindowReference?
        private var shield: UIView?

        override init() {
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(cover), name: UIApplication.willResignActiveNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(cover), name: UIApplication.didEnterBackgroundNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(uncover), name: UIApplication.didBecomeActiveNotification, object: nil)
        }

        @objc private func cover() {
            guard let window = host?.presentationWindow else { return }
            if let shield {
                window.bringSubviewToFront(shield)
                return
            }
            let view = UIView(frame: window.bounds)
            view.backgroundColor = .systemBackground
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.accessibilityViewIsModal = true
            view.isOpaque = true
            let icon = UIImageView(image: UIImage(named: "TimeDen89D"))
            icon.contentMode = .scaleAspectFit
            icon.layer.cornerRadius = 19
            icon.layer.cornerCurve = .continuous
            icon.clipsToBounds = true
            icon.isAccessibilityElement = false
            let name = UILabel()
            name.text = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Time Den"
            name.font = .systemFont(ofSize: 23, weight: .semibold)
            name.textColor = .label
            name.textAlignment = .center
            let brand = UIStackView(arrangedSubviews: [icon, name])
            brand.axis = .vertical
            brand.alignment = .center
            brand.spacing = 16
            brand.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(brand)
            NSLayoutConstraint.activate([
                icon.widthAnchor.constraint(equalToConstant: 84),
                icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
                brand.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                brand.centerYAnchor.constraint(equalTo: view.centerYAnchor)
            ])
            window.addSubview(view)
            view.layoutIfNeeded()
            shield = view
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-ui-seed-scroll") {
                let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                let capture = UIGraphicsImageRenderer(bounds: window.bounds).image { ctx in
                    window.layer.render(in: ctx.cgContext)
                }
                try? capture.pngData()?.write(to: folder.appendingPathComponent("qa-\(UUID().uuidString).png"))
            }
            #endif
        }

        @objc private func uncover() {
            shield?.removeFromSuperview()
            shield = nil
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
            shield?.removeFromSuperview()
        }
    }
}
