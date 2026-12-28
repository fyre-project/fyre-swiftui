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
"""

import pathlib
import re
import subprocess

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


def interface_files(sdk):
    path = subprocess.run(["xcrun", "--sdk", sdk, "--show-sdk-path"], capture_output=True, text=True, check=True)
    for framework in FRAMEWORKS:
        for folder in ("System/Library/Frameworks", "System/Cryptexes/OS/System/Library/Frameworks"):
            modules = pathlib.Path(path.stdout.strip(), folder, f"{framework}.framework/Modules/{framework}.swiftmodule")
            files = sorted(modules.glob("arm64*.swiftinterface"))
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
    names = ["modifiers", "elements", *CONTENT, "forms", "actions", "initializers"]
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
    LIST.write_text("\n".join(lines).strip() + "\n")
    lines = [
        "# Every form of SwiftUI's modifiers, each action of its modifiers and views, and each initializer of its views,",
        "# written by scripts/swiftui-coverage.py. Do not edit. A form is its argument labels, without those that take",
        "# code. A view comes as a template, which a page gives.", "", "[forms]",
    ]
    lines += [row(form, forms[form]) for form in sorted(forms, key=str.lower)]
    lines += ["", "[actions]"] + [row(name, actions[name]) for name in sorted(actions, key=str.lower)]
    lines += ["", "[initializers]"] + [row(name, initializers[name]) for name in sorted(initializers, key=str.lower)]
    FORMS.write_text("\n".join(lines) + "\n")
    of_content = sum(len(names) for names in contents.values())
    print(f"Wrote {len(modifiers)} modifiers, {len(elements)} elements, {of_content} modifiers of elements without "
          f"a view, {len(forms)} forms, {len(actions)} actions and {len(initializers)} initializers to {LIST.parent}")


if __name__ == "__main__":
    main()
