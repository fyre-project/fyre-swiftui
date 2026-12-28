#!/usr/bin/env python3
"""Writes Tests/FyreSwiftUITests/SwiftUICoverage.txt and SwiftUIForms.txt from the SDKs of the installed Xcode.

The list says on which platforms Apple has each modifier and element. Run this after a new Xcode arrives.
It keeps the notes of the list, which are written by hand, and adds new modifiers and views without one.
CoverageTests then fails until each new one is registered or has a note.

Tabs, toolbar items and the rows and columns of a table have no view of their own, and SwiftUI has their modifiers on
types of their own. The list has a part for each of those types.

A form of a modifier is the set of its argument labels, such as `contentMargins(for:edges:alignment:)`, with those of
the views that it takes. SwiftUIForms.txt has all of them. The list names those that the client does not take, and
CoverageTests fails until each new form is taken or named there.

An action is a closure of a modifier or view that tells what the user or the system did, such as
`digitalCrownRotation(onIdle:)`. SwiftUIForms.txt has all of them too. The list names those that no event of the client
tells a page.

An initializer of an element is a form too, also of one that has no view in SwiftUI, such as `<Tab>`. SwiftUIForms.txt
has all of them, and the list has a line for each one, which says how a page writes it, or why it cannot. CoverageTests
fails until each new one has such a line.

A value is what a style writes with a dot in front, such as `.window` in `containerBackground(.blue, for: .window)`: a
static member or a case of a type that a modifier of the client takes, or that such a value needs, and what is chained on
one, such as `.red.opacity(0.5)`. SwiftUIForms.txt has all of them, each with a style that writes it. The list names
those that no style of the client takes, and CoverageTests fails until each new value is taken or named there. This part
takes some minutes, because the types of UIKit and others come from a tool of the compiler.

A word is what an attribute says for such a value, such as `leading` in `<VStack alignment="leading">`. SwiftUIForms.txt
has those of each type that an initializer of an element takes, or a modifier that is an attribute here. The list names
those that no attribute can say, and CoverageTests fails until each new word is read or named there.
"""

import json
import pathlib
import re
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
LIST = ROOT / "Tests/FyreSwiftUITests/SwiftUICoverage.txt"
FORMS = LIST.with_name("SwiftUIForms.txt")

PLATFORMS = {"ios": "iphoneos", "macos": "macosx", "tvos": "appletvos", "watchos": "watchos", "visionos": "xros"}
AVAILABILITY_NAMES = {"ios": "iOS", "macos": "macOS", "tvos": "tvOS", "watchos": "watchOS", "visionos": "visionOS"}
# The version that the package asks for on every system. The list leaves out what every supported version has.
OLDEST = (int(re.search(r"\.iOS\(\.v(\d+)\)", (ROOT / "Package.swift").read_text())[1]), 0)

# SwiftUI, and the frameworks that add their own modifiers to SwiftUI's views.
FRAMEWORKS = [
    "SwiftUI", "SwiftUICore", "_AuthenticationServices_SwiftUI", "_AVKit_SwiftUI", "_PhotosUI_SwiftUI",
    "_RealityKit_SwiftUI",
]
# The kinds of thing that a style can change.
MODIFIED = {"View", "Text", "Image", "Shape", "InsettableShape", "DynamicViewContent"}
# What a page writes as an element without a view of its own, such as `<Tab>`. Each has a part of the list.
CONTENT = ["TabContent", "ToolbarContent", "CustomizableToolbarContent", "TableRowContent", "TableColumnContent"]
# Of the modifiers that they have and no view has on all their platforms, these are also registered for a style.
OF_CONTENT = {
    "alignment", "axisBehavior", "contentMarginsRemoved", "customizationBehavior", "customizationID",
    "defaultSectionExpansion", "defaultVisibility", "disabledCustomizationBehavior", "sectionActions",
    "sharedBackgroundVisibility", "tabPlacement", "visibilityPriority",
}
# Not modifiers, although they are public methods of these types.
NOT_MODIFIERS = {"body", "path"}
# What a closure returns that tells something: nothing, or whether it has done something with it.
TOLD = {"()", "Swift.Void", "Swift.Bool", "SwiftUI.KeyPress.Result"}
# Closures that draw, build or set up something, although they return nothing or `Bool`.
NOT_ACTIONS = {
    "Canvas(renderer:)", "Image(renderer:)", "Path(_:)", "RealityView(make:)", "RealityView(update:)",
    "SignInWithAppleButton(onRequest:)", "sensoryFeedback(condition:)", "transaction(_:)",
    "transformAnchorPreference(transform:)", "transformEnvironment(transform:)", "transformPreference(_:)",
}
# These have no modifiers, but values for those of SwiftUI.
VALUE_FRAMEWORKS = ["Symbols", "PhotosUI", "RealityFoundation", "CoreText", "_Concurrency"]
# The same, for types that are written in Objective-C.
OBJECTIVE_C = {
    "UIKit": ["UIKeyboardType", "UITextAutocapitalizationType", "UITextContentType"], "AppKit": ["NSTextContentType"],
    "WatchKit": ["WKTextContentType"], "CoreGraphics": ["CGLineCap", "CGLineJoin"],
    "Accessibility": ["AXCustomContent.Importance"], "Photos": ["PHAsset.PlaybackStyle"],
    "PhotosUI": ["PHPickerAspectRatio", "PHPickerCapabilities", "PHPickerMetadataOptions", "PHPickerPrimaryButtonType",
                 "PHPickerSecondaryButtonType"],
    "UniformTypeIdentifiers": ["UTType"],
}
# A page gives them something else, such as a template, a text or an attribute of `<ToolbarItem>`. Of the last ones, a
# style only takes the sets.
NO_VALUES = {
    "Anchor.Source", "AnyView", "BoundingBox", "Entity", "Image", "Never", "QueryPredicate", "ReferenceFileDocument", "Text",
    "ToolbarCustomizationBehavior", "ToolbarCustomizationOptions", "Transform", "View",
    "Edge3D", "FrameResizeDirection", "HorizontalDirection", "Manipulable.Operation", "SquareAzimuth",
    "VerticalDirection",
}
# Members that are for code, those of every set among them.
NOT_WRITTEN = {
    "allCases", "allowsSelection", "applying", "body", "concatenating", "corners", "formIntersection",
    "formSymmetricDifference", "formUnion", "index", "intersection", "makeBody", "properties", "remove", "resolve",
    "resolveHDR", "role", "subtracting", "symmetricDifference", "transaction", "transferRepresentation", "union",
    "update",
}
# How a style writes a value that has no name of its own. Any other type gets its first member. An action is the name of
# an event, and a view is the name of a template.
EXAMPLES = {
    "action": "x", "template": ":x", "Anchor": ".bounds", "Angle": ".degrees(1)", "AnyGradient": "Color.red.gradient",
    "AnyHashable": "'x'", "BinaryFloatingPoint": "0.5", "Binding": "attr(x)", "Bool": "true", "CGFloat": "0.5",
    "CGPoint": "CGPoint(x: 1, y: 1)", "CGRect": "CGRect(x: 0, y: 0, width: 1, height: 1)",
    "CGSize": "CGSize(width: 1, height: 1)", "Color": ".red", "ContentTransitionSymbolEffect": ".replace",
    "Double": "0.5", "Equatable": "attr(x)", "Float": "0.5", "Gradient": "Gradient(colors: [.red, .blue])",
    "Gradient.Stop": "Gradient.Stop(color: .red, location: 0)", "Hashable": "'x'", "Image": "Image('x')", "Int": "1",
    "Locale.Language": "Locale.Language(identifier: 'th')", "Locale.NumberingSystem": "'arab'",
    "LocalizedStringKey": "'x'", "Namespace.ID": "x", "PHAsset.PlaybackStyle": ".video",
    "RectangleCornerRadii": "RectangleCornerRadii(topLeading: 1)", "ShadowStyle": ".drop(radius: 1)",
    "Shape": ".circle", "Spring": "Spring()", "String": "'x'", "StringProtocol": "'x'", "Text": "'x'",
    "TimeInterval": "0.5", "TransitionSymbolEffect": ".appear",
}


