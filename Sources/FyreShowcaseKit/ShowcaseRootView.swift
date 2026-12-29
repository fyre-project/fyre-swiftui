import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS) || os(visionOS)
import UIKit
#endif
import FyreBridge
import FyreSwiftUI

/// Fires its cleanup closure strictly when SwiftUI permanently destroys `ShowcaseRootView`'s
/// `@State` storage (window/scene teardown), rather than on transient `.onDisappear` events.
private final class ShowcaseTeardownToken: Sendable {
    private let onDeinit: @Sendable () -> Void

    init(onDeinit: @escaping @Sendable () -> Void) { self.onDeinit = onDeinit }
    deinit { onDeinit() }
}

/// Razor-thin multiplatform host shell for **Slate**, rendering 100% of the application
/// chrome and content from VML + VSS inside a full-bleed `FyreView`, paired with a
/// toggleable 3-tab syntax-highlighted Source Inspector (`VML`, `swiftui.vss`, `tokens.vss`).
@MainActor
public struct ShowcaseRootView: View {
    @State private var controller: ShowcaseController
    @State private var teardownToken: ShowcaseTeardownToken?

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    #if os(visionOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @State private var isImmersiveSpaceOpen: Bool = false
    #endif

    public init() {
        self.init(controller: ShowcaseController())
    }

    public init(controller: ShowcaseController) {
        _controller = State(initialValue: controller)
    }

    public var body: some View {
        hostShell
            #if os(macOS)
            .focusedSceneValue(controller)
            #endif
            .task {
                if teardownToken == nil {
                    let activeController = controller
                    teardownToken = ShowcaseTeardownToken {
                        Task { @MainActor in await activeController.shutdown() }
                    }
                }
                #if os(visionOS)
                controller.onOpenVisionVolume = { openWindow(id: "fyre-volume") }
                controller.onToggleVisionImmersive = {
                    Task { @MainActor in
                        if isImmersiveSpaceOpen {
                            await dismissImmersiveSpace()
                            isImmersiveSpaceOpen = false
                            await controller.setVisionImmersiveOpen(false)
                        } else if case .opened = await openImmersiveSpace(id: "fyre-immersive") {
                            isImmersiveSpaceOpen = true
                            await controller.setVisionImmersiveOpen(true)
                        }
                    }
                }
                #endif
                await controller.ensureStartedAndOpenActive()
            }
    }

