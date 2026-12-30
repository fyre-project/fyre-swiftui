import Foundation
import FyreBridge
import FyreCraneMock

/// Builds the full VML document envelope, on-set `<head>` lifecycle templates,
/// live theme switcher bar, and 6-OS adaptive native app shell for Slate.
enum SlateDocumentShell {
    /// Wraps `body` in a complete `<vml>` document linked to `theme.stylesheetPath`
    /// and equipped with realistic on-set `<head>` lifecycle templates (`connecting`,
    /// `disconnected`, and `error`) using only elements and modifiers valid on all 6 Apple OSes.
    static func document(
        title: String,
        theme: SlateTheme,
        target: FyreTargetPlatform,
        body: String
    ) -> String {
        let escapedTitle = SlateCatalog.vmlEscape(title)
        let stylesheetPath = SlateCatalog.vmlEscape(theme.stylesheetPath)
        let templates = headLifecycleTemplates(title: escapedTitle, target: target)
        return """
        <vml>
          <head>
            <title>\(escapedTitle)</title>
            <link rel="stylesheet" type="text/swiftui+vss" href="\(stylesheetPath)" />
        \(templates)
          </head>
          <body>
        \(body)
          </body>
        </vml>
        """
    }

    /// Live theme switcher bar rendered inside VML so any screen can flip between
    /// System, Editorial, and Cinema stylesheets on the exact same VML tree.
    static func themeSwitcherBar(
        theme: SlateTheme,
        compact: Bool,
        showSourceButton: Bool
    ) -> String {
        let spacing = compact ? 4 : 8
        let pills = SlateTheme.allCases.map { candidate -> String in
            let isActive = candidate == theme
            let classes = isActive ? "slate-theme-pill active" : "slate-theme-pill"
            let label = SlateCatalog.vmlEscape(candidate.title)
            return """
              <Button id="btn-theme-\(candidate.rawValue)" class="\(classes)">
                <Text class="slate-theme-pill-label">\(label)</Text>
              </Button>
            """
        }.joined(separator: "\n")

        if compact && showSourceButton {
            let activeTitle = SlateCatalog.vmlEscape(theme.title)
            let menuItems = SlateTheme.allCases.map { candidate -> String in
                let label = SlateCatalog.vmlEscape(candidate.title)
                return """
                  <Button id="btn-theme-\(candidate.rawValue)-menu">
                    <Text>\(label)</Text>
                  </Button>
                """
            }.joined(separator: "\n")

            return """
            <ViewThatFits axes="horizontal">
              <HStack class="slate-theme-bar" spacing="4">
            \(pills)
                <Spacer />
                <Button id="btn-toggle-source" class="slate-theme-pill" aria-label="Source">
                  <Label class="slate-theme-pill-label" systemImage="chevron.left.forwardslash.chevron.right" style="labelStyle(.iconOnly)">
                    <Text>Source</Text>
                  </Label>
                </Button>
              </HStack>
              <HStack class="slate-theme-bar" spacing="8">
                <Menu id="menu-theme-compact">
                  <Label template="label" class="slate-theme-pill-label" systemImage="paintpalette">
                    <Text>\(activeTitle)</Text>
                  </Label>
            \(menuItems)
                </Menu>
                <Spacer />
                <Button id="btn-toggle-source-compact" class="slate-theme-pill" aria-label="Source">
                  <Label class="slate-theme-pill-label" systemImage="chevron.left.forwardslash.chevron.right" style="labelStyle(.iconOnly)">
                    <Text>Source</Text>
                  </Label>
                </Button>
              </HStack>
            </ViewThatFits>
            """
        }

        let sourceControl: String
        if showSourceButton {
            let labelStyle = compact ? #" style="labelStyle(.iconOnly)""# : ""
            sourceControl = """
              <Spacer />
              <Button id="btn-toggle-source" class="slate-theme-pill" aria-label="Source">
                <Label class="slate-theme-pill-label" systemImage="chevron.left.forwardslash.chevron.right"\(labelStyle)>
                  <Text>Source</Text>
                </Label>
              </Button>
            """
        } else {
            sourceControl = ""
        }

        return """
        <HStack class="slate-theme-bar" spacing="\(spacing)">
        \(pills)
        \(sourceControl)
        </HStack>
        """
    }

