import FyreCraneMock

/// Shared design tokens (`text/vss`) and three distinct `text/swiftui+vss` theme stylesheets
/// for the Slate showcase.
enum SlateStylesheets {
    static let tokensPath = "/styles/tokens.vss"

    /// Framework-agnostic design tokens and `@font-face` declarations (`Content-Type: text/vss`).
    ///
    /// Contains only hex colors and plain numbers for `--*` custom properties so any Fyre client
    /// can import the same token sheet without SwiftUI-specific expressions.
    static let tokensStylesheet: String = """
    @font-face {
        font-family: "SlateEditorial";
        src: url("https://fonts.slate.fyre.local/editorial-regular.ttf") format("truetype");
        font-weight: 400;
        font-style: normal;
        font-display: swap;
    }

    @font-face {
        font-family: "SlateEditorial";
        src: url("https://fonts.slate.fyre.local/editorial-bold.ttf") format("truetype");
        font-weight: 700;
        font-style: normal;
        font-display: swap;
    }

    @font-face {
        font-family: "SlateCinema";
        src: url("https://fonts.slate.fyre.local/cinema-semibold.ttf") format("truetype");
        font-weight: 600;
        font-style: normal;
        font-display: swap;
    }

    @font-face {
        font-family: "SlateCinema";
        src: url("https://fonts.slate.fyre.local/cinema-bold.ttf") format("truetype");
        font-weight: 700;
        font-style: normal;
        font-display: swap;
    }

    :root {
        --surface-page: #F5F5F7;
        --surface-hero: #FFFFFF;
        --surface-card: #FFFFFF;
        --surface-subtle: #EAECEF;
        --surface-border: #D2D5DC;
        --ink-primary: #14161B;
        --ink-secondary: #4E5461;
        --accent: #0A66D6;
        --accent-ink: #FFFFFF;
        --badge-bg: #E5E7EB;
        --status-live: #C62828;
        --status-live-ink: #FFFFFF;
        --status-error: #B91C1C;
        --status-success: #15803D;
        --shadow-color: #000000;

        --page-pad: 20;
        --canvas-max-width: 960;
        --card-pad: 18;
        --hero-pad: 22;
        --inset-pad: 14;
        --card-radius: 14;
        --hero-radius: 16;
        --inset-radius: 10;
        --bar-pad-x: 8;
        --bar-pad-y: 3;
        --badge-pad-x: 10;
        --badge-pad-y: 4;
        --divider-height: 1;

        --title-size: 30;
        --heading-size: 20;
        --subhead-size: 15;
        --caption-size: 12;
        --timecode-size: 13;
        --badge-size: 11;
    }

    @media (prefers-color-scheme: dark) {
        :root {
            --surface-page: #111216;
            --surface-hero: #1B1D24;
            --surface-card: #1B1D24;
            --surface-subtle: #242731;
            --surface-border: #383C4A;
            --ink-primary: #F3F4F6;
            --ink-secondary: #A6ACB9;
            --accent: #4DA3FF;
            --accent-ink: #08121E;
            --badge-bg: #2A2E3A;
            --status-live: #C62828;
            --status-live-ink: #FFFFFF;
            --status-error: #F87171;
            --status-success: #4ADE80;
        }
    }

    @media (target: watchos) {
        :root {
            --page-pad: 6;
            --card-pad: 10;
            --hero-pad: 12;
            --inset-pad: 8;
            --card-radius: 12;
            --hero-radius: 14;
            --inset-radius: 8;
            --bar-pad-x: 6;
            --bar-pad-y: 4;
            --badge-pad-x: 7;
            --badge-pad-y: 2;

            --title-size: 20;
            --heading-size: 15;
            --subhead-size: 13;
            --caption-size: 11;
            --timecode-size: 11;
            --badge-size: 10;
        }
    }

    @media (target: tvos) {
        :root {
            --page-pad: 48;
            --canvas-max-width: 1640;
            --card-pad: 32;
            --hero-pad: 40;
            --inset-pad: 24;
            --card-radius: 24;
            --hero-radius: 28;
            --inset-radius: 18;
            --bar-pad-x: 20;
            --bar-pad-y: 10;
            --badge-pad-x: 16;
            --badge-pad-y: 7;
            --divider-height: 2;

            --title-size: 48;
            --heading-size: 32;
            --subhead-size: 24;
            --caption-size: 19;
            --timecode-size: 21;
            --badge-size: 18;
        }
    }
    """

