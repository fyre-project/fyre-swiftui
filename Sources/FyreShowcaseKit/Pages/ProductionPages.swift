import Foundation
import FyreBridge
import FyreCraneMock

/// Production Desk and 10,000-Shot Archive VML pages for the Slate studio showcase.
enum ProductionPages {

    // MARK: - Public Entry Points

    static func productionTabContent(profile: FyreClientProfile, state: SlateAppState) -> String {
        switch profile.target {
        case .macos:
            return macOSProductionContent(state: state)
        case .ipados:
            return regularIOSProductionContent(state: state)
        case .ios:
            if profile.horizontalSizeClass == .regular {
                return regularIOSProductionContent(state: state)
            }
            return compactIOSProductionContent(state: state)
        case .tvos:
            return tvOSProductionContent(state: state)
        case .visionos:
            return visionOSProductionContent(state: state)
        case .watchos:
            return watchOSProductionContent(state: state)
        }
    }

    static func productionPage(request: FyreRouteRequest, state: SlateAppState) -> String {
        let profile = request.accept.profile
        let body = """
        <NavigationStack id="production-standalone-nav">
        \(productionTabContent(profile: profile, state: state))
        </NavigationStack>
        """
        return SlateDocumentShell.document(
            title: "Production Desk",
            theme: state.theme,
            target: profile.target,
            body: body
        )
    }

    static func archiveTabContent(profile: FyreClientProfile, state: SlateAppState) -> String {
        switch profile.target {
        case .watchos:
            return watchOSArchiveContent(state: state)
        case .tvos:
            return tvOSArchiveContent(state: state)
        case .macos:
            return desktopArchiveContent(state: state, listStyle: ".inset")
        case .ios, .ipados, .visionos:
            let isCompact = profile.target == .ios && profile.horizontalSizeClass == .compact
            return standardArchiveContent(state: state, compact: isCompact)
        }
    }

    static func archivePage(request: FyreRouteRequest, state: SlateAppState) -> String {
        let profile = request.accept.profile
        let body = """
        <NavigationStack id="archive-standalone-nav">
        \(archiveTabContent(profile: profile, state: state))
        </NavigationStack>
        """
        return SlateDocumentShell.document(
            title: "10,000-Shot Archive",
            theme: state.theme,
            target: profile.target,
            body: body
        )
    }

    // MARK: - macOS Production Desk (HSplitView + VSplitView + Table + Inspector + PasteButton)

    private static func macOSProductionContent(state: SlateAppState) -> String {
        let selectedRow = resolvedSelectedRow(in: state)
        let selectedID = selectedRow?.id ?? state.selectedScheduleID
        let activeFilm = SlateCatalog.film(slug: state.activeFilmSlug)
        let inspectorOpen = state.showShotInspector ? "true" : "false"
        let inspectorToggleLabel = state.showShotInspector ? "Hide Shot Inspector" : "Show Shot Inspector"
        let inspectorToggleClass = state.showShotInspector ? "slate-action-primary" : "slate-action"
        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: false,
            showSourceButton: true
        )

