@testable import FyreSwiftUI
import SwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif
#if os(macOS)
import FyreCraneMock
#endif

@MainActor
@Suite("Text content types and dictation in searches", .oneAtATime)
struct TextContentTypeTests {
    @Test("A content type exists on the platforms that have it", arguments: [
        ("username password newPassword oneTimeCode", "mac ios tv watch vision"),
        ("name namePrefix givenName middleName familyName nameSuffix nickname jobTitle", "mac ios tv watch vision"),
        ("organizationName location fullStreetAddress streetAddressLine1 streetAddressLine2", "mac ios tv watch vision"),
        ("addressCity addressState addressCityAndState sublocality countryName postalCode", "mac ios tv watch vision"),
        ("telephoneNumber emailAddress URL creditCardNumber", "mac ios tv watch vision"),
        ("shipmentTrackingNumber flightNumber dateTime", "mac ios tv vision"),
        ("birthdate birthdateDay birthdateMonth birthdateYear", "mac ios tv vision"),
        ("creditCardSecurityCode creditCardName creditCardGivenName creditCardMiddleName", "mac ios tv vision"),
        ("creditCardFamilyName creditCardExpiration creditCardExpirationMonth", "mac ios tv vision"),
        ("creditCardExpirationYear creditCardType", "mac ios tv vision"),
        ("cellularEID cellularIMEI", "ios tv vision"),
    ])
    func contentTypes(names: String, platforms: String) {
        let registry = FyreElementRegistry.standard()
        for name in names.split(separator: " ") {
            #expect(
                registry.supportsModifierSignature("textContentType(.\(name))") == platforms.contains(Self.platform),
                "textContentType(.\(name))"
            )
        }
    }

    @Test("Dictation in a search is for iPhone, iPad and Vision Pro", arguments: [
        ("automatic", "ios vision"),
        ("inline(activation: .onSelect)", "ios vision"),
        ("inline(activation: .onLook)", "ios vision"),
        ("preventDictation", "vision"),
    ])
    func searchDictation(behavior: String, platforms: String) {
        let registry = FyreElementRegistry.standard()
        let exists = registry.supportsModifierSignature("searchDictationBehavior(.\(behavior))")
        #expect(exists == platforms.contains(Self.platform))
    }

    #if os(macOS)
    @Test("The fields of a page on a Mac have their content type")
    func fieldsOnMac() async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: """
        <VStack>
            <TextField prompt="Name" style="textContentType(.username)" />
            <SecureField prompt="Password" style="textContentType(.password)" />
        </VStack>
        """)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 200))
        var types: Set<NSTextContentType> = []
        let hasTypes = await waitUntil {
            window.layout()
            var views: [NSView] = [window.hosting]
            while let view = views.popLast() {
                if let type = (view as? NSTextField)?.contentType {
                    types.insert(type)
                }
                views.append(contentsOf: view.subviews)
            }
            return types == [.username, .password]
        }
        #expect(hasTypes, "\(types)")
        window.close()
        await engine.shutdown()
    }
    #endif

    private static var platform: String {
        #if os(macOS)
        "mac"
        #elseif os(iOS)
        "ios"
        #elseif os(tvOS)
        "tv"
        #elseif os(watchOS)
        "watch"
        #else
        "vision"
        #endif
    }
}
