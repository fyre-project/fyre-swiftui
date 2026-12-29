import Foundation
import FyreBridge
import FyreCraneMock

/// Renders the Screening Room tab content, standalone `/screening` route, and
/// `/films/:slug` Film Dossier page across all 6 Apple OS targets and all 3 Slate themes.
enum ScreeningPages {
    /// Primary Screening Room content mounted inside a `<NavigationStack>` (both inside
    /// the 6-OS root app shell and standalone `/screening`).
    static func screeningTabContent(
        profile: FyreClientProfile,
        state: SlateAppState
    ) -> String {
        let target = profile.target
        let isCompact = target == .ios || target == .watchos || profile.horizontalSizeClass == .compact
        let isTV = target == .tvos
        let isWatch = target == .watchos
        let supportsZoom = target != .macos && target != .watchos

        let hero = SlateCatalog.film(slug: state.activeFilmSlug)
        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: isCompact,
            showSourceButton: !isWatch
        )
        let noticeBanner = screeningNoticeMarkup(state.lastScreeningNotice)
        let heroSection = heroFeatureMarkup(
            film: hero,
            state: state,
            isCompact: isCompact,
            isTV: isTV,
            isWatch: isWatch,
            supportsZoom: supportsZoom
        )
        let carouselSection = filmCarouselMarkup(
            state: state,
            isTV: isTV,
            isWatch: isWatch,
            supportsZoom: supportsZoom
        )
        let dailyClipSection = featuredDailyClipMarkup(
            film: hero,
            isCompact: isCompact,
            isTV: isTV,
            isWatch: isWatch
        )
        let sectionSpacing = isTV ? 32 : (isWatch ? 14 : 24)