# A style for each type and value that the forms of the modifiers do not show, with `$` in the place of the value. ` or `
# stands between two styles for different systems.
STYLES = {
    "AccessibilitySystemRotor": "accessibilityRotor($, entries: 'x')",
    "AccessibilityTechnologies": "accessibilityFocused(attr(x), technologies: $)",
    "Animation": "animation($, value: x)", "AttributedString.LineHeight": "lineHeight($)",
    "Axis": "scrollTransition(axis: $)", "BlurReplaceTransition.Configuration": "transition(.blurReplace($))",
    "CGLineCap": "stroke(.red, style: StrokeStyle(lineCap: $))",
    "CGLineJoin": "stroke(.red, style: StrokeStyle(lineJoin: $))", "Color": "foregroundStyle(Color$)",
    "Color.RGBColorSpace": "foregroundStyle(Color($, red: 1, green: 0, blue: 0))", "ControlSize": "controlSize($)",
    "DefaultFocusEvaluationPriority": "defaultFocus(attr(x), 'x', priority: $)",
    "DepthAlignment": "alignmentGuide(DepthAlignment$, computeValue: 1)",
    "DigitalCrownRotationalSensitivity": "digitalCrownRotation(attr(x), from: 0, through: 1, sensitivity: $)",
    "DynamicTypeSize": "dynamicTypeSize($)", "Edge": "transition(.move(edge: $))",
    "Edge.Corner.Style": "clipShape(.rect(corners: $))", "Font.Leading": "font(.body.leading($))",
    "Font.TextStyle": "font(.system($))",
    "FrameResizeDirection.Set": "pointerStyle(.frameResize(position: .top, directions: $))",
    "FrameResizePosition": "pointerStyle(.frameResize(position: $))",
    "GestureMask": "gesture(TapGesture().onEnded(x), including: $)",
    "Gradient.ColorSpace": "backgroundStyle(Color.red.gradient.colorSpace($))",
    "HierarchicalShapeStyle": "foregroundStyle($)",
    "HorizontalDirection.Set": "pointerStyle(.columnResize(directions: $))",
    "LayoutDirection": "layoutDirectionBehavior(.mirrors(in: $))", "Material": "background(Material$)",
    "PageIndexViewStyle.BackgroundDisplayMode": "indexViewStyle(.page(backgroundDisplayMode: $))",
    "PageTabViewStyle.IndexDisplayMode": "tabViewStyle(.page(indexDisplayMode: $))",
    "PHAsset.PlaybackStyle": "photosPicker(isPresented: attr(x), selection: attr(x), matching: .playbackStyle($))",
    "ReplaceSymbolEffect": "contentTransition(.symbolEffect(.replace.magic(fallback: $)))",
    "RoundedCornerStyle": "clipShape(.capsule(style: $))",
    "ScrollInputBehavior": "scrollInputBehavior($, for: .handGestureShortcut) or scrollInputBehavior($, for: .look)",
    "ScrollTransitionConfiguration": "scrollTransition($)",
    "ScrollTransitionConfiguration.Threshold": "scrollTransition(.animated.threshold($))",
    "SearchFieldPlacement.NavigationBarDrawerDisplayMode":
        "searchable(text: attr(x), placement: .navigationBarDrawer(displayMode: $))",
    "SearchScopeActivation": "searchScopes(attr(x), activation: $, scopes: :x)",
    "SensoryFeedback": "sensoryFeedback($, trigger: x)",
    "SensoryFeedback.Flexibility": "sensoryFeedback(.impact(flexibility: $), trigger: x)",
    "SensoryFeedback.PressFeedback": "sensoryFeedback(.press($), trigger: x)",
    "SensoryFeedback.ReleaseFeedback": "sensoryFeedback(.release($), trigger: x)",
    "SensoryFeedback.SelectionFeedback": "sensoryFeedback(.selection($), trigger: x)",
    "SensoryFeedback.Weight": "sensoryFeedback(.impact(weight: $), trigger: x)",
    "Shader.Argument": "colorEffect(ShaderLibrary.x($))", "ShaderLibrary": "colorEffect(ShaderLibrary$.x())",
    "SubmitTriggers": "onSubmit(of: $, action: x)", "SymbolEffect.automatic": "contentTransition(.symbolEffect($))",
    "SymbolEffect.replace": "contentTransition(.symbolEffect($))",
    "SymbolEffectOptions.RepeatBehavior": "symbolEffect(.bounce, options: .repeat($))",
    "TaskPriority": "task(priority: $, action: x)",
    "TextInputDictationActivation": "searchDictationBehavior(.inline(activation: $))",
    "UITextAutocapitalizationType": "autocapitalization($)",
    "UnitCurve": "animation(.timingCurve($, duration: 1), value: x)",
    "VerticalAlignment": "alignmentGuide($, computeValue: 1)",
    "VerticalDirection.Set": "pointerStyle(.rowResize(directions: $))",
    "VerticalPageTabViewStyle.TransitionStyle": "tabViewStyle(.verticalPage(transitionStyle: $))",
    "ViewAlignedScrollTargetBehavior.LimitBehavior": "scrollTargetBehavior(.viewAligned(limitBehavior: $))",
    "VolumeViewpointUpdateStrategy": "onVolumeViewpointChange(updateStrategy: $, action: x)",
}