    static func stylesheet(for theme: SlateTheme) -> String {
        switch theme {
        case .system:
            return systemStylesheet
        case .editorial:
            return editorialStylesheet
        case .cinema:
            return cinemaStylesheet
        }
    }

    /// Registers the shared token sheet and all three theme stylesheets on `host`
    /// for both online and offline-cached playback.
    static func registerRoutes(on host: LocalVMLMockHost) {
        host.registerStylesheet(
            tokensPath,
            vss: tokensStylesheet,
            contentType: "text/vss"
        )
        host.registerOfflineCachedStylesheet(
            tokensPath,
            vss: tokensStylesheet,
            contentType: "text/vss"
        )

        for theme in SlateTheme.allCases {
            let vss = stylesheet(for: theme)
            host.registerStylesheet(
                theme.stylesheetPath,
                vss: vss,
                contentType: "text/swiftui+vss"
            )
            host.registerOfflineCachedStylesheet(
                theme.stylesheetPath,
                vss: vss,
                contentType: "text/swiftui+vss"
            )
        }
    }

    // MARK: - System Theme (Pure Stock Apple HIG)

    private static let systemStylesheet: String = """
    @layer tokens, base, components, utilities;
    @import url("/styles/tokens.vss") layer(tokens);

    @layer tokens {
        :root {
            --surface-hero: .background;
            --surface-card: .background;
            --surface-subtle: .quinary;
            --ink-primary: .primary;
            --ink-secondary: .secondary;
            --accent: .tint;
            --badge-bg: .quinary;
            --status-live: #C62828;
            --status-live-ink: #FFFFFF;
            --status-error: #C62828;
            --status-success: #1B7A3D;
        }

        @media (prefers-color-scheme: dark) {
            :root {
                --surface-hero: #1C1C1E;
                --surface-card: #1C1C1E;
                --surface-subtle: #2C2C2E;
                --ink-primary: .primary;
                --ink-secondary: .secondary;
                --badge-bg: #2C2C2E;
                --status-live: #C62828;
                --status-live-ink: #FFFFFF;
                --status-error: #FF6B6B;
                --status-success: #46D37D;
            }
        }

        @media (target: watchos) {
            :root {
                --surface-hero: .quaternary.opacity(0.65);
                --surface-card: .quaternary.opacity(0.65);
                --surface-subtle: .quaternary.opacity(0.45);
            }
        }

        @media (target: tvos) {
            :root {
                --surface-hero: .ultraThinMaterial;
                --surface-card: .ultraThinMaterial;
                --surface-subtle: .regularMaterial;
            }
        }
    }

    @layer base {
        .slate-page {
            frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top);
            foregroundStyle(var(--ink-primary));
        }

        .slate-canvas {
            padding(var(--page-pad));
            frame(maxWidth: var(--canvas-max-width), alignment: .leading);
            frame(maxWidth: .infinity, alignment: .top);
        }

        .slate-hero {
            padding(var(--hero-pad));
            frame(maxWidth: .infinity, alignment: .leading);
            background(var(--surface-hero), in: .rect(cornerRadius: var(--hero-radius), style: .continuous));
            shadow(color: Color(white: 0, opacity: 0.07), radius: 12, x: 0, y: 4);
        }

        .slate-surface {
            padding(var(--card-pad));
            frame(maxWidth: .infinity, alignment: .leading);
            background(var(--surface-card), in: .rect(cornerRadius: var(--card-radius), style: .continuous));
            shadow(color: Color(white: 0, opacity: 0.06), radius: 10, x: 0, y: 3);
        }

        .slate-surface-subtle {
            padding(var(--inset-pad));
            frame(maxWidth: .infinity, alignment: .leading);
            background(var(--surface-subtle), in: .rect(cornerRadius: var(--inset-radius), style: .continuous));
        }

        Text.slate-title {
            font(.largeTitle);
            bold();
            foregroundStyle(var(--ink-primary));
        }

        Text.slate-heading {
            font(.title2);
            bold();
            foregroundStyle(var(--ink-primary));
        }

        .slate-subhead {
            font(.subheadline);
            foregroundStyle(var(--ink-secondary));
        }

        .slate-caption {
            font(.caption);
            foregroundStyle(var(--ink-secondary));
        }

        .slate-timecode {
            font(.caption);
            monospaced();
            monospacedDigit();
            foregroundStyle(var(--ink-secondary));
        }

        .slate-badge {
            font(.footnote);
            fontWeight(.semibold);
            foregroundStyle(var(--ink-primary));
            padding(.horizontal, var(--badge-pad-x));
            padding(.vertical, var(--badge-pad-y));
            background(var(--badge-bg), in: .capsule);
        }

        .slate-badge-live {
            font(.footnote);
            bold();
            foregroundStyle(var(--status-live-ink));
            padding(.horizontal, var(--badge-pad-x));
            padding(.vertical, var(--badge-pad-y));
            background(var(--status-live), in: .capsule);
        }

        .slate-poster-card {
            padding(var(--inset-pad));
            frame(maxWidth: .infinity, alignment: .leading);
            background(var(--surface-card), in: .rect(cornerRadius: var(--card-radius), style: .continuous));
            shadow(color: Color(white: 0, opacity: 0.07), radius: 10, x: 0, y: 3);
            animation(.smooth(duration: 0.2));
        }

        .slate-action-primary {
            buttonStyle(.borderedProminent);
        }

        .slate-action {
            buttonStyle(.bordered);
        }

        .slate-theme-bar {
            padding(.horizontal, var(--bar-pad-x));
            padding(.vertical, var(--bar-pad-y));
            background(var(--surface-subtle), in: .capsule);
        }

        .slate-theme-pill {
            buttonStyle(.plain);
            font(.subheadline);
            fontWeight(.medium);
            foregroundStyle(var(--ink-secondary));
        }

        .slate-theme-pill-label {
            padding(.horizontal, 10);
            padding(.vertical, 6);
            frame(minWidth: 44, minHeight: 44);
            contentShape(.rect);
        }

        .slate-divider {
            opacity(0.85);
        }

        .slate-alert-error {
            font(.footnote);
            fontWeight(.medium);
            foregroundStyle(var(--status-error));
        }

        .slate-alert-success {
            font(.footnote);
            fontWeight(.medium);
            foregroundStyle(var(--status-success));
        }

        @media (target: watchos) {
            Text.slate-title {
                reset;
                font(.title3);
                bold();
                foregroundStyle(var(--ink-primary));
            }

            Text.slate-heading {
                reset;
                font(.headline);
                bold();
                foregroundStyle(var(--ink-primary));
            }

            .slate-theme-bar {
                reset;
                padding(.horizontal, var(--bar-pad-x));
                padding(.vertical, var(--bar-pad-y));
                background(var(--surface-subtle), in: .rect(cornerRadius: 12, style: .continuous));
            }

            .slate-theme-pill-label {
                reset;
                padding(.horizontal, 6);
                padding(.vertical, 4);
                lineLimit(1);
            }
        }
    }

    @layer components {
        .slate-hero {
            &[data-pad] {
                reset;
                padding(attr(data-pad type(<number>), 20));
                frame(maxWidth: .infinity, alignment: .leading);
                background(var(--surface-hero), in: .rect(cornerRadius: attr(data-radius type(<number>), 16), style: .continuous));
                shadow(color: Color(white: 0, opacity: 0.07), radius: 12, x: 0, y: 4);
            }

            &[data-radius] {
                reset;
                padding(attr(data-pad type(<number>), 20));
                frame(maxWidth: .infinity, alignment: .leading);
                background(var(--surface-hero), in: .rect(cornerRadius: attr(data-radius type(<number>), 16), style: .continuous));
                shadow(color: Color(white: 0, opacity: 0.07), radius: 12, x: 0, y: 4);
            }
        }

        .slate-poster-card {
            &:hover {
                scaleEffect(1.02);
            }
        }

        .slate-theme-pill {
            &.active {
                reset;
                buttonStyle(.plain);
                font(.subheadline);
                fontWeight(.semibold);
                foregroundStyle(.white);

                & .slate-theme-pill-label {
                    reset;
                    padding(.horizontal, 12);
                    padding(.vertical, 6);
                    frame(minWidth: 44, minHeight: 44);
                    background(.tint, in: .capsule);
                    contentShape(.capsule);
                }
            }
        }

        @media (target: watchos) {
            .slate-theme-pill.active .slate-theme-pill-label {
                reset;
                padding(.horizontal, 8);
                padding(.vertical, 4);
                background(.tint, in: .capsule);
                contentShape(.capsule);
            }
        }
    }

    @layer utilities {
        .slate-unstyled {
            reset;
            padding(8);
        }
    }
    """

