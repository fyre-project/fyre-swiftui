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
        registerInheritedModifier(AccentColorModifier.self)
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
        registerInheritedModifier(AllowsTighteningModifier.self)
        registerViewModifier(AnimationModifier.self)
        registerViewModifier(AspectRatioModifier.self)
        registerInheritedModifier(AutocorrectionDisabledModifier.self)
        registerViewModifier(BackgroundModifier.self)
        registerInheritedModifier(BaselineOffsetModifier.self)
        registerViewModifier(BlendModeModifier.self)
        registerViewModifier(BlurModifier.self)
        registerInheritedModifier(BoldModifier.self)
        registerViewModifier(BorderModifier.self)
        registerViewModifier(BrightnessModifier.self)
        registerInheritedModifier(ButtonBorderShapeModifier.self)
        registerInheritedModifier(ButtonRepeatBehaviorModifier.self)
        registerInheritedModifier(ButtonStyleModifier.self)
        registerViewModifier(ClipShapeModifier.self)
        registerViewModifier(ClippedModifier.self)
        registerViewModifier(ColorInvertModifier.self)
        registerViewModifier(ColorMultiplyModifier.self)
        registerInheritedModifier(ColorSchemeModifier.self)
        registerViewModifier(CompositingGroupModifier.self)
        registerViewModifier(ConfirmationDialogModifier.self)
        registerViewModifier(ContainerRelativeFrameModifier.self)
        registerInheritedModifier(ContainerShapeModifier.self)
        registerViewModifier(ContentShapeModifier.self)
        registerInheritedModifier(ContentTransitionModifier.self)
        #if !os(watchOS)
        registerViewModifier(ContextMenuModifier.self)
        #endif
        registerViewModifier(ContrastModifier.self)
        registerInheritedModifier(ControlSizeModifier.self)
        registerViewModifier(CornerRadiusModifier.self)
        registerViewModifier(DeleteDisabledModifier.self)
        registerInheritedModifier(DialogSuppressionToggleModifier.self)
        registerInheritedModifier(DisableAutocorrectionModifier.self)
        registerInheritedModifier(DisabledModifier.self)
        registerViewModifier(DrawingGroupModifier.self)
        registerInheritedModifier(DynamicTypeSizeModifier.self)
        registerViewModifier(EdgesIgnoringSafeAreaModifier.self)
        registerInheritedModifier(EnvironmentModifier.self)
        registerViewModifier(EquatableModifier.self)
        registerViewModifier(FixedSizeModifier.self)
        registerViewModifier(FlipsForRightToLeftLayoutDirectionModifier.self)
        registerViewModifier(FocusableModifier.self)
        registerViewModifier(FocusedModifier.self)
        registerInheritedModifier(FontDesignModifier.self)
        registerInheritedModifier(FontModifier.self)
        registerInheritedModifier(FontWeightModifier.self)
        registerInheritedModifier(FontWidthModifier.self)
        registerInheritedModifier(ForegroundColorModifier.self)
        registerInheritedModifier(ForegroundStyleModifier.self)
        registerInheritedModifier(FormStyleModifier.self)
        registerViewModifier(FrameModifier.self)
        registerViewModifier(GeometryGroupModifier.self)
        registerViewModifier(GestureModifier.self)
        registerViewModifier(GrayscaleModifier.self)
        registerViewModifier(GridCellAnchorModifier.self)
        registerViewModifier(GridCellColumnsModifier.self)
        registerViewModifier(GridCellUnsizedAxesModifier.self)
        registerViewModifier(GridColumnAlignmentModifier.self)
        registerInheritedModifier(HeaderProminenceModifier.self)
        registerViewModifier(HelpModifier.self)
        registerViewModifier(HiddenModifier.self)
        registerViewModifier(HighPriorityGestureModifier.self)
        registerViewModifier(HueRotationModifier.self)
        registerViewModifier(IdModifier.self)
        registerViewModifier(IgnoresSafeAreaModifier.self)
        registerInheritedModifier(ImageScaleModifier.self)
        registerViewModifier(InteractiveDismissDisabledModifier.self)
        registerViewModifier(InvalidatableContentModifier.self)
        registerInheritedModifier(ItalicModifier.self)
        registerViewModifier(SystemModifier<ItemProviderModifier>.self)
        registerInheritedModifier(KerningModifier.self)
        registerInheritedModifier(LabelStyleModifier.self)
        registerInheritedModifier(LabeledContentStyleModifier.self)
        registerInheritedModifier(LabelsHiddenModifier.self)
        registerInheritedModifier(LabelsVisibilityModifier.self)
        registerViewModifier(LayoutDirectionBehaviorModifier.self)
        registerViewModifier(LayoutPriorityModifier.self)
        registerInheritedModifier(LineLimitModifier.self)
        registerInheritedModifier(LineSpacingModifier.self)
        registerViewModifier(ListItemTintModifier.self)
        registerViewModifier(ListRowBackgroundModifier.self)
        registerViewModifier(ListRowInsetsModifier.self)
        registerInheritedModifier(ListStyleModifier.self)
        registerViewModifier(LuminanceToAlphaModifier.self)
        registerViewModifier(MaskModifier.self)
        registerViewModifier(MatchedGeometryEffectModifier.self)
        registerInheritedModifier(MaterialActiveAppearanceModifier.self)
        registerInheritedModifier(MenuActionDismissBehaviorModifier.self)
        registerInheritedModifier(MinimumScaleFactorModifier.self)
        registerInheritedModifier(MonospacedDigitModifier.self)
        registerInheritedModifier(MonospacedModifier.self)
        registerViewModifier(MoveDisabledModifier.self)
        registerInheritedModifier(MultilineTextAlignmentModifier.self)
        registerViewModifier(NavigationBarBackButtonHiddenModifier.self)
        registerViewModifier(NavigationDestinationModifier.self)
        registerViewModifier(SystemModifier<NavigationDocumentModifier>.self)
        registerInheritedModifier(NavigationLinkIndicatorVisibilityModifier.self)
        registerViewModifier(NavigationSplitViewColumnWidthModifier.self)
        registerInheritedModifier(NavigationSplitViewStyleModifier.self)
        registerViewModifier(NavigationTitleModifier.self)
        registerViewModifier(NavigationTransitionModifier.self)
        registerInheritedModifier(NavigationViewStyleModifier.self)
        registerViewModifier(OffsetModifier.self)
        registerViewModifier(OnAppearModifier.self)
        registerViewModifier(OnChangeModifier.self)
        registerViewModifier(OnDeleteModifier.self)
        registerViewModifier(OnDisappearModifier.self)
        registerViewModifier(OnGeometryChangeModifier.self)
        registerViewModifier(OnInsertModifier.self)
        registerViewModifier(OnMoveModifier.self)
        registerViewModifier(OnScrollVisibilityChangeModifier.self)
        registerInheritedModifier(OnSubmitModifier.self)
        registerViewModifier(OnTapGestureModifier.self)
        registerViewModifier(OpacityModifier.self)
        registerViewModifier(OverlayModifier.self)
        registerViewModifier(PaddingModifier.self)
        registerInheritedModifier(PickerStyleModifier.self)
        registerViewModifier(PositionModifier.self)
        registerViewModifier(PreferredColorSchemeModifier.self)
        registerViewModifier(PresentationBackgroundInteractionModifier.self)
        registerViewModifier(PresentationBackgroundModifier.self)
        registerViewModifier(PresentationCompactAdaptationModifier.self)
        registerViewModifier(PresentationContentInteractionModifier.self)
        registerViewModifier(PresentationCornerRadiusModifier.self)
        registerViewModifier(PresentationDragIndicatorModifier.self)
        registerViewModifier(PresentationSizingModifier.self)
        registerInheritedModifier(PrivacySensitiveModifier.self)
        registerInheritedModifier(ProgressViewStyleModifier.self)
        registerViewModifier(ProjectionEffectModifier.self)
        registerInheritedModifier(RedactedModifier.self)
        registerInheritedModifier(RefreshableModifier.self)
        registerViewModifier(Rotation3DEffectModifier.self)
        registerViewModifier(RotationEffectModifier.self)
        registerViewModifier(SafeAreaInsetModifier.self)
        registerViewModifier(SaturationModifier.self)
        registerViewModifier(ScaleEffectModifier.self)
        registerViewModifier(ScaledToFillModifier.self)
        registerViewModifier(ScaledToFitModifier.self)
        registerViewModifier(ScenePaddingModifier.self)
        registerInheritedModifier(ScrollDisabledModifier.self)
        registerInheritedModifier(ScrollIndicatorsFlashModifier.self)
        registerInheritedModifier(ScrollInputBehaviorModifier.self)
        registerViewModifier(SearchCompletionModifier.self)
        registerViewModifier(SearchModifier.self)
        registerInheritedModifier(SearchPresentationToolbarBehaviorModifier.self)
        registerViewModifier(SearchableModifier.self)
        registerViewModifier(SelectionDisabledModifier.self)
        registerViewModifier(ShadowModifier.self)
        registerViewModifier(SheetModifier.self)
        registerInheritedModifier(SignInWithAppleButtonStyleModifier.self)
        registerViewModifier(SimultaneousGestureModifier.self)
        registerInheritedModifier(SpeechAdjustedPitchModifier.self)
        registerInheritedModifier(SpeechAlwaysIncludesPunctuationModifier.self)
        registerInheritedModifier(SpeechAnnouncementsQueuedModifier.self)
        registerInheritedModifier(SpeechSpellsOutCharactersModifier.self)
        registerInheritedModifier(StrikethroughModifier.self)
        registerInheritedModifier(SubmitLabelModifier.self)
        registerInheritedModifier(SubmitScopeModifier.self)
        registerInheritedModifier(SymbolEffectsRemovedModifier.self)
        registerInheritedModifier(SymbolRenderingModeModifier.self)
        registerInheritedModifier(SymbolVariantModifier.self)
        registerViewModifier(TabItemModifier.self)
        registerViewModifier(TabPlacementModifier.self)
        registerInheritedModifier(TabViewStyleModifier.self)
        registerViewModifier(TaskModifier.self)
        registerInheritedModifier(TextCaseModifier.self)
        registerInheritedModifier(TextFieldStyleModifier.self)
        registerInheritedModifier(TextScaleModifier.self)
        registerInheritedModifier(TextSelectionAffinityModifier.self)
        registerInheritedModifier(TintModifier.self)
        registerInheritedModifier(ToggleStyleModifier.self)
        registerViewModifier(ToolbarBackgroundModifier.self)
        registerViewModifier(ToolbarBackgroundVisibilityModifier.self)
        registerViewModifier(ToolbarColorSchemeModifier.self)
        registerViewModifier(ToolbarModifier.self)
        registerViewModifier(ToolbarRoleModifier.self)
        registerViewModifier(ToolbarTitleDisplayModeModifier.self)
        registerViewModifier(ToolbarTitleMenuModifier.self)
        registerViewModifier(ToolbarVisibilityModifier.self)
        registerInheritedModifier(TrackingModifier.self)
        registerViewModifier(TransformEffectModifier.self)
        registerViewModifier(TransitionModifier.self)
        registerInheritedModifier(TruncationModeModifier.self)
        registerViewModifier(TypeSelectEquivalentModifier.self)
        registerInheritedModifier(TypesettingLanguageModifier.self)
        registerInheritedModifier(UnderlineModifier.self)
        registerInheritedModifier(UnredactedModifier.self)
        registerViewModifier(SystemModifier<UserActivityModifier>.self)
        registerViewModifier(ZIndexModifier.self)

        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
            registerViewModifier(PersistentSystemOverlaysModifier.self)
            registerInheritedModifier(RenameActionModifier.self)
            registerInheritedModifier(ScrollIndicatorsModifier.self)
            registerViewModifier(SearchSuggestionsModifier.self)
        }

        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *) {
            registerViewModifier(PresentationDetentsModifier.self)
        }

        if #available(iOS 16.4, macOS 13.3, tvOS 16.4, watchOS 9.4, *) {
            registerInheritedModifier(ScrollBounceBehaviorModifier.self)
        }

        if #available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *) {
            registerInheritedModifier(ContentMarginsModifier.self)
            registerViewModifier(KeyframeAnimatorModifier.self)
            registerViewModifier(PhaseAnimatorModifier.self)
            registerViewModifier(SafeAreaPaddingModifier.self)
            registerInheritedModifier(ScrollClipDisabledModifier.self)
            registerViewModifier(ScrollPositionModifier.self)
            registerInheritedModifier(ScrollTargetBehaviorModifier.self)
            registerViewModifier(ScrollTargetLayoutModifier.self)
            registerViewModifier(ScrollTransitionModifier.self)
            registerInheritedModifier(SymbolEffectModifier.self)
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
            registerInheritedModifier(WritingToolsAffordanceVisibilityModifier.self)
        }

        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            registerViewModifier(AccessibilityDefaultFocusModifier.self)
            registerViewModifier(AssistiveAccessNavigationIconModifier.self)
            registerViewModifier(BackgroundExtensionEffectModifier.self)
            registerInheritedModifier(ButtonSizingModifier.self)
            registerViewModifier(ContainerCornerOffsetModifier.self)
            registerInheritedModifier(LabelIconToTitleSpacingModifier.self)
            registerInheritedModifier(LabelReservedIconWidthModifier.self)
            registerViewModifier(OnInteractiveResizeChangeModifier.self)
            registerViewModifier(SafeAreaBarModifier.self)
            registerInheritedModifier(SearchToolbarBehaviorModifier.self)
            registerViewModifier(SectionIndexLabelModifier.self)
            registerInheritedModifier(SymbolColorRenderingModeModifier.self)
            registerImageModifier(SymbolColorRenderingModeModifier.self)
            registerInheritedModifier(SymbolVariableValueModeModifier.self)
            registerImageModifier(SymbolVariableValueModeModifier.self)
            registerInheritedModifier(TabBarMinimizeBehaviorModifier.self)
            registerInheritedModifier(WritingDirectionModifier.self)
        }

        registerInheritedModifier(BackgroundStyleModifier.self)
        registerViewModifier(ContainerBackgroundModifier.self)
        registerViewModifier(CoordinateSpaceModifier.self)
        registerViewModifier(CustomizationIDModifier.self)
        registerViewModifier(DefaultFocusModifier.self)
        registerInheritedModifier(DefaultScrollAnchorModifier.self)
        registerInheritedModifier(FocusEffectDisabledModifier.self)
        registerInheritedModifier(InteractionActivityTrackingTagModifier.self)
        registerInheritedModifier(MenuOrderModifier.self)
        registerViewModifier(OnLongPressGestureModifier.self)
        registerInheritedModifier(SpringLoadingBehaviorModifier.self)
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
        registerInheritedModifier(AllowedDynamicRangeModifier.self)
        registerImageModifier(AllowedDynamicRangeModifier.self)
        registerViewModifier(ColorEffectModifier.self)
        registerViewModifier(DistortionEffectModifier.self)
        registerViewModifier(LayerEffectModifier.self)
        if #available(iOS 18.0, macOS 15.0, tvOS 27.0, visionOS 2.0, *) {
            registerInheritedModifier(TabViewSidebarFooterModifier.self)
            registerInheritedModifier(TabViewSidebarHeaderModifier.self)
        }
        #endif

        #if !os(watchOS)
        registerInheritedModifier(ControlGroupStyleModifier.self)
        registerInheritedModifier(MenuIndicatorModifier.self)
        registerInheritedModifier(MenuStyleModifier.self)
        registerViewModifier(SectionActionsModifier.self)
        #endif

        #if !os(tvOS)
        registerInheritedModifier(DatePickerStyleModifier.self)
        registerInheritedModifier(GaugeStyleModifier.self)
        registerInheritedModifier(ScrollContentBackgroundModifier.self)
        #endif

        #if !os(tvOS) && !os(watchOS)
        registerViewModifier(AccessibilityDragPointModifier.self)
        registerViewModifier(AccessibilityDropPointModifier.self)
        registerInheritedModifier(GroupBoxStyleModifier.self)
        registerInheritedModifier(TextEditorStyleModifier.self)
        registerInheritedModifier(TextSelectionModifier.self)
        #endif

        #if !os(macOS)
        registerViewModifier(FullScreenCoverModifier.self)
        #endif

        #if !os(tvOS) && !os(watchOS)
        registerViewModifier(PopoverModifier.self)
        #endif

        #if !os(visionOS)
        registerInheritedModifier(DialogIconModifier.self)
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *) {
            registerViewModifier(GlassEffectModifier.self)
            registerViewModifier(GlassEffectIDModifier.self)
            registerViewModifier(GlassEffectTransitionModifier.self)
            registerViewModifier(GlassEffectUnionModifier.self)
        }
        registerInheritedModifier(HandGestureShortcutModifier.self)
        registerInheritedModifier(ScrollDismissesKeyboardModifier.self)
        #endif

        #if os(iOS)
        if #available(iOS 18.0, *) {
            registerInheritedModifier(DefaultAdaptableTabBarPlacementModifier.self)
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
        registerInheritedModifier(AllowsWindowActivationEventsModifier.self)
        registerInheritedModifier(DisclosureGroupStyleModifier.self)
        registerViewModifier(SystemModifier<DraggableModifier>.self)
        registerViewModifier(SystemModifier<DropDestinationModifier>.self)
        registerInheritedModifier(FileDialogBrowserOptionsModifier.self)
        registerInheritedModifier(FileDialogURLEnabledModifier.self)
        registerInheritedModifier(KeyboardShortcutModifier.self)
        registerViewModifier(SystemModifier<OnDragModifier>.self)
        registerViewModifier(SystemModifier<OnDropModifier>.self)
        if #available(iOS 16.0, macOS 26.0, *) {
            registerInheritedModifier(FindDisabledModifier.self)
            registerInheritedModifier(FindNavigatorModifier.self)
            registerInheritedModifier(ReplaceDisabledModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
        registerInheritedModifier(OnKeyPressModifier.self)
        registerViewModifier(SearchScopesModifier.self)
        #endif

        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            registerInheritedModifier(LineHeightModifier.self)
            registerInheritedModifier(TextInputFormattingControlVisibilityModifier.self)
        }

        #if !os(watchOS)
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, visionOS 26.0, *) {
            registerInheritedModifier(RealityViewLayoutBehaviorModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS)
        registerInheritedModifier(RealityViewCameraControlsModifier.self)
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
            registerInheritedModifier(DefaultTabBarPlacementModifier.self)
            registerViewModifier(PresentationPlacementModifier.self)
            registerInheritedModifier(TextInputBorderShapeModifier.self)
            registerViewModifier(ToolbarMinimizationBehaviorModifier.self)
            registerViewModifier(ToolbarMinimizationRestorationModifier.self)
            registerViewModifier(ToolbarMinimizationSafeAreaAdjustmentModifier.self)
        }

        #if !os(tvOS)
        if #available(iOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            registerInheritedModifier(SwipeActionsContainerModifier.self)
        }
        #endif

        #if os(iOS)
        if #available(iOS 27.0, *) {
            registerInheritedModifier(DocumentLaunchSubtitleModifier.self)
            registerInheritedModifier(DocumentLaunchTitleModifier.self)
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
            registerInheritedModifier(ArrangementViewStyleModifier.self)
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
            registerInheritedModifier(ToolbarContainerBehaviorModifier.self)
        }
        #if !os(tvOS)
        if #available(iOS 27.3, macOS 27.3, watchOS 27.3, visionOS 27.3, *) {
            registerInheritedModifier(ScrollGestureAxisLockModifier.self)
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
            registerInheritedModifier(TabViewSearchActivationModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, visionOS 1.0, *) {
            registerViewModifier(OnContinuousHoverModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS)
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *) {
            registerInheritedModifier(ScrollEdgeEffectHiddenModifier.self)
            registerInheritedModifier(ScrollEdgeEffectStyleModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(watchOS) || os(visionOS)
        registerViewModifier(SystemModifier<PhotosPickerModifier>.self)
        if #available(iOS 26.0, macOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            registerInheritedModifier(SliderThumbVisibilityModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(visionOS)
        registerInheritedModifier(PhotosPickerAccessoryVisibilityModifier.self)
        registerInheritedModifier(PhotosPickerDisabledCapabilitiesModifier.self)
        registerInheritedModifier(PhotosPickerStyleModifier.self)
        if #available(iOS 27.0, macOS 27.0, visionOS 27.0, *) {
            registerInheritedModifier(PhotosPickerMetadataOptionsModifier.self)
            registerInheritedModifier(PhotosPickerSearchTextModifier.self)
        }
        // They need Xcode 27.3.
        #if compiler(>=6.4.4)
        if #available(iOS 27.3, macOS 27.3, visionOS 27.3, *) {
            registerInheritedModifier(PhotosPickerAspectRatioModifier.self)
            registerInheritedModifier(PhotosPickerAutomaticDismissDisabledModifier.self)
            registerInheritedModifier(PhotosPickerButtonTypeModifier.self)
            registerInheritedModifier(PhotosPickerContainerIdentifierModifier.self)
            registerInheritedModifier(PhotosPickerOnPrimaryActionModifier.self)
            registerInheritedModifier(PhotosPickerOnSecondaryActionModifier.self)
            registerInheritedModifier(PhotosPickerPromptModifier.self)
            registerInheritedModifier(PhotosPickerTitleModifier.self)
        }
        #endif
        #endif

        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
        if #available(iOS 18.0, macOS 15.0, tvOS 18.0, visionOS 2.0, watchOS 11.0, *) {
            registerViewModifier(OnScrollPhaseChangeModifier.self)
        }
        #endif

        #if os(iOS) || os(macOS) || os(visionOS)
        registerViewModifier(AlignmentModifier.self)
        registerViewModifier(DefaultVisibilityModifier.self)
        registerViewModifier(DisabledCustomizationBehaviorModifier.self)
        registerViewModifier(BadgeModifier.self)
        registerInheritedModifier(BadgeProminenceModifier.self)
        registerInheritedModifier(FileDialogConfirmationLabelModifier.self)
        registerInheritedModifier(FileDialogCustomizationIDModifier.self)
        registerInheritedModifier(FileDialogDefaultDirectoryModifier.self)
        registerInheritedModifier(FileDialogImportsUnresolvedAliasesModifier.self)
        registerInheritedModifier(FileDialogMessageModifier.self)
        registerInheritedModifier(FileExporterFilenameLabelModifier.self)
        registerViewModifier(SystemModifier<FileExporterModifier>.self)
        registerViewModifier(SystemModifier<FileImporterModifier>.self)
        registerViewModifier(SystemModifier<FileMoverModifier>.self)
        registerViewModifier(ListRowSeparatorModifier.self)
        registerViewModifier(ListRowSeparatorTintModifier.self)
        registerViewModifier(ListSectionSeparatorModifier.self)
        registerViewModifier(ListSectionSeparatorTintModifier.self)
        registerViewModifier(OnHoverModifier.self)
        registerInheritedModifier(PaletteSelectionEffectModifier.self)
        registerInheritedModifier(TabViewSidebarBottomBarModifier.self)
        registerInheritedModifier(TableColumnHeadersModifier.self)
        if #available(iOS 16.0, macOS 12.0, visionOS 1.0, *) {
            registerInheritedModifier(TableStyleModifier.self)
        }
        if #available(iOS 18.0, macOS 15.0, visionOS 2.0, *) {
            registerInheritedModifier(SearchFocusedModifier.self)
            registerInheritedModifier(TabViewCustomizationModifier.self)
            registerViewModifier(TabCustomizationBehaviorModifier.self)
        }
        if #available(iOS 18.0, macOS 15.0, visionOS 2.4, *) {
            registerInheritedModifier(WritingToolsBehaviorModifier.self)
        }
        #endif

        registerInheritedModifier(TextContentTypeModifier.self)

        #if os(iOS) || os(visionOS)
        registerInheritedModifier(SearchDictationBehaviorModifier.self)
        #endif

        #if !os(macOS)
        registerInheritedModifier(TextInputAutocapitalizationModifier.self)
        #endif

        #if os(iOS) || os(tvOS) || os(visionOS)
        registerInheritedModifier(AutocapitalizationModifier.self)
        registerInheritedModifier(KeyboardTypeModifier.self)
        registerInheritedModifier(HoverEffectDisabledModifier.self)
        registerInheritedModifier(ListRowSpacingModifier.self)
        registerViewModifier(NavigationBarItemsModifier.self)
        if #available(iOS 13.4, tvOS 16.0, *) {
            registerInheritedModifier(DefaultHoverEffectModifier.self)
            registerViewModifier(HoverEffectModifier.self)
        }
        #endif

        #if os(iOS) || os(watchOS) || os(visionOS)
        registerInheritedModifier(ListSectionSpacingModifier.self)
        #endif

        #if os(iOS) || os(watchOS) || os(visionOS)
        registerViewModifier(NavigationBarTitleDisplayModeModifier.self)
        #endif

        #if os(macOS) || os(watchOS)
        registerInheritedModifier(DialogSeverityModifier.self)
        #endif

        #if os(macOS) || os(visionOS)
        registerViewModifier(PointerStyleModifier.self)
        #endif

        #if os(iOS)
        registerViewModifier(OnCameraCaptureEventModifier.self)
        #endif

        #if os(iOS) || os(macOS) || os(visionOS)
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            registerInheritedModifier(SearchSelectionModifier.self)
        }
        #endif

        #if os(macOS)
        registerInheritedModifier(AlternatingRowBackgroundsModifier.self)
        registerViewModifier(PointerVisibilityModifier.self)
        if #available(macOS 13.0, *) {
            registerInheritedModifier(PresentedWindowStyleModifier.self)
        }
        #endif

        #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
        registerInheritedModifier(IndexViewStyleModifier.self)
        registerViewModifier(NavigationBarHiddenModifier.self)
        registerViewModifier(NavigationBarTitleModifier.self)
        #endif

        #if os(iOS) || os(visionOS)
        registerViewModifier(ListSectionMarginsModifier.self)
        registerViewModifier(StatusBarModifier.self)
        #endif

        #if os(iOS) || os(visionOS) || os(watchOS)
        if #available(iOS 26.0, visionOS 26.0, watchOS 26.0, *) {
            registerInheritedModifier(ListSectionIndexVisibilityModifier.self)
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
        registerInheritedModifier(DialogPreventsAppTerminationModifier.self)
        registerViewModifier(HorizontalRadioGroupLayoutModifier.self)
        registerViewModifier(ModifierKeyAlternateModifier.self)
        registerViewModifier(OnCommandModifier.self)
        registerViewModifier(OnDeleteCommandModifier.self)
        registerViewModifier(PresentationPreventsAppTerminationModifier.self)
        registerInheritedModifier(PresentedWindowToolbarStyleModifier.self)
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
        registerInheritedModifier(FocusScopeModifier.self)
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
        registerInheritedModifier(DefaultWheelPickerItemHeightModifier.self)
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