# An element that says a word of each type, with `$` in its place, and one for each word that is written otherwise.
WORDS = {
    "Alignment": '<ZStack alignment="$">', "Axis": '<TextField axis="$">', "Axis.Set": '<ScrollView axes="$">',
    "ButtonRole": '<Button role="$">', "Color.RGBColorSpace": '<Color colorSpace="$">',
    "DatePickerComponents": '<DatePicker displayedComponents="$">',
    "Edge.Corner.Style": '<ConcentricRectangle corners="$">',
    "Edge.Corner.Style.concentric(minimum:)": '<ConcentricRectangle corners="concentric" corners:minimum="8">',
    "Edge.Corner.Style.fixed(_:)": '<ConcentricRectangle corners="8">',
    "Gradient.ColorSpace": '<MeshGradient colorSpace="$">', "HorizontalAlignment": '<VStack alignment="$">',
    "NavigationSplitViewColumn": '<NavigationSplitView preferredCompactColumn="$">',
    "NavigationSplitViewVisibility": '<NavigationSplitView columnVisibility="$">',
    "PHPickerFilter": '<PhotosPicker matching="$">',
    "PHPickerFilter.any(of:)": '<PhotosPicker matching="images,videos">',
    "PhotosPickerItem.EncodingDisambiguationPolicy": '<PhotosPicker preferredItemEncoding="$">',
    "PhotosPickerSelectionBehavior": '<PhotosPicker selectionBehavior="$">',
    "PinnedScrollableViews": '<LazyVStack pinnedViews="$">', "RoundedCornerStyle": '<Capsule cornerStyle="$">',
    "SignInWithAppleButton.Label": '<SignInWithAppleButton type="$">', "SpacerSizing": '<ToolbarSpacer sizing="$">',
    "TabRole": '<Tab role="$">', "Text.DateStyle": '<Text dateStyle="$">',
    "ToolbarCustomizationBehavior": '<ToolbarItem customizationBehavior="$">',
    "ToolbarItemPlacement": '<ToolbarItem placement="$">', "UTType": '<PasteButton supportedContentTypes="$">',
    "UnitPoint": '<LinearGradient startPoint="$">',
    "VerticalAlignment": '<HStack alignment="$">', "Visibility": '<ToolbarItem defaultVisibility="$">',
}
# What an attribute says for these is no word: a number, a color, a text, JSON, or several attributes. `EditActions` are
# modifiers.
NO_WORDS = {
    *NO_VALUES - {"ToolbarCustomizationBehavior", "ToolbarCustomizationOptions"}, "Angle", "Binding", "Color",
    "EditActions", "Font", "FormatStyle", "Gradient", "LocalizedStringKey", "MeshGradient.Colors",
    "MeshGradient.Locations", "Shape", "ShapeStyle", "TimeDataSource",
}


def sdk_path(sdk):
    path = subprocess.run(["xcrun", "--sdk", sdk, "--show-sdk-path"], capture_output=True, text=True, check=True)
    return path.stdout.strip()


def interface_files(sdk, frameworks=FRAMEWORKS):
    path = sdk_path(sdk)
    for framework in frameworks:
        for folder in (
            f"System/Library/Frameworks/{framework}.framework/Modules",
            f"System/Cryptexes/OS/System/Library/Frameworks/{framework}.framework/Modules", "usr/lib/swift",
        ):
            files = sorted(pathlib.Path(path, folder, f"{framework}.swiftmodule").glob("arm64*.swiftinterface"))
            if files:
                yield files[0]
                break


def version(text):
    parts = [int(part) for part in text.split(".")]
    return (parts[0], parts[1] if len(parts) > 1 else 0)