    // MARK: - Editorial Theme (Archival Print Festival Monograph)

    private static let editorialStylesheet: String = """
    @layer tokens, base, components, utilities;
    @import url("/styles/tokens.vss") layer(tokens);

    @layer tokens {
        :root {
            --surface-page: #F6F1E7;
            --surface-hero: #FFFDF9;
            --surface-card: #FFFDF9;
            --surface-subtle: #EDE6D8;
            --surface-border: #D2C7B5;
            --ink-primary: #1C1915;
            --ink-secondary: #5C5347;
            --accent: #B53824;
            --accent-ink: #FFFDF9;
            --badge-bg: #E5DCCB;
            --status-live: #B53824;
            --status-live-ink: #FFFDF9;
            --status-error: #A62619;
            --status-success: #22613A;
            --shadow-color: #2A2118;

            --canvas-max-width: 880;
            --card-radius: 6;
            --hero-radius: 8;
            --inset-radius: 4;
        }

        @media (prefers-color-scheme: dark) {
            :root {
                --surface-page: #181614;
                --surface-hero: #221F1B;
                --surface-card: #221F1B;
                --surface-subtle: #2B2722;
                --surface-border: #433D34;
                --ink-primary: #F3EDE2;
                --ink-secondary: #B8AFA1;
                --accent: #E4604B;
                --accent-ink: #181614;
                --badge-bg: #322D27;
                --status-live: #C43C29;
                --status-live-ink: #FFFDF9;
                --status-error: #F2806E;
                --status-success: #6EC48F;
                --shadow-color: #000000;
            }
        }

        @media (target: watchos) {
            :root {
                --card-radius: 6;
                --hero-radius: 8;
                --inset-radius: 4;
            }
        }

        @media (target: tvos) {
            :root {
                --canvas-max-width: 1560;
                --card-radius: 14;
                --hero-radius: 18;
                --inset-radius: 10;
            }
        }
    }

    @layer base {
        .slate-page {
            frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top);
            background(var(--surface-page));
            foregroundStyle(var(--ink-primary));
            tint(var(--accent));
        }

        .slate-canvas {
            padding(var(--page-pad));
            frame(maxWidth: var(--canvas-max-width), alignment: .leading);
            frame(maxWidth: .infinity, alignment: .top);
        }

        .slate-hero {
            padding(var(--hero-pad));
            frame(maxWidth: .infinity, alignment: .leading);
            background(var(--surface-hero), in: .rect(cornerRadius: var(--hero-radius), style: .continuous));
            shadow(color: var(--shadow-color).opacity(0.11), radius: 14, x: 0, y: 5);
        }

        .slate-surface {
            padding(var(--card-pad));
            frame(maxWidth: .infinity, alignment: .leading);
            background(var(--surface-card).shadow(.inner(color: var(--surface-border), radius: 0.85, x: 0, y: 0)), in: .rect(cornerRadius: var(--card-radius), style: .continuous));
        }

        .slate-surface-subtle {
            padding(var(--inset-pad));
            frame(maxWidth: .infinity, alignment: .leading);
            background(var(--surface-subtle), in: .rect(cornerRadius: var(--inset-radius), style: .continuous));
        }

        Text.slate-title {
            font(.custom("SlateEditorial", size: var(--title-size)).bold());
            tracking(-0.4);
            foregroundStyle(var(--ink-primary));
        }

        Text.slate-heading {
            font(.custom("SlateEditorial", size: var(--heading-size)).bold());
            tracking(-0.2);
            foregroundStyle(var(--ink-primary));
        }

        .slate-subhead {
            font(.custom("SlateEditorial", size: var(--subhead-size)));
            lineSpacing(4);
            foregroundStyle(var(--ink-secondary));
        }

        .slate-caption {
            font(.system(size: var(--caption-size), weight: .medium, design: .default));
            tracking(0.2);
            foregroundStyle(var(--ink-secondary));
        }

        .slate-timecode {
            font(.system(size: var(--timecode-size), weight: .medium, design: .monospaced));
            monospacedDigit();
            tracking(0.4);
            foregroundStyle(var(--accent));
        }

        .slate-badge {
            font(.system(size: var(--badge-size), weight: .semibold));
            tracking(0.6);
            textCase(.uppercase);
            foregroundStyle(var(--ink-primary));
            padding(.horizontal, var(--badge-pad-x));
            padding(.vertical, var(--badge-pad-y));
            background(var(--badge-bg), in: .rect(cornerRadius: 4, style: .continuous));
        }

        .slate-badge-live {
            font(.system(size: var(--badge-size), weight: .bold));
            tracking(0.8);
            textCase(.uppercase);
            foregroundStyle(var(--status-live-ink));
            padding(.horizontal, var(--badge-pad-x));
            padding(.vertical, var(--badge-pad-y));
            background(var(--status-live), in: .rect(cornerRadius: 4, style: .continuous));
        }

        .slate-poster-card {
            padding(var(--inset-pad));
            frame(maxWidth: .infinity, alignment: .leading);
            background(var(--surface-card).shadow(.inner(color: var(--surface-border), radius: 0.85, x: 0, y: 0)), in: .rect(cornerRadius: var(--card-radius), style: .continuous));
            animation(.smooth(duration: 0.2));
        }

        .slate-action-primary {
            buttonStyle(.borderedProminent);
            buttonBorderShape(.roundedRectangle(radius: 6));
            tint(var(--accent));
            foregroundStyle(var(--accent-ink));
        }

        .slate-action {
            buttonStyle(.bordered);
            buttonBorderShape(.roundedRectangle(radius: 6));
            tint(var(--ink-primary));
            foregroundStyle(var(--ink-primary));
        }

        .slate-theme-bar {
            padding(.horizontal, var(--bar-pad-x));
            padding(.vertical, var(--bar-pad-y));
            background(var(--surface-subtle).shadow(.inner(color: var(--surface-border), radius: 0.75, x: 0, y: 0)), in: .rect(cornerRadius: 8, style: .continuous));
        }

        .slate-theme-pill {
            buttonStyle(.plain);
            font(.system(size: var(--caption-size), weight: .semibold));
            tracking(0.5);
            foregroundStyle(var(--ink-secondary));
        }

        .slate-theme-pill-label {
            padding(.horizontal, 10);
            padding(.vertical, 6);
            frame(minWidth: 44, minHeight: 44);
            contentShape(.rect);
        }

        .slate-divider {
            frame(height: var(--divider-height));
            overlay(var(--surface-border), in: .rect);
        }

        .slate-alert-error {
            font(.system(size: var(--caption-size), weight: .semibold));
            foregroundStyle(var(--status-error));
        }

        .slate-alert-success {
            font(.system(size: var(--caption-size), weight: .semibold));
            foregroundStyle(var(--status-success));
        }

        @media (target: watchos) {
            .slate-theme-pill-label {
                reset;
                padding(.horizontal, 6);
                padding(.vertical, 4);
                lineLimit(1);
            }
        }
    }

    @layer components {
        .slate-hero {
            &[data-pad] {
                reset;
                padding(attr(data-pad type(<number>), 22));
                frame(maxWidth: .infinity, alignment: .leading);
                background(var(--surface-hero), in: .rect(cornerRadius: attr(data-radius type(<number>), 8), style: .continuous));
                shadow(color: var(--shadow-color).opacity(0.11), radius: 14, x: 0, y: 5);
            }

            &[data-radius] {
                reset;
                padding(attr(data-pad type(<number>), 22));
                frame(maxWidth: .infinity, alignment: .leading);
                background(var(--surface-hero), in: .rect(cornerRadius: attr(data-radius type(<number>), 8), style: .continuous));
                shadow(color: var(--shadow-color).opacity(0.11), radius: 14, x: 0, y: 5);
            }

            & .slate-subhead {
                foregroundStyle(var(--ink-secondary));
                lineSpacing(5);
            }
        }

        .slate-poster-card {
            &:hover {
                scaleEffect(1.02);
            }
        }

        .slate-theme-pill {
            &.active {
                reset;
                buttonStyle(.plain);
                foregroundStyle(var(--accent-ink));
                font(.system(size: var(--caption-size), weight: .bold));
                tracking(0.5);

                & .slate-theme-pill-label {
                    reset;
                    padding(.horizontal, 12);
                    padding(.vertical, 6);
                    frame(minWidth: 44, minHeight: 44);
                    background(var(--accent), in: .rect(cornerRadius: 6, style: .continuous));
                    contentShape(.rect);
                }
            }
        }

        @media (target: watchos) {
            .slate-theme-pill.active .slate-theme-pill-label {
                reset;
                padding(.horizontal, 8);
                padding(.vertical, 4);
                background(var(--accent), in: .rect(cornerRadius: 6, style: .continuous));
                contentShape(.rect);
            }
        }

        @supports (scrollContentBackground(.hidden)) {
            .slate-form {
                scrollContentBackground(.hidden);
            }
        }
    }

    @layer utilities {
        .slate-unstyled {
            reset;
            padding(8);
        }
    }
    """

