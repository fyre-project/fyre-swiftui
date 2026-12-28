import SwiftUI

/// Where a dialog for files opens: `fileDialogDefaultDirectory(URL(string: "…"))`, or `fileDialogDefaultDirectory(attr(folder))`. With `nil`, the
/// system decides.
enum FileDialogDefaultDirectoryModifier: @unchecked Sendable {
    case fileDialogDefaultDirectory(FyreAddressArgument?)
}

extension FileDialogDefaultDirectoryModifier: RuntimeViewModifier {
    static var baseName: String { "fileDialogDefaultDirectory" }
    static var attributeReferences: [String] { ["0"] }

    init(syntax: ModifierCall) throws {
        let modifier = "FileDialogDefaultDirectoryModifier"
        #if os(iOS) || os(macOS) || os(visionOS)
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let argument = syntax.unlabeledArgument(at: 0), !argument.expression.isNil else {
            self = .fileDialogDefaultDirectory(nil)
            return
        }
        guard let address = FyreAddressArgument(syntax: argument.expression) else {
            throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: "url", reason: FyreAddressArgument.expected)
        }
        self = .fileDialogDefaultDirectory(address)
        #else
        throw ModifierParseError.noMatchingVariant(modifier: modifier, errors: [])
        #endif
    }

    func body(content: Content) -> some View {
        #if os(iOS) || os(macOS) || os(visionOS)
        switch self {
        case .fileDialogDefaultDirectory(let address):
            FileDialogDefaultDirectoryBody(address: address, content: content)
        }
        #else
        content
        #endif
    }
}

#if os(iOS) || os(macOS) || os(visionOS)
private struct FileDialogDefaultDirectoryBody<Content: View>: View {
    let address: FyreAddressArgument?
    let content: Content

    @Environment(\.fyreContext) private var page

    var body: some View { content.fileDialogDefaultDirectory(address?.url(in: page)) }
}
#endif