def availability(attributes, platform):
    """What the `@available` attributes say for one platform: (introduced or None, deprecated, unavailable)."""
    name = AVAILABILITY_NAMES[platform]
    introduced, inherited, deprecated, unavailable = None, None, False, False
    mentioned = False
    for body in attributes:
        parts = [part.strip() for part in re.sub(r'"(\\.|[^"\\])*"', '""', body).split(",")]
        first = parts[0].split()
        if first[0] in ("*", name):
            mentioned = mentioned or first[0] == name
            if "unavailable" in parts[1:]:
                unavailable = True
            if any(part.startswith(("deprecated", "obsoleted")) for part in parts[1:]):
                deprecated = True
            for part in parts[1:]:
                if part.startswith("introduced:"):
                    introduced = version(part.split(":")[1].strip())
            if len(first) == 2:
                introduced = version(first[1])
        elif not any(part.startswith(("unavailable", "deprecated", "introduced")) for part in parts):
            # The short form, such as `iOS 17.0, macOS 14.0, *`.
            for part in parts:
                words = part.split()
                if len(words) != 2:
                    continue
                if words[0] in (name, "anyAppleOS"):
                    introduced = version(words[1])
                    mentioned = True
                if words[0] == "iOS":
                    inherited = version(words[1])
        elif first[0] == "iOS" and platform == "visionos":
            # visionOS takes over what is said about iOS, unless it says something itself.
            if "unavailable" in parts[1:]:
                inherited = "unavailable"
            elif any(part.startswith("introduced:") for part in parts):
                inherited = version(next(p for p in parts if p.startswith("introduced:")).split(":")[1].strip())
    if platform == "visionos" and not mentioned and inherited:
        if inherited == "unavailable":
            unavailable = True
        elif inherited >= (26, 0):
            introduced = inherited
        else:
            introduced = (inherited[0] - 16, inherited[1]) if inherited >= (17, 0) else (1, 0)
    return introduced, deprecated, unavailable


def inherited(text):
    """The names of what a type or protocol conforms to, read from what follows its name."""
    clause = re.match(r'(?:<(?:[^<>]|<[^<>]*>)*>)?\s*:(.*?)(?:\bwhere\b|\{)', text)
    parts = re.split(r'[,&]', clause.group(1)) if clause else []
    return {part.split("<")[0].strip().rsplit(".", 1)[-1].lstrip("~") for part in parts}


def parameters(declaration):
    """What stands between the brackets of a method or `init`: (label, words, type) of each argument."""
    level, started, part, parts = 0, False, "", []
    rest = declaration[re.search(r'\b(func |init\??(?=[<(]))', declaration).end():]
    for index, char in enumerate(rest):
        if char in "<([":
            level += 1
            if char == "(" and level == 1:
                started = True
                continue
        elif char in ")]" or char == ">" and rest[index - 1] != "-":
            level -= 1
            if level == 0 and started:
                break
        if started and char == "," and level == 1:
            parts.append(part)
            part = ""
        elif started:
            part += char
    for part in parts + [part]:
        written, _, kind = part.partition(":")
        # An attribute can have types of its own, such as `@TableColumnBuilder<Value, Never>`.
        words = re.sub(r'@[\w.]+(<(?:[^<>]|<[^<>]*>)*>)?', '', written).split()
        if words:
            yield words[0], written, kind


def is_code(written, kind):
    """Whether an argument is a closure that a page cannot give as a template."""
    # An autoclosure is a value to whoever calls the method, such as the item that `draggable` drags.
    return "->" in kind and "@autoclosure" not in kind and "Builder" not in written


def labels(declaration):
    """The argument labels of a method or `init`, such as `("_", "edges")`, and those of its actions. A view comes as code,
    which a page gives as a template, so its label counts. Other code, such as a computed value, is left out."""
    arguments, actions = [], []
    for label, written, kind in parameters(declaration):
        if not is_code(written, kind):
            arguments.append(label)
        else:
            returned = re.match(r'\s*(\(\)|[\w.]+)', kind.split(" = ")[0].rsplit("->", 1)[1])
            # `cuttable` hands out what the user has cut, so its closure tells of the cut.
            if label in ("action", "perform") or returned and returned[1] in TOLD:
                actions.append(label)
    return tuple(arguments), tuple(actions)


def statements(source):
    """Yields (attributes, line, opens, closes) for each line with code: what its `@available` attributes say, the line
    without attributes, and how many brackets it opens and closes."""
    attributes = []
    for line in source.splitlines():
        line = line.strip().replace("::", ".")
        if line.startswith(("#", "//")):
            continue
        code = re.sub(r'"(\\.|[^"\\])*"', '""', line)
        while True:
            match = re.match(r'@[A-Za-z_]\w*(\.\w+)*', line)
            if not match:
                break
            end = match.end()
            if line[end:end + 1] == "(":
                level, index, quoted = 0, end, False
                while index < len(line):
                    char = line[index]
                    if quoted:
                        index += 1 if char == "\\" else 0
                        quoted = char != '"'
                    elif char == '"':
                        quoted = True
                    elif char == "(":
                        level += 1
                    elif char == ")":
                        level -= 1
                        if level == 0:
                            break
                    index += 1
                if match.group() == "@available":
                    attributes.append(line[end + 1:index])
                end = index + 1
            line = line[end:].lstrip()
        if line:
            yield attributes, line, code.count("{"), code.count("}")
            attributes = []


def declarations(source, conforms):
    """Yields (type, member or None, attributes, line) for the public structs, the methods of types and the initializers,
    whose member is `init`.

    Adds to `conforms` what each type and protocol at the top level conforms to."""
    stack, depth = [], 0
    for attributes, line, opens, closes in statements(source):
        opened = re.match(r'(?:[\w()]+ )*?(extension|struct|protocol|class|enum) ([\w.]+)', line)
        if opened:
            kind, path_of_type = opened.groups()
            name = path_of_type.rsplit(".", 1)[-1]
            # A type inside of another one can have the name of a view, so only those at the top count. An extension names
            # them with their module, such as `SwiftUI.Image`.
            if not stack and path_of_type.count(".") <= (1 if kind == "extension" else 0):
                conforms.setdefault(name, set()).update(inherited(line[opened.end():]))
            if kind != "extension" and not stack and not name.startswith("_") and " public struct " in f" {line}":
                yield name, None, attributes, line
            if opens > closes:
                stack.append((depth, name, attributes))
        elif stack and depth == stack[-1][0] + 1:
            method = re.match(r'(?:[\w()]+ )*?func ([a-z]\w*)', line)
            words = line.split("func ")[0].split()
            type_name = stack[-1][1]
            modifies = type_name in MODIFIED or type_name in CONTENT
            if method and modifies and "public" in words and "static" not in words and method.group(1) not in NOT_MODIFIERS:
                yield type_name, method.group(1), stack[-1][2] + attributes, line
            # Only the types at the top can be views.
            elif len(stack) == 1 and "public" in words and re.match(r'(?:[\w()]+ )*?init\??[<(]', line):
                yield type_name, "init", stack[-1][2] + attributes, line
        depth += opens - closes
        while stack and depth <= stack[-1][0]:
            stack.pop()


