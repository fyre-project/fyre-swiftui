import Foundation
import FyreBridge
import FyreCraneMock

/// Generates VML documents and tab views for Scene Composer, Director's Script Notes,
/// On-Set Status & Offline Recovery, Apple Watch Companion, and Vision Pro 3D Stage Blocking.
enum ComposerAndOnSetPages {
    // MARK: - Scene Composer (/composer)

    static func composerTabContent(profile: FyreClientProfile, state: SlateAppState) -> String {
        let target = profile.target
        let isTV = target == .tvos
        let isWatch = target == .watchos
        let isIOSFamily = target == .ios || target == .ipados
        let supportsDesktopOrMobileRichPickers = target == .ios
            || target == .ipados
            || target == .macos
            || target == .visionos
        let compact = isWatch || profile.horizontalSizeClass == .compact
        let draft = state.sceneDraft
        let film = SlateCatalog.film(slug: state.activeFilmSlug)

        let escapedCode = SlateCatalog.vmlEscape(draft.sceneCode)
        let escapedTitle = SlateCatalog.vmlEscape(draft.title)
        let escapedPIN = SlateCatalog.vmlEscape(draft.screenerPIN)
        let escapedCamera = SlateCatalog.vmlEscape(draft.cameraRig)
        let escapedLighting = SlateCatalog.vmlEscape(draft.lightingSetup)
        let escapedCallTime = SlateCatalog.vmlEscape(draft.callTimeISO)
        let escapedPickups = SlateCatalog.vmlEscape(draft.pickupDates.joined(separator: ","))
        let safeTintHex = SlateCatalog.sanitizedHex(draft.gradeTintHex)
        let ndFormatted = String(format: "%.1f", draft.ndStop)
        let escapedFilmTitle = SlateCatalog.vmlEscape(film.title)
        let escapedFilmSlug = SlateCatalog.vmlEscape(film.id)
        let escapedCallSheetPath = SlateCatalog.vmlEscape(SlateAssets.callSheetPath)
        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: compact,
            showSourceButton: !isWatch
        )

        let feedbackVML = composerFeedbackVML(draft: draft, sceneCode: escapedCode)
        let opticsControlsVML = composerOpticsControlsVML(
            draft: draft,
            ndFormatted: ndFormatted,
            escapedCamera: escapedCamera,
            escapedLighting: escapedLighting,
            isTV: isTV,
            isWatch: isWatch
        )
        let schedulePickersVML = composerSchedulePickersVML(
            draft: draft,
            escapedCallTime: escapedCallTime,
            escapedPickups: escapedPickups,
            safeTintHex: safeTintHex,
            isIOSFamily: isIOSFamily,
            supportsRichPickers: supportsDesktopOrMobileRichPickers
        )
        let submitRowVML = composerSubmitControlsVML(
            isTV: isTV,
            isWatch: isWatch,
            supportsShortcut: supportsDesktopOrMobileRichPickers
        )
        let callSheetSectionVML = composerDocumentsVML(
            filmTitle: escapedFilmTitle,
            filmSlug: escapedFilmSlug,
            callSheetPath: escapedCallSheetPath,
            draft: draft,
            isTV: isTV,
            isWatch: isWatch
        )

        if isTV || isWatch {
            let canvasSpacing = isTV ? "28" : "12"
            let surfaceSpacing = isTV ? "22" : "10"
            let focusMod = isTV ? #" style="focusSection()""# : ""
            return """
            <ScrollView id="composer-scroll" class="slate-page" style='navigationTitle("Scene Composer")'>
                <VStack class="slate-canvas" alignment="leading" spacing="\(canvasSpacing)">
                    \(themeBar)

                    <VStack alignment="leading" spacing="6">
                        <Text class="slate-title">Scene Breakdown · \(escapedCode)</Text>
                        <Text class="slate-subhead">\(escapedFilmTitle) · Northlight Pictures Day 12</Text>
                    </VStack>

                    <WebForm id="scene-form" action="/composer" method="post">
                        <VStack class="slate-surface" alignment="leading" spacing="\(surfaceSpacing)"\(focusMod)>
                            <Text class="slate-heading">Scene Details</Text>
                            <TextField id="scene-title" name="title" text="\(escapedTitle)" prompt="Enter scene title">
                                <Text>Scene Title</Text>
                            </TextField>
                            <SecureField id="screener-pin" name="pin" text="\(escapedPIN)" prompt="4-digit screener PIN">
                                <Text>Screener PIN</Text>
                            </SecureField>
                            <Toggle id="scene-circle" name="circleTake" isOn="\(draft.circleTake ? "true" : "false")">
                                <Text>Circle Print Take</Text>
                            </Toggle>
                            <Divider class="slate-divider" />
                            \(opticsControlsVML)
                            \(feedbackVML)
                            \(submitRowVML)
                        </VStack>
                    </WebForm>

                    <VStack class="slate-surface" alignment="leading" spacing="\(surfaceSpacing)"\(focusMod)>
                        <Text class="slate-heading">Call Sheet &amp; Script Notes</Text>
                        \(callSheetSectionVML)
                    </VStack>
                </VStack>
            </ScrollView>
            """
        }

