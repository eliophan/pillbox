import Foundation

extension Bundle {
    static let pillboxResources: Bundle = {
        // SwiftPM's standalone executable lookup differs across toolchains.
        if let url = Bundle.main.url(forResource: "Pillbox_PillboxApp", withExtension: "bundle"),
           let bundle = Bundle(url: url) {
            return bundle
        }
        return .module
    }()
}