    @ViewBuilder
    private var hostShell: some View {
        #if os(iOS)
        // Keeps FyreView in one permanent structural slot across .compact <-> .regular transitions
        // without nesting a second SwiftUI `.inspector` around inner VML `.inspector` / sidebar tabs.
        HStack(spacing: 0) {
            fyreStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if horizontalSizeClass != .compact && controller.showVMLInspector {
                Divider()
                SlateSourceInspectorView(controller: controller) {
                    controller.showVMLInspector = false
                }
                .frame(width: 380)
                .background(.regularMaterial)
            }
        }
        .sheet(isPresented: Binding(
            get: { horizontalSizeClass == .compact && controller.showVMLInspector },
            set: { if !$0 { controller.showVMLInspector = false } }
        )) {
            SlateSourceInspectorView(controller: controller) {
                controller.showVMLInspector = false
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        #elseif os(watchOS)
        fyreStage
        #else
        // Trailing side panel avoids AppKit .inspector SplitView loops and visionOS/tvOS sheet collisions.
        HStack(spacing: 0) {
            fyreStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if controller.showVMLInspector {
                Divider()
                SlateSourceInspectorView(controller: controller) {
                    controller.showVMLInspector = false
                }
                #if os(macOS)
                .frame(width: 400)
                .background(Color(nsColor: .windowBackgroundColor))
                #elseif os(visionOS)
                .frame(width: 440)
                .background(.regularMaterial)
                #elseif os(tvOS)
                .frame(width: 560)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .focusSection()
                .onExitCommand { controller.showVMLInspector = false }
                #endif
            }
        }
        #endif
    }

    @ViewBuilder
    private var fyreStage: some View {
        if let session = controller.activeSession {
            FyreView(session: session, reachability: controller.reachability)
                .id(session.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = controller.startupError {
            ContentUnavailableView(
                "Slate Engine Error",
                systemImage: "exclamationmark.triangle",
                description: Text(error)
            )
        } else {
            DelayedLoadingPlaceholder()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct DelayedLoadingPlaceholder: View {
    @State private var showSpinner: Bool = false

    var body: some View {
        Group {
            if showSpinner { ProgressView() } else { Color.clear }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            showSpinner = true
        }
    }
}

// MARK: - 3-Tab Syntax-Highlighted Source Inspector

#if !os(watchOS)
private enum SlateInspectorTab: String, CaseIterable, Identifiable {
    case vml = "VML"
    case stylesheet = "swiftui.vss"
    case tokens = "tokens.vss"

    var id: String { rawValue }
}

@MainActor
private struct SlateSourceInspectorView: View {
    private static let linesPerChunk = 24

    private struct SourceChunk: Identifiable, Equatable {
        let id: Int
        let lineNumbers: String
        let attributedText: AttributedString
    }

    private struct HighlightCacheKey: Equatable {
        let tab: SlateInspectorTab
        let source: String
        let colorScheme: ColorScheme
    }

    let controller: ShowcaseController
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab: SlateInspectorTab = .vml
    @State private var cachedKey: HighlightCacheKey?
    @State private var cachedChunks: [SourceChunk] = []

    private var activeSubtitle: String {
        switch selectedTab {
        case .vml: return controller.displayedPath
        case .stylesheet: return controller.selectedTheme.stylesheetPath
        case .tokens: return SlateStylesheets.tokensPath
        }
    }

    private var activeSource: String {
        switch selectedTab {
        case .vml: return controller.displayedVMLSource
        case .stylesheet: return controller.currentVSSSource
        case .tokens: return controller.tokensVSSSource
        }
    }

    var body: some View {
        let currentKey = HighlightCacheKey(tab: selectedTab, source: activeSource, colorScheme: colorScheme)

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Source Inspector").font(.headline)
                        Text(activeSubtitle)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    #if os(macOS) || os(iOS) || os(visionOS)
                    CopySourceButton { activeSource }
                    #endif
                    Button("Done", action: onDismiss)
                        .buttonStyle(.borderedProminent)
                        #if !os(tvOS)
                        .controlSize(.small)
                        #endif
                }

                Picker("Source Tab", selection: $selectedTab) {
                    ForEach(SlateInspectorTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)

            Divider()

            sourceScrollView
        }
        .onChange(of: currentKey, initial: true) { _, newKey in
            guard newKey != cachedKey else { return }
            cachedKey = newKey
            cachedChunks = Self.chunkAndHighlight(newKey.source, colorScheme: newKey.colorScheme)
        }
    }

    @ViewBuilder
    private var sourceScrollView: some View {
        #if os(tvOS)
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(cachedChunks) { chunk in
                    chunkRow(chunk, spacing: 14)
                        .padding(.vertical, 2)
                        .focusable(true)
                }
            }
            .padding(horizontalPadding)
        }
        #else
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(cachedChunks) { chunk in
                    chunkRow(chunk, spacing: 12)
                }
            }
            .padding(horizontalPadding)
        }
        #endif
    }

    private func chunkRow(_ chunk: SourceChunk, spacing: CGFloat) -> some View {
        HStack(alignment: .top, spacing: spacing) {
            Text(chunk.lineNumbers)
                .font(.system(size: sourceFontSize, design: .monospaced))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.trailing)
                .accessibilityHidden(true)
            #if os(tvOS)
            Text(chunk.attributedText)
                .font(.system(size: sourceFontSize, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
            #else
            Text(chunk.attributedText)
                .font(.system(size: sourceFontSize, design: .monospaced))
                .textSelection(.enabled)
            #endif
        }
    }

    private static func chunkAndHighlight(_ text: String, colorScheme: ColorScheme) -> [SourceChunk] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard !lines.isEmpty else { return [] }
        let lineWidth = max(2, String(lines.count).count)
        var chunks: [SourceChunk] = []
        chunks.reserveCapacity((lines.count + linesPerChunk - 1) / linesPerChunk)
        var index = 0
        while index < lines.count {
            let end = min(index + linesPerChunk, lines.count)
            let sliceText = lines[index..<end].joined(separator: "\n")
            let numbers = ((index + 1)...end)
                .map { num in
                    let raw = String(num)
                    return String(repeating: " ", count: max(0, lineWidth - raw.count)) + raw
                }
                .joined(separator: "\n")
            chunks.append(
                SourceChunk(
                    id: index,
                    lineNumbers: numbers,
                    attributedText: VMLSyntaxHighlighter.highlight(sliceText, colorScheme: colorScheme)
                )
            )
            index = end
        }
        return chunks
    }

    private var horizontalPadding: CGFloat {
        #if os(tvOS)
        return 32
        #else
        return 14
        #endif
    }

    private var verticalPadding: CGFloat {
        #if os(tvOS)
        return 20
        #else
        return 10
        #endif
    }

    private var sourceFontSize: CGFloat {
        #if os(tvOS)
        return 22
        #else
        return 11.5
        #endif
    }
}

#if os(macOS) || os(iOS) || os(visionOS)
@MainActor
private struct CopySourceButton: View {
    let sourceProvider: @MainActor () -> String

    @State private var copied: Bool = false
    @State private var copiedResetTask: Task<Void, Never>?

    var body: some View {
        Button {
            copiedResetTask?.cancel()
            copiedResetTask = Task { @MainActor in
                Self.copy(sourceProvider())
                copied = true
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                copied = false
            }
        } label: {
            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .onDisappear {
            copiedResetTask?.cancel()
            copiedResetTask = nil
        }
    }

    private static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
#endif
#endif