        return """
        <VStack id="composer-root" class="slate-page" spacing="0" style='navigationTitle("Scene Composer")'>
            <VStack alignment="leading" spacing="6" style="padding(.horizontal, 16).padding(.vertical, 10)">
                \(themeBar)
            </VStack>
            <Form id="composer-form" class="slate-form" style="formStyle(.grouped)">
                <Section>
                    <VStack alignment="leading" spacing="4">
                        <Text class="slate-title">Scene Breakdown · \(escapedCode)</Text>
                        <Text class="slate-subhead">\(escapedFilmTitle) · Northlight Pictures Day 12</Text>
                    </VStack>
                </Section>

                <WebForm id="scene-form" action="/composer" method="post">
                    <Section>
                        <Text template="header">Scene Identification</Text>
                        <TextField id="scene-title" name="title" text="\(escapedTitle)" prompt="Enter scene title">
                            <Text>Scene Title</Text>
                        </TextField>
                        <SecureField id="screener-pin" name="pin" text="\(escapedPIN)" prompt="4-digit screener PIN">
                            <Text>Screener PIN</Text>
                        </SecureField>
                        <Toggle id="scene-circle" name="circleTake" isOn="\(draft.circleTake ? "true" : "false")">
                            <Text>Circle Print Take</Text>
                        </Toggle>
                    </Section>

                    <Section>
                        <Text template="header">Camera &amp; Lighting</Text>
                        \(opticsControlsVML)
                    </Section>

                    \(schedulePickersVML)

                    <Section>
                        \(feedbackVML)
                        \(submitRowVML)
                    </Section>
                </WebForm>

                <Section>
                    <Text template="header">Call Sheet &amp; Script Notes</Text>
                    \(callSheetSectionVML)
                </Section>
            </Form>
        </VStack>
        """
    }

    static func composerPage(request: FyreRouteRequest, state: SlateAppState) -> String {
        let profile = request.accept.profile
        let body = """
        <NavigationStack id="composer-standalone-nav">
            \(composerTabContent(profile: profile, state: state))
        </NavigationStack>
        """
        return SlateDocumentShell.document(
            title: "Scene Composer",
            theme: state.theme,
            target: profile.target,
            body: body
        )
    }

    // MARK: - Director's Script Notes (/composer/notes)

    static func scriptNotesPage(request: FyreRouteRequest, state: SlateAppState) -> String {
        let profile = request.accept.profile
        let target = profile.target
        let draft = state.sceneDraft
        let isWatch = target == .watchos
        let isTV = target == .tvos
        let supportsTextEditor = target == .ios || target == .ipados || target == .macos || target == .visionos
        let supportsFindNavigator = supportsTextEditor
        let supportsRename = target == .ios || target == .ipados || target == .macos

        let escapedNoteTitle = SlateCatalog.vmlEscape(draft.scriptNoteTitle)
        let escapedNotes = SlateCatalog.vmlEscape(draft.directorNotes)
        let escapedCode = SlateCatalog.vmlEscape(draft.sceneCode)
        let escapedSceneTitle = SlateCatalog.vmlEscape(draft.title)

        let renameControlVML: String
        if supportsRename {
            renameControlVML = """
            <HStack spacing="10" style='renameAction(action: "renameNotes")'>
                <Text id="script-notes-title" class="slate-heading">\(escapedNoteTitle)</Text>
                <Spacer />
                <RenameButton id="btn-notes-rename" />
            </HStack>
            """
        } else {
            renameControlVML = """
            <Text id="script-notes-title" class="slate-heading">\(escapedNoteTitle)</Text>
            """
        }

        let editorVML: String
        if supportsTextEditor {
            let showFindAttr = draft.showFindNavigator ? "true" : "false"
            let findModifier = supportsFindNavigator ? ".findNavigator(isPresented: attr(showFind))" : ""
            editorVML = """
            <TextEditor id="script-notes-editor" text="\(escapedNotes)" showFind="\(showFindAttr)" style="frame(minHeight: 220).padding(10).scrollContentBackground(.hidden).background(.quinary, in: .rect(cornerRadius: 12, style: .continuous))\(findModifier)" />
            """
        } else {
            editorVML = """
            <TextField id="script-notes-editor" text="\(escapedNotes)" prompt="Write director's blocking and continuity notes" axis="vertical">
                <Text>Script Notes</Text>
            </TextField>
            """
        }

        let findButtonVML: String
        if supportsFindNavigator {
            findButtonVML = """
            <Button id="btn-notes-find" class="slate-action">
                <Label systemImage="magnifyingglass">
                    <Text>Find in Notes</Text>
                </Label>
            </Button>
            """
        } else {
            findButtonVML = ""
        }

        let dirtyStatusVML: String
        if draft.isScriptNoteDirty {
            dirtyStatusVML = """
            <HStack spacing="8">
                <Image systemName="pencil.and.outline" style="foregroundStyle(.orange)" />
                <Text id="script-notes-status" class="slate-caption">Unsaved revisions — navigating away will ask before leaving this page.</Text>
            </HStack>
            """
        } else {
            dirtyStatusVML = """
            <HStack spacing="8">
                <Image systemName="checkmark.seal.fill" style="foregroundStyle(.green)" />
                <Text id="script-notes-status" class="slate-caption">Synced with Day 12 script supervisor log. Edit notes and press Back to trigger the leave-page guard.</Text>
            </HStack>
            """
        }

        let actionBarVML: String
        if isWatch {
            actionBarVML = """
            <VStack alignment="leading" spacing="8">
                <Button id="btn-notes-save" class="slate-action-primary">
                    <Label systemImage="checkmark.circle.fill">
                        <Text>Save Notes</Text>
                    </Label>
                </Button>
            </VStack>
            """
        } else {
            actionBarVML = """
            <HStack spacing="12">
                <Button id="btn-notes-save" class="slate-action-primary">
                    <Label systemImage="checkmark.circle.fill">
                        <Text>Save Notes</Text>
                    </Label>
                </Button>
                \(findButtonVML)
                <Spacer />
            </HStack>
            """
        }

        let bodySpacing = isTV ? "28" : (isWatch ? "10" : "18")
        let notesNavStyle = (target == .ios || target == .ipados || target == .visionos)
            ? #"navigationTitle("Script Notes").navigationBarTitleDisplayMode(.inline)"#
            : #"navigationTitle("Script Notes")"#

        let body = """
        <NavigationStack id="script-notes-nav">
            <ScrollView id="script-notes-scroll" class="slate-page" style='\(notesNavStyle)'>
                <VStack class="slate-canvas" alignment="leading" spacing="\(bodySpacing)">
                    <VStack alignment="leading" spacing="6">
                        <Text class="slate-title">Director's Script Notes</Text>
                        <Text class="slate-subhead">\(escapedCode) — \(escapedSceneTitle)</Text>
                    </VStack>

                    <VStack class="slate-surface" alignment="leading" spacing="14">
                        \(renameControlVML)
                        \(editorVML)
                        \(dirtyStatusVML)
                        \(actionBarVML)
                    </VStack>
                </VStack>
            </ScrollView>
        </NavigationStack>
        <script>
        const editor = document.getElementById("script-notes-editor");
        const saveButton = document.getElementById("btn-notes-save");
        const guardLeave = (event) => event.preventDefault();
        if (editor) {
            editor.addEventListener("input", () => window.addEventListener("beforeunload", guardLeave));
        }
        if (saveButton) {
            saveButton.addEventListener("click", () => window.removeEventListener("beforeunload", guardLeave));
        }
        </script>
        """

        return SlateDocumentShell.document(
            title: "Script Notes",
            theme: state.theme,
            target: target,
            body: body
        )
    }

    // MARK: - On Set Status & Offline Recovery (/on-set, /on-set/call-sheet)

    static func onSetTabContent(
        profile: FyreClientProfile,
        state: SlateAppState,
        acceptHeader: String
    ) -> String {
        let target = profile.target
        let isTV = target == .tvos
        let isWatch = target == .watchos
        let compact = isWatch || profile.horizontalSizeClass == .compact
        let film = SlateCatalog.film(slug: state.activeFilmSlug)
        let draft = state.sceneDraft

        let escapedSceneCode = SlateCatalog.vmlEscape(draft.sceneCode)
        let escapedSceneTitle = SlateCatalog.vmlEscape(draft.title)
        let escapedFilmTitle = SlateCatalog.vmlEscape(film.title)
        let escapedLocation = SlateCatalog.vmlEscape(film.location)
        let escapedAccept = SlateCatalog.vmlEscape(acceptHeader)
        let takeFormatted = String(format: "%02d", state.cueTakeNumber)
        let nextTakeFormatted = String(format: "%02d", state.cueTakeNumber + 1)

        let window = shootCountdownWindow()
        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: compact,
            showSourceButton: !isWatch
        )

        let tallyMotion = (!profile.reducedMotion && !state.isOnSetOffline)
            ? ".phaseAnimator(.pulse)"
            : ""
        let clapStyleAttr = profile.reducedMotion
            ? ""
            : #" style="keyframeAnimator(.elasticPop, trigger: cueTick)""#
        let tallyColor = state.isOnSetOffline ? ".orange" : ".red"
        let tallyLabel = state.isOnSetOffline ? "OFFLINE · CACHE MODE" : "ROLLING · UNIT A"

        let gaugesVML = onSetTelemetryGaugesVML(isTV: isTV, isWatch: isWatch)
        let recoveryControlsVML = onSetRecoveryControlsVML(state: state, isTV: isTV, isWatch: isWatch)
        let acceptTelemetryVML = onSetAcceptTelemetryVML(
            profile: profile,
            escapedAccept: escapedAccept,
            isWatch: isWatch
        )

        let canvasSpacing = isTV ? "28" : (isWatch ? "12" : "18")
        let surfaceSpacing = isTV ? "20" : (isWatch ? "10" : "14")
        let focusMod = isTV ? #" style="focusSection()""# : ""

        let countdownSectionVML: String
        let slateClapSectionVML: String
        if isWatch {
            countdownSectionVML = """
            <VStack alignment="leading" spacing="4">
                <Text class="slate-heading">Golden Hour Wrap</Text>
                <Text id="onset-countdown" class="slate-timecode" timerInterval:start="\(window.startISO)" timerInterval:end="\(window.endISO)" countsDown="true" showsHours="true" />
            </VStack>
            """
            slateClapSectionVML = """
            <VStack alignment="leading" spacing="8">
                <Text class="slate-heading">Live Slate Clap</Text>
                <Text id="onset-take-readout" class="slate-timecode" cueTick="\(state.cueTriggerCount)"\(clapStyleAttr)>\(escapedSceneCode) · Take \(takeFormatted)</Text>
                <Button id="btn-cue-clap" class="slate-action-primary" cueTick="\(state.cueTriggerCount)" style="sensoryFeedback(.impact, trigger: cueTick)">
                    <Label systemImage="movieclapper.fill">
                        <Text>Clap Take \(nextTakeFormatted)</Text>
                    </Label>
                </Button>
            </VStack>
            """
        } else {
            countdownSectionVML = """
            <HStack alignment="firstTextBaseline">
                <VStack alignment="leading" spacing="2">
                    <Text class="slate-heading">Golden Hour Wrap Window</Text>
                    <Text class="slate-caption">Remaining exterior light before pier reset</Text>
                </VStack>
                <Spacer />
                <Text id="onset-countdown" class="slate-timecode" timerInterval:start="\(window.startISO)" timerInterval:end="\(window.endISO)" countsDown="true" showsHours="true" />
            </HStack>
            """
            slateClapSectionVML = """
            <HStack alignment="center" spacing="12">
                <VStack alignment="leading" spacing="2">
                    <Text class="slate-heading">Live Slate Clap</Text>
                    <Text id="onset-take-readout" class="slate-timecode" cueTick="\(state.cueTriggerCount)"\(clapStyleAttr)>\(escapedSceneCode) · Take \(takeFormatted)</Text>
                </VStack>
                <Spacer />
                <Button id="btn-cue-clap" class="slate-action-primary" cueTick="\(state.cueTriggerCount)" style="sensoryFeedback(.impact, trigger: cueTick)">
                    <Label systemImage="movieclapper.fill">
                        <Text>Clap Take \(nextTakeFormatted)</Text>
                    </Label>
                </Button>
            </HStack>
            """
        }

        return """
        <ScrollView id="onset-scroll" class="slate-page" style='navigationTitle("On Set")'>
            <VStack class="slate-canvas" alignment="leading" spacing="\(canvasSpacing)">
                \(themeBar)

                <VStack alignment="leading" spacing="6">
                    <HStack alignment="center" spacing="10">
                        <Circle style="fill(\(tallyColor)).frame(width: 9, height: 9)\(tallyMotion)" />
                        <Text id="onset-tally-badge" class="slate-badge-live">\(tallyLabel)</Text>
                        <Spacer />
                        <Text class="slate-caption">\(escapedLocation)</Text>
                    </HStack>
                    <Text class="slate-title">Unit A · \(escapedSceneCode)</Text>
                    <Text class="slate-subhead">\(escapedFilmTitle) — \(escapedSceneTitle)</Text>
                </VStack>

                <VStack class="slate-surface" alignment="leading" spacing="\(surfaceSpacing)"\(focusMod)>
                    \(countdownSectionVML)

                    <Divider class="slate-divider" />

                    \(gaugesVML)

                    <Divider class="slate-divider" />

                    \(slateClapSectionVML)
                </VStack>

                <VStack class="slate-surface" alignment="leading" spacing="\(surfaceSpacing)"\(focusMod)>
                    <VStack alignment="leading" spacing="4">
                        <Text class="slate-heading">Location Signal &amp; Offline Recovery</Text>
                        <Text id="onset-link-status" class="slate-caption">\(state.isOnSetOffline ? "Studio link interrupted. Cached call sheet stays open without dropping live take state." : "Connected to Northlight studio relay. Simulate coastal drop or sync failure to verify recovery.")</Text>
                    </VStack>
                    \(recoveryControlsVML)
                </VStack>

                \(acceptTelemetryVML)
            </VStack>
        </ScrollView>
        """
    }

    static func onSetPage(request: FyreRouteRequest, state: SlateAppState) -> String {
        let profile = request.accept.profile
        let body = """
        <NavigationStack id="onset-standalone-nav">
            \(onSetTabContent(
                profile: profile,
                state: state,
                acceptHeader: request.accept.rawHeader
            ))
        </NavigationStack>
        """
        return SlateDocumentShell.document(
            title: "On Set",
            theme: state.theme,
            target: profile.target,
            body: body
        )
    }

    static func cachedCallSheetPage(request: FyreRouteRequest, state: SlateAppState) -> String {
        let profile = request.accept.profile
        let target = profile.target
        let isWatch = target == .watchos
        let isTV = target == .tvos
        let film = SlateCatalog.film(slug: state.activeFilmSlug)
        let draft = state.sceneDraft

        let escapedFilmTitle = SlateCatalog.vmlEscape(film.title)
        let escapedDirector = SlateCatalog.vmlEscape(film.director)
        let escapedDP = SlateCatalog.vmlEscape(film.cinematographer)
        let escapedLocation = SlateCatalog.vmlEscape(film.location)
        let escapedCode = SlateCatalog.vmlEscape(draft.sceneCode)
        let escapedSceneTitle = SlateCatalog.vmlEscape(draft.title)
        let escapedCamera = SlateCatalog.vmlEscape(draft.cameraRig)
        let escapedLighting = SlateCatalog.vmlEscape(draft.lightingSetup)
        let ndFormatted = String(format: "%.1f", draft.ndStop)
        let takeFormatted = String(format: "%02d", state.cueTakeNumber)
        let escapedCallSheetPath = SlateCatalog.vmlEscape(SlateAssets.callSheetPath)

        let canvasSpacing = isTV ? "28" : (isWatch ? "10" : "18")
        let callSheetNavStyle = (target == .ios || target == .ipados || target == .visionos)
            ? #"navigationTitle("Day 12 Call Sheet").navigationBarTitleDisplayMode(.inline)"#
            : #"navigationTitle("Day 12 Call Sheet")"#

        let body = """
        <NavigationStack id="cached-callsheet-nav">
            <ScrollView id="cached-callsheet-scroll" class="slate-page" style='\(callSheetNavStyle)'>
                <VStack class="slate-canvas" alignment="leading" spacing="\(canvasSpacing)">
                    <VStack alignment="leading" spacing="6">
                        <HStack alignment="center" spacing="8">
                            <Image systemName="checkmark.icloud.fill" style="foregroundStyle(.green)" />
                            <Text id="cached-callsheet-badge" class="slate-badge">Offline Cached</Text>
                            <Spacer />
                            <Text class="slate-timecode">Day 12 of 34</Text>
                        </HStack>
                        <Text class="slate-title">\(escapedFilmTitle)</Text>
                        <Text class="slate-subhead">\(escapedLocation) · Crew Call 05:30 · First Shot 06:15</Text>
                    </VStack>

                    <VStack class="slate-surface" alignment="leading" spacing="12">
                        <Text class="slate-heading">Active Unit Strip</Text>
                        <HStack>
                            <Text class="slate-caption">Scene</Text>
                            <Spacer />
                            <Text class="slate-subhead">\(escapedCode) — \(escapedSceneTitle)</Text>
                        </HStack>
                        <Divider class="slate-divider" />
                        <HStack>
                            <Text class="slate-caption">Director / DP</Text>
                            <Spacer />
                            <Text class="slate-subhead">\(escapedDirector) · \(escapedDP)</Text>
                        </HStack>
                        <Divider class="slate-divider" />
                        <HStack>
                            <Text class="slate-caption">Camera &amp; Filtration</Text>
                            <Spacer />
                            <Text class="slate-timecode">\(escapedCamera) · ND \(ndFormatted)</Text>
                        </HStack>
                        <Divider class="slate-divider" />
                        <HStack>
                            <Text class="slate-caption">Lighting &amp; Take</Text>
                            <Spacer />
                            <Text class="slate-timecode">\(escapedLighting) · Take \(takeFormatted)</Text>
                        </HStack>
                    </VStack>

                    <VStack class="slate-surface" alignment="leading" spacing="10">
                        <Text class="slate-heading">Department Notes</Text>
                        <Text class="slate-subhead">Camera: Load Mag A04 (Kodak Vision3 500T) prior to 06:00 harbor fog check.</Text>
                        <Text class="slate-subhead">Grip &amp; Electric: Tie down 18K HMI ballast west of timber pilings before 06:42 high tide.</Text>
                        <Text class="slate-subhead">Sound: Plant two waterproof lavaliers at Pier Bollard 3 for Maren Solberg; wind gusts 18 kt SW.</Text>
                        <Divider class="slate-divider" />
                        <NavigationLink id="btn-cached-open-pdf" destination="\(escapedCallSheetPath)" style="navigationLinkIndicatorVisibility(.hidden)">
                            <Label systemImage="doc.richtext.fill">
                                <Text>Open Printable Call Sheet (PDF)</Text>
                            </Label>
                        </NavigationLink>
                    </VStack>
                </VStack>
            </ScrollView>
        </NavigationStack>
        """

        return SlateDocumentShell.document(
            title: "Day 12 Call Sheet",
            theme: state.theme,
            target: target,
            body: body
        )
    }

    // MARK: - Vision Pro 3D Stage Blocking (/stage, /vision/volume, /vision/immersive)

    static func stageBlockingTabContent(profile: FyreClientProfile, state: SlateAppState) -> String {
        let target = profile.target
        let isVision = target == .visionos
        let isWatch = target == .watchos
        let isTV = target == .tvos
        let stage = state.stage
        let mood = stageMood(index: stage.presetIndex)
        let spatialMode = profile.spatial?.rawValue ?? (isVision ? "window" : "flat")
        let dollyFormatted = String(format: "%.1f", stage.dollyDistanceMeters)
        let escapedRig = SlateCatalog.vmlEscape(stage.selectedRig)
        let escapedMood = SlateCatalog.vmlEscape(mood.name)
        let immersiveTitle = stage.isImmersiveOpen ? "Exit Stage Space" : "Enter Stage Space"

        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: isWatch || profile.horizontalSizeClass == .compact,
            showSourceButton: !isWatch
        )

        if isVision {
            let entitiesVML = stageWindowEntitiesVML(stage: stage, mood: mood)
            return """
            <VStack id="stage-vision-root" spacing="0" style="ornament(attachmentAnchor: .scene(.bottom), ornament: stageOrnament)">
                <HStack template="stageOrnament" spacing="12" style="padding(.horizontal, 18).padding(.vertical, 10).glassBackgroundEffect(in: .capsule)">
                    <Button id="btn-stage-rotate" class="slate-action-primary">
                        <Label systemImage="rotate.3d">
                            <Text>Orbit (\(stage.cameraAngleDegrees)°)</Text>
                        </Label>
                    </Button>
                    <Button id="btn-stage-preset" class="slate-action">
                        <Label systemImage="light.max">
                            <Text>\(escapedMood)</Text>
                        </Label>
                    </Button>
                    <Button id="btn-stage-open-volume" class="slate-action">
                        <Label systemImage="cube.fill">
                            <Text>3D Volume</Text>
                        </Label>
                    </Button>
                    <Button id="btn-stage-toggle-immersive" class="slate-action">
                        <Label systemImage="visionpro.fill">
                            <Text>\(immersiveTitle)</Text>
                        </Label>
                    </Button>
                </HStack>

                <ScrollView id="stage-scroll" class="slate-page" style='navigationTitle("Stage Blocking")'>
                    <VStack class="slate-canvas" alignment="leading" spacing="18">
                        \(themeBar)

                        <HStack alignment="firstTextBaseline" spacing="12">
                            <VStack alignment="leading" spacing="4">
                                <Text class="slate-title">SC 14A — Storm Pier Blocking</Text>
                                <Text id="stage-rig-readout" class="slate-subhead">\(escapedRig) · Dolly \(dollyFormatted)m · Orbit \(stage.cameraAngleDegrees)°</Text>
                            </VStack>
                            <Spacer />
                            <Text class="slate-badge">spatial=\(SlateCatalog.vmlEscape(spatialMode))</Text>
                        </HStack>

                        <VStack alignment="leading" spacing="12" style="padding(18).glassBackgroundEffect(in: .rect(cornerRadius: 24))">
                            <HStack>
                                <Label systemImage="view.3d">
                                    <Text class="slate-heading">\(escapedMood)</Text>
                                </Label>
                                <Spacer />
                                <Text class="slate-caption">Tap any 3D rig or talent mark to inspect</Text>
                            </HStack>

                            <RealityView id="stage-reality-view" style="frame(maxWidth: .infinity, minHeight: 260, maxHeight: 300)">
                                \(entitiesVML)
                            </RealityView>
                        </VStack>

                        <VStack class="slate-surface" alignment="leading" spacing="10">
                            <Text class="slate-heading">Stage Legend</Text>
                            <HStack spacing="18">
                                <Label systemImage="video.fill">
                                    <Text class="slate-caption">Camera Dolly A</Text>
                                </Label>
                                <Label systemImage="light.beacon.max.fill">
                                    <Text class="slate-caption">Key Light Cone</Text>
                                </Label>
                                <Label systemImage="figure.stand">
                                    <Text class="slate-caption">Mark A (Maren) · Mark B (Harbor Master)</Text>
                                </Label>
                            </HStack>
                        </VStack>
                    </VStack>
                </ScrollView>
            </VStack>
            """
        }

        let sceneBodyVML: String
        if isWatch {
            sceneBodyVML = """
            <VStack class="slate-surface" alignment="leading" spacing="8">
                <Text class="slate-heading">\(escapedMood)</Text>
                <Text class="slate-timecode">Orbit \(stage.cameraAngleDegrees)° · Dolly \(dollyFormatted)m</Text>
                <Text class="slate-caption">3D RealityView blocking opens on Vision Pro, Mac, iPad, and iPhone.</Text>
            </VStack>
            """
        } else {
            let entitiesVML = stageWindowEntitiesVML(stage: stage, mood: mood)
            sceneBodyVML = """
            <VStack class="slate-surface" alignment="leading" spacing="14">
                <HStack>
                    <Label systemImage="view.3d">
                        <Text class="slate-heading">\(escapedMood)</Text>
                    </Label>
                    <Spacer />
                    <Text class="slate-timecode">\(stage.cameraAngleDegrees)° · \(dollyFormatted)m</Text>
                </HStack>
                <RealityView id="stage-reality-view" style="frame(maxWidth: .infinity, minHeight: 240, maxHeight: 280)">
                    \(entitiesVML)
                </RealityView>
            </VStack>
            """
        }

        let canvasSpacing = isTV ? "28" : (isWatch ? "12" : "18")

        return """
        <ScrollView id="stage-scroll" class="slate-page" style='navigationTitle("Stage Blocking")'>
            <VStack class="slate-canvas" alignment="leading" spacing="\(canvasSpacing)">
                \(themeBar)

                <VStack alignment="leading" spacing="4">
                    <Text class="slate-title">SC 14A — Storm Pier Blocking</Text>
                    <Text id="stage-rig-readout" class="slate-subhead">\(escapedRig) · Dolly \(dollyFormatted)m · Orbit \(stage.cameraAngleDegrees)°</Text>
                </VStack>

                \(sceneBodyVML)

                <HStack spacing="12">
                    <Button id="btn-stage-rotate" class="slate-action-primary">
                        <Label systemImage="rotate.3d">
                            <Text>Orbit (\(stage.cameraAngleDegrees)°)</Text>
                        </Label>
                    </Button>
                    <Button id="btn-stage-preset" class="slate-action">
                        <Label systemImage="light.max">
                            <Text>\(escapedMood)</Text>
                        </Label>
                    </Button>
                </HStack>
            </VStack>
        </ScrollView>
        """
    }

    static func stageBlockingPage(request: FyreRouteRequest, state: SlateAppState) -> String {
        let profile = request.accept.profile
        let body = """
        <NavigationStack id="stage-standalone-nav">
            \(stageBlockingTabContent(profile: profile, state: state))
        </NavigationStack>
        """
        return SlateDocumentShell.document(
            title: "Stage Blocking",
            theme: state.theme,
            target: profile.target,
            body: body
        )
    }

    static func visionVolumePage(request: FyreRouteRequest, state: SlateStageState) -> String {
        let profile = request.accept.profile
        let isVision = profile.target == .visionos
        let isWatch = profile.target == .watchos
        let mood = stageMood(index: state.presetIndex)
        let spatial = SlateCatalog.vmlEscape(profile.spatial?.rawValue ?? "volume")
        let escapedMood = SlateCatalog.vmlEscape(mood.name)
        let immersiveTitle = state.isImmersiveOpen ? "Exit Stage Space" : "Enter Stage Space"

        if isWatch {
            let fallback = """
            <VStack class="slate-canvas" alignment="leading" spacing="10">
                <Text class="slate-title">SC 14A — Volumetric Stage</Text>
                <Text class="slate-subhead">\(escapedMood) · Orbit \(state.cameraAngleDegrees)°</Text>
            </VStack>
            """
            return SlateDocumentShell.document(
                title: "SC 14A — Volumetric Stage",
                theme: .cinema,
                target: profile.target,
                body: fallback
            )
        }

        let entitiesVML = stageWindowEntitiesVML(stage: state, mood: mood, scaleMultiplier: 1.15)
        let body: String
        if isVision {
            body = """
            <VStack id="stage-volume-root" spacing="0" style="ornament(attachmentAnchor: .scene(.bottom), ornament: stageOrnament)">
                <HStack template="stageOrnament" spacing="12" style="padding(.horizontal, 18).padding(.vertical, 10).glassBackgroundEffect(in: .capsule)">
                    <Text class="slate-badge">spatial=\(spatial)</Text>
                    <Button id="btn-stage-rotate" class="slate-action-primary">
                        <Label systemImage="rotate.3d">
                            <Text>Orbit (\(state.cameraAngleDegrees)°)</Text>
                        </Label>
                    </Button>
                    <Button id="btn-stage-preset" class="slate-action">
                        <Label systemImage="light.max">
                            <Text>\(escapedMood)</Text>
                        </Label>
                    </Button>
                    <Button id="btn-stage-toggle-immersive" class="slate-action">
                        <Label systemImage="visionpro.fill">
                            <Text>\(immersiveTitle)</Text>
                        </Label>
                    </Button>
                </HStack>

                <RealityView id="stage-volume-reality" style="frame(maxWidth: .infinity, maxHeight: .infinity)">
                    \(entitiesVML)
                </RealityView>
            </VStack>
            """
        } else {
            body = """
            <VStack id="stage-volume-root" class="slate-canvas" spacing="16">
                <RealityView id="stage-volume-reality" style="frame(maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)">
                    \(entitiesVML)
                </RealityView>
                <HStack spacing="12">
                    <Button id="btn-stage-rotate" class="slate-action-primary">
                        <Label systemImage="rotate.3d">
                            <Text>Orbit (\(state.cameraAngleDegrees)°)</Text>
                        </Label>
                    </Button>
                    <Button id="btn-stage-preset" class="slate-action">
                        <Label systemImage="light.max">
                            <Text>\(escapedMood)</Text>
                        </Label>
                    </Button>
                </HStack>
            </VStack>
            """
        }

        return SlateDocumentShell.document(
            title: "SC 14A — Volumetric Stage",
            theme: .cinema,
            target: profile.target,
            body: body
        )
    }

    static func visionImmersivePage(request: FyreRouteRequest, state: SlateStageState) -> String {
        let profile = request.accept.profile
        let mood = stageMood(index: state.presetIndex)

        if profile.target == .watchos {
            let fallback = """
            <VStack class="slate-canvas" alignment="leading" spacing="10">
                <Text class="slate-title">SC 14A — Immersive Soundstage</Text>
                <Text class="slate-subhead">\(SlateCatalog.vmlEscape(mood.name)) · Orbit \(state.cameraAngleDegrees)°</Text>
            </VStack>
            """
            return SlateDocumentShell.document(
                title: "SC 14A — Immersive Soundstage",
                theme: .cinema,
                target: profile.target,
                body: fallback
            )
        }

        let entitiesVML = stageImmersiveEntitiesVML(stage: state, mood: mood)
        let body = """
        <RealityView id="stage-immersive-reality">
            \(entitiesVML)
        </RealityView>
        """

        return SlateDocumentShell.document(
            title: "SC 14A — Immersive Soundstage",
            theme: .cinema,
            target: profile.target,
            body: body
        )
    }

    // MARK: - Apple Watch Companion (watchOS Home)

    static func watchHomeContent(profile: FyreClientProfile, state: SlateAppState) -> String {
        let draft = state.sceneDraft
        let escapedCode = SlateCatalog.vmlEscape(draft.sceneCode)
        let takeFormatted = String(format: "%02d", state.cueTakeNumber)
        let nextTakeFormatted = String(format: "%02d", state.cueTakeNumber + 1)
        let focusFormatted = String(format: "%.1f", state.watchFocusMeters)

        let crownStyle: String
        if profile.target == .watchos {
            crownStyle = "padding(.vertical, 4).focusable(true).digitalCrownRotation(attr(focusMeters), from: 0.4, through: 12.0, by: 0.1, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)"
        } else {
            crownStyle = "padding(.vertical, 4)"
        }

        let systemClass = state.theme == .system ? "slate-theme-pill active" : "slate-theme-pill"
        let editorialClass = state.theme == .editorial ? "slate-theme-pill active" : "slate-theme-pill"
        let cinemaClass = state.theme == .cinema ? "slate-theme-pill active" : "slate-theme-pill"

        return """
        <List id="watch-home-list" style='navigationTitle("Slate")'>
            <Section>
                <VStack alignment="leading" spacing="6" style="padding(.vertical, 4)">
                    <HStack>
                        <Text class="slate-heading">\(escapedCode)</Text>
                        <Spacer />
                        <Text id="watch-take-readout" class="slate-timecode">Take \(takeFormatted)</Text>
                    </HStack>
                    <Button id="btn-cue-clap" class="slate-action-primary" cueTick="\(state.cueTriggerCount)" style="sensoryFeedback(.impact, trigger: cueTick)">
                        <Label systemImage="movieclapper.fill">
                            <Text>Clap Take \(nextTakeFormatted)</Text>
                        </Label>
                    </Button>
                </VStack>
            </Section>

            <Section>
                <VStack id="watch-focus-dial" focusMeters="\(focusFormatted)" alignment="leading" spacing="4" style="\(crownStyle)">
                    <HStack>
                        <Label systemImage="camera.aperture">
                            <Text class="slate-caption">Focus Pull</Text>
                        </Label>
                        <Spacer />
                        <Text id="watch-focus-readout" class="slate-timecode">\(focusFormatted)m</Text>
                    </HStack>
                    <Text class="slate-caption">Rotate Digital Crown to pull mark</Text>
                </VStack>
            </Section>

            <Section>
                <HStack spacing="14" style="padding(.vertical, 4).frame(maxWidth: .infinity)">
                    <Spacer />
                    <Gauge id="watch-reel-gauge" value="62" min="0" max="100" style="gaugeStyle(.accessoryCircular).tint(.orange)">
                        <Text template="label">Reel</Text>
                        <Text template="currentValueLabel">62%</Text>
                    </Gauge>
                    <Gauge id="watch-battery-gauge" value="84" min="0" max="100" style="gaugeStyle(.accessoryCircular).tint(.green)">
                        <Text template="label">Batt</Text>
                        <Text template="currentValueLabel">84%</Text>
                    </Gauge>
                    <Spacer />
                </HStack>
            </Section>

            <Section>
                <Text template="header">Theme</Text>
                <Button id="btn-theme-system" class="\(systemClass)">
                    <Text>System</Text>
                </Button>
                <Button id="btn-theme-editorial" class="\(editorialClass)">
                    <Text>Editorial</Text>
                </Button>
                <Button id="btn-theme-cinema" class="\(cinemaClass)">
                    <Text>Cinema</Text>
                </Button>
            </Section>

            <Section>
                <Text template="header">Production</Text>
                <NavigationLink id="watch-nav-composer" destination="/composer">
                    <Label systemImage="slider.horizontal.3">
                        <Text>Quick Scene Breakdown</Text>
                    </Label>
                </NavigationLink>
                <NavigationLink id="watch-nav-onset" destination="/on-set">
                    <Label systemImage="antenna.radiowaves.left.and.right">
                        <Text>On-Set Status</Text>
                    </Label>
                </NavigationLink>
            </Section>
        </List>
        """
    }

    // MARK: - Scene Composer Helpers

    private static func composerFeedbackVML(draft: SlateSceneDraft, sceneCode: String) -> String {
        if let error = draft.validationMessage, !error.isEmpty {
            return """
            <HStack spacing="8">
                <Image systemName="exclamationmark.triangle.fill" style="foregroundStyle(.red)" />
                <Text id="scene-validation-message" class="slate-alert-error">\(SlateCatalog.vmlEscape(error))</Text>
            </HStack>
            """
        }
        if let confirmation = draft.confirmationMessage, !confirmation.isEmpty {
            return """
            <HStack spacing="8">
                <Image systemName="checkmark.circle.fill" style="foregroundStyle(.green)" />
                <Text id="scene-confirmation-message" class="slate-alert-success">\(SlateCatalog.vmlEscape(confirmation))</Text>
            </HStack>
            """
        }
        return """
        <Text id="scene-status-caption" class="slate-caption">Posts \(sceneCode) directly to Northlight Pictures production desk via WebForm.</Text>
        """
    }

    private static func composerOpticsControlsVML(
        draft: SlateSceneDraft,
        ndFormatted: String,
        escapedCamera: String,
        escapedLighting: String,
        isTV: Bool,
        isWatch: Bool
    ) -> String {
        let sliderAndStepperVML: String
        if isTV {
            sliderAndStepperVML = """
            <HStack>
                <Text class="slate-caption">ND Filter Stop</Text>
                <Spacer />
                <Text class="slate-timecode">ND \(ndFormatted)</Text>
            </HStack>
            <HStack>
                <Text class="slate-caption">Takes Logged</Text>
                <Spacer />
                <Text class="slate-timecode">\(draft.takeCount)</Text>
            </HStack>
            """
        } else if isWatch {
            sliderAndStepperVML = """
            <VStack alignment="leading" spacing="4">
                <HStack>
                    <Text class="slate-caption">ND Stop</Text>
                    <Spacer />
                    <Text class="slate-timecode">\(ndFormatted)</Text>
                </HStack>
                <Slider id="scene-nd" name="ndStop" value="\(ndFormatted)" min="0" max="6" step="0.3">
                    <Text template="label">ND Filter Stop</Text>
                </Slider>
            </VStack>
            <Stepper id="scene-takes" name="takes" value="\(draft.takeCount)" min="1" max="24" step="1">
                <Text id="scene-takes-label">Takes: \(draft.takeCount)</Text>
            </Stepper>
            """
        } else {
            sliderAndStepperVML = """
            <Slider id="scene-nd" name="ndStop" value="\(ndFormatted)" min="0" max="6" step="0.3">
                <Text template="label">ND Filter Stop (\(ndFormatted))</Text>
                <Text template="minimumValueLabel">0</Text>
                <Text template="maximumValueLabel">6</Text>
            </Slider>
            <Stepper id="scene-takes" name="takes" value="\(draft.takeCount)" min="1" max="24" step="1">
                <Text id="scene-takes-label">Takes Logged: \(draft.takeCount)</Text>
            </Stepper>
            """
        }

        let segmentedStyle = isWatch ? "" : #" style="pickerStyle(.segmented)""#

        return """
        \(sliderAndStepperVML)
        <Picker id="scene-camera" name="camera" selection="\(escapedCamera)">
            <Text template="label">Camera Rig</Text>
            <Group template="content">
                <Text tag="Arricam LT 35mm">Arricam LT 35mm</Text>
                <Text tag="ARRI Alexa 65">ARRI Alexa 65</Text>
                <Text tag="Panavision Panaflex Millennium XL2">Panavision Millennium XL2</Text>
            </Group>
        </Picker>
        <Picker id="scene-lighting" name="lighting" selection="\(escapedLighting)"\(segmentedStyle)>
            <Text template="label">Lighting Setup</Text>
            <Group template="content">
                <Text tag="Natural">Natural</Text>
                <Text tag="Tungsten">Tungsten</Text>
                <Text tag="HMI Night">HMI Night</Text>
            </Group>
        </Picker>
        """
    }

    private static func composerSchedulePickersVML(
        draft: SlateSceneDraft,
        escapedCallTime: String,
        escapedPickups: String,
        safeTintHex: String,
        isIOSFamily: Bool,
        supportsRichPickers: Bool
    ) -> String {
        guard supportsRichPickers else { return "" }

        let multiDateVML: String
        if isIOSFamily {
            multiDateVML = """
                <MultiDatePicker id="scene-pickups" name="pickups" selection="\(escapedPickups)">
                    <Text>Pickup Dates</Text>
                </MultiDatePicker>
            """
        } else {
            multiDateVML = ""
        }

        return """
        <Section>
            <Text template="header">Schedule, Color &amp; Stills</Text>
            <DatePicker id="scene-calltime" name="callTime" selection="\(escapedCallTime)">
                <Text>Call Time</Text>
            </DatePicker>
            \(multiDateVML)
            <ColorPicker id="scene-tint" name="gradeTint" selection="\(safeTintHex)" supportsOpacity="false">
                <Text>LUT Grade Tint</Text>
            </ColorPicker>
            <PhotosPicker id="scene-scout" name="scoutStills" selection="[]" matching="images">
                <Label systemImage="photo.on.rectangle.angled">
                    <Text>Attach Location Still (\(draft.scoutPhotoCount) attached)</Text>
                </Label>
            </PhotosPicker>
        </Section>
        """
    }

    private static func composerSubmitControlsVML(
        isTV: Bool,
        isWatch: Bool,
        supportsShortcut: Bool
    ) -> String {
        let shortcutAttr = supportsShortcut ? #" style="keyboardShortcut(.defaultAction)""# : ""
        if isTV {
            return """
            <HStack spacing="24">
                <Button id="btn-scene-save" type="submit" class="slate-action-primary">
                    <Label systemImage="checkmark.circle.fill">
                        <Text>Save Breakdown</Text>
                    </Label>
                </Button>
                <Button id="btn-scene-reset" type="reset" class="slate-action">
                    <Label systemImage="arrow.counterclockwise">
                        <Text>Reset</Text>
                    </Label>
                </Button>
                <Spacer />
            </HStack>
            """
        }

        if isWatch {
            return """
            <VStack alignment="leading" spacing="8">
                <Button id="btn-scene-save" type="submit" class="slate-action-primary">
                    <Label systemImage="checkmark.circle.fill">
                        <Text>Save Breakdown</Text>
                    </Label>
                </Button>
                <Button id="btn-scene-reset" type="reset" class="slate-action">
                    <Label systemImage="arrow.counterclockwise">
                        <Text>Reset</Text>
                    </Label>
                </Button>
            </VStack>
            """
        }

        return """
        <Button id="btn-scene-save" type="submit" class="slate-action-primary"\(shortcutAttr)>
            <Label systemImage="checkmark.circle.fill">
                <Text>Save Breakdown</Text>
            </Label>
        </Button>
        <Button id="btn-scene-reset" type="reset" class="slate-action">
            <Label systemImage="arrow.counterclockwise">
                <Text>Reset</Text>
            </Label>
        </Button>
        """
    }

    private static func composerDocumentsVML(
        filmTitle: String,
        filmSlug: String,
        callSheetPath: String,
        draft: SlateSceneDraft,
        isTV: Bool,
        isWatch: Bool
    ) -> String {
        let shareLinkVML: String
        if isTV {
            shareLinkVML = ""
        } else {
            shareLinkVML = """
            <ShareLink id="btn-share-film" item="https://slate.fyre.local/films/\(filmSlug)" subject="\(filmTitle) — Day 12 Breakdown">
                <Label systemImage="square.and.arrow.up">
                    <Text>Share \(filmTitle)</Text>
                </Label>
            </ShareLink>
            """
        }

        let notesSubtitle = draft.isScriptNoteDirty ? "Unsaved changes" : "Before-leave draft guard"
        let callSheetLabel: String
        if isWatch {
            callSheetLabel = """
            <Label systemImage="doc.richtext.fill">
                <Text>Day 12 Call Sheet (PDF)</Text>
            </Label>
            """
        } else {
            callSheetLabel = """
            <HStack spacing="12">
                <Image systemName="doc.richtext.fill" style="foregroundStyle(.tint)" />
                <VStack alignment="leading" spacing="2">
                    <Text>Day 12 Call Sheet (PDF)</Text>
                    <Text class="slate-caption">Quick Look preview · \(filmTitle)</Text>
                </VStack>
            </HStack>
            """
        }

        let notesLabel: String
        if isWatch {
            notesLabel = """
            <Label systemImage="note.text">
                <Text>Director's Script Notes</Text>
            </Label>
            """
        } else {
            notesLabel = """
            <HStack spacing="12">
                <Image systemName="note.text" style="foregroundStyle(.tint)" />
                <VStack alignment="leading" spacing="2">
                    <Text>Director's Script Notes</Text>
                    <Text class="slate-caption">\(notesSubtitle)</Text>
                </VStack>
            </HStack>
            """
        }

        return """
        <NavigationLink id="btn-open-callsheet" destination="\(callSheetPath)" style="navigationLinkIndicatorVisibility(.hidden)">
            \(callSheetLabel)
        </NavigationLink>
        \(shareLinkVML)
        <NavigationLink id="btn-open-script-notes" destination="/composer/notes">
            \(notesLabel)
        </NavigationLink>
        """
    }

    // MARK: - On Set Helpers

    private static func shootCountdownWindow() -> (startISO: String, endISO: String) {
        let now = Date()
        let hourAnchor = floor(now.timeIntervalSinceReferenceDate / 3600) * 3600
        let start = Date(timeIntervalSinceReferenceDate: hourAnchor)
        let end = start.addingTimeInterval(5400)
        let style = Date.ISO8601FormatStyle()
        return (start.formatted(style), end.formatted(style))
    }

    private static func onSetTelemetryGaugesVML(isTV: Bool, isWatch: Bool) -> String {
        if isTV {
            return """
            <VStack alignment="leading" spacing="14">
                <VStack alignment="leading" spacing="6">
                    <HStack>
                        <Text class="slate-caption">Camera Battery</Text>
                        <Spacer />
                        <Text class="slate-timecode">84%</Text>
                    </HStack>
                    <ProgressView id="onset-battery-gauge" value="84" total="100" style="progressViewStyle(.linear).tint(.green)" />
                </VStack>
                <VStack alignment="leading" spacing="6">
                    <HStack>
                        <Text class="slate-caption">Mag A04 · Reel Storage</Text>
                        <Spacer />
                        <Text class="slate-timecode">62%</Text>
                    </HStack>
                    <ProgressView id="onset-reel-gauge" value="62" total="100" style="progressViewStyle(.linear).tint(.orange)" />
                </VStack>
            </VStack>
            """
        }

        if isWatch {
            return """
            <HStack spacing="14" style="frame(maxWidth: .infinity)">
                <Spacer />
                <Gauge id="onset-battery-gauge" value="84" min="0" max="100" style="gaugeStyle(.accessoryCircular).tint(.green)">
                    <Text template="label">Batt</Text>
                    <Text template="currentValueLabel">84%</Text>
                </Gauge>
                <Gauge id="onset-reel-gauge" value="62" min="0" max="100" style="gaugeStyle(.accessoryCircular).tint(.orange)">
                    <Text template="label">Reel</Text>
                    <Text template="currentValueLabel">62%</Text>
                </Gauge>
                <Spacer />
            </HStack>
            """
        }

        return """
        <VStack alignment="leading" spacing="12">
            <Gauge id="onset-battery-gauge" value="84" min="0" max="100" style="gaugeStyle(.accessoryLinearCapacity).tint(.green)">
                <Text template="label">Camera Battery</Text>
                <Text template="currentValueLabel">84%</Text>
                <Text template="minimumValueLabel">0</Text>
                <Text template="maximumValueLabel">100</Text>
            </Gauge>
            <Gauge id="onset-reel-gauge" value="62" min="0" max="100" style="gaugeStyle(.linearCapacity).tint(.orange)">
                <Text template="label">Mag A04 · 35mm Reel Storage</Text>
                <Text template="currentValueLabel">62%</Text>
                <Text template="minimumValueLabel">0</Text>
                <Text template="maximumValueLabel">100</Text>
            </Gauge>
        </VStack>
        """
    }

    private static func onSetRecoveryControlsVML(
        state: SlateAppState,
        isTV: Bool,
        isWatch: Bool
    ) -> String {
        let onlineClass = state.isOnSetOffline ? "slate-action-primary" : "slate-action"

        let signalButtonsVML: String
        if isWatch {
            signalButtonsVML = """
            <VStack alignment="leading" spacing="8">
                <Button id="btn-onset-offline" class="slate-action">
                    <Label systemImage="wifi.slash">
                        <Text>Simulate Signal Drop</Text>
                    </Label>
                </Button>
                <Button id="btn-onset-503" class="slate-action">
                    <Label systemImage="exclamationmark.octagon">
                        <Text>Sync Error (503)</Text>
                    </Label>
                </Button>
                <Button id="btn-onset-online" class="\(onlineClass)">
                    <Label systemImage="wifi">
                        <Text>Restore Studio Link</Text>
                    </Label>
                </Button>
            </VStack>
            """
        } else {
            let spacing = isTV ? "24" : "10"
            signalButtonsVML = """
            <HStack spacing="\(spacing)">
                <Button id="btn-onset-offline" class="slate-action">
                    <Label systemImage="wifi.slash">
                        <Text>Simulate Signal Drop</Text>
                    </Label>
                </Button>
                <Button id="btn-onset-503" class="slate-action">
                    <Label systemImage="exclamationmark.octagon">
                        <Text>Simulate Sync Error (503)</Text>
                    </Label>
                </Button>
                <Button id="btn-onset-online" class="\(onlineClass)">
                    <Label systemImage="wifi">
                        <Text>Restore Studio Link</Text>
                    </Label>
                </Button>
            </HStack>
            """
        }

        return """
        \(signalButtonsVML)
        <Divider class="slate-divider" />
        <VStack alignment="leading" spacing="10">
            <NavigationLink id="nav-onset-callsheet" destination="/on-set/call-sheet">
                <Label systemImage="checkmark.icloud.fill">
                    <Text>Open Cached Call Sheet</Text>
                </Label>
            </NavigationLink>
            <NavigationLink id="nav-onset-dailies" destination="/on-set/dailies-sync">
                <Label systemImage="arrow.triangle.2.circlepath">
                    <Text>Sync Dailies (Uncached)</Text>
                </Label>
            </NavigationLink>
        </VStack>
        """
    }

    private static func onSetAcceptTelemetryVML(
        profile: FyreClientProfile,
        escapedAccept: String,
        isWatch: Bool
    ) -> String {
        let targetVal = SlateCatalog.vmlEscape("\(profile.target.rawValue) \(profile.osVersion)")
        let schemeVal = SlateCatalog.vmlEscape(profile.colorScheme.rawValue)
        let hSizeVal = SlateCatalog.vmlEscape(profile.horizontalSizeClass.rawValue)
        let dynamicTypeVal = SlateCatalog.vmlEscape(profile.dynamicType)
        let reducedMotionVal = profile.reducedMotion ? "true" : "false"

        if isWatch {
            return """
            <VStack id="onset-accept-telemetry" class="slate-surface-subtle" alignment="leading" spacing="6">
                <Text class="slate-heading">Device Telemetry</Text>
                <Text class="slate-timecode">target=\(targetVal)</Text>
                <Text class="slate-timecode">color-scheme=\(schemeVal)</Text>
                <Text class="slate-timecode">h-size=\(hSizeVal)</Text>
                <Text class="slate-timecode">dynamic-type=\(dynamicTypeVal)</Text>
                <Text class="slate-timecode">reduced-motion=\(reducedMotionVal)</Text>
            </VStack>
            """
        }

        return """
        <VStack id="onset-accept-telemetry" class="slate-surface-subtle" alignment="leading" spacing="10">
            <Text class="slate-heading">RFC 9110 Accept Device Telemetry</Text>
            <Grid alignment="leading" horizontalSpacing="16" verticalSpacing="6">
                <GridRow>
                    <Text class="slate-caption">target</Text>
                    <Text id="onset-telemetry-target" class="slate-timecode">\(targetVal)</Text>
                </GridRow>
                <GridRow>
                    <Text class="slate-caption">color-scheme</Text>
                    <Text id="onset-telemetry-scheme" class="slate-timecode">\(schemeVal)</Text>
                </GridRow>
                <GridRow>
                    <Text class="slate-caption">h-size</Text>
                    <Text id="onset-telemetry-hsize" class="slate-timecode">\(hSizeVal)</Text>
                </GridRow>
                <GridRow>
                    <Text class="slate-caption">dynamic-type</Text>
                    <Text id="onset-telemetry-type" class="slate-timecode">\(dynamicTypeVal)</Text>
                </GridRow>
                <GridRow>
                    <Text class="slate-caption">reduced-motion</Text>
                    <Text id="onset-telemetry-motion" class="slate-timecode">\(reducedMotionVal)</Text>
                </GridRow>
            </Grid>
            <Divider class="slate-divider" />
            <Text id="onset-accept-raw" class="slate-caption">Accept: \(escapedAccept)</Text>
        </VStack>
        """
    }

    // MARK: - 3D Stage Blocking Geometry & Mood Helpers

    private struct StageMood: Sendable {
        let name: String
        let floor: String
        let cyclorama: String
        let camera: String
        let keyLight: String
        let markA: String
        let markB: String
    }

    private static func stageMood(index: Int) -> StageMood {
        switch abs(index) % 4 {
        case 1:
            return StageMood(
                name: "Sodium Night",
                floor: "#1F1A17",
                cyclorama: "#3B2818",
                camera: "#D6D3D1",
                keyLight: "#F59E0B",
                markA: "#F97316",
                markB: "#FDE68A"
            )
        case 2:
            return StageMood(
                name: "Dawn Conservatory",
                floor: "#26332D",
                cyclorama: "#3F5D52",
                camera: "#E2E8F0",
                keyLight: "#A7F3D0",
                markA: "#F472B6",
                markB: "#FEF3C7"
            )
        case 3:
            return StageMood(
                name: "Desert Dusk",
                floor: "#32211C",
                cyclorama: "#7C3A2D",
                camera: "#E7E5E4",
                keyLight: "#FB923C",
                markA: "#FACC15",
                markB: "#F8FAFC"
            )
        default:
            return StageMood(
                name: "Storm Blue Hour",
                floor: "#1E293B",
                cyclorama: "#2E4A62",
                camera: "#CBD5E1",
                keyLight: "#7DD3FC",
                markA: "#F59E0B",
                markB: "#E2E8F0"
            )
        }
    }

    private static func orbitPoint(
        x: Double,
        z: Double,
        degrees: Int
    ) -> (x: String, z: String) {
        let radians = Double(degrees) * .pi / 180.0
        let cosA = cos(radians)
        let sinA = sin(radians)
        let rx = x * cosA + z * sinA
        let rz = -x * sinA + z * cosA
        return (String(format: "%.3f", rx), String(format: "%.3f", rz))
    }

    private static func stageWindowEntitiesVML(
        stage: SlateStageState,
        mood: StageMood,
        scaleMultiplier: Double = 1.0
    ) -> String {
        let angle = stage.cameraAngleDegrees
        let s = scaleMultiplier
        let dollyOffset = min(max(stage.dollyDistanceMeters * 0.045, 0.06), 0.14) * s

        let wallPos = orbitPoint(x: 0.0, z: -0.14 * s, degrees: angle)
        let cameraPos = orbitPoint(x: -0.04 * s, z: dollyOffset, degrees: angle)
        let lightPos = orbitPoint(x: 0.12 * s, z: -0.02 * s, degrees: angle)
        let markAPos = orbitPoint(x: -0.03 * s, z: -0.04 * s, degrees: angle)
        let markBPos = orbitPoint(x: 0.09 * s, z: -0.06 * s, degrees: angle)

        let f: (Double) -> String = { String(format: "%.3f", $0 * s) }

        return """
        <Box id="stage-floor" width="\(f(0.42))" height="\(f(0.014))" depth="\(f(0.30))" cornerRadius="0.004" color="\(mood.floor)" metallic="false" roughness="0.72" x="0.0" y="\(f(-0.095))" z="0.0" rotationY="\(angle)" interactive="false" aria-label="Pier Deck Stage Floor" />
        <Box id="stage-cyclorama" width="\(f(0.42))" height="\(f(0.17))" depth="\(f(0.014))" cornerRadius="0.004" color="\(mood.cyclorama)" metallic="false" roughness="0.62" x="\(wallPos.x)" y="\(f(-0.01))" z="\(wallPos.z)" rotationY="\(angle)" interactive="false" aria-label="Horizon Cyclorama Wall" />
        <Box id="stage-rig-camera" width="\(f(0.068))" height="\(f(0.048))" depth="\(f(0.090))" cornerRadius="0.008" color="\(mood.camera)" metallic="true" roughness="0.22" x="\(cameraPos.x)" y="\(f(-0.045))" z="\(cameraPos.z)" rotationY="\(angle)" aria-label="Dolly Camera Rig" />
        <Cone id="stage-rig-light" height="\(f(0.085))" radius="\(f(0.036))" color="\(mood.keyLight)" metallic="false" roughness="0.18" x="\(lightPos.x)" y="\(f(0.065))" z="\(lightPos.z)" rotationX="160" rotationY="\(angle)" rotationZ="-24" aria-label="Key Light Cone" />
        <Cylinder id="stage-rig-mark-a" height="\(f(0.115))" radius="\(f(0.024))" color="\(mood.markA)" metallic="false" roughness="0.34" x="\(markAPos.x)" y="\(f(-0.032))" z="\(markAPos.z)" rotationY="\(angle)" aria-label="Talent Mark A Maren" />
        <Sphere id="stage-rig-mark-b" radius="\(f(0.032))" color="\(mood.markB)" metallic="true" roughness="0.26" x="\(markBPos.x)" y="\(f(-0.056))" z="\(markBPos.z)" rotationY="\(angle)" aria-label="Talent Mark B Harbor Master" />
        """
    }

    private static func stageImmersiveEntitiesVML(
        stage: SlateStageState,
        mood: StageMood
    ) -> String {
        let angle = stage.cameraAngleDegrees
        let centerZ = -2.2
        let dollyOffset = min(max(stage.dollyDistanceMeters * 0.28, 0.45), 1.0)

        let wallOffset = orbitPoint(x: 0.0, z: -0.95, degrees: angle)
        let camOffset = orbitPoint(x: -0.25, z: dollyOffset, degrees: angle)
        let lightOffset = orbitPoint(x: 0.78, z: -0.15, degrees: angle)
        let markAOffset = orbitPoint(x: -0.18, z: -0.25, degrees: angle)
        let markBOffset = orbitPoint(x: 0.56, z: -0.35, degrees: angle)

        let shiftZ: (String) -> String = { raw in
            let parsed = Double(raw) ?? 0.0
            return String(format: "%.3f", parsed + centerZ)
        }

        return """
        <Box id="stage-floor" width="2.8" height="0.06" depth="2.0" cornerRadius="0.015" color="\(mood.floor)" metallic="false" roughness="0.72" x="0.0" y="0.90" z="\(String(format: "%.3f", centerZ))" rotationY="\(angle)" interactive="false" aria-label="Pier Deck Stage Floor" />
        <Box id="stage-cyclorama" width="2.8" height="1.20" depth="0.06" cornerRadius="0.015" color="\(mood.cyclorama)" metallic="false" roughness="0.62" x="\(wallOffset.x)" y="1.52" z="\(shiftZ(wallOffset.z))" rotationY="\(angle)" interactive="false" aria-label="Horizon Cyclorama Wall" />
        <Box id="stage-rig-camera" width="0.34" height="0.26" depth="0.46" cornerRadius="0.03" color="\(mood.camera)" metallic="true" roughness="0.20" x="\(camOffset.x)" y="1.22" z="\(shiftZ(camOffset.z))" rotationY="\(angle)" aria-label="Dolly Camera Rig" />
        <Cone id="stage-rig-light" height="0.42" radius="0.18" color="\(mood.keyLight)" metallic="false" roughness="0.18" x="\(lightOffset.x)" y="2.05" z="\(shiftZ(lightOffset.z))" rotationX="158" rotationY="\(angle)" rotationZ="-22" aria-label="Key Light Cone" />
        <Cylinder id="stage-rig-mark-a" height="0.74" radius="0.12" color="\(mood.markA)" metallic="false" roughness="0.32" x="\(markAOffset.x)" y="1.30" z="\(shiftZ(markAOffset.z))" rotationY="\(angle)" aria-label="Talent Mark A Maren" />
        <Sphere id="stage-rig-mark-b" radius="0.16" color="\(mood.markB)" metallic="true" roughness="0.24" x="\(markBOffset.x)" y="1.12" z="\(shiftZ(markBOffset.z))" rotationY="\(angle)" aria-label="Talent Mark B Harbor Master" />
        """
    }
}