    /// Renders the complete 6-OS adaptive application shell directly in VML based on
    /// `request.accept.profile.target`.
    static func rootAppDocument(
        request: FyreRouteRequest,
        state: SlateAppState
    ) -> String {
        let profile = request.accept.profile
        let acceptHeader = request.accept.rawHeader
        let body: String

        switch profile.target {
        case .macos:
            body = macOSSplitShell(profile: profile, state: state, acceptHeader: acceptHeader)
        case .ios, .ipados:
            body = iOSAndIPadOSTabShell(profile: profile, state: state, acceptHeader: acceptHeader)
        case .tvos:
            body = tvOSTabShell(profile: profile, state: state, acceptHeader: acceptHeader)
        case .visionos:
            body = visionOSTabShell(profile: profile, state: state)
        case .watchos:
            body = watchOSNavigationShell(profile: profile, state: state)
        }

        return document(
            title: "Slate — \(state.activeSection.title)",
            theme: state.theme,
            target: profile.target,
            body: body
        )
    }

    // MARK: - 6-OS Native Navigation Shells

    private static func macOSSplitShell(
        profile: FyreClientProfile,
        state: SlateAppState,
        acceptHeader: String
    ) -> String {
        let sidebarItems: [(id: String, section: SlateSection, title: String, symbol: String)] = [
            ("nav-screening", .screening, "Screening", "film"),
            ("nav-production", .production, "Production", "tablecells"),
            ("nav-archive", .archive, "Archive", "film.stack"),
            ("nav-composer", .composer, "Composer", "slider.horizontal.3"),
            ("nav-onset", .onSet, "On Set", "antenna.radiowaves.left.and.right"),
        ]

        let navRows = sidebarItems.map { item -> String in
            let isSelected = state.activeSection == item.section
            let rowStyle = isSelected
                ? "frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5).padding(.horizontal, 8).background(.tint.opacity(0.14), in: .rect(cornerRadius: 7, style: .continuous)).contentShape(.rect)"
                : "frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5).padding(.horizontal, 8).contentShape(.rect)"
            let titleStyle = isSelected
                ? "font(.body).bold().foregroundStyle(.tint)"
                : "font(.body)"
            let checkMarkup = isSelected
                ? #"<Image systemName="checkmark" style="font(.caption).bold().foregroundStyle(.tint)" />"#
                : ""
            return """
                  <Button id="\(item.id)" style="buttonStyle(.plain)">
                    <HStack spacing="8" style="\(rowStyle)">
                      <Label systemImage="\(item.symbol)" style="\(titleStyle)">
                        <Text>\(SlateCatalog.vmlEscape(item.title))</Text>
                      </Label>
                      <Spacer />
                      \(checkMarkup)
                    </HStack>
                  </Button>
            """
        }.joined(separator: "\n")

        let detailContent: String
        switch state.activeSection {
        case .screening:
            detailContent = ScreeningPages.screeningTabContent(profile: profile, state: state)
        case .production:
            detailContent = ProductionPages.productionTabContent(profile: profile, state: state)
        case .archive:
            detailContent = ProductionPages.archiveTabContent(profile: profile, state: state)
        case .composer:
            detailContent = ComposerAndOnSetPages.composerTabContent(profile: profile, state: state)
        case .onSet:
            detailContent = ComposerAndOnSetPages.onSetTabContent(
                profile: profile,
                state: state,
                acceptHeader: acceptHeader
            )
        case .stage:
            detailContent = ComposerAndOnSetPages.stageBlockingTabContent(profile: profile, state: state)
        }

        let signalStatus = state.isOnSetOffline ? "Cached Sides" : "Studio Online"
        let runtimeSummary = SlateCatalog.vmlEscape("\(profile.target.displayName) \(profile.osVersion)")
        let themeTitle = SlateCatalog.vmlEscape(state.theme.title)

        return """
        <NavigationSplitView id="slate-split" columnVisibility="all">
          <List template="sidebar" style="listStyle(.sidebar).navigationSplitViewColumnWidth(min: 205, ideal: 235, max: 280).navigationTitle('Slate')">
            <Section>
              <Text template="header">Northlight Pictures</Text>
        \(navRows)
            </Section>
            <Section>
              <Text template="header">Session</Text>
              <LabeledContent value="\(themeTitle)">
                <Text>Look</Text>
              </LabeledContent>
              <LabeledContent value="\(state.watchlistSlugs.count) saved">
                <Text>Watchlist</Text>
              </LabeledContent>
              <LabeledContent value="\(SlateCatalog.vmlEscape(signalStatus))">
                <Text>Signal</Text>
              </LabeledContent>
              <LabeledContent value="\(runtimeSummary)">
                <Text>Client</Text>
              </LabeledContent>
            </Section>
          </List>
          <NavigationStack template="detail" id="slate-mac-detail">
        \(detailContent)
          </NavigationStack>
        </NavigationSplitView>
        """
    }