def add(table, name, platform, introduced, deprecated):
    """A name or a form is as old as its first declaration, and it is deprecated only when each of them is."""
    found = table.setdefault(name, {})
    introduced = introduced or (0, 0)
    if platform in found:
        introduced = min(introduced, found[platform][0])
        deprecated = deprecated and found[platform][1]
    found[platform] = (introduced, deprecated)


def read_sdks():
    """Returns the modifiers, the public structs, the forms of the modifiers, the actions, the modifiers of each type
    in CONTENT and the initializers of all types, each as {name: {platform: (version, deprecated)}}, and the names of
    the structs that are views."""
    modifiers, structs, rows, forms, actions, conforms, initializers = {}, {}, {}, {}, {}, {}, {}
    contents = {type_name: {} for type_name in CONTENT}
    for platform, sdk in PLATFORMS.items():
        for file in interface_files(sdk):
            for type_name, member, attributes, line in declarations(file.read_text(), conforms):
                introduced, deprecated, unavailable = availability(attributes, platform)
                if unavailable:
                    continue
                if member is None:
                    add(structs, type_name, platform, introduced, deprecated)
                    continue
                if type_name in CONTENT and member != "init":
                    add(contents[type_name], member, platform, introduced, deprecated)
                    if member not in OF_CONTENT:
                        continue
                arguments, closures = labels(line)
                for label in closures:
                    name = f"{type_name if member == 'init' else member}({label}:)"
                    if name not in NOT_ACTIONS:
                        add(actions, name, platform, introduced, deprecated)
                if member == "init":
                    # A label with an underscore in front is not for apps, such as `Image(_systemName:)`.
                    if not any(label.startswith("_") and label != "_" for label in arguments):
                        form = f"{type_name}({''.join(label + ':' for label in arguments)})"
                        add(initializers, form, platform, introduced, deprecated)
                    continue
                # What the rows of a list can do counts only for names that a view does not have.
                add(rows if type_name == "DynamicViewContent" else modifiers, member, platform, introduced, deprecated)
                form = f"{member}({''.join(label + ':' for label in arguments)})"
                add(forms, form, platform, introduced, deprecated)
    # A view conforms to `View`, or to a protocol that does, such as `Shape`.
    views = {"View"}
    while found := {name for name, names in conforms.items() if names & views} - views:
        views |= found
    views &= structs.keys()
    # An initializer is named after its type, and only those of views count.
    actions = {name: found for name, found in actions.items() if name[0].islower() or name.split("(")[0] in views}
    return rows | modifiers, structs, views, forms, actions, contents, initializers


class ValueType:
    """A type that a modifier can take: its static members and cases, and what is chained on one of its values. Each is
    {form: (returned type, arguments, {platform: (version, deprecated)})}."""

    def __init__(self):
        self.members, self.chained = {}, {}
        # The names of the types that these and the initializers take on each platform.
        self.takes = {platform: set() for platform in PLATFORMS}

    def add(self, table, name, arguments, returned, platform, introduced, deprecated):
        form = name + (f"({''.join(label + ':' for label, *_ in arguments)})" if arguments is not None else "")
        _, _, found = table.setdefault(form, (returned, arguments, {}))
        add({form: found}, form, platform, introduced, deprecated)


def without_modules(source):
    """The interface without the names of modules, which stand in front of each type."""
    modules = set(re.findall(r'^(?:@\S+ )*(?:public )?import (?:\w+ )?([A-Za-z_]\w*)', source, re.M))
    modules |= {*FRAMEWORKS, *OBJECTIVE_C, *VALUE_FRAMEWORKS, "CoreFoundation", "Swift"}
    return re.sub(rf'\b(?:{"|".join(sorted(modules))})(?:\.|::)(?=`?[A-Za-z_])', "", source)


def type_names(kind, stands_for):
    """The types in the type of an argument. A generic name such as `S` stands for what its constraint names."""
    found = set()
    kind = kind.split(" = ")[0]
    # `DatePicker<Label>.Components` is `DatePicker.Components`, too.
    for name in re.findall(r'\b[A-Z]\w*(?:\.[A-Z]\w*)*', f"{kind} {re.sub(r'<[^<>]*>(?=[.])', '', kind)}"):
        found |= stands_for.get(name, {name})
    return found


def value_arguments(line):
    """The arguments of a declaration, each as (label, type, whether it can be left out), and the types in them. The type
    of code is `template` or `action`."""
    constraints = re.findall(r'\b([A-Z]\w*) : ([\w.]+(?: & [\w.]+)*)', line)
    stands_for = {}
    for name, protocols in constraints:
        stands_for.setdefault(name, set()).update(protocols.split(" & "))
    arguments, names = [], set()
    for label, written, kind in parameters(line):
        kind, default, _ = kind.partition(" = ")
        if "->" in kind and "@autoclosure" not in kind:
            arguments.append((label, "action" if is_code(written, kind) else "template", bool(default)))
            continue
        arguments.append((label, " & ".join(sorted(stands_for.get(kind.strip(), {kind.strip()}))), bool(default)))
        names |= type_names(kind, stands_for)
    return arguments, names


def cases(text):
    """The names of a line such as `case none, some(Int, at: Int)`, each with what it carries as a declaration."""
    level, part, parts = 0, "", []
    for char in text:
        level += (char in "(<[") - (char in ")>]")
        if char == "," and level == 0:
            parts.append(part)
            part = ""
        else:
            part += char
    for part in parts + [part]:
        name, bracket, carried = part.strip().partition("(")
        labeled = [piece if ":" in piece else f"_: {piece}" for piece in carried.removesuffix(")").split(", ")]
        yield name.strip("`"), f"init({', '.join(labeled)})" if bracket else None


