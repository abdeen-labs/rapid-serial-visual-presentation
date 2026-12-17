import Testing
@testable import Strobe

/// Reading aloud's voice is AI-generated content, which Strobe doesn't offer
/// in China mainland's App Store, nor, until StoreKit tells the storefront,
/// on a device set to China mainland.
struct AppStorefrontTests {

    private func offers(storefront: String?, deviceRegion: String?) -> Bool {
        AppStorefront.offersGeneratedContent(storefront: storefront, deviceRegion: deviceRegion)
    }

    @Test func chinaMainlandsStorefrontGoesWithout() {
        #expect(!offers(storefront: "CHN", deviceRegion: nil))
        #expect(!offers(storefront: "CHN", deviceRegion: "CN"))
    }

    @Test func otherStorefrontsOfferIt() {
        for storefront in ["USA", "GBR", "JPN", "SGP", "HKG", "MAC", "TWN"] {
            #expect(offers(storefront: storefront, deviceRegion: nil), "\(storefront)")
        }
    }

    @Test func theStorefrontOutranksTheDeviceRegion() {
        #expect(offers(storefront: "USA", deviceRegion: "CN"))
        #expect(!offers(storefront: "CHN", deviceRegion: "US"))
    }

    @Test func theDeviceRegionStandsInUntilStoreKitTells() {
        #expect(!offers(storefront: nil, deviceRegion: "CN"))
        for region in ["US", "GB", "HK", "MO", "TW"] {
            #expect(offers(storefront: nil, deviceRegion: region), "\(region)")
        }
    }

    @Test func withNeitherKnownItsOffered() {
        #expect(offers(storefront: nil, deviceRegion: nil))
    }

    @Test func codesMatchWhateverTheirCase() {
        #expect(!offers(storefront: "chn", deviceRegion: nil))
        #expect(!offers(storefront: nil, deviceRegion: "cn"))
    }
}