    private static func iOSAndIPadOSTabShell(
        profile: FyreClientProfile,
        state: SlateAppState,
        acceptHeader: String
    ) -> String {
        let selectedTab = tabSelection(for: state.activeSection, target: profile.target)
        let styleAttribute = profile.target == .ipados
            ? #" style="tabViewStyle(.sidebarAdaptable)""#
            : ""
        let screeningBody = ScreeningPages.screeningTabContent(profile: profile, state: state)
        let productionBody = ProductionPages.productionTabContent(profile: profile, state: state)
        let composerBody = ComposerAndOnSetPages.composerTabContent(profile: profile, state: state)
        let onSetBody = ComposerAndOnSetPages.onSetTabContent(
            profile: profile,
            state: state,
            acceptHeader: acceptHeader
        )

        return """
        <TabView id="slate-tabs" selection="\(selectedTab)"\(styleAttribute)>
          <Tab title="Screening" systemImage="film" value="screening">
            <NavigationStack id="stack-screening">
        \(screeningBody)
            </NavigationStack>
          </Tab>
          <Tab title="Production" systemImage="tablecells" value="production">
            <NavigationStack id="stack-production">
        \(productionBody)
            </NavigationStack>
          </Tab>
          <Tab title="Composer" systemImage="slider.horizontal.3" value="composer">
            <NavigationStack id="stack-composer">
        \(composerBody)
            </NavigationStack>
          </Tab>
          <Tab title="On Set" systemImage="antenna.radiowaves.left.and.right" value="on-set">
            <NavigationStack id="stack-onset">
        \(onSetBody)
            </NavigationStack>
          </Tab>
        </TabView>
        """
    }

    private static func tvOSTabShell(
        profile: FyreClientProfile,
        state: SlateAppState,
        acceptHeader: String
    ) -> String {
        let selectedTab = tabSelection(for: state.activeSection, target: .tvos)
        let screeningBody = ScreeningPages.screeningTabContent(profile: profile, state: state)
        let productionBody = ProductionPages.productionTabContent(profile: profile, state: state)
        let onSetBody = ComposerAndOnSetPages.onSetTabContent(
            profile: profile,
            state: state,
            acceptHeader: acceptHeader
        )

        return """
        <TabView id="slate-tv-tabs" selection="\(selectedTab)">
          <Tab title="Screening" systemImage="film" value="screening">
            <NavigationStack id="stack-tv-screening">
        \(screeningBody)
            </NavigationStack>
          </Tab>
          <Tab title="Production" systemImage="tablecells" value="production">
            <NavigationStack id="stack-tv-production">
        \(productionBody)
            </NavigationStack>
          </Tab>
          <Tab title="On Set" systemImage="antenna.radiowaves.left.and.right" value="on-set">
            <NavigationStack id="stack-tv-onset">
        \(onSetBody)
            </NavigationStack>
          </Tab>
        </TabView>
        """
    }

    private static func visionOSTabShell(
        profile: FyreClientProfile,
        state: SlateAppState
    ) -> String {
        let selectedTab = tabSelection(for: state.activeSection, target: .visionos)
        let screeningBody = ScreeningPages.screeningTabContent(profile: profile, state: state)
        let stageBody = ComposerAndOnSetPages.stageBlockingTabContent(profile: profile, state: state)
        let productionBody = ProductionPages.productionTabContent(profile: profile, state: state)
        let composerBody = ComposerAndOnSetPages.composerTabContent(profile: profile, state: state)

        return """
        <TabView id="slate-vision-tabs" selection="\(selectedTab)">
          <Tab title="Screening" systemImage="film" value="screening">
            <NavigationStack id="stack-vision-screening">
        \(screeningBody)
            </NavigationStack>
          </Tab>
          <Tab title="Stage" systemImage="cube.transparent" value="stage">
            <NavigationStack id="stack-vision-stage">
        \(stageBody)
            </NavigationStack>
          </Tab>
          <Tab title="Production" systemImage="tablecells" value="production">
            <NavigationStack id="stack-vision-production">
        \(productionBody)
            </NavigationStack>
          </Tab>
          <Tab title="Composer" systemImage="slider.horizontal.3" value="composer">
            <NavigationStack id="stack-vision-composer">
        \(composerBody)
            </NavigationStack>
          </Tab>
        </TabView>
        """
    }

    private static func watchOSNavigationShell(
        profile: FyreClientProfile,
        state: SlateAppState
    ) -> String {
        let watchBody = ComposerAndOnSetPages.watchHomeContent(profile: profile, state: state)
        return """
        <NavigationStack id="slate-watch-nav">
        \(watchBody)
        </NavigationStack>
        """
    }