        return """
        <VStack id="production-inspector-host" class="slate-page" spacing="0" showInspector="\(inspectorOpen)" style='navigationTitle("Production Desk").inspector(isPresented: attr(showInspector), content: shotInspector)'>
        \(shotInspectorTemplateVML(row: selectedRow, state: state))
          <VStack alignment="leading" spacing="0" style="padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)">
        \(themeBar)
          </VStack>
          <Divider class="slate-divider" />
          <HSplitView id="prod-hsplit" style="frame(maxWidth: .infinity, maxHeight: .infinity)">
            <VStack id="prod-leading-pane" alignment="leading" spacing="12" style="padding(14).frame(minWidth: 268, idealWidth: 304, maxWidth: 360, maxHeight: .infinity, alignment: .topLeading)">
              <HStack alignment="center" spacing="8">
                <Text class="slate-heading">Storyboard Reel Queue</Text>
                <Spacer />
                <Text class="slate-timecode">\(state.storyboard.count) shots</Text>
              </HStack>
              <HStack spacing="8">
                <Button id="btn-storyboard-add" class="slate-action-primary" style='controlSize(.small).keyboardShortcut("n", modifiers: [.command, .shift])'>
                  <Label systemImage="plus">
                    <Text>Add Shot</Text>
                  </Label>
                </Button>
                <Button id="btn-storyboard-reset" class="slate-action" style="controlSize(.small)">
                  <Label systemImage="arrow.counterclockwise">
                    <Text>Reset Sequence</Text>
                  </Label>
                </Button>
              </HStack>
        \(storyboardListVML(shots: state.storyboard, listStyle: ".inset", allowDrag: true, fixedHeight: nil))
              <Divider class="slate-divider" />
              <VStack id="prod-script-sides" alignment="leading" spacing="8" class="slate-surface-subtle" style="dropDestination(action: scriptDrop)">
                <HStack alignment="center" spacing="8">
                  <Text class="slate-heading">Script Sides</Text>
                  <Spacer />
                  <PasteButton id="paste-script-btn" />
                </HStack>
                <Text id="pasted-script-preview" class="slate-caption" style="lineLimit(4)">\(escape(state.pastedScriptSnippet))</Text>
              </VStack>
              <Divider class="slate-divider" />
              <NavigationLink id="link-production-archive" destination="/archive">
                <Label systemImage="archivebox">
                  <Text>Browse 10,000-Shot Archive</Text>
                </Label>
              </NavigationLink>
              <HStack alignment="center" spacing="10">
                <HelpLink id="prod-help-link" destination="https://slate.fyre.local/help" />
                <SettingsLink id="prod-settings-link" />
                <Spacer />
              </HStack>
            </VStack>
            <VSplitView id="prod-vsplit" style="frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)">
              <ScrollView id="prod-summary-pane" style="frame(minHeight: 164, idealHeight: 214, maxWidth: .infinity)">
                <VStack alignment="leading" spacing="12" style="padding(16).frame(maxWidth: .infinity, alignment: .leading)">
                  <HStack alignment="center" spacing="12">
                    <VStack alignment="leading" spacing="4">
                      <Text class="slate-title">Production Desk</Text>
                      <Text class="slate-subhead">\(escape(activeFilm.title)) · \(SlateCatalog.schedule.count) Scheduled Setups</Text>
                    </VStack>
                    <Spacer />
                    <Button id="btn-toggle-inspector" class="\(inspectorToggleClass)" style='keyboardShortcut("i", modifiers: .command)'>
                      <Label systemImage="sidebar.right">
                        <Text>\(inspectorToggleLabel)</Text>
                      </Label>
                    </Button>
                  </HStack>
        \(activeSceneSummaryVML(row: selectedRow, state: state))
                </VStack>
              </ScrollView>
              <VStack id="prod-schedule-pane" alignment="leading" spacing="8" style="padding(14).frame(minHeight: 220, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)">
                <HStack alignment="center" spacing="8">
                  <Text class="slate-heading">Shooting Schedule</Text>
                  <Spacer />
                  <Text id="schedule-selection-readout" class="slate-timecode">Selected: \(escape(selectedID))</Text>
                </HStack>
        \(scheduleTableVML(selectedID: selectedID, frameStyle: "frame(maxWidth: .infinity, maxHeight: .infinity)"))
              </VStack>
            </VSplitView>
          </HSplitView>
        </VStack>
        """
    }

    // MARK: - iPadOS & Regular-Width iOS Production Desk (Table + Inspector + Adaptive Split)

    private static func regularIOSProductionContent(state: SlateAppState) -> String {
        let selectedRow = resolvedSelectedRow(in: state)
        let selectedID = selectedRow?.id ?? state.selectedScheduleID
        let activeFilm = SlateCatalog.film(slug: state.activeFilmSlug)
        let inspectorOpen = state.showShotInspector ? "true" : "false"
        let inspectorToggleLabel = state.showShotInspector ? "Hide Inspector" : "Shot Inspector"
        let inspectorToggleClass = state.showShotInspector ? "slate-action-primary" : "slate-action"
        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: false,
            showSourceButton: true
        )

        return """
        <VStack id="production-inspector-host" class="slate-page" spacing="0" showInspector="\(inspectorOpen)" style='navigationTitle("Production Desk").inspector(isPresented: attr(showInspector), content: shotInspector)'>
        \(shotInspectorTemplateVML(row: selectedRow, state: state))
          <VStack alignment="leading" spacing="12" style="padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)">
        \(themeBar)
            <HStack alignment="center" spacing="12">
              <VStack alignment="leading" spacing="4">
                <Text class="slate-title">Production Desk</Text>
                <Text class="slate-subhead">\(escape(activeFilm.title)) · \(SlateCatalog.schedule.count) Setups · \(state.storyboard.count) Storyboard Shots</Text>
              </VStack>
              <Spacer />
              <NavigationLink id="link-production-archive" destination="/archive" class="slate-action">
                <Label systemImage="archivebox">
                  <Text>10,000-Shot Archive</Text>
                </Label>
              </NavigationLink>
              <Button id="btn-toggle-inspector" class="\(inspectorToggleClass)" style='keyboardShortcut("i", modifiers: .command)'>
                <Label systemImage="sidebar.right">
                  <Text>\(inspectorToggleLabel)</Text>
                </Label>
              </Button>
            </HStack>
          </VStack>
          <Divider class="slate-divider" />
          <HStack alignment="top" spacing="0" style="frame(maxWidth: .infinity, maxHeight: .infinity)">
            <VStack alignment="leading" spacing="10" style="padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)">
              <HStack alignment="center" spacing="8">
                <Text class="slate-heading">Shooting Schedule</Text>
                <Spacer />
                <Text id="schedule-selection-readout" class="slate-timecode">Selected: \(escape(selectedID))</Text>
              </HStack>
        \(scheduleTableVML(selectedID: selectedID, frameStyle: "frame(maxWidth: .infinity, maxHeight: .infinity)"))
            </VStack>
            <Divider class="slate-divider" />
            <VStack alignment="leading" spacing="12" style="padding(14).frame(minWidth: 260, idealWidth: 276, maxWidth: 300, maxHeight: .infinity, alignment: .topLeading)">
              <HStack alignment="center" spacing="8">
                <Text class="slate-heading">Storyboard Reel Queue</Text>
                <Spacer />
                <EditButton id="btn-storyboard-edit" />
              </HStack>
              <HStack spacing="8">
                <Button id="btn-storyboard-add" class="slate-action-primary" style="controlSize(.small)">
                  <Label systemImage="plus">
                    <Text>Add Shot</Text>
                  </Label>
                </Button>
                <Button id="btn-storyboard-reset" class="slate-action" style="controlSize(.small)">
                  <Label systemImage="arrow.counterclockwise">
                    <Text>Reset Sequence</Text>
                  </Label>
                </Button>
              </HStack>
        \(storyboardListVML(shots: state.storyboard, listStyle: ".plain", allowDrag: true, fixedHeight: nil))
              <Divider class="slate-divider" />
              <VStack id="prod-script-sides" alignment="leading" spacing="8" class="slate-surface-subtle" style="dropDestination(action: scriptDrop)">
                <HStack alignment="center" spacing="8">
                  <Text class="slate-heading">Script Sides</Text>
                  <Spacer />
                  <PasteButton id="paste-script-btn" />
                </HStack>
                <Text id="pasted-script-preview" class="slate-caption" style="lineLimit(4)">\(escape(state.pastedScriptSnippet))</Text>
              </VStack>
            </VStack>
          </HStack>
        </VStack>
        """
    }

    // MARK: - Compact iOS (iPhone) Production Desk (Inset Grouped List + Inspector Sheet)

    private static func compactIOSProductionContent(state: SlateAppState) -> String {
        let selectedRow = resolvedSelectedRow(in: state)
        let selectedID = selectedRow?.id ?? state.selectedScheduleID
        let inspectorOpen = state.showShotInspector ? "true" : "false"
        let inspectorToggleLabel = state.showShotInspector ? "Hide Shot Inspector" : "Inspect Shot Details"
        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: true,
            showSourceButton: true
        )

        let scheduleRowsVML = SlateCatalog.schedule.map { row in
            let isSelected = row.id == selectedID
            let iconName = isSelected ? "checkmark.circle.fill" : "chevron.right"
            let iconStyle = isSelected ? "foregroundStyle(.tint)" : "foregroundStyle(.secondary)"
            return """
                  <Button id="btn-schedule-\(escape(row.id))" style="buttonStyle(.plain)">
                    <HStack alignment="center" spacing="10" style="padding(.vertical, 4)">
                      <VStack alignment="leading" spacing="3">
                        <HStack alignment="center" spacing="8">
                          <Text class="slate-timecode">\(escape(row.id))</Text>
                          <Text class="\(statusBadgeClass(for: row.status))">\(escape(row.status))</Text>
                        </HStack>
                        <Text style="font(.body).lineLimit(1)">\(escape(row.scene))</Text>
                        <Text class="slate-caption" style="lineLimit(1)">\(escape(row.location)) · \(escape(row.duration))</Text>
                      </VStack>
                      <Spacer />
                      <Image systemName="\(iconName)" style="\(iconStyle)" />
                    </HStack>
                  </Button>
            """
        }.joined(separator: "\n")

        let storyboardSectionAttrs = state.storyboard.isEmpty
            ? #"id="storyboard-list""#
            : #"id="storyboard-list" style="onDelete(perform: delete).onMove(perform: move)""#

        let storyboardContentVML: String
        if state.storyboard.isEmpty {
            storyboardContentVML = """
                  <Text class="slate-caption">No shots queued in this reel. Add a shot or reset the sequence.</Text>
            """
        } else {
            storyboardContentVML = storyboardRowElementsVML(shots: state.storyboard, allowDrag: true)
        }

        let activeSummaryText: String
        if let selectedRow {
            activeSummaryText = "\(escape(selectedRow.id)) · \(escape(selectedRow.scene)) · \(escape(selectedRow.lens))"
        } else {
            activeSummaryText = "Select any schedule setup to inspect lens, cast, lighting, and notes."
        }

        return """
        <VStack id="production-inspector-host" class="slate-page" spacing="0" showInspector="\(inspectorOpen)" style='navigationTitle("Production Desk").inspector(isPresented: attr(showInspector), content: shotInspector)'>
        \(shotInspectorTemplateVML(row: selectedRow, state: state))
          <VStack alignment="leading" spacing="0" style="padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)">
        \(themeBar)
          </VStack>
          <List id="production-compact-list" style="listStyle(.insetGrouped)">
            <Section id="prod-overview-section">
              <VStack alignment="leading" spacing="8" style="padding(.vertical, 4)">
                <Text class="slate-subhead">\(activeSummaryText)</Text>
                <Button id="btn-toggle-inspector" class="slate-action-primary">
                  <Label systemImage="sidebar.right">
                    <Text>\(inspectorToggleLabel)</Text>
                  </Label>
                </Button>
              </VStack>
              <NavigationLink id="link-production-archive" destination="/archive">
                <Label systemImage="archivebox">
                  <Text>Browse 10,000-Shot Archive</Text>
                </Label>
              </NavigationLink>
            </Section>

            <Section id="schedule-table">
              <Text template="header" class="slate-heading">Shooting Schedule (\(SlateCatalog.schedule.count))</Text>
        \(scheduleRowsVML)
            </Section>

            <Section \(storyboardSectionAttrs)>
              <HStack template="header" alignment="center" spacing="8">
                <Text class="slate-heading">Storyboard Queue (\(state.storyboard.count))</Text>
                <Spacer />
                <EditButton id="btn-storyboard-edit" />
              </HStack>
        \(storyboardContentVML)
              <HStack template="footer" spacing="10" style="padding(.top, 6)">
                <Button id="btn-storyboard-add" class="slate-action-primary" style="controlSize(.small)">
                  <Label systemImage="plus">
                    <Text>Add Shot</Text>
                  </Label>
                </Button>
                <Button id="btn-storyboard-reset" class="slate-action" style="controlSize(.small)">
                  <Label systemImage="arrow.counterclockwise">
                    <Text>Reset Sequence</Text>
                  </Label>
                </Button>
              </HStack>
            </Section>

            <Section id="prod-script-sides-section">
              <Text template="header" class="slate-heading">Script Sides</Text>
              <HStack alignment="center" spacing="10">
                <PasteButton id="paste-script-btn" />
                <Spacer />
                <Text class="slate-caption">Clipboard Importer</Text>
              </HStack>
              <Text id="pasted-script-preview" class="slate-caption" style="lineLimit(4)">\(escape(state.pastedScriptSnippet))</Text>
            </Section>
          </List>
        </VStack>
        """
    }

    // MARK: - tvOS Production Desk (10-Foot focusSection + .card Shelves, No Table/Paste/Inspector)

    private static func tvOSProductionContent(state: SlateAppState) -> String {
        let selectedRow = resolvedSelectedRow(in: state)
        let selectedID = selectedRow?.id ?? state.selectedScheduleID
        let activeFilm = SlateCatalog.film(slug: state.activeFilmSlug)
        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: false,
            showSourceButton: false
        )

        let scheduleCardsVML = SlateCatalog.schedule.map { row in
            let isSelected = row.id == selectedID
            let marker = isSelected ? "Active" : row.duration
            return """
                  <Button id="btn-schedule-\(escape(row.id))" style="buttonStyle(.card)">
                    <VStack alignment="leading" spacing="10" style="padding(26).frame(width: 350, height: 220, alignment: .topLeading)">
                      <HStack alignment="center" spacing="10">
                        <Text class="slate-timecode">\(escape(row.id))</Text>
                        <Spacer />
                        <Text class="\(statusBadgeClass(for: row.status))">\(escape(row.status))</Text>
                      </HStack>
                      <Text class="slate-heading" style="lineLimit(2)">\(escape(row.scene))</Text>
                      <Text class="slate-caption" style="lineLimit(1)">\(escape(row.location))</Text>
                      <Spacer />
                      <HStack alignment="center" spacing="8">
                        <Text class="slate-caption" style="lineLimit(1)">\(escape(row.lens))</Text>
                        <Spacer />
                        <Text class="slate-timecode">\(escape(marker))</Text>
                      </HStack>
                    </VStack>
                  </Button>
            """
        }.joined(separator: "\n")

        let storyboardCardsVML: String
        if state.storyboard.isEmpty {
            storyboardCardsVML = """
                  <Text class="slate-subhead">No shots queued in this reel. Select Reset Sequence above to restore defaults.</Text>
            """
        } else {
            storyboardCardsVML = state.storyboard.map { shot in
                """
                      <Button id="storyboard-row-\(escape(shot.id))" style="buttonStyle(.card)">
                        <VStack alignment="leading" spacing="10" style="padding(24).frame(width: 300, height: 176, alignment: .topLeading)">
                          <HStack alignment="center" spacing="8">
                            <Text class="slate-timecode">\(escape(shot.code))</Text>
                            <Spacer />
                            <Text class="slate-timecode">\(formattedDuration(seconds: shot.durationSeconds))</Text>
                          </HStack>
                          <Text class="slate-heading" style="lineLimit(2)">\(escape(shot.title))</Text>
                          <Spacer />
                          <Text class="slate-caption" style="lineLimit(2)">\(escape(shot.framing))</Text>
                        </VStack>
                      </Button>
                """
            }.joined(separator: "\n")
        }

        return """
        <ScrollView id="prod-tv-scroll" class="slate-page" style='navigationTitle("Production Desk")'>
          <VStack alignment="leading" spacing="32" style="padding(.horizontal, 56).padding(.vertical, 36).frame(maxWidth: .infinity, alignment: .leading)">
            <VStack alignment="leading" spacing="0" style="focusSection()">
        \(themeBar)
            </VStack>

            <VStack alignment="leading" spacing="16" class="slate-surface" style="focusSection()">
              <HStack alignment="center" spacing="16">
                <VStack alignment="leading" spacing="6">
                  <Text class="slate-title">Production Desk</Text>
                  <Text class="slate-subhead">\(escape(activeFilm.title)) · \(SlateCatalog.schedule.count) Setups · \(state.storyboard.count) Storyboard Shots</Text>
                </VStack>
                <Spacer />
                <NavigationLink id="link-production-archive" destination="/archive" style="buttonStyle(.borderedProminent)">
                  <Label systemImage="archivebox">
                    <Text>10,000-Shot Archive</Text>
                  </Label>
                </NavigationLink>
              </HStack>
              <Divider class="slate-divider" />
        \(inlineSceneBreakdownVML(row: selectedRow, state: state))
            </VStack>

            <VStack id="schedule-table" alignment="leading" spacing="16" style="focusSection()">
              <HStack alignment="center" spacing="12">
                <Text class="slate-heading">Shooting Schedule (\(SlateCatalog.schedule.count) Setups)</Text>
                <Spacer />
                <Text id="schedule-selection-readout" class="slate-timecode">Selected: \(escape(selectedID))</Text>
              </HStack>
              <ScrollView axes="horizontal" showsIndicators="false">
                <HStack spacing="28" style="padding(.vertical, 16).padding(.horizontal, 8)">
        \(scheduleCardsVML)
                </HStack>
              </ScrollView>
            </VStack>

            <VStack id="storyboard-list" alignment="leading" spacing="16" style="focusSection()">
              <HStack alignment="center" spacing="16">
                <Text class="slate-heading">Storyboard Reel Queue (\(state.storyboard.count))</Text>
                <Spacer />
                <Button id="btn-storyboard-add" class="slate-action-primary">
                  <Label systemImage="plus">
                    <Text>Add Shot</Text>
                  </Label>
                </Button>
                <Button id="btn-storyboard-reset" class="slate-action">
                  <Label systemImage="arrow.counterclockwise">
                    <Text>Reset Sequence</Text>
                  </Label>
                </Button>
              </HStack>
              <ScrollView axes="horizontal" showsIndicators="false">
                <HStack spacing="24" style="padding(.vertical, 14).padding(.horizontal, 8)">
        \(storyboardCardsVML)
                </HStack>
              </ScrollView>
            </VStack>
          </VStack>
        </ScrollView>
        """
    }

    // MARK: - visionOS Spatial Production Desk (Table + Storyboard + Inline Shot Detail, No Inspector)

    private static func visionOSProductionContent(state: SlateAppState) -> String {
        let selectedRow = resolvedSelectedRow(in: state)
        let selectedID = selectedRow?.id ?? state.selectedScheduleID
        let activeFilm = SlateCatalog.film(slug: state.activeFilmSlug)
        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: false,
            showSourceButton: true
        )

        return """
        <ScrollView id="prod-vision-scroll" class="slate-page" style='navigationTitle("Production Desk")'>
          <VStack class="slate-canvas" alignment="leading" spacing="20">
        \(themeBar)
            <HStack alignment="center" spacing="16">
              <VStack alignment="leading" spacing="4">
                <Text class="slate-title">Production Desk</Text>
                <Text class="slate-subhead">\(escape(activeFilm.title)) · \(SlateCatalog.schedule.count) Setups · \(state.storyboard.count) Storyboard Shots</Text>
              </VStack>
              <Spacer />
              <NavigationLink id="link-production-archive" destination="/archive">
                <Label systemImage="archivebox">
                  <Text>10,000-Shot Archive</Text>
                </Label>
              </NavigationLink>
            </HStack>

            <HStack alignment="top" spacing="20">
              <VStack alignment="leading" spacing="10" class="slate-surface" style="frame(maxWidth: .infinity, alignment: .topLeading)">
                <HStack alignment="center" spacing="8">
                  <Text class="slate-heading">Shooting Schedule</Text>
                  <Spacer />
                  <Text id="schedule-selection-readout" class="slate-timecode">Selected: \(escape(selectedID))</Text>
                </HStack>
        \(scheduleTableVML(selectedID: selectedID, frameStyle: "frame(minHeight: 340, idealHeight: 380)"))
              </VStack>

              <VStack id="vision-shot-detail" alignment="leading" spacing="12" class="slate-surface" style="frame(width: 320, alignment: .topLeading)">
        \(inlineSceneBreakdownVML(row: selectedRow, state: state))
              </VStack>
            </HStack>

            <HStack alignment="top" spacing="20">
              <VStack alignment="leading" spacing="10" class="slate-surface" style="frame(maxWidth: .infinity, alignment: .topLeading)">
                <HStack alignment="center" spacing="8">
                  <Text class="slate-heading">Storyboard Reel Queue</Text>
                  <Spacer />
                  <EditButton id="btn-storyboard-edit" />
                </HStack>
                <HStack spacing="8">
                  <Button id="btn-storyboard-add" class="slate-action-primary" style="controlSize(.small)">
                    <Label systemImage="plus">
                      <Text>Add Shot</Text>
                    </Label>
                  </Button>
                  <Button id="btn-storyboard-reset" class="slate-action" style="controlSize(.small)">
                    <Label systemImage="arrow.counterclockwise">
                      <Text>Reset Sequence</Text>
                    </Label>
                  </Button>
                </HStack>
        \(storyboardListVML(shots: state.storyboard, listStyle: ".insetGrouped", allowDrag: true, fixedHeight: 240))
              </VStack>

              <VStack id="prod-script-sides" alignment="leading" spacing="10" class="slate-surface" style="frame(width: 320, alignment: .topLeading).dropDestination(action: scriptDrop)">
                <HStack alignment="center" spacing="8">
                  <Text class="slate-heading">Script Sides</Text>
                  <Spacer />
                  <PasteButton id="paste-script-btn" />
                </HStack>
                <Text id="pasted-script-preview" class="slate-caption" style="lineLimit(6)">\(escape(state.pastedScriptSnippet))</Text>
              </VStack>
            </HStack>
          </VStack>
        </ScrollView>
        """
    }

    // MARK: - watchOS Production Desk Fallback

    private static func watchOSProductionContent(state: SlateAppState) -> String {
        let selectedRow = resolvedSelectedRow(in: state)
        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: true,
            showSourceButton: false
        )

        let scheduleItems = SlateCatalog.schedule.prefix(6).map { row in
            """
                <Button id="btn-schedule-\(escape(row.id))" style="buttonStyle(.plain)">
                  <VStack alignment="leading" spacing="2">
                    <Text class="slate-timecode">\(escape(row.id)) · \(escape(row.duration))</Text>
                    <Text class="slate-caption" style="lineLimit(1)">\(escape(row.scene))</Text>
                  </VStack>
                </Button>
            """
        }.joined(separator: "\n")

        let storyboardSectionAttrs = state.storyboard.isEmpty
            ? #"id="storyboard-list""#
            : #"id="storyboard-list" style="onDelete(perform: delete).onMove(perform: move)""#

        let storyboardRows = state.storyboard.map { shot in
            """
                <VStack id="storyboard-row-\(escape(shot.id))" alignment="leading" spacing="2">
                  <Text class="slate-timecode">\(escape(shot.code)) · \(formattedDuration(seconds: shot.durationSeconds))</Text>
                  <Text class="slate-caption" style="lineLimit(1)">\(escape(shot.title))</Text>
                </VStack>
            """
        }.joined(separator: "\n")

        let selectedSummary = selectedRow.map {
            "\(escape($0.id)) · \(escape($0.scene))"
        } ?? "Production Desk"

        return """
        <List id="prod-watch-list" style='navigationTitle("Production")'>
          <Section>
            <Text class="slate-caption">\(selectedSummary)</Text>
        \(themeBar)
            <NavigationLink id="link-production-archive" destination="/archive">
              <Label systemImage="archivebox">
                <Text>10,000-Shot Archive</Text>
              </Label>
            </NavigationLink>
          </Section>
          <Section id="schedule-table">
            <Text template="header" class="slate-caption">Schedule</Text>
        \(scheduleItems)
          </Section>
          <Section \(storyboardSectionAttrs)>
            <Text template="header" class="slate-caption">Storyboard (\(state.storyboard.count))</Text>
        \(storyboardRows)
          </Section>
        </List>
        """
    }

    // MARK: - 10,000-Shot Archive Views

    private static func desktopArchiveContent(state: SlateAppState, listStyle: String) -> String {
        let archive = SlateCatalog.archiveShots(
            query: state.archiveQuery,
            scope: state.archiveScope,
            limit: 250
        )
        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: false,
            showSourceButton: true
        )
        let escapedQuery = escape(state.archiveQuery)
        let matchSummary = archiveMatchSummary(
            shownCount: archive.items.count,
            totalMatches: archive.totalMatches,
            state: state
        )

        return """
        <VStack id="archive-page-root" class="slate-page" spacing="0" style='navigationTitle("10,000-Shot Archive")'>
          <VStack alignment="leading" spacing="12" style="padding(.horizontal, 18).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)">
        \(themeBar)
            <HStack alignment="center" spacing="12">
              <VStack alignment="leading" spacing="4">
                <Text class="slate-title">10,000-Shot Archive</Text>
                <Text id="archive-match-count" class="slate-subhead">\(escape(matchSummary))</Text>
              </VStack>
              <Spacer />
              <VStack alignment="trailing" spacing="4">
                <Button id="btn-archive-sync" class="slate-action-primary">
                  <Label systemImage="arrow.triangle.2.circlepath">
                    <Text>Sync Dailies Metadata</Text>
                  </Label>
                </Button>
                <Text id="archive-latency-readout" class="slate-timecode">\(escape(archiveLatencyText(state: state)))</Text>
              </VStack>
            </HStack>
        \(archiveScopeBarVML(activeScope: state.archiveScope, scrollable: false))
          </VStack>
          <Divider class="slate-divider" />
          <List id="archive-search-list" searchQuery="\(escapedQuery)" style='listStyle(\(listStyle)).searchable(text: attr(searchQuery), prompt: "Search 10,000 shots").frame(maxWidth: .infinity, maxHeight: .infinity)'>
        \(archiveRowsVML(items: archive.items, query: state.archiveQuery, compact: false))
          </List>
        </VStack>
        """
    }

    private static func standardArchiveContent(state: SlateAppState, compact: Bool) -> String {
        let archive = SlateCatalog.archiveShots(
            query: state.archiveQuery,
            scope: state.archiveScope,
            limit: 250
        )
        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: compact,
            showSourceButton: true
        )
        let escapedQuery = escape(state.archiveQuery)
        let matchSummary = archiveMatchSummary(
            shownCount: archive.items.count,
            totalMatches: archive.totalMatches,
            state: state
        )
        let horizontalPad = compact ? 14 : 20

        let syncBlock: String
        if compact {
            syncBlock = """
                <VStack alignment="leading" spacing="6">
                  <Button id="btn-archive-sync" class="slate-action-primary">
                    <Label systemImage="arrow.triangle.2.circlepath">
                      <Text>Sync Dailies Metadata</Text>
                    </Label>
                  </Button>
                  <Text id="archive-latency-readout" class="slate-timecode">\(escape(archiveLatencyText(state: state)))</Text>
                </VStack>
            """
        } else {
            syncBlock = """
                <HStack alignment="center" spacing="12">
                  <Button id="btn-archive-sync" class="slate-action-primary">
                    <Label systemImage="arrow.triangle.2.circlepath">
                      <Text>Sync Dailies Metadata</Text>
                    </Label>
                  </Button>
                  <Text id="archive-latency-readout" class="slate-timecode">\(escape(archiveLatencyText(state: state)))</Text>
                  <Spacer />
                </HStack>
            """
        }

        return """
        <VStack id="archive-page-root" class="slate-page" spacing="0" style='navigationTitle("10,000-Shot Archive")'>
          <VStack alignment="leading" spacing="10" style="padding(.horizontal, \(horizontalPad)).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)">
        \(themeBar)
            <VStack alignment="leading" spacing="3">
              <Text class="slate-title">10,000-Shot Archive</Text>
              <Text id="archive-match-count" class="slate-subhead">\(escape(matchSummary))</Text>
            </VStack>
        \(archiveScopeBarVML(activeScope: state.archiveScope, scrollable: true))
        \(syncBlock)
          </VStack>
          <Divider class="slate-divider" />
          <List id="archive-search-list" searchQuery="\(escapedQuery)" style='listStyle(.insetGrouped).searchable(text: attr(searchQuery), prompt: "Search 10,000 shots").frame(maxWidth: .infinity, maxHeight: .infinity)'>
        \(archiveRowsVML(items: archive.items, query: state.archiveQuery, compact: compact))
          </List>
        </VStack>
        """
    }

    private static func tvOSArchiveContent(state: SlateAppState) -> String {
        let archive = SlateCatalog.archiveShots(
            query: state.archiveQuery,
            scope: state.archiveScope,
            limit: 250
        )
        let themeBar = SlateDocumentShell.themeSwitcherBar(
            theme: state.theme,
            compact: false,
            showSourceButton: false
        )
        let escapedQuery = escape(state.archiveQuery)
        let matchSummary = archiveMatchSummary(
            shownCount: archive.items.count,
            totalMatches: archive.totalMatches,
            state: state
        )

        return """
        <VStack id="archive-page-root" class="slate-page" spacing="0" style='navigationTitle("10,000-Shot Archive")'>
          <VStack alignment="leading" spacing="18" style="padding(.horizontal, 56).padding(.top, 28).padding(.bottom, 16).frame(maxWidth: .infinity, alignment: .leading).focusSection()">
        \(themeBar)
            <HStack alignment="center" spacing="20">
              <VStack alignment="leading" spacing="6">
                <Text class="slate-title">10,000-Shot Archive</Text>
                <Text id="archive-match-count" class="slate-subhead">\(escape(matchSummary))</Text>
              </VStack>
              <Spacer />
              <VStack alignment="trailing" spacing="6">
                <Button id="btn-archive-sync" class="slate-action-primary">
                  <Label systemImage="arrow.triangle.2.circlepath">
                    <Text>Sync Dailies Metadata</Text>
                  </Label>
                </Button>
                <Text id="archive-latency-readout" class="slate-timecode">\(escape(archiveLatencyText(state: state)))</Text>
              </VStack>
            </HStack>
        \(archiveScopeBarVML(activeScope: state.archiveScope, scrollable: false))
          </VStack>
          <List id="archive-search-list" searchQuery="\(escapedQuery)" style='listStyle(.grouped).searchable(text: attr(searchQuery), prompt: "Search 10,000 shots").frame(maxWidth: .infinity, maxHeight: .infinity)'>
        \(archiveRowsVML(items: archive.items, query: state.archiveQuery, compact: false))
          </List>
        </VStack>
        """
    }

    private static func watchOSArchiveContent(state: SlateAppState) -> String {
        let archive = SlateCatalog.archiveShots(
            query: state.archiveQuery,
            scope: state.archiveScope,
            limit: 250
        )
        let escapedQuery = escape(state.archiveQuery)
        let matchSummary = "\(archive.items.count) / \(formattedCount(archive.totalMatches)) of \(formattedCount(SlateCatalog.totalArchiveCount))"

        return """
        <VStack id="archive-page-root" class="slate-page" spacing="4" style='navigationTitle("Archive")'>
          <List id="archive-search-list" searchQuery="\(escapedQuery)" style='searchable(text: attr(searchQuery), prompt: "Search 10,000 shots")'>
            <Section>
              <Text id="archive-match-count" class="slate-caption">\(escape(matchSummary))</Text>
              <Button id="btn-archive-sync" class="slate-action-primary">
                <Label systemImage="arrow.triangle.2.circlepath">
                  <Text>Sync Dailies</Text>
                </Label>
              </Button>
              <Text id="archive-latency-readout" class="slate-timecode">\(escape(archiveLatencyText(state: state)))</Text>
        \(archiveScopeButtonsVML(activeScope: state.archiveScope))
            </Section>
            <Section>
        \(archiveRowsVML(items: archive.items, query: state.archiveQuery, compact: true))
            </Section>
          </List>
        </VStack>
        """
    }

    // MARK: - Shared Production Building Blocks

    private static func shotInspectorTemplateVML(row: SlateScheduleRow?, state: SlateAppState) -> String {
        """
          <ScrollView template="shotInspector" style="inspectorColumnWidth(min: 260, ideal: 310, max: 380)">
            <VStack alignment="leading" spacing="14" style="padding(18).frame(maxWidth: .infinity, alignment: .topLeading)">
              <HStack alignment="center" spacing="8">
                <Text class="slate-heading">Shot Inspector</Text>
                <Spacer />
                <Button id="btn-close-inspector" class="slate-action" style="controlSize(.small)">
                  <Label systemImage="xmark">
                    <Text>Close</Text>
                  </Label>
                </Button>
              </HStack>
              <Divider class="slate-divider" />
        \(inlineSceneBreakdownVML(row: row, state: state))
              <Divider class="slate-divider" />
              <NavigationLink id="link-inspector-composer" destination="/composer">
                <Label systemImage="square.and.pencil">
                  <Text>Edit Call Sheet in Scene Composer</Text>
                </Label>
              </NavigationLink>
            </VStack>
          </ScrollView>
        """
    }

    private static func activeSceneSummaryVML(row: SlateScheduleRow?, state: SlateAppState) -> String {
        guard let row else {
            return """
                  <VStack alignment="leading" spacing="6" class="slate-surface">
                    <Text class="slate-heading">No Scene Selected</Text>
                    <Text class="slate-subhead">Select a row in the Shooting Schedule below to inspect its lens package, cast, lighting, and director notes.</Text>
                  </VStack>
            """
        }

        return """
                  <VStack alignment="leading" spacing="8" class="slate-surface">
                    <HStack alignment="center" spacing="10">
                      <Text class="slate-timecode">\(escape(row.id))</Text>
                      <Text class="slate-heading" style="lineLimit(1)">\(escape(row.scene))</Text>
                      <Spacer />
                      <Text class="\(statusBadgeClass(for: row.status))">\(escape(row.status))</Text>
                      <Text class="slate-timecode">\(escape(row.duration))</Text>
                    </HStack>
                    <Text class="slate-caption" style="lineLimit(1)">\(escape(row.location))</Text>
                    <HStack alignment="center" spacing="16">
                      <Text class="slate-caption">Lens: \(escape(row.lens))</Text>
                      <Text class="slate-caption">Cast: \(escape(row.cast))</Text>
                      <Text class="slate-caption">Lighting: \(escape(state.sceneDraft.lightingSetup)) · \(escape(row.setup))</Text>
                    </HStack>
                    <Text class="slate-subhead" style="lineLimit(2)">\(escape(row.notes))</Text>
                  </VStack>
        """
    }

    private static func inlineSceneBreakdownVML(row: SlateScheduleRow?, state: SlateAppState) -> String {
        guard let row else {
            return """
                  <VStack alignment="leading" spacing="6">
                    <Text class="slate-heading">No Scene Selected</Text>
                    <Text class="slate-subhead">Choose a setup from the Shooting Schedule to inspect technical notes.</Text>
                  </VStack>
            """
        }

        return """
                  <VStack alignment="leading" spacing="6">
                    <HStack alignment="center" spacing="8">
                      <Text class="slate-timecode">\(escape(row.id))</Text>
                      <Text class="\(statusBadgeClass(for: row.status))">\(escape(row.status))</Text>
                      <Spacer />
                      <Text class="slate-timecode">\(escape(row.duration))</Text>
                    </HStack>
                    <Text class="slate-heading">\(escape(row.scene))</Text>
                    <Text class="slate-caption">\(escape(row.location))</Text>
                  </VStack>
                  <VStack alignment="leading" spacing="8">
                    <LabeledContent>
                      <Text template="label" class="slate-caption">Lens</Text>
                      <Text template="content" class="slate-subhead">\(escape(row.lens))</Text>
                    </LabeledContent>
                    <LabeledContent>
                      <Text template="label" class="slate-caption">Cast</Text>
                      <Text template="content" class="slate-subhead">\(escape(row.cast))</Text>
                    </LabeledContent>
                    <LabeledContent>
                      <Text template="label" class="slate-caption">Setup</Text>
                      <Text template="content" class="slate-subhead">\(escape(row.setup))</Text>
                    </LabeledContent>
                    <LabeledContent>
                      <Text template="label" class="slate-caption">Lighting</Text>
                      <Text template="content" class="slate-subhead">\(escape(state.sceneDraft.lightingSetup)) · \(escape(state.sceneDraft.cameraRig))</Text>
                    </LabeledContent>
                  </VStack>
                  <Divider class="slate-divider" />
                  <VStack alignment="leading" spacing="4">
                    <Text class="slate-heading">Director Notes</Text>
                    <Text class="slate-subhead">\(escape(row.notes))</Text>
                  </VStack>
        """
    }

    private static func scheduleTableVML(selectedID: String, frameStyle: String) -> String {
        let rowsVML = SlateCatalog.schedule.map { row in
            """
                    <TableRow id="\(escape(row.id))">
                      <HStack alignment="center" spacing="6">
                        <Text style="font(.caption).monospaced().monospacedDigit().foregroundStyle(.secondary)">\(escape(row.id))</Text>
                        <Text style="font(.callout).foregroundStyle(.primary).lineLimit(1)">\(escape(row.scene))</Text>
                      </HStack>
                      <Text style="font(.callout).foregroundStyle(.primary).lineLimit(1)">\(escape(row.location))</Text>
                      <Text style="font(.caption).foregroundStyle(.secondary).lineLimit(1)">\(escape(row.setup))</Text>
                      <Text class="\(statusBadgeClass(for: row.status))">\(escape(row.status))</Text>
                      <Text style="font(.caption).monospaced().monospacedDigit().foregroundStyle(.secondary)">\(escape(row.duration))</Text>
                    </TableRow>
            """
        }.joined(separator: "\n")

        return """
                <Table id="schedule-table" selection="\(escape(selectedID))" style="foregroundStyle(.primary).\(frameStyle)">
                  <TableColumn title="Scene" minWidth="116" idealWidth="168" />
                  <TableColumn title="Location" minWidth="104" idealWidth="156" />
                  <TableColumn title="Setup" minWidth="84" idealWidth="124" />
                  <TableColumn title="Status" minWidth="84" idealWidth="96" maxWidth="116" />
                  <TableColumn title="Duration" minWidth="52" idealWidth="62" maxWidth="78" />
        \(rowsVML)
                </Table>
        """
    }

    private static func storyboardListVML(
        shots: [SlateStoryboardShot],
        listStyle: String,
        allowDrag: Bool,
        fixedHeight: Int?
    ) -> String {
        let frameModifier = fixedHeight.map { "frame(height: \($0))" }
            ?? "frame(minHeight: 160, maxHeight: .infinity)"

        if shots.isEmpty {
            return """
              <List id="storyboard-list" style="listStyle(\(listStyle)).\(frameModifier)">
                <ContentUnavailableView systemImage="film" description="Add a shot or reset the sequence to populate the reel.">
                  <Text>Storyboard Queue Empty</Text>
                </ContentUnavailableView>
              </List>
            """
        }

        let rows = storyboardRowElementsVML(shots: shots, allowDrag: allowDrag)
        return """
              <List id="storyboard-list" style="listStyle(\(listStyle)).onDelete(perform: delete).onMove(perform: move).\(frameModifier)">
        \(rows)
              </List>
        """
    }

    private static func storyboardRowElementsVML(
        shots: [SlateStoryboardShot],
        allowDrag: Bool
    ) -> String {
        shots.map { shot in
            let dragAttr: String
            if allowDrag {
                let payload = safeStyleString("\(shot.code) — \(shot.title)")
                dragAttr = #" style="draggable('\#(payload)')""#
            } else {
                dragAttr = ""
            }

            return """
                <HStack id="storyboard-row-\(escape(shot.id))" alignment="center" spacing="10"\(dragAttr)>
                  <Image systemName="line.3.horizontal" style="foregroundStyle(.secondary)" />
                  <VStack alignment="leading" spacing="2">
                    <Text class="slate-timecode">\(escape(shot.code))</Text>
                    <Text style="font(.callout).lineLimit(1)">\(escape(shot.title))</Text>
                    <Text class="slate-caption" style="lineLimit(1)">\(escape(shot.framing))</Text>
                  </VStack>
                  <Spacer />
                  <Text class="slate-timecode">\(formattedDuration(seconds: shot.durationSeconds))</Text>
                </HStack>
            """
        }.joined(separator: "\n")
    }

    // MARK: - Shared Archive Building Blocks

    private static func archiveScopeBarVML(activeScope: String, scrollable: Bool) -> String {
        let buttons = archiveScopeButtonsVML(activeScope: activeScope)
        if scrollable {
            return """
            <ScrollView axes="horizontal" showsIndicators="false">
              <HStack spacing="8" style="padding(.vertical, 2)">
            \(buttons)
              </HStack>
            </ScrollView>
            """
        }
        return """
            <HStack spacing="8">
        \(buttons)
              <Spacer />
            </HStack>
        """
    }

    private static func archiveScopeButtonsVML(activeScope: String) -> String {
        let scopes: [(id: String, scope: String, title: String, symbol: String)] = [
            ("btn-scope-all", "all", "All Shots", "film.stack"),
            ("btn-scope-selects", "selects", "Selects", "star.fill"),
            ("btn-scope-vfx", "vfx", "VFX Plates", "sparkles"),
            ("btn-scope-sound", "sound", "Sound", "waveform"),
        ]
        let normalized = activeScope.lowercased()

        return scopes.map { entry in
            let isActive = normalized == entry.scope
            let buttonClass = isActive ? "slate-action-primary" : "slate-action"
            let icon = isActive ? "checkmark.circle.fill" : entry.symbol
            return """
                <Button id="\(entry.id)" class="\(buttonClass)">
                  <Label systemImage="\(icon)">
                    <Text>\(entry.title)</Text>
                  </Label>
                </Button>
            """
        }.joined(separator: "\n")
    }

    private static func archiveRowsVML(
        items: [SlateArchiveShot],
        query: String,
        compact: Bool
    ) -> String {
        if items.isEmpty {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return """
                <ContentUnavailableView systemImage="film.stack" description="No shots match the selected filter scope. Switch scope or sync dailies metadata.">
                  <Text>No Matching Shots</Text>
                </ContentUnavailableView>
                """
            }
            return """
                <ContentUnavailableView search="\(escape(trimmed))" />
            """
        }

        let filmTitles = Dictionary(
            uniqueKeysWithValues: SlateCatalog.films.map { ($0.id, $0.title) }
        )

        var lines: [String] = []
        lines.reserveCapacity(items.count)

        for shot in items {
            let filmTitle = filmTitles[shot.filmSlug] ?? SlateCatalog.film(slug: shot.filmSlug).title
            let escapedID = escape(shot.id)
            let badgeClass = statusBadgeClass(for: shot.status)
            let metadataLine = shot.tags.isEmpty
                ? shot.format
                : "\(shot.format) · \(shot.tags.joined(separator: " · "))"

            if compact {
                lines.append("""
                    <VStack id="archive-row-\(escapedID)" alignment="leading" spacing="4" style="padding(.vertical, 3)">
                      <HStack alignment="center" spacing="8">
                        <Text class="slate-timecode">\(escape(shot.code))</Text>
                        <Spacer />
                        <Text id="archive-status-\(escapedID)" class="\(badgeClass)">\(escape(shot.status))</Text>
                      </HStack>
                      <Text style="font(.callout).lineLimit(1)">\(escape(filmTitle)) · \(escape(shot.scene))</Text>
                      <Text class="slate-caption" style="lineLimit(1)">\(escape(shot.setup)) · \(escape(metadataLine))</Text>
                    </VStack>
                """)
            } else {
                lines.append("""
                    <HStack id="archive-row-\(escapedID)" alignment="center" spacing="12" style="padding(.vertical, 3)">
                      <VStack alignment="leading" spacing="3">
                        <HStack alignment="center" spacing="8">
                          <Text class="slate-timecode">\(escape(shot.code))</Text>
                          <Text class="slate-caption">\(escape(filmTitle))</Text>
                        </HStack>
                        <Text style="font(.callout).lineLimit(1)">\(escape(shot.scene)) · \(escape(shot.setup))</Text>
                        <Text class="slate-caption" style="lineLimit(1)">\(escape(metadataLine))</Text>
                      </VStack>
                      <Spacer />
                      <Text id="archive-status-\(escapedID)" class="\(badgeClass)">\(escape(shot.status))</Text>
                    </HStack>
                """)
            }
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Formatting & Sanitization Helpers

    private static func resolvedSelectedRow(in state: SlateAppState) -> SlateScheduleRow? {
        SlateCatalog.schedule.first { $0.id == state.selectedScheduleID }
            ?? SlateCatalog.schedule.first
    }

    private static func archiveMatchSummary(
        shownCount: Int,
        totalMatches: Int,
        state: SlateAppState
    ) -> String {
        let totalText = formattedCount(SlateCatalog.totalArchiveCount)
        let matchesText = formattedCount(totalMatches)
        let hasFilter = !state.archiveQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || state.archiveScope.lowercased() != "all"

        if hasFilter {
            return "Showing \(shownCount) of \(matchesText) matching shots out of \(totalText)"
        }
        return "Showing \(shownCount) of \(matchesText) indexed shots (\(totalText) total)"
    }

    private static func archiveLatencyText(state: SlateAppState) -> String {
        if let latencyMs = state.archiveLastLatencyMs {
            let formattedMs = String(format: "%.2f", latencyMs)
            return "Sync #\(state.archiveSyncCount) · \(formattedMs) ms RenderOp commit"
        }
        if state.archiveSyncCount > 0 {
            return "Sync #\(state.archiveSyncCount) · Dailies metadata synced"
        }
        return "Ready · Tap Sync to benchmark RenderOp diff"
    }

    private static func statusBadgeClass(for status: String) -> String {
        let lower = status.lowercased()
        if lower.contains("roll")
            || lower.contains("live")
            || lower.contains("shoot")
            || lower.contains("on set")
            || lower.contains("circle")
            || lower.contains("select")
            || lower.contains("active")
            || lower.contains("ready")
        {
            return "slate-badge-live"
        }
        return "slate-badge"
    }

    private static func formattedDuration(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let minutes = clamped / 60
        let remainder = clamped % 60
        return String(format: "%02d:%02d", minutes, remainder)
    }

    private static func formattedCount(_ value: Int) -> String {
        let isNegative = value < 0
        let digits = String(abs(value))
        guard digits.count > 3 else {
            return isNegative ? "-\(digits)" : digits
        }

        var grouped = ""
        grouped.reserveCapacity(digits.count + digits.count / 3)
        for (offset, char) in digits.enumerated() {
            let remaining = digits.count - offset
            if offset > 0 && remaining % 3 == 0 {
                grouped.append(",")
            }
            grouped.append(char)
        }
        return isNegative ? "-\(grouped)" : grouped
    }

    private static func escape(_ raw: String) -> String {
        SlateCatalog.vmlEscape(raw)
    }

    private static func safeStyleString(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "'", with: "")
    }
}
