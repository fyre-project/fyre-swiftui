import SwiftUI
#if os(macOS)
import AppKit

public typealias FyreTextContentType = NSTextContentType
#elseif os(watchOS)
import WatchKit

public typealias FyreTextContentType = WKTextContentType
#else
import UIKit

public typealias FyreTextContentType = UITextContentType
#endif

/// Says what a text field is for, so that the system can suggest what to type, such as a saved password.
public enum TextContentTypeModifier: @unchecked Sendable {
    case textContentType(FyreTextContentType?)
}

extension TextContentTypeModifier: RuntimeViewModifier {
    public static var baseName: String { "textContentType" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "TextContentTypeModifier"
        )
        let value: FyreTextContentType? = try syntax.parseOptionalUnlabeledArgument(
            at: 0,
            name: "textContentType",
            modifier: "TextContentTypeModifier"
        )
        self = .textContentType(value)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .textContentType(let value):
            _content.textContentType(value).fyreStyled(.contentType)
        }
    }
}

extension FyreTextContentType: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        #if os(macOS)
        let typeName = "NSTextContentType"
        #elseif os(watchOS)
        let typeName = "WKTextContentType"
        #else
        let typeName = "UITextContentType"
        #endif
        guard let name = syntax.memberName(allowingBase: typeName),
              let type = Self.named(name)
        else {
            return nil
        }
        self = type
    }

    static func named(_ name: String) -> Self? {
        switch name {
        case "name": return .name
        case "namePrefix": return .namePrefix
        case "givenName": return .givenName
        case "middleName": return .middleName
        case "familyName": return .familyName
        case "nameSuffix": return .nameSuffix
        case "nickname": return .nickname
        case "jobTitle": return .jobTitle
        case "organizationName": return .organizationName
        case "location": return .location
        case "fullStreetAddress": return .fullStreetAddress
        case "streetAddressLine1": return .streetAddressLine1
        case "streetAddressLine2": return .streetAddressLine2
        case "addressCity": return .addressCity
        case "addressState": return .addressState
        case "addressCityAndState": return .addressCityAndState
        case "sublocality": return .sublocality
        case "countryName": return .countryName
        case "postalCode": return .postalCode
        case "telephoneNumber": return .telephoneNumber
        case "emailAddress": return .emailAddress
        case "URL": return .URL
        case "creditCardNumber": return .creditCardNumber
        case "username": return .username
        case "password": return .password
        case "newPassword": return .newPassword
        case "oneTimeCode": return .oneTimeCode
        default: return beyondWatch(name)
        }
    }

    private static func beyondWatch(_ name: String) -> Self? {
        #if os(watchOS)
        return nil
        #else
        switch name {
        case "shipmentTrackingNumber": return .shipmentTrackingNumber
        case "flightNumber": return .flightNumber
        case "dateTime": return .dateTime
        case "birthdate": return .birthdate
        case "birthdateDay": return .birthdateDay
        case "birthdateMonth": return .birthdateMonth
        case "birthdateYear": return .birthdateYear
        case "creditCardSecurityCode": return .creditCardSecurityCode
        case "creditCardName": return .creditCardName
        case "creditCardGivenName": return .creditCardGivenName
        case "creditCardMiddleName": return .creditCardMiddleName
        case "creditCardFamilyName": return .creditCardFamilyName
        case "creditCardExpiration": return .creditCardExpiration
        case "creditCardExpirationMonth": return .creditCardExpirationMonth
        case "creditCardExpirationYear": return .creditCardExpirationYear
        case "creditCardType": return .creditCardType
        default: return beyondMac(name)
        }
        #endif
    }

    #if !os(watchOS)
    private static func beyondMac(_ name: String) -> Self? {
        #if os(macOS)
        return nil
        #else
        switch name {
        case "cellularEID": return .cellularEID
        case "cellularIMEI": return .cellularIMEI
        default: break
        }
        if #available(iOS 27.0, tvOS 27.0, visionOS 27.0, *) {
            switch name {
            case "cellularIMEI1": return .cellularIMEI1
            case "cellularIMEI2": return .cellularIMEI2
            case "cellularNAL": return .cellularNAL
            default: break
            }
        }
        return nil
        #endif
    }
    #endif
}