        return """
        <ScrollView id="screening-scroll" class="slate-page" style="navigationTitle('Screening Room')">
          <NamespaceContext id="screeningZoom">
            <VStack class="slate-canvas" alignment="leading" spacing="\(sectionSpacing)">
        \(themeBar)
        \(noticeBanner)
        \(heroSection)
        \(carouselSection)
        \(dailyClipSection)
            </VStack>
          </NamespaceContext>
        </ScrollView>
        """
    }

    /// Standalone `<NavigationStack>` document for direct `--route /screening` access.
    static func screeningPage(
        request: FyreRouteRequest,
        state: SlateAppState
    ) -> String {
        let profile = request.accept.profile
        let content = screeningTabContent(profile: profile, state: state)
        let body = """
        <NavigationStack id="screening-standalone-nav">
        \(content)
        </NavigationStack>
        """
        return SlateDocumentShell.document(
            title: "Screening Room — Slate",
            theme: state.theme,
            target: profile.target,
            body: body
        )
    }

    /// Full Film Dossier page for `/films/:slug`.
    static func filmDetailPage(
        slug: String,
        request: FyreRouteRequest,
        state: SlateAppState
    ) -> String {
        let film = SlateCatalog.film(slug: slug)
        let profile = request.accept.profile
        let target = profile.target
        let isCompact = target == .ios || target == .watchos || profile.horizontalSizeClass == .compact
        let isTV = target == .tvos
        let isWatch = target == .watchos
        let isInWatchlist = state.watchlistSlugs.contains(film.id)

        let escapedTitle = SlateCatalog.vmlEscape(film.title)
        let navTitleLiteral = singleQuotedModifierLiteral(film.title)
        let navStyle: String
        if target == .ios || target == .ipados || target == .visionos {
            navStyle = "navigationTitle('\(navTitleLiteral)').navigationBarTitleDisplayMode(.inline)"
        } else {
            navStyle = "navigationTitle('\(navTitleLiteral)')"
        }

        let heroPad = isTV ? 28 : (isWatch ? 12 : 20)
        let heroRadius = isTV ? 20 : 16
        let sectionSpacing = isTV ? 28 : (isWatch ? 14 : 22)
        let gradeHex = SlateCatalog.sanitizedHex(film.gradeHex)

        let posterView = detailPosterMarkup(
            film: film,
            isCompact: isCompact,
            isTV: isTV,
            isWatch: isWatch
        )
        let noticeBanner = screeningNoticeMarkup(state.lastScreeningNotice)
        let actionControls = detailActionsMarkup(
            film: film,
            isInWatchlist: isInWatchlist,
            isCompact: isCompact,
            isTV: isTV
        )
        let dailyReelSection = detailDailyReelMarkup(
            film: film,
            isTV: isTV,
            isWatch: isWatch
        )
        let castList = SlateCatalog.vmlEscape(film.cast.joined(separator: " · "))

        let formatA11y = SlateCatalog.vmlEscape(formatAccessibilityLabel(film.format))
        let ratioA11y = SlateCatalog.vmlEscape(aspectRatioAccessibilityLabel(film.aspectRatio))
        let headerLayout: String
        if isCompact {
            headerLayout = """
              <VStack alignment="leading" spacing="14">
            \(posterView)
                <Text class="slate-title">\(escapedTitle)</Text>
                <Text class="slate-subhead">\(SlateCatalog.vmlEscape(film.director)) · \(film.year) · \(film.runtimeMinutes) min</Text>
                <HStack spacing="8">
                  <Text class="slate-badge" aria-label="\(formatA11y)">\(SlateCatalog.vmlEscape(film.format))</Text>
                  <Text class="slate-badge" aria-label="\(ratioA11y)">\(SlateCatalog.vmlEscape(film.aspectRatio))</Text>
                </HStack>
                <Text class="slate-timecode">\(SlateCatalog.vmlEscape(film.screeningTime))</Text>
                <Text style="font(.body).foregroundStyle(.secondary)">\(SlateCatalog.vmlEscape(film.logline))</Text>
            \(actionControls)
              </VStack>
            """
        } else {
            headerLayout = """
              <HStack alignment="center" spacing="\(isTV ? 36 : 24)">
            \(posterView)
                <VStack alignment="leading" spacing="12">
                  <Text class="slate-title">\(escapedTitle)</Text>
                  <Text class="slate-subhead">\(SlateCatalog.vmlEscape(film.director)) · \(film.year) · \(film.runtimeMinutes) min</Text>
                  <HStack spacing="8">
                    <Text class="slate-badge" aria-label="\(formatA11y)">\(SlateCatalog.vmlEscape(film.format))</Text>
                    <Text class="slate-badge" aria-label="\(ratioA11y)">\(SlateCatalog.vmlEscape(film.aspectRatio))</Text>
                    <Text class="slate-badge">\(SlateCatalog.vmlEscape(film.status))</Text>
                    <Text class="slate-timecode">\(SlateCatalog.vmlEscape(film.screeningTime))</Text>
                  </HStack>
                  <Text style="font(.body).foregroundStyle(.secondary)">\(SlateCatalog.vmlEscape(film.logline))</Text>
            \(actionControls)
                </VStack>
                <Spacer />
              </HStack>
            """
        }

        let composerLinks: String
        if isCompact {
            composerLinks = """
              <VStack alignment="leading" spacing="10">
                <NavigationLink id="link-film-composer-\(SlateCatalog.vmlEscape(film.id))" destination="/composer" style="buttonStyle(.borderedProminent)">
                  <Label systemImage="slider.horizontal.3">
                    <Text>Open Scene Composer</Text>
                  </Label>
                </NavigationLink>
                <NavigationLink id="link-film-production-\(SlateCatalog.vmlEscape(film.id))" destination="/production" style="buttonStyle(.bordered)">
                  <Label systemImage="tablecells">
                    <Text>Production Schedule</Text>
                  </Label>
                </NavigationLink>
              </VStack>
            """
        } else {
            composerLinks = """
              <HStack spacing="12">
                <NavigationLink id="link-film-composer-\(SlateCatalog.vmlEscape(film.id))" destination="/composer" style="buttonStyle(.borderedProminent)">
                  <Label systemImage="slider.horizontal.3">
                    <Text>Open Scene Composer</Text>
                  </Label>
                </NavigationLink>
                <NavigationLink id="link-film-production-\(SlateCatalog.vmlEscape(film.id))" destination="/production" style="buttonStyle(.bordered)">
                  <Label systemImage="tablecells">
                    <Text>Production Schedule</Text>
                  </Label>
                </NavigationLink>
              </HStack>
            """
        }

        let body = """
        <NavigationStack id="film-detail-nav">
          <ScrollView id="film-detail-scroll" class="slate-page" style="\(navStyle)">
            <VStack class="slate-canvas" alignment="leading" spacing="\(sectionSpacing)">
        \(noticeBanner)
              <VStack id="film-detail-hero" class="slate-hero" data-pad="\(heroPad)" data-radius="\(heroRadius)" alignment="leading" spacing="16">
        \(headerLayout)
              </VStack>
        \(dailyReelSection)
              <VStack id="film-dossier-credits" class="slate-surface" alignment="leading" spacing="14">
                <Text class="slate-heading">Synopsis</Text>
                <Text style="font(.body)">\(SlateCatalog.vmlEscape(film.synopsis))</Text>
                <Divider class="slate-divider" />
                <Text class="slate-heading">Production Specifications</Text>
                <LabeledContent value="\(SlateCatalog.vmlEscape(film.director))">
                  <Text>Director</Text>
                </LabeledContent>
                <LabeledContent value="\(SlateCatalog.vmlEscape(film.cinematographer))">
                  <Text>Cinematographer</Text>
                </LabeledContent>
                <LabeledContent value="\(castList)">
                  <Text>Principal Cast</Text>
                </LabeledContent>
                <LabeledContent value="\(SlateCatalog.vmlEscape(film.location))">
                  <Text>Location</Text>
                </LabeledContent>
                <LabeledContent value="\(SlateCatalog.vmlEscape(film.format)) · \(SlateCatalog.vmlEscape(film.aspectRatio))">
                  <Text>Capture Format</Text>
                </LabeledContent>
                <LabeledContent value="\(film.reelCount) reels · \(SlateCatalog.vmlEscape(film.status))">
                  <Text>Delivery Status</Text>
                </LabeledContent>
                <LabeledContent>
                  <Text template="label">Reference Grade</Text>
                  <HStack template="content" spacing="8">
                    <RoundedRectangle cornerRadius="4" style="fill(\(gradeHex)).frame(width: 14, height: 14)" />
                    <Text class="slate-timecode">\(SlateCatalog.vmlEscape(gradeHex))</Text>
                  </HStack>
                </LabeledContent>
              </VStack>
        \(composerLinks)
            </VStack>
          </ScrollView>
        </NavigationStack>
        """

        return SlateDocumentShell.document(
            title: "\(film.title) — Slate",
            theme: state.theme,
            target: target,
            body: body
        )
    }

    // MARK: - Screening Room Sections

    private static func screeningNoticeMarkup(_ notice: String?) -> String {
        guard let notice, !notice.isEmpty else {
            return ""
        }
        return """
        <HStack id="screening-notice" class="slate-surface-subtle" spacing="10">
          <Image systemName="checkmark.circle.fill" style="foregroundStyle(.tint)" />
          <Text class="slate-alert-success">\(SlateCatalog.vmlEscape(notice))</Text>
          <Spacer />
        </HStack>
        """
    }

    private static func heroFeatureMarkup(
        film: SlateFilm,
        state: SlateAppState,
        isCompact: Bool,
        isTV: Bool,
        isWatch: Bool,
        supportsZoom: Bool
    ) -> String {
        let escapedSlug = SlateCatalog.vmlEscape(film.id)
        let escapedTitle = SlateCatalog.vmlEscape(film.title)
        let isInWatchlist = state.watchlistSlugs.contains(film.id)
        let heroPad = isTV ? 30 : (isWatch ? 12 : 22)
        let heroRadius = isTV ? 22 : 16
        let gradeHex = SlateCatalog.sanitizedHex(film.gradeHex)
        let meshColors = "\(gradeHex),#1b2430,#0f141b,#141a22,\(gradeHex),#0b0e14"
        let zoomSourceModifier = supportsZoom
            ? ".matchedTransitionSource(id: 'poster-\(escapedSlug)', in: screeningZoom)"
            : ""
        let zoomDestinationPlaceholder = supportsZoom
            ? """
              <VStack template="destination" spacing="12" style="padding(24).navigationTransition(.zoom(sourceID: 'poster-\(escapedSlug)', in: screeningZoom))">
                <ProgressView style="progressViewStyle(.circular)" />
                <Text class="slate-subhead">Opening \(escapedTitle)…</Text>
              </VStack>
            """
            : ""

        let posterView: String
        if isCompact {
            let posterHeight = isWatch ? 120 : 184
            let frameModifier = "frame(minWidth: 0, maxWidth: .infinity, minHeight: \(posterHeight), maxHeight: \(posterHeight))"
            posterView = asyncPosterMarkup(
                url: film.posterURL,
                containerFrameModifier: frameModifier,
                imageFrameModifier: frameModifier,
                cornerRadius: 12,
                extraContainerModifier: zoomSourceModifier
            )
        } else {
            let posterWidth = isTV ? 300 : 210
            let posterHeight = isTV ? 390 : 285
            let frameModifier = "frame(width: \(posterWidth), height: \(posterHeight))"
            posterView = asyncPosterMarkup(
                url: film.posterURL,
                containerFrameModifier: frameModifier,
                imageFrameModifier: frameModifier,
                cornerRadius: 14,
                extraContainerModifier: zoomSourceModifier
            )
        }

        let watchlistSymbol = isInWatchlist ? "bookmark.fill" : "bookmark"
        let watchlistTitle = isInWatchlist ? "In Watchlist" : "Add to Watchlist"

        let watchDailyLink = """
        <NavigationLink id="link-hero-watch-\(escapedSlug)" destination="/films/\(escapedSlug)" class="slate-action-primary" style="buttonStyle(.borderedProminent)">
          <Label systemImage="play.fill">
            <Text>Watch Daily</Text>
          </Label>
        \(zoomDestinationPlaceholder)
        </NavigationLink>
        """

        let watchlistButton = """
        <Button id="btn-watchlist-\(escapedSlug)" class="slate-action">
          <Label systemImage="\(watchlistSymbol)">
            <Text>\(watchlistTitle)</Text>
          </Label>
        </Button>
        """

        let bookButton = """
        <Button id="btn-book-screening-\(escapedSlug)" class="slate-action">
          <Label systemImage="ticket">
            <Text>Book Screening</Text>
          </Label>
        </Button>
        """

        let actionsBlock: String
        if isCompact {
            actionsBlock = """
              <VStack alignment="leading" spacing="8">
                \(watchDailyLink)
                \(watchlistButton)
                \(bookButton)
              </VStack>
            """
        } else {
            actionsBlock = """
              <HStack spacing="10">
                \(watchDailyLink)
                \(watchlistButton)
                \(bookButton)
              </HStack>
            """
        }

        let formatA11y = SlateCatalog.vmlEscape(formatAccessibilityLabel(film.format))
        let ratioA11y = SlateCatalog.vmlEscape(aspectRatioAccessibilityLabel(film.aspectRatio))
        let badgesBlock: String
        if isCompact {
            badgesBlock = """
              <HStack spacing="8">
                <Text class="slate-badge" aria-label="\(formatA11y)">\(SlateCatalog.vmlEscape(film.format))</Text>
                <Text class="slate-badge" aria-label="\(ratioA11y)">\(SlateCatalog.vmlEscape(film.aspectRatio))</Text>
              </HStack>
              <Text class="slate-timecode">\(SlateCatalog.vmlEscape(film.screeningTime))</Text>
            """
        } else {
            badgesBlock = """
              <HStack spacing="8">
                <Text class="slate-badge" aria-label="\(formatA11y)">\(SlateCatalog.vmlEscape(film.format))</Text>
                <Text class="slate-badge" aria-label="\(ratioA11y)">\(SlateCatalog.vmlEscape(film.aspectRatio))</Text>
                <Text class="slate-timecode">\(SlateCatalog.vmlEscape(film.screeningTime))</Text>
              </HStack>
            """
        }

        let metadataBlock = """
          <VStack alignment="leading" spacing="10">
            <Text class="slate-title">\(escapedTitle)</Text>
            <Text class="slate-subhead">\(SlateCatalog.vmlEscape(film.director)) · \(film.year) · \(film.runtimeMinutes) min</Text>
        \(badgesBlock)
            <Text style="font(.body).foregroundStyle(.secondary)">\(SlateCatalog.vmlEscape(film.logline))</Text>
        \(actionsBlock)
          </VStack>
        """

        let heroForeground: String
        if isCompact {
            heroForeground = """
              <VStack alignment="leading" spacing="14">
            \(posterView)
            \(metadataBlock)
              </VStack>
            """
        } else {
            heroForeground = """
              <HStack alignment="center" spacing="\(isTV ? 36 : 24)">
            \(posterView)
            \(metadataBlock)
                <Spacer />
              </HStack>
            """
        }

        if state.theme == .cinema {
            return """
            <ZStack id="screening-hero" class="slate-hero" data-pad="0" data-radius="\(heroRadius)" alignment="leading">
              <MeshGradient width="3" height="2" points="[[0, 0], [0.5, 0], [1, 0], [0, 1], [0.5, 1], [1, 1]]" colors="\(meshColors)" colorSpace="perceptual" style="opacity(0.24).clipShape(.rect(cornerRadius: \(heroRadius), style: .continuous))" />
              <VStack alignment="leading" spacing="0" style="padding(\(heroPad))">
            \(heroForeground)
              </VStack>
            </ZStack>
            """
        }

        return """
        <VStack id="screening-hero" class="slate-hero" data-pad="\(heroPad)" data-radius="\(heroRadius)" alignment="leading" spacing="0">
        \(heroForeground)
        </VStack>
        """
    }

    private static func filmCarouselMarkup(
        state: SlateAppState,
        isTV: Bool,
        isWatch: Bool,
        supportsZoom: Bool
    ) -> String {
        let cardWidth = isTV ? 270 : (isWatch ? 136 : 196)
        let posterHeight = isTV ? 345 : (isWatch ? 168 : 248)
        let cardSpacing = isTV ? 28 : 16
        let scrollStyleAttr = isTV ? #" style="focusSection()""# : ""
        let linkButtonStyle = isTV ? "buttonStyle(.card)" : "buttonStyle(.plain)"

        let cards = SlateCatalog.films.map { film -> String in
            let escapedSlug = SlateCatalog.vmlEscape(film.id)
            let escapedTitle = SlateCatalog.vmlEscape(film.title)
            let isSaved = state.watchlistSlugs.contains(film.id)
            let savedIcon = isSaved
                ? #"<Image systemName="bookmark.fill" style="font(.caption).foregroundStyle(.tint)" />"#
                : ""
            let zoomSource = supportsZoom
                ? ".matchedTransitionSource(id: 'reel-\(escapedSlug)', in: screeningZoom)"
                : ""
            let zoomDestination = supportsZoom
                ? """
                  <VStack template="destination" spacing="12" style="padding(24).navigationTransition(.zoom(sourceID: 'reel-\(escapedSlug)', in: screeningZoom))">
                    <ProgressView style="progressViewStyle(.circular)" />
                    <Text class="slate-subhead">Opening \(escapedTitle)…</Text>
                  </VStack>
                """
                : ""
            let posterFrame = "frame(width: \(cardWidth), height: \(posterHeight))"
            let poster = asyncPosterMarkup(
                url: film.posterURL,
                containerFrameModifier: posterFrame,
                imageFrameModifier: posterFrame,
                cornerRadius: 12,
                extraContainerModifier: zoomSource
            )

            return """
              <NavigationLink id="link-reel-\(escapedSlug)" destination="/films/\(escapedSlug)" style="\(linkButtonStyle)">
                <VStack class="slate-poster-card" alignment="leading" spacing="8" style="frame(width: \(cardWidth), alignment: .leading)">
            \(poster)
                  <Text style="font(.headline).lineLimit(1)">\(escapedTitle)</Text>
                  <Text class="slate-caption" style="lineLimit(1)">\(SlateCatalog.vmlEscape(film.director)) · \(SlateCatalog.vmlEscape(film.format))</Text>
                  <HStack spacing="6">
                    <Text class="slate-timecode">\(SlateCatalog.vmlEscape(film.screeningTime))</Text>
                    <Spacer />
                    \(savedIcon)
                  </HStack>
                </VStack>
            \(zoomDestination)
              </NavigationLink>
            """
        }.joined(separator: "\n")

        return """
        <VStack id="screening-carousel-section" alignment="leading" spacing="12">
          <HStack alignment="center">
            <Text class="slate-heading">Current Slate</Text>
            <Spacer />
            <Text class="slate-caption">\(SlateCatalog.films.count) reels · \(state.watchlistSlugs.count) saved</Text>
          </HStack>
          <ScrollView id="screening-carousel" axes="horizontal" showsIndicators="false"\(scrollStyleAttr)>
            <HStack alignment="top" spacing="\(cardSpacing)">
        \(cards)
            </HStack>
          </ScrollView>
        </VStack>
        """
    }

    private static func featuredDailyClipMarkup(
        film: SlateFilm,
        isCompact: Bool,
        isTV: Bool,
        isWatch: Bool
    ) -> String {
        let studioLinks: String
        if isCompact {
            studioLinks = """
              <VStack alignment="leading" spacing="8">
                <NavigationLink id="link-screening-production" destination="/production" style="buttonStyle(.bordered)">
                  <Label systemImage="tablecells">
                    <Text>Production Desk</Text>
                  </Label>
                </NavigationLink>
                <NavigationLink id="link-screening-archive" destination="/archive" style="buttonStyle(.bordered)">
                  <Label systemImage="film.stack">
                    <Text>10,000-Shot Archive</Text>
                  </Label>
                </NavigationLink>
              </VStack>
            """
        } else {
            studioLinks = """
              <HStack spacing="12">
                <NavigationLink id="link-screening-production" destination="/production" style="buttonStyle(.bordered)">
                  <Label systemImage="tablecells">
                    <Text>Production Desk</Text>
                  </Label>
                </NavigationLink>
                <NavigationLink id="link-screening-archive" destination="/archive" style="buttonStyle(.bordered)">
                  <Label systemImage="film.stack">
                    <Text>10,000-Shot Archive</Text>
                  </Label>
                </NavigationLink>
              </HStack>
            """
        }

        if isWatch {
            return """
            <VStack id="screening-daily-section" class="slate-surface" alignment="leading" spacing="10">
              <Text class="slate-heading">Dailies Review</Text>
              <Text class="slate-caption">\(SlateCatalog.vmlEscape(film.title)) · \(SlateCatalog.vmlEscape(film.format))</Text>
            \(studioLinks)
            </VStack>
            """
        }

        let playerHeight = isTV ? 360 : (isCompact ? 200 : 280)
        return """
        <VStack id="screening-daily-section" alignment="leading" spacing="12">
          <HStack alignment="center">
            <Text class="slate-heading">Dailies Review</Text>
            <Spacer />
            <Text class="slate-badge-live">SC 14A · Circle Take</Text>
          </HStack>
          <VStack id="screening-daily-card" class="slate-surface" alignment="leading" spacing="12">
            <VideoPlayer id="screening-daily-player" url="\(SlateCatalog.vmlEscape(film.dailyClipURL))" style="frame(minWidth: 0, maxWidth: .infinity, minHeight: \(playerHeight), maxHeight: \(playerHeight)).clipShape(.rect(cornerRadius: 12, style: .continuous))" />
            <HStack alignment="center" spacing="12">
              <VStack alignment="leading" spacing="3">
                <Text style="font(.headline)">\(SlateCatalog.vmlEscape(film.title)) — Reel 01 Daily Transfer</Text>
                <Text class="slate-caption">\(SlateCatalog.vmlEscape(film.cinematographer)) · \(SlateCatalog.vmlEscape(film.format)) · \(SlateCatalog.vmlEscape(film.location))</Text>
              </VStack>
              <Spacer />
              <Text class="slate-timecode">00:14:08:12</Text>
            </HStack>
            <Divider class="slate-divider" />
        \(studioLinks)
          </VStack>
        </VStack>
        """
    }

    // MARK: - Film Detail Helpers

    private static func detailPosterMarkup(
        film: SlateFilm,
        isCompact: Bool,
        isTV: Bool,
        isWatch: Bool
    ) -> String {
        if isCompact {
            let height = isWatch ? 116 : 220
            let frameModifier = "frame(minWidth: 0, maxWidth: .infinity, minHeight: \(height), maxHeight: \(height))"
            return asyncPosterMarkup(
                url: film.posterURL,
                containerFrameModifier: frameModifier,
                imageFrameModifier: frameModifier,
                cornerRadius: 12
            )
        }
        let width = isTV ? 290 : 210
        let height = isTV ? 380 : 285
        let frameModifier = "frame(width: \(width), height: \(height))"
        return asyncPosterMarkup(
            url: film.posterURL,
            containerFrameModifier: frameModifier,
            imageFrameModifier: frameModifier,
            cornerRadius: 14
        )
    }

    private static func detailActionsMarkup(
        film: SlateFilm,
        isInWatchlist: Bool,
        isCompact: Bool,
        isTV: Bool
    ) -> String {
        let escapedSlug = SlateCatalog.vmlEscape(film.id)
        let watchlistSymbol = isInWatchlist ? "bookmark.fill" : "bookmark"
        let watchlistTitle = isInWatchlist ? "In Watchlist" : "Add to Watchlist"

        let bookButton = """
        <Button id="btn-film-alert-\(escapedSlug)" class="slate-action-primary">
          <Label systemImage="ticket">
            <Text>Book Private Screening</Text>
          </Label>
        </Button>
        """

        let watchlistButton = """
        <Button id="btn-watchlist-\(escapedSlug)" class="slate-action">
          <Label systemImage="\(watchlistSymbol)">
            <Text>\(watchlistTitle)</Text>
          </Label>
        </Button>
        """

        let shareControl: String
        if !isTV {
            let shareURL = "https://slate.fyre.local/films/\(escapedSlug)"
            let subject = SlateCatalog.vmlEscape("\(film.title) — Northlight Pictures")
            let message = SlateCatalog.vmlEscape(film.logline)
            shareControl = """
            <ShareLink id="share-film-\(escapedSlug)" item="\(shareURL)" subject="\(subject)" message="\(message)" style="buttonStyle(.bordered)">
              <Label systemImage="square.and.arrow.up">
                <Text>Share Dossier</Text>
              </Label>
            </ShareLink>
            """
        } else {
            shareControl = ""
        }

        if isCompact {
            return """
              <VStack alignment="leading" spacing="8">
                \(bookButton)
                \(watchlistButton)
                \(shareControl)
              </VStack>
            """
        }

        return """
          <HStack spacing="10">
            \(bookButton)
            \(watchlistButton)
            \(shareControl)
          </HStack>
        """
    }

    private static func detailDailyReelMarkup(
        film: SlateFilm,
        isTV: Bool,
        isWatch: Bool
    ) -> String {
        guard !isWatch else {
            return ""
        }
        let escapedSlug = SlateCatalog.vmlEscape(film.id)
        let playerHeight = isTV ? 380 : 280
        return """
        <VStack id="film-detail-reel" class="slate-surface" alignment="leading" spacing="12">
          <HStack alignment="center">
            <Text class="slate-heading">Daily Screening Reel</Text>
            <Spacer />
            <Text class="slate-timecode">\(film.reelCount) reels · \(SlateCatalog.vmlEscape(film.screeningTime))</Text>
          </HStack>
          <VideoPlayer id="film-detail-player-\(escapedSlug)" url="\(SlateCatalog.vmlEscape(film.dailyClipURL))" style="frame(minWidth: 0, maxWidth: .infinity, minHeight: \(playerHeight), maxHeight: \(playerHeight)).clipShape(.rect(cornerRadius: 12, style: .continuous))" />
        </VStack>
        """
    }

    // MARK: - Shared Poster & Escaping Helpers

    private static func asyncPosterMarkup(
        url: String,
        containerFrameModifier: String,
        imageFrameModifier: String,
        cornerRadius: Int,
        extraContainerModifier: String = ""
    ) -> String {
        let escapedURL = SlateCatalog.vmlEscape(url)
        let containerStyle = "\(containerFrameModifier).clipShape(.rect(cornerRadius: \(cornerRadius), style: .continuous))\(extraContainerModifier)"
        return """
        <AsyncImage url="\(escapedURL)" style="\(containerStyle)">
          <ZStack template="phase.empty" style="\(containerFrameModifier).background(.quaternary.opacity(0.45))">
            <ProgressView style="progressViewStyle(.circular)" />
          </ZStack>
          <AsyncImage image="true" template="phase.success" style="resizable().scaledToFill().\(imageFrameModifier).clipped()" />
          <ZStack template="phase.failure" style="\(containerFrameModifier).background(.quaternary.opacity(0.45))">
            <Image systemName="film" style="font(.title2).foregroundStyle(.secondary)" />
          </ZStack>
        </AsyncImage>
        """
    }

    private static func formatAccessibilityLabel(_ format: String) -> String {
        let spoken = format.replacingOccurrences(of: "mm", with: " millimeter")
        return "\(spoken) film format"
    }

    private static func aspectRatioAccessibilityLabel(_ ratio: String) -> String {
        let spoken = ratio.replacingOccurrences(of: ":", with: " to ")
        return "Aspect ratio \(spoken)"
    }

    private static func singleQuotedModifierLiteral(_ raw: String) -> String {
        let escaped = raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        return SlateCatalog.vmlEscape(escaped)
    }
}