    // MARK: - Cinema Theme (Darkroom Projection Booth)

    private static let cinemaStylesheet: String = """
    @layer tokens, base, components, utilities;
    @import url("/styles/tokens.vss") layer(tokens);

    @layer tokens {
        :root {
            --surface-page: #0B0C11;
            --surface-hero: #151722;
            --surface-card: #151722;
            --surface-subtle: #1D2030;
            --surface-border: #2C3148;
            --ink-primary: #F4F1EA;
            --ink-secondary: #B4B8C7;
            --accent: #E6B85C;
            --accent-ink: #0B0C11;
            --badge-bg: #25293D;
            --status-live: #E04352;
            --status-live-ink: #0B0C11;
            --status-error: #F27480;
            --status-success: #6AD19A;
            --shadow-color: #000000;

            --canvas-max-width: 1080;
            --title-size: 38;
            --heading-size: 25;
        }

        @media (target: watchos) {
            :root {
                --title-size: 24;
                --heading-size: 18;
            }
        }

        @media (target: tvos) {
            :root {
                --canvas-max-width: 1640;
                --title-size: 56;
                --heading-size: 38;
            }
        }
    }

    @layer base {
        .slate-page {
            frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top);
            background(var(--surface-page));
            foregroundStyle(var(--ink-primary));
            tint(var(--accent));
            colorScheme(.dark);
        }

        .slate-canvas {
            padding(var(--page-pad));
            frame(maxWidth: var(--canvas-max-width), alignment: .leading);
            frame(maxWidth: .infinity, alignment: .top);
        }

        .slate-hero {
            padding(var(--hero-pad));
            frame(maxWidth: .infinity, alignment: .leading);
            background(var(--surface-hero), in: .rect(cornerRadius: var(--hero-radius), style: .continuous));
            shadow(color: var(--shadow-color).opacity(0.55), radius: 24, x: 0, y: 10);
        }

        .slate-surface {
            padding(var(--card-pad));
            frame(maxWidth: .infinity, alignment: .leading);
            background(var(--surface-card), in: .rect(cornerRadius: var(--card-radius), style: .continuous));
            shadow(color: var(--shadow-color).opacity(0.42), radius: 16, x: 0, y: 6);
        }

        .slate-surface-subtle {
            padding(var(--inset-pad));
            frame(maxWidth: .infinity, alignment: .leading);
            background(var(--surface-subtle), in: .rect(cornerRadius: var(--inset-radius), style: .continuous));
        }

        Text.slate-title {
            font(.custom("SlateCinema", size: var(--title-size)).bold());
            tracking(0.8);
            textCase(.uppercase);
            foregroundStyle(var(--ink-primary));
        }

        Text.slate-heading {
            font(.custom("SlateCinema", size: var(--heading-size)).weight(.semibold));
            tracking(0.6);
            textCase(.uppercase);
            foregroundStyle(var(--accent));
        }

        .slate-subhead {
            font(.system(size: var(--subhead-size), weight: .regular));
            lineSpacing(3);
            foregroundStyle(var(--ink-secondary));
        }

        .slate-caption {
            font(.system(size: var(--caption-size), weight: .medium));
            tracking(0.3);
            foregroundStyle(var(--ink-secondary));
        }

        .slate-timecode {
            font(.system(size: var(--timecode-size), weight: .semibold, design: .monospaced));
            monospacedDigit();
            tracking(0.8);
            foregroundStyle(var(--accent));
        }

        .slate-badge {
            font(.system(size: var(--badge-size), weight: .semibold));
            tracking(0.7);
            textCase(.uppercase);
            foregroundStyle(var(--accent));
            padding(.horizontal, var(--badge-pad-x));
            padding(.vertical, var(--badge-pad-y));
            background(var(--badge-bg), in: .capsule);
        }

        .slate-badge-live {
            font(.system(size: var(--badge-size), weight: .bold));
            tracking(0.9);
            textCase(.uppercase);
            foregroundStyle(var(--status-live-ink));
            padding(.horizontal, var(--badge-pad-x));
            padding(.vertical, var(--badge-pad-y));
            background(var(--status-live), in: .capsule);
        }

        .slate-poster-card {
            padding(var(--inset-pad));
            frame(maxWidth: .infinity, alignment: .leading);
            background(var(--surface-card), in: .rect(cornerRadius: var(--card-radius), style: .continuous));
            shadow(color: var(--shadow-color).opacity(0.48), radius: 18, x: 0, y: 8);
            animation(.smooth(duration: 0.22));
        }

        .slate-action-primary {
            buttonStyle(.borderedProminent);
            buttonBorderShape(.capsule);
            tint(var(--accent));
            foregroundStyle(var(--accent-ink));
        }

        .slate-action {
            buttonStyle(.bordered);
            buttonBorderShape(.capsule);
            tint(var(--accent));
            foregroundStyle(var(--ink-primary));
        }

        .slate-theme-pill {
            buttonStyle(.plain);
            font(.custom("SlateCinema", size: var(--subhead-size)).weight(.semibold));
            tracking(0.6);
            textCase(.uppercase);
            foregroundStyle(var(--ink-secondary));
        }

        .slate-theme-pill-label {
            padding(.horizontal, 10);
            padding(.vertical, 6);
            frame(minWidth: 44, minHeight: 44);
            contentShape(.rect);
        }

        .slate-divider {
            frame(height: var(--divider-height));
            overlay(var(--surface-border), in: .rect);
        }

        .slate-alert-error {
            font(.system(size: var(--caption-size), weight: .semibold));
            foregroundStyle(var(--status-error));
        }

        .slate-alert-success {
            font(.system(size: var(--caption-size), weight: .semibold));
            foregroundStyle(var(--status-success));
        }

        @media (target: watchos) {
            .slate-theme-pill-label {
                reset;
                padding(.horizontal, 6);
                padding(.vertical, 4);
                lineLimit(1);
            }
        }
    }

    @layer components {
        .slate-hero {
            &[data-pad] {
                reset;
                padding(attr(data-pad type(<number>), 22));
                frame(maxWidth: .infinity, alignment: .leading);
                background(var(--surface-hero), in: .rect(cornerRadius: attr(data-radius type(<number>), 16), style: .continuous));
                shadow(color: var(--shadow-color).opacity(0.55), radius: 24, x: 0, y: 10);
            }

            &[data-radius] {
                reset;
                padding(attr(data-pad type(<number>), 22));
                frame(maxWidth: .infinity, alignment: .leading);
                background(var(--surface-hero), in: .rect(cornerRadius: attr(data-radius type(<number>), 16), style: .continuous));
                shadow(color: var(--shadow-color).opacity(0.55), radius: 24, x: 0, y: 10);
            }
        }

        @supports (glassEffect()) {
            .slate-theme-bar {
                padding(.horizontal, var(--bar-pad-x));
                padding(.vertical, var(--bar-pad-y));
                glassEffect(.regular.tint(var(--surface-card).opacity(0.65)), in: .capsule);
            }

            .slate-hero {
                & .slate-badge {
                    reset;
                    font(.system(size: var(--badge-size), weight: .semibold));
                    tracking(0.7);
                    textCase(.uppercase);
                    foregroundStyle(var(--accent));
                    padding(.horizontal, var(--badge-pad-x));
                    padding(.vertical, var(--badge-pad-y));
                    glassEffect(.regular.tint(var(--surface-subtle).opacity(0.75)), in: .capsule);
                }
            }
        }

        @supports not (glassEffect()) {
            .slate-theme-bar {
                padding(.horizontal, var(--bar-pad-x));
                padding(.vertical, var(--bar-pad-y));
                background(.regularMaterial, in: .capsule);
            }

            .slate-hero {
                & .slate-badge {
                    reset;
                    font(.system(size: var(--badge-size), weight: .semibold));
                    tracking(0.7);
                    textCase(.uppercase);
                    foregroundStyle(var(--accent));
                    padding(.horizontal, var(--badge-pad-x));
                    padding(.vertical, var(--badge-pad-y));
                    background(.regularMaterial, in: .capsule);
                }
            }
        }

        .slate-poster-card {
            &:hover {
                scaleEffect(1.03);
                shadow(color: var(--accent).opacity(0.24), radius: 22, x: 0, y: 10);
            }
        }

        .slate-theme-pill {
            &.active {
                reset;
                buttonStyle(.plain);
                foregroundStyle(var(--accent-ink));
                font(.custom("SlateCinema", size: var(--subhead-size)).bold());
                tracking(0.6);
                textCase(.uppercase);

                & .slate-theme-pill-label {
                    reset;
                    padding(.horizontal, 12);
                    padding(.vertical, 6);
                    frame(minWidth: 44, minHeight: 44);
                    background(var(--accent), in: .capsule);
                    contentShape(.capsule);
                }
            }
        }

        @media (target: watchos) {
            .slate-theme-pill.active .slate-theme-pill-label {
                reset;
                padding(.horizontal, 8);
                padding(.vertical, 4);
                background(var(--accent), in: .capsule);
                contentShape(.capsule);
            }
        }

        @supports (scrollContentBackground(.hidden)) {
            .slate-form {
                scrollContentBackground(.hidden);
            }
        }
    }

    @layer utilities {
        .slate-unstyled {
            reset;
            padding(8);
        }
    }
    """
}
