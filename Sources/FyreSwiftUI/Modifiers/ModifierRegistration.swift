import SwiftUI

extension FyreElementRegistry {
    /// Registers all built-in SwiftUI view, text, image, and shape modifiers
    /// included in `FyreSwiftUI`, indexed O(1) by modifier `baseName`.
    func registerBuiltInModifiers() {
        registerBuiltInViewModifiers()
        registerBuiltInTextModifiers()
        registerBuiltInImageModifiers()
        registerBuiltInShapeModifiers()
    }

    private func registerBuiltInViewModifiers() {
        registerViewModifier(AccentColorModifier.self)
        registerViewModifier(AccessibilityActionModifier.self)
        registerViewModifier(AccessibilityActionsModifier.self)
        registerViewModifier(AccessibilityActivationPointModifier.self)
        registerViewModifier(AccessibilityAddTraitsModifier.self)
        registerViewModifier(AccessibilityAdjustableActionModifier.self)
        registerViewModifier(AccessibilityChildrenModifier.self)
        registerViewModifier(AccessibilityCustomContentModifier.self)
        registerViewModifier(AccessibilityDirectTouchModifier.self)
        registerViewModifier(AccessibilityElementModifier.self)
        registerViewModifier(AccessibilityFocusedModifier.self)
        registerViewModifier(AccessibilityHeadingModifier.self)
        registerViewModifier(AccessibilityHiddenModifier.self)
        registerViewModifier(AccessibilityHintModifier.self)
        registerViewModifier(AccessibilityIdentifierModifier.self)
        registerViewModifier(AccessibilityIgnoresInvertColorsModifier.self)
        registerViewModifier(AccessibilityInputLabelsModifier.self)
        registerViewModifier(AccessibilityLabelModifier.self)
        registerViewModifier(AccessibilityLabeledPairModifier.self)
        registerViewModifier(AccessibilityLinkedGroupModifier.self)
        registerViewModifier(AccessibilityModifier.self)
        registerViewModifier(AccessibilityRemoveTraitsModifier.self)
        registerViewModifier(AccessibilityRepresentationModifier.self)
        registerViewModifier(AccessibilityRespondsToUserInteractionModifier.self)
        registerViewModifier(AccessibilityRotorEntryModifier.self)
        registerViewModifier(AccessibilityRotorModifier.self)
        registerViewModifier(AccessibilityScrollActionModifier.self)
        registerViewModifier(AccessibilityScrollStatusModifier.self)
        registerViewModifier(AccessibilityShowsLargeContentViewerModifier.self)
        registerViewModifier(AccessibilitySortPriorityModifier.self)
        registerViewModifier(AccessibilityTextContentTypeModifier.self)
        registerViewModifier(AccessibilityValueModifier.self)
        registerViewModifier(AccessibilityZoomActionModifier.self)
        registerViewModifier(AlertModifier.self)
        registerViewModifier(AlignmentGuideModifier.self)
        registerViewModifier(AllowsHitTestingModifier.self)
        registerViewModifier(AllowsTighteningModifier.self)
        registerViewModifier(AnimationModifier.self)
        registerViewModifier(AspectRatioModifier.self)
        registerViewModifier(AutocorrectionDisabledModifier.self)
        registerViewModifier(BackgroundModifier.self)
        registerViewModifier(BaselineOffsetModifier.self)
        registerViewModifier(BlendModeModifier.self)
        registerViewModifier(BlurModifier.self)
        registerViewModifier(BoldModifier.self)
        registerViewModifier(BorderModifier.self)
        registerViewModifier(BrightnessModifier.self)
        registerViewModifier(ButtonBorderShapeModifier.self)
        registerViewModifier(ButtonRepeatBehaviorModifier.self)
        registerViewModifier(ButtonStyleModifier.self)
        registerViewModifier(ClipShapeModifier.self)
        registerViewModifier(ClippedModifier.self)
        registerViewModifier(ColorInvertModifier.self)
        registerViewModifier(ColorMultiplyModifier.self)
        registerViewModifier(ColorSchemeModifier.self)
        registerViewModifier(CompositingGroupModifier.self)
        registerViewModifier(ConfirmationDialogModifier.self)
        registerViewModifier(ContainerRelativeFrameModifier.self)
        registerViewModifier(ContainerShapeModifier.self)
        registerViewModifier(ContentShapeModifier.self)
        registerViewModifier(ContentTransitionModifier.self)
        #if !os(watchOS)
        registerViewModifier(ContextMenuModifier.self)
        #endif
        registerViewModifier(ContrastModifier.self)
        registerViewModifier(ControlSizeModifier.self)
        registerViewModifier(CornerRadiusModifier.self)
        registerViewModifier(DeleteDisabledModifier.self)
        registerViewModifier(DialogSuppressionToggleModifier.self)
        registerViewModifier(DisableAutocorrectionModifier.self)
        registerViewModifier(DisabledModifier.self)
        registerViewModifier(DrawingGroupModifier.self)
        registerViewModifier(DynamicTypeSizeModifier.self)
        registerViewModifier(EdgesIgnoringSafeAreaModifier.self)
        registerViewModifier(EnvironmentModifier.self)
        registerViewModifier(EquatableModifier.self)
        registerViewModifier(FixedSizeModifier.self)
        registerViewModifier(FlipsForRightToLeftLayoutDirectionModifier.self)
        registerViewModifier(FocusableModifier.self)
        registerViewModifier(FocusedModifier.self)
        registerViewModifier(FontDesignModifier.self)
        registerViewModifier(FontModifier.self)
        registerViewModifier(FontWeightModifier.self)
        registerViewModifier(FontWidthModifier.self)
        registerViewModifier(ForegroundColorModifier.self)
        registerViewModifier(ForegroundStyleModifier.self)
        registerViewModifier(FormStyleModifier.self)
        registerViewModifier(FrameModifier.self)
        registerViewModifier(GeometryGroupModifier.self)
        registerViewModifier(GestureModifier.self)
        registerViewModifier(GrayscaleModifier.self)
        registerViewModifier(GridCellAnchorModifier.self)
        registerViewModifier(GridCellColumnsModifier.self)
        registerViewModifier(GridCellUnsizedAxesModifier.self)
        registerViewModifier(GridColumnAlignmentModifier.self)
        registerViewModifier(HeaderProminenceModifier.self)
        registerViewModifier(HelpModifier.self)
        registerViewModifier(HiddenModifier.self)
        registerViewModifier(HighPriorityGestureModifier.self)
        registerViewModifier(HueRotationModifier.self)
        registerViewModifier(IdModifier.self)
        registerViewModifier(IgnoresSafeAreaModifier.self)
        registerViewModifier(ImageScaleModifier.self)
        registerViewModifier(InteractiveDismissDisabledModifier.self)
        registerViewModifier(InvalidatableContentModifier.self)
        registerViewModifier(ItalicModifier.self)
        registerViewModifier(SystemModifier<ItemProviderModifier>.self)
        registerViewModifier(KerningModifier.self)
        registerViewModifier(LabelStyleModifier.self)
        registerViewModifier(LabeledContentStyleModifier.self)
        registerViewModifier(LabelsHiddenModifier.self)
        registerViewModifier(LabelsVisibilityModifier.self)
        registerViewModifier(LayoutDirectionBehaviorModifier.self)
        registerViewModifier(LayoutPriorityModifier.self)
        registerViewModifier(LineLimitModifier.self)
        registerViewModifier(LineSpacingModifier.self)
        registerViewModifier(ListItemTintModifier.self)
        registerViewModifier(ListRowBackgroundModifier.self)
        registerViewModifier(ListRowInsetsModifier.self)
        registerViewModifier(ListStyleModifier.self)
        registerViewModifier(LuminanceToAlphaModifier.self)
        registerViewModifier(MaskModifier.self)
        registerViewModifier(MatchedGeometryEffectModifier.self)
        registerViewModifier(MaterialActiveAppearanceModifier.self)
        registerViewModifier(MenuActionDismissBehaviorModifier.self)
        registerViewModifier(MinimumScaleFactorModifier.self)
        registerViewModifier(MonospacedDigitModifier.self)
        registerViewModifier(MonospacedModifier.self)
        registerViewModifier(MoveDisabledModifier.self)
        registerViewModifier(MultilineTextAlignmentModifier.self)
        registerViewModifier(NavigationBarBackButtonHiddenModifier.self)
        registerViewModifier(NavigationDestinationModifier.self)
        registerViewModifier(SystemModifier<NavigationDocumentModifier>.self)
        registerViewModifier(NavigationLinkIndicatorVisibilityModifier.self)
        registerViewModifier(NavigationSplitViewColumnWidthModifier.self)
        registerViewModifier(NavigationSplitViewStyleModifier.self)
        registerViewModifier(NavigationTitleModifier.self)
        registerViewModifier(NavigationTransitionModifier.self)
        registerViewModifier(NavigationViewStyleModifier.self)
        registerViewModifier(OffsetModifier.self)
        registerViewModifier(OnAppearModifier.self)
        registerViewModifier(OnChangeModifier.self)
        registerViewModifier(OnDeleteModifier.self)
        registerViewModifier(OnDisappearModifier.self)
        registerViewModifier(OnGeometryChangeModifier.self)
        registerViewModifier(OnInsertModifier.self)
        registerViewModifier(OnMoveModifier.self)
        registerViewModifier(OnScrollVisibilityChangeModifier.self)
        registerViewModifier(OnSubmitModifier.self)
        registerViewModifier(OnTapGestureModifier.self)
        registerViewModifier(OpacityModifier.self)
        registerViewModifier(OverlayModifier.self)
        registerViewModifier(PaddingModifier.self)
        registerViewModifier(PickerStyleModifier.self)
        registerViewModifier(PositionModifier.self)
        registerViewModifier(PreferredColorSchemeModifier.self)
        registerViewModifier(PresentationBackgroundInteractionModifier.self)
        registerViewModifier(PresentationBackgroundModifier.self)
        registerViewModifier(PresentationCompactAdaptationModifier.self)
        registerViewModifier(PresentationContentInteractionModifier.self)
        registerViewModifier(PresentationCornerRadiusModifier.self)
        registerViewModifier(PresentationDragIndicatorModifier.self)
        registerViewModifier(PresentationSizingModifier.self)
        registerViewModifier(PrivacySensitiveModifier.self)
        registerViewModifier(ProgressViewStyleModifier.self)
        registerViewModifier(ProjectionEffectModifier.self)
        registerViewModifier(RedactedModifier.self)
        registerViewModifier(RefreshableModifier.self)
        registerViewModifier(Rotation3DEffectModifier.self)
        registerViewModifier(RotationEffectModifier.self)
        registerViewModifier(SafeAreaInsetModifier.self)
        registerViewModifier(SaturationModifier.self)
        registerViewModifier(ScaleEffectModifier.self)
        registerViewModifier(ScaledToFillModifier.self)
        registerViewModifier(ScaledToFitModifier.self)
        registerViewModifier(ScenePaddingModifier.self)
        registerViewModifier(ScrollDisabledModifier.self)
        registerViewModifier(ScrollIndicatorsFlashModifier.self)
        registerViewModifier(ScrollInputBehaviorModifier.self)
        registerViewModifier(SearchCompletionModifier.self)
        registerViewModifier(SearchModifier.self)
        registerViewModifier(SearchPresentationToolbarBehaviorModifier.self)
        registerViewModifier(SearchableModifier.self)
        registerViewModifier(SelectionDisabledModifier.self)
        registerViewModifier(ShadowModifier.self)
        registerViewModifier(SheetModifier.self)
        registerViewModifier(SignInWithAppleButtonStyleModifier.self)
        registerViewModifier(SimultaneousGestureModifier.self)
        registerViewModifier(SpeechAdjustedPitchModifier.self)
        registerViewModifier(SpeechAlwaysIncludesPunctuationModifier.self)
        registerViewModifier(SpeechAnnouncementsQueuedModifier.self)
        registerViewModifier(SpeechSpellsOutCharactersModifier.self)
        registerViewModifier(StrikethroughModifier.self)
        registerViewModifier(SubmitLabelModifier.self)
        registerViewModifier(SubmitScopeModifier.self)
        registerViewModifier(SymbolEffectsRemovedModifier.self)
        registerViewModifier(SymbolRenderingModeModifier.self)
        registerViewModifier(SymbolVariantModifier.self)
        registerViewModifier(TabItemModifier.self)
        registerViewModifier(TabViewStyleModifier.self)
        registerViewModifier(TaskModifier.self)
        registerViewModifier(TextCaseModifier.self)
        registerViewModifier(TextFieldStyleModifier.self)
        registerViewModifier(TextScaleModifier.self)
        registerViewModifier(TextSelectionAffinityModifier.self)
        registerViewModifier(TintModifier.self)
        registerViewModifier(ToggleStyleModifier.self)
        registerViewModifier(ToolbarBackgroundModifier.self)
        registerViewModifier(ToolbarBackgroundVisibilityModifier.self)
        registerViewModifier(ToolbarColorSchemeModifier.self)
        registerViewModifier(ToolbarModifier.self)
        registerViewModifier(ToolbarRoleModifier.self)
        registerViewModifier(ToolbarTitleDisplayModeModifier.self)
        registerViewModifier(ToolbarTitleMenuModifier.self)
        registerViewModifier(ToolbarVisibilityModifier.self)
        registerViewModifier(TrackingModifier.self)
        registerViewModifier(TransformEffectModifier.self)
        registerViewModifier(TransitionModifier.self)
        registerViewModifier(TruncationModeModifier.self)
        registerViewModifier(TypeSelectEquivalentModifier.self)
        registerViewModifier(TypesettingLanguageModifier.self)
        registerViewModifier(UnderlineModifier.self)
        registerViewModifier(UnredactedModifier.self)
        registerViewModifier(SystemModifier<UserActivityModifier>.self)
        registerViewModifier(ZIndexModifier.self)

        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
            registerViewModifier(PersistentSystemOverlaysModifier.self)
            registerViewModifier(RenameActionModifier.self)
            registerViewModifier(ScrollIndicatorsModifier.self)
            registerViewModifier(SearchSuggestionsModifier.self)
        }

        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *) {
            registerViewModifier(PresentationDetentsModifier.self)
        }

        if #available(iOS 16.4, macOS 13.3, tvOS 16.4, watchOS 9.4, *) {
            registerViewModifier(ScrollBounceBehaviorModifier.self)
        }

        if #available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *) {
            registerViewModifier(ContentMarginsModifier.self)
            registerViewModifier(KeyframeAnimatorModifier.self)
            registerViewModifier(PhaseAnimatorModifier.self)
            registerViewModifier(SafeAreaPaddingModifier.self)
            registerViewModifier(ScrollClipDisabledModifier.self)
            registerViewModifier(ScrollPositionModifier.self)
            registerViewModifier(ScrollTargetBehaviorModifier.self)
            registerViewModifier(ScrollTargetLayoutModifier.self)
            registerViewModifier(ScrollTransitionModifier.self)
            registerViewModifier(SymbolEffectModifier.self)
        }

        #if os(visionOS)
        if #available(visionOS 26.0, *) {
            registerViewModifier(SensoryFeedbackModifier.self)
        }
        #else
        if #available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *) {
            registerViewModifier(SensoryFeedbackModifier.self)
        }
        #endif

        if #available(iOS 18.0, macOS 15.0, tvOS 18.0, visionOS 2.0, watchOS 11.0, *) {
            registerViewModifier(MatchedTransitionSourceModifier.self)
            registerViewModifier(OnScrollGeometryChangeModifier.self)
            registerViewModifier(OnScrollTargetVisibilityChangeModifier.self)
        }

        if #available(iOS 18.4, macOS 15.4, tvOS 18.4, visionOS 2.4, watchOS 11.4, *) {
            registerViewModifier(WritingToolsAffordanceVisibilityModifier.self)
        }

        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            registerViewModifier(AccessibilityDefaultFocusModifier.self)
            registerViewModifier(AssistiveAccessNavigationIconModifier.self)
            registerViewModifier(BackgroundExtensionEffectModifier.self)
            registerViewModifier(ButtonSizingModifier.self)
            registerViewModifier(ContainerCornerOffsetModifier.self)
            registerViewModifier(LabelIconToTitleSpacingModifier.self)
            registerViewModifier(LabelReservedIconWidthModifier.self)
            registerViewModifier(OnInteractiveResizeChangeModifier.self)
            registerViewModifier(SafeAreaBarModifier.self)
            registerViewModifier(SearchToolbarBehaviorModifier.self)
            registerViewModifier(SectionIndexLabelModifier.self)
            registerViewModifier(SymbolColorRenderingModeModifier.self)
            registerImageModifier(SymbolColorRenderingModeModifier.self)
            registerViewModifier(SymbolVariableValueModeModifier.self)
            registerImageModifier(SymbolVariableValueModeModifier.self)
            registerViewModifier(TabBarMinimizeBehaviorModifier.self)
            registerViewModifier(WritingDirectionModifier.self)
        }

        registerViewModifier(BackgroundStyleModifier.self)
        registerViewModifier(ContainerBackgroundModifier.self)
        registerViewModifier(CoordinateSpaceModifier.self)
        registerViewModifier(DefaultFocusModifier.self)
        registerViewModifier(DefaultScrollAnchorModifier.self)
        registerViewModifier(FocusEffectDisabledModifier.self)
        registerViewModifier(InteractionActivityTrackingTagModifier.self)
        registerViewModifier(MenuOrderModifier.self)
        registerViewModifier(OnLongPressGestureModifier.self)
        registerViewModifier(SpringLoadingBehaviorModifier.self)
        registerViewModifier(WindowToolbarFullScreenVisibilityModifier.self)
        if #available(iOS 18.4, macOS 15.4, tvOS 18.4, visionOS 2.4, watchOS 11.4, *) {
            registerViewModifier(ContentToolbarModifier.self)
        }

        #if !os(tvOS)
        registerViewModifier(SwipeActionsModifier.self)
        if #available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            registerViewModifier(ReorderContainerModifier.self)
            registerViewModifier(ReorderableModifier.self)
        }
        #endif

        #if !os(watchOS)
        registerViewModifier(AllowedDynamicRangeModifier.self)
        registerImageModifier(AllowedDynamicRangeModifier.self)
        registerViewModifier(ColorEffectModifier.self)
        registerViewModifier(DistortionEffectModifier.self)
        registerViewModifier(LayerEffectModifier.self)
        if #available(iOS 18.0, macOS 15.0, tvOS 27.0, visionOS 2.0, *) {
            registerViewModifier(TabViewSidebarFooterModifier.self)
            registerViewModifier(TabViewSidebarHeaderModifier.self)
        }
        #endif

        #if !os(watchOS)
        registerViewModifier(ControlGroupStyleModifier.self)
        registerViewModifier(MenuIndicatorModifier.self)
        registerViewModifier(MenuStyleModifier.self)
        #endif

        #if !os(tvOS)
        registerViewModifier(DatePickerStyleModifier.self)
        registerViewModifier(GaugeStyleModifier.self)
        registerViewModifier(ScrollContentBackgroundModifier.self)
        #endif

        #if !os(tvOS) && !os(watchOS)
        registerViewModifier(AccessibilityDragPointModifier.self)
        registerViewModifier(AccessibilityDropPointModifier.self)
        registerViewModifier(GroupBoxStyleModifier.self)
        registerViewModifier(TextEditorStyleModifier.self)
        registerViewModifier(TextSelectionModifier.self)
        #endif

        #if !os(macOS)
        registerViewModifier(FullScreenCoverModifier.self)
        #endif

        #if !os(tvOS) && !os(watchOS)
        registerViewModifier(PopoverModifier.self)
        #endif

        #if !os(visionOS)
        registerViewModifier(DialogIconModifier.self)
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *) {
            registerViewModifier(GlassEffectModifier.self)
            registerViewModifier(GlassEffectIDModifier.self)
            registerViewModifier(GlassEffectTransitionModifier.self)
            registerViewModifier(GlassEffectUnionModifier.self)
        }
        registerViewModifier(HandGestureShortcutModifier.self)
        registerViewModifier(ScrollDismissesKeyboardModifier.self)
        #endif

        #if os(iOS)
        if #available(iOS 18.0, *) {
            registerViewModifier(DefaultAdaptableTabBarPlacementModifier.self)
        }
        registerViewModifier(DefersSystemGesturesModifier.self)
        registerViewModifier(TabViewBottomAccessoryModifier.self)
        #endif

        #if os(iOS) || os(visionOS)
        registerViewModifier(StatusBarHiddenModifier.self)
        if #available(iOS 18.1, visionOS 2.1, *) {
            registerViewModifier(DocumentBrowserContextMenuModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(visionOS)
        if #available(iOS 17.5, macOS 14.0, visionOS 26.2, *) {
            registerViewModifier(OnPencilDoubleTapModifier.self)
            registerViewModifier(OnPencilSqueezeModifier.self)
        }
        registerViewModifier(AllowsWindowActivationEventsModifier.self)
        registerViewModifier(DisclosureGroupStyleModifier.self)
        registerViewModifier(SystemModifier<DraggableModifier>.self)
        registerViewModifier(SystemModifier<DropDestinationModifier>.self)
        registerViewModifier(FileDialogBrowserOptionsModifier.self)
        registerViewModifier(FileDialogURLEnabledModifier.self)
        registerViewModifier(KeyboardShortcutModifier.self)
        registerViewModifier(SystemModifier<OnDragModifier>.self)
        registerViewModifier(SystemModifier<OnDropModifier>.self)
        if #available(iOS 16.0, macOS 26.0, *) {
            registerViewModifier(FindDisabledModifier.self)
            registerViewModifier(FindNavigatorModifier.self)
            registerViewModifier(ReplaceDisabledModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
        registerViewModifier(OnKeyPressModifier.self)
        registerViewModifier(SearchScopesModifier.self)
        #endif

        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            registerViewModifier(LineHeightModifier.self)
            registerViewModifier(TextInputFormattingControlVisibilityModifier.self)
        }

        #if !os(watchOS)
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, visionOS 26.0, *) {
            registerViewModifier(RealityViewLayoutBehaviorModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS)
        registerViewModifier(RealityViewCameraControlsModifier.self)
        #endif

        #if os(visionOS)
        registerViewModifier(CameraAnchorModifier.self)
        registerViewModifier(HandPointerBehaviorModifier.self)
        registerViewModifier(HoverEffectGroupModifier.self)
        registerViewModifier(OnGeometryChange3DModifier.self)
        registerViewModifier(OnImmersionChangeModifier.self)
        registerViewModifier(Padding3DModifier.self)
        registerViewModifier(PerspectiveRotationEffectModifier.self)
        registerViewModifier(PreferredSurroundingsEffectModifier.self)
        registerViewModifier(Transform3DEffectModifier.self)
        registerViewModifier(UpperLimbVisibilityModifier.self)
        registerViewModifier(VolumeBaseplateVisibilityModifier.self)
        if #available(visionOS 26.0, *) {
            registerViewModifier(AspectRatio3DModifier.self)
            registerViewModifier(BreakthroughEffectModifier.self)
            registerViewModifier(ManipulableModifier.self)
            registerViewModifier(ManipulationGestureModifier.self)
            registerViewModifier(PreferredWindowClippingMarginsModifier.self)
            registerViewModifier(PresentationBreakthroughEffectModifier.self)
            registerViewModifier(Rotation3DLayoutModifier.self)
            registerViewModifier(ScaledToFill3DModifier.self)
            registerViewModifier(ScaledToFit3DModifier.self)
            registerViewModifier(SpatialOverlayModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS)
        if #available(iOS 26.0, macOS 26.0, *) {
            registerViewModifier(SharedBackgroundVisibilityModifier.self)
        }
        #endif
        if #available(iOS 27.0, macOS 26.1, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            registerViewModifier(VisibilityPriorityModifier.self)
        }
        if #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            registerViewModifier(ContentMarginsRemovedModifier.self)
            registerViewModifier(DefaultSectionExpansionModifier.self)
            registerViewModifier(DefaultTabBarPlacementModifier.self)
            registerViewModifier(PresentationPlacementModifier.self)
            registerViewModifier(TextInputBorderShapeModifier.self)
            registerViewModifier(ToolbarMinimizationBehaviorModifier.self)
            registerViewModifier(ToolbarMinimizationRestorationModifier.self)
            registerViewModifier(ToolbarMinimizationSafeAreaAdjustmentModifier.self)
        }

        #if !os(tvOS)
        if #available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            registerViewModifier(SwipeActionsContainerModifier.self)
        }
        #endif

        #if os(iOS)
        if #available(iOS 27.0, *) {
            registerViewModifier(DocumentLaunchSubtitleModifier.self)
            registerViewModifier(DocumentLaunchTitleModifier.self)
        }
        #endif

        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 27.0, *) {
            registerViewModifier(SceneAccessoryModifier.self)
        }
        #endif

        #if os(iOS) || os(visionOS)
        if #available(iOS 27.0, visionOS 27.0, *) {
            registerViewModifier(ToolbarOverflowMenuModifier.self)
        }
        #endif

        // They need Xcode 27.1.
        #if canImport(SwiftUI, _version: 8.1)
        if #available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *) {
            registerViewModifier(ArrangementViewStyleModifier.self)
            registerViewModifier(AxisBehaviorModifier.self)
            registerViewModifier(OnHingeChangeModifier.self)
            registerViewModifier(OverlayArrangementEdgeModifier.self)
            registerViewModifier(SplitArrangementFixedLayoutSizeModifier.self)
            registerViewModifier(SplitArrangementLayoutRatioModifier.self)
            registerViewModifier(SplitArrangementLayoutSizeModifier.self)
            registerViewModifier(ToolbarVerticalBehaviorModifier.self)
            registerViewModifier(ToolbarVerticalCompressionBehaviorModifier.self)
        }
        #endif

        // It needs Xcode 27.2.
        #if os(iOS) && compiler(>=6.4.2)
        if #available(iOS 27.2, *) {
            registerViewModifier(ToolbarTitleAlignmentModifier.self)
        }
        #endif

        // They need Xcode 27.3.
        #if compiler(>=6.4.4)
        if #available(iOS 27.3, macOS 27.3, tvOS 27.3, watchOS 27.3, visionOS 27.3, *) {
            registerViewModifier(ToolbarContainerBehaviorModifier.self)
        }
        #if !os(tvOS)
        if #available(iOS 27.3, macOS 27.3, watchOS 27.3, visionOS 27.3, *) {
            registerViewModifier(ScrollGestureAxisLockModifier.self)
        }
        #endif
        #if os(macOS)
        if #available(macOS 27.3, *) {
            registerViewModifier(DirectTouchSystemGesturesDisabledModifier.self)
        }
        #endif
        #endif

        #if os(iOS) || os(macOS) || os(visionOS)
        if #available(iOS 27.0, macOS 26.0, visionOS 27.0, *) {
            registerViewModifier(DragConfigurationModifier.self)
            registerViewModifier(SystemModifier<DragContainerModifier>.self)
            registerViewModifier(DragContainerSelectionModifier.self)
            registerViewModifier(DropConfigurationModifier.self)
            registerViewModifier(OnDragSessionUpdatedModifier.self)
            registerViewModifier(OnDropSessionUpdatedModifier.self)
        }
        #endif

        #if os(macOS)
        if #available(macOS 26.0, *) {
            registerViewModifier(DragPreviewsFormationModifier.self)
            registerViewModifier(DropPreviewsFormationModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS)
        registerViewModifier(InspectorColumnWidthModifier.self)
        if #available(iOS 17.0, macOS 14.0, *) {
            registerViewModifier(InspectorModifier.self)
        }
        if #available(iOS 26.0, macOS 11.0, *) {
            registerViewModifier(NavigationSubtitleModifier.self)
        }
        if #available(iOS 26.0, macOS 26.0, *) {
            registerViewModifier(TabViewSearchActivationModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, visionOS 1.0, *) {
            registerViewModifier(OnContinuousHoverModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS)
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *) {
            registerViewModifier(ScrollEdgeEffectHiddenModifier.self)
            registerViewModifier(ScrollEdgeEffectStyleModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(watchOS) || os(visionOS)
        registerViewModifier(SystemModifier<PhotosPickerModifier>.self)
        if #available(iOS 26.0, macOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            registerViewModifier(SliderThumbVisibilityModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(visionOS)
        registerViewModifier(PhotosPickerAccessoryVisibilityModifier.self)
        registerViewModifier(PhotosPickerDisabledCapabilitiesModifier.self)
        registerViewModifier(PhotosPickerStyleModifier.self)
        if #available(iOS 27.0, macOS 27.0, visionOS 27.0, *) {
            registerViewModifier(PhotosPickerMetadataOptionsModifier.self)
            registerViewModifier(PhotosPickerSearchTextModifier.self)
        }
        // They need Xcode 27.3.
        #if compiler(>=6.4.4)
        if #available(iOS 27.3, macOS 27.3, visionOS 27.3, *) {
            registerViewModifier(PhotosPickerAspectRatioModifier.self)
            registerViewModifier(PhotosPickerAutomaticDismissDisabledModifier.self)
            registerViewModifier(PhotosPickerButtonTypeModifier.self)
            registerViewModifier(PhotosPickerContainerIdentifierModifier.self)
            registerViewModifier(PhotosPickerOnPrimaryActionModifier.self)
            registerViewModifier(PhotosPickerOnSecondaryActionModifier.self)
            registerViewModifier(PhotosPickerPromptModifier.self)
            registerViewModifier(PhotosPickerTitleModifier.self)
        }
        #endif
        #endif

        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
        if #available(iOS 18.0, macOS 15.0, tvOS 18.0, visionOS 2.0, watchOS 11.0, *) {
            registerViewModifier(OnScrollPhaseChangeModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(visionOS)
        registerViewModifier(BadgeModifier.self)
        registerViewModifier(BadgeProminenceModifier.self)
        registerViewModifier(FileDialogConfirmationLabelModifier.self)
        registerViewModifier(FileDialogCustomizationIDModifier.self)
        registerViewModifier(FileDialogDefaultDirectoryModifier.self)
        registerViewModifier(FileDialogImportsUnresolvedAliasesModifier.self)
        registerViewModifier(FileDialogMessageModifier.self)
        registerViewModifier(FileExporterFilenameLabelModifier.self)
        registerViewModifier(SystemModifier<FileExporterModifier>.self)
        registerViewModifier(SystemModifier<FileImporterModifier>.self)
        registerViewModifier(SystemModifier<FileMoverModifier>.self)
        registerViewModifier(ListRowSeparatorModifier.self)
        registerViewModifier(ListRowSeparatorTintModifier.self)
        registerViewModifier(ListSectionSeparatorModifier.self)
        registerViewModifier(ListSectionSeparatorTintModifier.self)
        registerViewModifier(OnHoverModifier.self)
        registerViewModifier(PaletteSelectionEffectModifier.self)
        registerViewModifier(SectionActionsModifier.self)
        registerViewModifier(TabViewSidebarBottomBarModifier.self)
        registerViewModifier(TableColumnHeadersModifier.self)
        if #available(iOS 16.0, macOS 12.0, visionOS 1.0, *) {
            registerViewModifier(TableStyleModifier.self)
        }
        if #available(iOS 18.0, macOS 15.0, visionOS 2.0, *) {
            registerViewModifier(SearchFocusedModifier.self)
            registerViewModifier(TabViewCustomizationModifier.self)
        }
        if #available(iOS 18.0, macOS 15.0, visionOS 2.4, *) {
            registerViewModifier(WritingToolsBehaviorModifier.self)
        }
        #endif

        registerViewModifier(TextContentTypeModifier.self)

        #if os(iOS) || os(visionOS)
        registerViewModifier(SearchDictationBehaviorModifier.self)
        #endif

        #if !os(macOS)
        registerViewModifier(TextInputAutocapitalizationModifier.self)
        #endif

        #if os(iOS) || os(tvOS) || os(visionOS)
        registerViewModifier(AutocapitalizationModifier.self)
        registerViewModifier(KeyboardTypeModifier.self)
        registerViewModifier(HoverEffectDisabledModifier.self)
        registerViewModifier(ListRowSpacingModifier.self)
        registerViewModifier(NavigationBarItemsModifier.self)
        if #available(iOS 13.4, tvOS 16.0, *) {
            registerViewModifier(DefaultHoverEffectModifier.self)
            registerViewModifier(HoverEffectModifier.self)
        }
        #endif

        #if os(iOS) || os(watchOS) || os(visionOS)
        registerViewModifier(ListSectionSpacingModifier.self)
        #endif

        #if os(iOS) || os(watchOS) || os(visionOS)
        registerViewModifier(NavigationBarTitleDisplayModeModifier.self)
        #endif

        #if os(macOS) || os(watchOS)
        registerViewModifier(DialogSeverityModifier.self)
        #endif

        #if os(macOS) || os(visionOS)
        registerViewModifier(PointerStyleModifier.self)
        #endif

        #if os(iOS)
        registerViewModifier(OnCameraCaptureEventModifier.self)
        #endif

        #if os(iOS) || os(macOS) || os(visionOS)
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            registerViewModifier(SearchSelectionModifier.self)
        }
        #endif

        #if os(macOS)
        registerViewModifier(AlternatingRowBackgroundsModifier.self)
        registerViewModifier(PointerVisibilityModifier.self)
        if #available(macOS 13.0, *) {
            registerViewModifier(PresentedWindowStyleModifier.self)
        }
        #endif

        #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
        registerViewModifier(IndexViewStyleModifier.self)
        registerViewModifier(NavigationBarHiddenModifier.self)
        registerViewModifier(NavigationBarTitleModifier.self)
        #endif

        #if os(iOS) || os(visionOS)
        registerViewModifier(ListSectionMarginsModifier.self)
        registerViewModifier(StatusBarModifier.self)
        #endif

        #if os(iOS) || os(visionOS) || os(watchOS)
        if #available(iOS 26.0, visionOS 26.0, watchOS 26.0, *) {
            registerViewModifier(ListSectionIndexVisibilityModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS)
        if #available(iOS 27.0, macOS 15.0, *) {
            registerViewModifier(SystemModifier<CopyableModifier>.self)
            registerViewModifier(SystemModifier<CuttableModifier>.self)
            registerViewModifier(DismissalConfirmationDialogModifier.self)
            registerViewModifier(SystemModifier<PasteDestinationModifier>.self)
        }
        #endif

        #if os(macOS)
        registerViewModifier(DialogPreventsAppTerminationModifier.self)
        registerViewModifier(HorizontalRadioGroupLayoutModifier.self)
        registerViewModifier(ModifierKeyAlternateModifier.self)
        registerViewModifier(OnCommandModifier.self)
        registerViewModifier(OnDeleteCommandModifier.self)
        registerViewModifier(PresentationPreventsAppTerminationModifier.self)
        registerViewModifier(PresentedWindowToolbarStyleModifier.self)
        registerViewModifier(TextInputCompletionModifier.self)
        registerViewModifier(TextInputSuggestionsModifier.self)
        registerViewModifier(OnModifierKeysChangedModifier.self)
        registerViewModifier(TouchBarModifier.self)
        registerViewModifier(TouchBarCustomizationLabelModifier.self)
        registerViewModifier(TouchBarItemPresenceModifier.self)
        registerViewModifier(TouchBarItemPrincipalModifier.self)
        registerViewModifier(WindowDismissBehaviorModifier.self)
        registerViewModifier(WindowFullScreenBehaviorModifier.self)
        registerViewModifier(WindowMinimizeBehaviorModifier.self)
        registerViewModifier(WindowResizeBehaviorModifier.self)
        registerViewModifier(SystemModifier<ExportableToServicesModifier>.self)
        registerViewModifier(SystemModifier<ExportsItemProvidersModifier>.self)
        registerViewModifier(SystemModifier<ImportableFromServicesModifier>.self)
        registerViewModifier(SystemModifier<ImportsItemProvidersModifier>.self)
        registerViewModifier(SystemModifier<OnCopyCommandModifier>.self)
        registerViewModifier(SystemModifier<OnCutCommandModifier>.self)
        registerViewModifier(SystemModifier<OnPasteCommandModifier>.self)
        if #available(macOS 14.0, *) {
            registerViewModifier(ToolbarItemHiddenModifier.self)
        }
        if #available(macOS 26.0, *) {
            registerViewModifier(WindowResizeAnchorModifier.self)
        }
        #endif

        #if os(macOS) || os(tvOS)
        registerViewModifier(FocusSectionModifier.self)
        registerViewModifier(OnExitCommandModifier.self)
        registerViewModifier(OnMoveCommandModifier.self)
        #endif

        #if os(macOS) || os(tvOS) || os(watchOS)
        registerViewModifier(FocusScopeModifier.self)
        registerViewModifier(PrefersDefaultFocusModifier.self)
        #endif

        #if os(tvOS)
        registerViewModifier(OnPlayPauseCommandModifier.self)
        registerViewModifier(SystemModifier<ContinuityDevicePickerModifier>.self)
        registerViewModifier(OnLongTouchGestureModifier.self)
        registerViewModifier(PageCommandModifier.self)
        #endif

        #if os(visionOS)
        registerViewModifier(GlassBackgroundEffectModifier.self)
        registerViewModifier(SystemModifier<ImmersiveEnvironmentPickerModifier>.self)
        registerViewModifier(OrnamentModifier.self)
        if #available(visionOS 1.0, *) {
            registerViewModifier(ListRowHoverEffectDisabledModifier.self)
            registerViewModifier(ListRowHoverEffectModifier.self)
        }
        if #available(visionOS 2.0, *) {
            registerViewModifier(OnVolumeViewpointChangeModifier.self)
            registerViewModifier(SupportedVolumeViewpointsModifier.self)
        }
        if #available(visionOS 26.0, *) {
            registerViewModifier(ContentCaptureProtectedModifier.self)
            registerViewModifier(OnWorldRecenterModifier.self)
        }
        #endif

        #if os(watchOS)
        registerViewModifier(AccessibilityQuickActionModifier.self)
        registerViewModifier(DefaultWheelPickerItemHeightModifier.self)
        registerViewModifier(DigitalCrownAccessoryModifier.self)
        registerViewModifier(DigitalCrownRotationModifier.self)
        registerViewModifier(ListRowPlatterColorModifier.self)
        registerViewModifier(ToolbarForegroundStyleModifier.self)
        #endif
    }

    private func registerBuiltInTextModifiers() {
        registerTextModifier(BaselineOffsetModifier.self)
        registerTextModifier(BoldModifier.self)
        registerTextModifier(FontDesignModifier.self)
        registerTextModifier(FontModifier.self)
        registerTextModifier(FontWeightModifier.self)
        registerTextModifier(FontWidthModifier.self)
        registerTextModifier(ForegroundColorModifier.self)
        registerTextModifier(ForegroundStyleModifier.self)
        registerTextModifier(ItalicModifier.self)
        registerTextModifier(KerningModifier.self)
        registerTextModifier(MonospacedDigitModifier.self)
        registerTextModifier(MonospacedModifier.self)
        registerTextModifier(StrikethroughModifier.self)
        registerTextModifier(TextVariantModifier.self)
        registerTextModifier(TrackingModifier.self)
        registerTextModifier(UnderlineModifier.self)
    }

    private func registerBuiltInImageModifiers() {
        registerImageModifier(AntialiasedModifier.self)
        registerImageModifier(InterpolationModifier.self)
        registerImageModifier(RenderingModeModifier.self)
        registerImageModifier(ResizableModifier.self)
        registerImageModifier(SymbolRenderingModeModifier.self)
    }

    private func registerBuiltInShapeModifiers() {
        registerShapeModifier(FillModifier.self)
        registerShapeModifier(IntersectionShapeModifier.self)
        registerShapeModifier(LineIntersectionShapeModifier.self)
        registerShapeModifier(LineSubtractionShapeModifier.self)
        registerShapeModifier(OffsetShapeModifier.self)
        registerShapeModifier(RotationShapeModifier.self)
        registerShapeModifier(ScaleShapeModifier.self)
        registerShapeModifier(SizeShapeModifier.self)
        registerShapeModifier(StrokeBorderModifier.self)
        registerShapeModifier(StrokeModifier.self)
        registerShapeModifier(SubtractingShapeModifier.self)
        registerShapeModifier(SymmetricDifferenceShapeModifier.self)
        registerShapeModifier(TransformShapeModifier.self)
        registerShapeModifier(TrimModifier.self)
        registerShapeModifier(UnionShapeModifier.self)
    }
}