def value_types():
    """Every type of the SDKs as {name: ValueType}, and what the modifiers and the initializers take, each as
    {platform: {form: [(arguments, types)]}}. With the initializers are the modifiers of content, such as
    `ToolbarContent.defaultCustomization`."""
    types, taken, given = {}, {platform: {} for platform in PLATFORMS}, {platform: {} for platform in PLATFORMS}
    aliases = {}
    for platform, sdk in PLATFORMS.items():
        print(f"Reading the values of {AVAILABILITY_NAMES[platform]}")
        for file in interface_files(sdk, FRAMEWORKS + VALUE_FRAMEWORKS):
            stack, depth = [], 0
            for attributes, line, opens, closes in statements(without_modules(file.read_text())):
                opened = re.match(r'(?:[\w()]+ )*?(extension|struct|protocol|class|enum|actor) ([\w.]+)', line)
                if opened:
                    name = opened[2] if opened[1] == "extension" or not stack else f"{stack[-1][1]}.{opened[2]}"
                    if opens > closes:
                        stack.append((depth, name, (stack[-1][2] if stack else []) + attributes))
                elif stack and depth == stack[-1][0] + 1:
                    owner, attributes = stack[-1][1], stack[-1][2] + attributes
                    introduced, deprecated, unavailable = availability(attributes, platform)
                    if not unavailable:
                        read_member(types.setdefault(owner, ValueType()), owner, line, platform, introduced, deprecated)
                        method = re.match(r'((?:[\w()]+ )*?)func ([a-z]\w*)', line)
                        if method and owner in CONTENT and not deprecated:
                            given[platform].setdefault(f"{owner}.{method[2]}", []).append(value_arguments(line))
                        modifies = owner in MODIFIED or owner in CONTENT
                        if method and modifies and not deprecated and "static" not in method[1]:
                            form = f"{method[2]}({''.join(label + ':' for label in labels(line)[0])})"
                            taken[platform].setdefault(form, []).append(value_arguments(line))
                        head = line.split(" {")[0]
                        if len(stack) == 1 and "public" in head.split() and not deprecated and re.search(r'\binit\??[<(]', head):
                            form = f"{owner}({''.join(label + ':' for label in labels(head)[0])})"
                            given[platform].setdefault(form, []).append(value_arguments(head))
                        if alias := re.match(r'public typealias (\w+) = ([\w.]+)$', line):
                            aliases[f"{owner}.{alias[1]}"] = alias[2]
                depth += opens - closes
                while stack and depth <= stack[-1][0]:
                    stack.pop()
        # The compiler reads each module only once for all of these.
        with tempfile.TemporaryDirectory() as cache:
            for module, names in OBJECTIVE_C.items():
                read_objective_c(types, module, names, platform, sdk, cache)
    for forms in (*taken.values(), *given.values()):
        for form, overloads in forms.items():
            forms[form] = [(arguments, {aliases.get(name, name) for name in names}) for arguments, names in overloads]
    return types, taken, given


def read_member(owner, owner_name, line, platform, introduced, deprecated):
    """Adds a line inside of a type to its members if it is a value, or something that is chained on one."""
    available = (platform, introduced, deprecated)
    if match := re.match(r'(?:indirect )?case (.+)$', line):
        for name, carried in cases(match[1]):
            arguments, names = value_arguments(carried) if carried else (None, set())
            owner.takes[platform] |= names
            owner.add(owner.members, name, arguments, owner_name, *available)
        return
    # Without what stands in the method, such as `.init()`.
    line = line.split(" {")[0]
    if "public" not in line.split("(")[0].split():
        return
    if re.search(r'\binit\??[<(]', line):
        owner.takes[platform] |= value_arguments(line)[1]
        return
    match = re.match(r'(?:[\w()]+ )*?(static )?(?:(?:var|let) `?(\w+)`? *: *([^{=]+)|func `?([a-z]\w*)`?)', line)
    if not match:
        return
    is_static, variable, returned, method = match.groups()
    name, arguments = variable or method, None
    if method:
        arguments, names = value_arguments(line)
        returned = line.rsplit("->", 1)[1].split(" where ")[0].split("{")[0] if "->" in line else "()"
        if any(kind in ("action", "template") for _, kind, _ in arguments):
            return
    returned = re.sub(r'^(some|any) |<.*', '', returned.strip())
    if name.startswith("_") or name in NOT_WRITTEN:
        return
    if is_static:
        owner.add(owner.members, name, arguments, returned, *available)
    # `.red.gradient` and `.replace.magic(…)` are other types that a style writes in the same place.
    elif returned in (owner_name, "Self", "AnyGradient", "ReplaceSymbolEffect.MagicReplace"):
        owner.add(owner.chained, name, arguments, returned, *available)
    else:
        return
    if method:
        owner.takes[platform] |= names


def read_objective_c(types, module, names, platform, sdk, cache):
    """Adds the members of types that are written in Objective-C, with the names that they have in Swift."""
    path = pathlib.Path(sdk_path(sdk))
    if not (path / f"System/Library/Frameworks/{module}.framework").exists():
        return
    with tempfile.TemporaryDirectory() as folder:
        target = {"ios": "ios", "macos": "macosx", "tvos": "tvos", "watchos": "watchos", "visionos": "xros"}[platform]
        subprocess.run([
            "xcrun", "swift-symbolgraph-extract", "-module-name", module, "-sdk", path, "-output-dir", folder,
            "-target", f"arm64-apple-{target}{OLDEST[0]}.0", "-module-cache-path", cache,
            "-skip-synthesized-members",
        ], capture_output=True, check=True)
        symbols = json.loads(pathlib.Path(folder, f"{module}.symbols.json").read_text())["symbols"]
    for symbol in symbols:
        *owner, name = symbol["pathComponents"]
        owner = ".".join(owner)
        kind = symbol["kind"]["identifier"]
        if owner not in names or kind not in ("swift.enum.case", "swift.type.property") or name in NOT_WRITTEN:
            continue
        said = symbol.get("availability", [])
        said = [entry for entry in said if entry.get("domain") == AVAILABILITY_NAMES[platform]]
        if any(entry.get("isUnconditionallyUnavailable") for entry in said):
            continue
        first = next((entry["introduced"] for entry in said if "introduced" in entry), {})
        deprecated = any("deprecated" in entry or entry.get("isUnconditionallyDeprecated") for entry in said)
        value = types.setdefault(owner, ValueType())
        value.add(value.members, name, None, owner, platform, (first.get("major", 0), first.get("minor", 0)), deprecated)


