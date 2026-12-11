import Foundation
import SwiftUI
import Translation
import UIKit

@objc(SGInterfaceTranslationBridge)
public final class SGInterfaceTranslationBridge: NSObject {
    private static var activeHost: UIHostingController<SGInterfaceTranslationTaskView>?
    private static weak var activeParent: UIViewController?

    @objc public static func translate(_ texts: [String], sourceTag: String, targetTag: String,
                                       done: @escaping ([String]?, String?) -> Void) {
        guard #available(iOS 26.0, *) else {
            DispatchQueue.main.async { done(nil, "App translation requires iOS 26 or later.") }
            return
        }
        guard !texts.isEmpty else {
            DispatchQueue.main.async { done([], nil) }
            return
        }
        DispatchQueue.main.async {
            guard let parent = topController() else {
                done(nil, "Could not open Apple's on-device translation session.")
                return
            }
            activeHost?.willMove(toParent: nil)
            activeHost?.view.removeFromSuperview()
            activeHost?.removeFromParent()

            let view = SGInterfaceTranslationTaskView(
                texts: texts,
                source: Locale.Language(identifier: sourceTag),
                target: Locale.Language(identifier: targetTag)
            ) { result, error in
                done(result, error)
                activeHost?.willMove(toParent: nil)
                activeHost?.view.removeFromSuperview()
                activeHost?.removeFromParent()
                activeHost = nil
                activeParent = nil
            }
            let host = UIHostingController(rootView: view)
            activeHost = host
            activeParent = parent
            parent.addChild(host)
            host.view.frame = CGRect(x: -2, y: -2, width: 1, height: 1)
            host.view.alpha = 0.01
            host.view.isUserInteractionEnabled = false
            parent.view.addSubview(host.view)
            host.didMove(toParent: parent)
        }
    }

    private static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let root = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
        var current = root
        while let presented = current?.presentedViewController { current = presented }
        if let nav = current as? UINavigationController { current = nav.visibleViewController }
        if let tab = current as? UITabBarController { current = tab.selectedViewController }
        return current
    }
}

@available(iOS 26.0, *)
private struct SGInterfaceTranslationTaskView: View {
    let texts: [String]
    let source: Locale.Language
    let target: Locale.Language
    let completion: ([String]?, String?) -> Void

    @State private var didRun = false

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .translationTask(source: source, target: target) { session in
                guard !didRun else { return }
                didRun = true
                do {
                    // This is the supported Apple flow: request model downloads/permission
                    // before attempting to translate, rather than assuming models exist.
                    try await session.prepareTranslation()
                    let requests = texts.enumerated().map {
                        TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
                    }
                    let responses = try await session.translations(from: requests)
                    var output = texts
                    for response in responses {
                        if let id = response.clientIdentifier, let index = Int(id), output.indices.contains(index) {
                            output[index] = response.targetText
                        }
                    }
                    await MainActor.run { completion(output, nil) }
                } catch {
                    let message = "Apple's on-device translation could not prepare or translate this language pair: \(error.localizedDescription)"
                    await MainActor.run { completion(nil, message) }
                }
            }
    }
}