    private static func tabSelection(
        for section: SlateSection,
        target: FyreTargetPlatform
    ) -> String {
        switch target {
        case .ios, .ipados:
            switch section {
            case .screening, .stage:
                return "screening"
            case .production, .archive:
                return "production"
            case .composer:
                return "composer"
            case .onSet:
                return "on-set"
            }
        case .tvos:
            switch section {
            case .screening, .stage:
                return "screening"
            case .production, .archive, .composer:
                return "production"
            case .onSet:
                return "on-set"
            }
        case .visionos:
            switch section {
            case .screening:
                return "screening"
            case .stage:
                return "stage"
            case .production, .archive:
                return "production"
            case .composer, .onSet:
                return "composer"
            }
        case .macos, .watchos:
            return "screening"
        }
    }

    // MARK: - On-Set <head> Lifecycle Templates

    private static func headLifecycleTemplates(
        title escapedTitle: String,
        target: FyreTargetPlatform
    ) -> String {
        if target == .watchos {
            return """
                <HStack template="connecting" presentation="overlay" spacing="8" style="padding(10).background(.regularMaterial, in: .capsule)">
                  <ProgressView style="progressViewStyle(.circular)" />
                  <Text style="font(.caption).bold()">Syncing slate…</Text>
                </HStack>
                <VStack template="disconnected" presentation="overlay" alignment="leading" spacing="8" style="padding(10).background(.regularMaterial, in: .rect(cornerRadius: 12, style: .continuous))">
                  <HStack spacing="6">
                    <Image systemName="wifi.slash" style="foregroundStyle(.orange)" />
                    <Text style="font(.caption).bold()">Stage signal lost</Text>
                  </HStack>
                  <Text style="font(.caption2).foregroundStyle(.secondary)">Using cached sides until studio signal returns.</Text>
                  <Button action="retry" style="buttonStyle(.borderedProminent)">Retry</Button>
                  <Button action="reload" style="buttonStyle(.bordered)">Reload</Button>
                </VStack>
                <VStack template="error" presentation="replace" spacing="8" style="padding(12)">
                  <Image systemName="exclamationmark.triangle.fill" style="font(.title3).foregroundStyle(.orange)" />
                  <Text style="font(.headline).multilineTextAlignment(.center)">Unable to Load \(escapedTitle)</Text>
                  <Text context="statusCode" style="font(.caption2).monospaced().foregroundStyle(.secondary)">Studio Desk Offline</Text>
                  <Text context="errorMessage" style="font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)">Production server unavailable.</Text>
                  <Button action="retry" style="buttonStyle(.borderedProminent)">Retry</Button>
                  <Button action="reload" style="buttonStyle(.bordered)">Reload</Button>
                  <Button action="back" style="buttonStyle(.bordered)">Back</Button>
                </VStack>
            """
        }

        return """
            <HStack template="connecting" presentation="overlay" spacing="10" style="padding(.horizontal, 16).padding(.vertical, 10).background(.regularMaterial, in: .capsule)">
              <ProgressView style="progressViewStyle(.circular)" />
              <Text style="font(.subheadline).bold()">Syncing Northlight slate…</Text>
            </HStack>
            <VStack template="disconnected" presentation="overlay" alignment="leading" spacing="10" style="padding(14).background(.regularMaterial, in: .rect(cornerRadius: 14, style: .continuous))">
              <HStack spacing="8">
                <Image systemName="wifi.slash" style="foregroundStyle(.orange)" />
                <Text style="font(.subheadline).bold()">Stage signal lost</Text>
                <Spacer />
              </HStack>
              <Text style="font(.caption).foregroundStyle(.secondary)">Reconnect to the Northlight production desk to sync live dailies and script sides.</Text>
              <HStack spacing="10">
                <Button action="retry" style="buttonStyle(.borderedProminent)">Retry Signal</Button>
                <Button action="reload" style="buttonStyle(.bordered)">Reload Slate</Button>
              </HStack>
            </VStack>
            <VStack template="error" presentation="replace" spacing="12" style="padding(24)">
              <Image systemName="exclamationmark.triangle.fill" style="font(.title).foregroundStyle(.orange)" />
              <Text style="font(.headline)">Unable to Load \(escapedTitle)</Text>
              <Text context="statusCode" style="font(.caption).monospaced().foregroundStyle(.secondary)">Studio Desk Offline</Text>
              <Text context="errorMessage" style="font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)">The Northlight production server could not be reached. Retry the reel or return to the previous view.</Text>
              <HStack spacing="10">
                <Button action="retry" style="buttonStyle(.borderedProminent)">Retry</Button>
                <Button action="reload" style="buttonStyle(.bordered)">Reload</Button>
                <Button action="back" style="buttonStyle(.bordered)">Back</Button>
              </HStack>
            </VStack>
        """
    }
}