def is_old(found):
    """Whether something is deprecated on each platform that has it."""
    return all(deprecated for _, deprecated in found.values())


def example(kind, types, platforms):
    """How a style writes a value of this type, on all of these platforms if there is one."""
    kind = re.sub(r'@\w+ |\b(?:some|any|inout|borrowing|consuming) |[?!]$|\.\.\.$', '', kind.strip()).strip("()")
    if many := re.fullmatch(r'\[([^:]+)\]|Set<(.+)>', kind):
        return f"[{example(many[1] or many[2], types, platforms)}]"
    names = kind.split("<")[0].split(" & ")
    if known := [EXAMPLES[name] for name in names if name in EXAMPLES]:
        return known[0]
    for name in names:
        members = types[name].members.items() if name in types else []
        named = {form: found for form, (_, arguments, found) in members if arguments is None and not is_old(found)}
        if named:
            return "." + min(named, key=lambda form: len(platforms - named[form].keys()))
    return None


def written(form, arguments, types, platforms, value=None):
    """How a style writes a form with these arguments, or `None` if one has a type that no style writes. `value` is a
    type, whose place is `$`, and then what can be left out is left out."""
    if arguments is None:
        return form
    texts = []
    for label, kind, is_optional in arguments:
        if value and value in type_names(kind, {}):
            text, value = "[$]" if kind.startswith(("[", "Set<")) else "$", "in its place"
        elif value and is_optional:
            continue
        else:
            text = example(kind, types, platforms)
            label = "perform" if kind == "action" and label == "_" else label
        if text is None:
            return None
        texts.append(text if label == "_" else f"{label}: {text}")
    return f"{form.split('(')[0]}({', '.join(texts)})"


def style_with(name, platforms, types, taken):
    """A style that takes a value of this type, with `$` in its place, on most of the platforms."""
    forms = {}
    for platform in platforms:
        for form, overloads in taken[platform].items():
            for arguments, names in overloads:
                if name in names:
                    forms.setdefault((form, tuple(arguments)), set()).add(platform)
    for (form, arguments), _ in sorted(forms.items(), key=lambda each: (-len(each[1]), len(each[0][1]), each[0])):
        if style := written(form, arguments, types, platforms, value=name):
            return style
    return None


def left_out(old, section, name, platform):
    """Whether a note of the list says why something is not there on a platform."""
    note = old[section].get(name, ("", ""))[1]
    head = note.partition(":")[0].split()
    return bool(note) and not note.startswith("own name") and (not set(head) <= PLATFORMS.keys() or platform in head)


def read_values(old, types, taken):
    """Every value as {name: {platform: (version, deprecated)}}, and a style that writes each. A name has the type in
    front, such as `Font.system(_:design:weight:)`, or a value and what is chained on it, such as
    `Color.red.opacity(_:)`."""
    values, styles, reached = {}, {}, {}
    for platform, forms in taken.items():
        forms = {
            form: found for form, found in forms.items()
            if not left_out(old, "modifiers", form.split("(")[0], platform) and not left_out(old, "forms", form, platform)
        }
        taken[platform] = forms
        waiting = {name for overloads in forms.values() for _, names in overloads for name in names}
        while waiting:
            name = waiting.pop()
            if name in NO_VALUES or name not in types or platform in reached.setdefault(name, set()):
                continue
            reached[name].add(platform)
            waiting |= types[name].takes[platform]
            waiting |= {returned for returned, _, found in types[name].members.values() if platform in found}
    for name, platforms in reached.items():
        style = STYLES.get(name) or style_with(name, platforms, types, taken)
        chains, changed = [(f"{name}.", types[name].members)], set()
        for form, (returned, arguments, found) in types[name].members.items():
            # What is chained comes after the first member that has no arguments.
            if arguments is None and not is_old(found) and returned in types and returned not in changed:
                changed.add(returned)
                chains.append((f"{name}.{form}.", types[returned].chained))
        for start, members in chains:
            for form, (_, arguments, found) in members.items():
                found = {platform: value for platform, value in found.items() if platform in platforms}
                if found:
                    values[start + form] = found
                    text = written(form, arguments, types, set(found))
                    # `SymbolEffect.replace` for `SymbolEffect.replace.downUp`
                    first = re.match(rf'{re.escape(name)}\.\w+', start + form)[0]
                    shown = STYLES.get(first, style)
                    styles[start + form] = shown.replace("$", start.removeprefix(name) + text) if shown and text else ""
    return values, styles


def read_words(old, types, given):
    """Every word as {name: {platform: (version, deprecated)}}, and an element that says each. A name has the type in
    front, such as `ToolbarItemPlacement.accessoryBar(id:)`."""
    words, elements = {}, {}
    for platform in PLATFORMS:
        names = set()
        for form, overloads in given[platform].items():
            owner, _, modifier = form.partition("(")[0].partition(".")
            if owner in CONTENT and modifier:
                is_said = old[owner].get(modifier, ("", ""))[1] == "an attribute"
            else:
                note = old["initializers"].get(form, ("", ""))[1]
                is_said = note and not re.match(r'takes code|SwiftUI makes it|old name|not done yet', note)
            if is_said:
                names |= {name for _, found in overloads for name in found}
        for name in names - NO_WORDS:
            for form, (_, arguments, found) in types[name].members.items() if name in types else []:
                if platform not in found:
                    continue
                word = f"{name}.{form}"
                words.setdefault(word, {})[platform] = found[platform]
                element = WORDS.get(word, WORDS.get(name, "")).replace("$", form.split("(")[0])
                # Each part has an attribute of its own.
                attribute = re.search(r'([\w:]+)="', element)
                for label, kind, _ in (arguments or []) if attribute and word not in WORDS else []:
                    value = (example(kind, types, set(found)) or "").strip("'")
                    element = element.replace(">", f' {attribute[1]}:{label}="{value}">')
                elements[word] = element
    return words, elements


