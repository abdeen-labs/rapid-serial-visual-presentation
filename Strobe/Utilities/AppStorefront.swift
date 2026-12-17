import Foundation
import Observation
import StoreKit

/// The App Store storefront this device uses, which says where the app is
/// distributed, and so whether Strobe offers AI-generated content there
/// (``offersGeneratedContent``). Reading aloud's voice is such content. In
/// China mainland it falls under the Cyberspace Administration of China's
/// rules for generative AI services, and Strobe doesn't offer it there.
///
/// StoreKit tells the storefront asynchronously, so the last one it told is
/// kept (``ReaderSettings/Keys/appStoreStorefront``) and stands from launch
/// until it tells again. Until StoreKit has told one, the device's region
/// stands in for it.
@Observable
final class AppStorefront {
    static let shared = AppStorefront()

    /// The storefront's country as StoreKit names it, an ISO 3166-1 alpha-3
    /// code such as `USA` or `CHN`; nil until StoreKit has told one.
    private(set) var countryCode: String?

    @ObservationIgnored private var task: Task<Void, Never>?

    private init() {
        countryCode = UserDefaults.standard.string(forKey: ReaderSettings.Keys.appStoreStorefront)
    }

    /// Whether Strobe offers AI-generated content here. A view that reads
    /// it follows the storefront as StoreKit tells it.
    var offersGeneratedContent: Bool {
        Self.offersGeneratedContent(
            storefront: countryCode,
            deviceRegion: Locale.current.region?.identifier
        )
    }

    /// Follows StoreKit's storefront from now on: the current one, then
    /// each change, as when the App Store account moves to another country.
    func start() {
        guard task == nil else { return }
        task = Task {
            if let storefront = await Storefront.current {
                update(storefront.countryCode)
            }
            for await storefront in Storefront.updates {
                update(storefront.countryCode)
            }
        }
    }

    private func update(_ code: String) {
        guard code != countryCode else { return }
        countryCode = code
        UserDefaults.standard.set(code, forKey: ReaderSettings.Keys.appStoreStorefront)
    }

    // MARK: - Where it's offered

    /// China mainland's storefront (ISO 3166-1 alpha-3). Hong Kong, Macao,
    /// and Taiwan have storefronts of their own.
    nonisolated static let chinaMainlandStorefront = "CHN"

    /// China mainland's region (ISO 3166-1 alpha-2), which stands in for
    /// the storefront until StoreKit has told one.
    nonisolated static let chinaMainlandRegion = "CN"

    /// Whether Strobe offers AI-generated content in `storefront`, or, until
    /// StoreKit has told one, in the device's region: everywhere but China
    /// mainland. The storefront outranks the region, so a device set to
    /// China mainland on another country's App Store offers it, and one set
    /// to another region on China mainland's doesn't.
    nonisolated static func offersGeneratedContent(storefront: String?, deviceRegion: String?) -> Bool {
        if let storefront {
            return storefront.uppercased() != chinaMainlandStorefront
        }
        return deviceRegion?.uppercased() != chinaMainlandRegion
    }
}