def platform_words(found):
    words = []
    for platform in PLATFORMS:
        if platform in found:
            introduced = found[platform][0]
            newer = introduced > OLDEST
            number = f":{introduced[0]}.{introduced[1]}".removesuffix(".0")
            words.append(platform + (number if newer else ""))
    return " ".join(words)


def read_list():
    """The sections of the list, each as {name: (platforms, note)}."""
    names = ["modifiers", "elements", *CONTENT, "forms", "actions", "initializers", "values", "words"]
    sections, section = {name: {} for name in names}, None
    if LIST.exists():
        for line in LIST.read_text().splitlines():
            if line.startswith("["):
                section = line.strip("[]")
            elif line and not line.startswith("#"):
                head, _, note = line.partition("|")
                name, *platforms = head.split()
                sections[section][name] = (" ".join(platforms), note.strip())
    return sections


def row(name, platforms, note=""):
    # A long form is followed by two spaces at least.
    return f"{name:<44}  {platforms:<47} {'| ' + note if note else ''}".rstrip()


def current(table):
    """The platforms on which each entry is not deprecated, as words. One that is deprecated everywhere is left out."""
    kept = {name: {platform: value for platform, value in found.items() if not value[1]} for name, found in table.items()}
    return {name: platform_words(found) for name, found in kept.items() if found}


def main():
    modifiers, structs, views, forms, actions, contents, initializers = read_sdks()
    old = read_list()
    header = [line for line in (LIST.read_text().splitlines() if LIST.exists() else []) if line.startswith("#")]
    lines = header + ["", "[modifiers]"]
    # Names that the SDK does not have are the client's own, and keep their platforms.
    own = {name for name, (_, note) in old["modifiers"].items() if note.startswith("own name")}
    for name in sorted(set(modifiers) | own, key=str.lower):
        previous, note = old["modifiers"].get(name, ("", ""))
        platforms = platform_words(modifiers[name]) if name in modifiers else previous
        if not note and name in modifiers and all(deprecated for _, deprecated in modifiers[name].values()):
            note = "old name"
        lines.append(row(name, platforms, note))
    # Every public view of SwiftUI, and the elements of the client that are something else, such as `Tab`. Add one of
    # these by hand, then run this.
    lines += ["", "[elements]"]
    elements = sorted(views | old["elements"].keys(), key=str.lower)
    initializers = {name: found for name, found in initializers.items() if name.split("(")[0] in elements}
    for name in elements:
        previous, note = old["elements"].get(name, ("", ""))
        platforms = platform_words(structs[name]) if name in structs and not note.startswith("own") else previous
        if not note and name in views and all(deprecated for _, deprecated in structs[name].values()):
            note = "old name"
        lines.append(row(name, platforms, note))

    for type_name in CONTENT:
        lines += ["", f"[{type_name}]"]
        for name in sorted(contents[type_name], key=str.lower):
            found = contents[type_name][name]
            note = old[type_name].get(name, ("", ""))[1]
            if not note and all(deprecated for _, deprecated in found.values()):
                note = "old name"
            lines.append(row(name, platform_words(found), note))

    forms, actions, initializers = current(forms), current(actions), current(initializers)
    # Written by hand, and kept here as long as the SDK has the form or action.
    for section, found in (("forms", forms), ("actions", actions)):
        lines += ["", f"[{section}]"]
        for name in sorted(old[section].keys() & found.keys(), key=str.lower):
            lines.append(row(name, found[name], old[section][name][1]))
    # Each initializer has a line. A new one of a view that the client leaves out gets the reason of the view.
    lines += ["", "[initializers]"]
    for name in sorted(initializers, key=str.lower):
        note = old["initializers"].get(name, ("", ""))[1] or old["elements"].get(name.split("(")[0], ("", ""))[1]
        lines.append(row(name, initializers[name], note))
    types, taken, given = value_types()
    words, said = read_words(old, types, given)
    values, styles = read_values(old, types, taken)
    values, words = current(values), current(words)
    for section, found in (("values", values), ("words", words)):
        lines += ["", f"[{section}]"]
        for name in sorted(old[section].keys() & found.keys(), key=str.lower):
            lines.append(row(name, found[name], old[section][name][1]))
    LIST.write_text("\n".join(lines).strip() + "\n")
    lines = [
        "# Every form of SwiftUI's modifiers, each action of its modifiers and views, each initializer of its views, each",
        "# value that its modifiers take, with a style that writes it, and each word that its views take, with an element",
        "# that says it. scripts/swiftui-coverage.py wrote this. Do not edit. A form is its argument labels, without those",
        "# that take code. A view comes as a template, which a page gives.", "", "[forms]",
    ]
    lines += [row(form, forms[form]) for form in sorted(forms, key=str.lower)]
    lines += ["", "[actions]"] + [row(name, actions[name]) for name in sorted(actions, key=str.lower)]
    lines += ["", "[initializers]"] + [row(name, initializers[name]) for name in sorted(initializers, key=str.lower)]
    lines += ["", "[values]"] + [row(name, values[name], styles[name]) for name in sorted(values, key=str.lower)]
    lines += ["", "[words]"] + [row(name, words[name], said[name]) for name in sorted(words, key=str.lower)]
    FORMS.write_text("\n".join(lines) + "\n")
    of_content = sum(len(names) for names in contents.values())
    print(f"Wrote {len(modifiers)} modifiers, {len(elements)} elements, {of_content} modifiers of elements without "
          f"a view, {len(forms)} forms, {len(actions)} actions, {len(initializers)} initializers, {len(values)} values "
          f"and {len(words)} words to {LIST.parent}")


if __name__ == "__main__":
    main()
