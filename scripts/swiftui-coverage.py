#!/usr/bin/env python3
"""Writes Tests/FyreSwiftUITests/SwiftUICoverage.txt and SwiftUIForms.txt from the SDKs of the installed Xcode.

The list says on which platforms Apple has each modifier and element. Run this after a new Xcode arrives.
It keeps the notes of the list, which are written by hand, and adds new modifiers and views without one.
CoverageTests then fails until each new one is registered or has a note.

A form of a modifier is the set of its argument labels, such as `contentMargins(for:edges:alignment:)`.
SwiftUIForms.txt has all of them. The list names those that the client does not take, and CoverageTests
fails until each new form is taken or named there.
"""

import pathlib
import re
import subprocess

LIST = pathlib.Path(__file__).resolve().parent.parent / "Tests/FyreSwiftUITests/SwiftUICoverage.txt"
FORMS = LIST.with_name("SwiftUIForms.txt")

PLATFORMS = {"ios": "iphoneos", "macos": "macosx", "tvos": "appletvos", "watchos": "watchos", "visionos": "xros"}
AVAILABILITY_NAMES = {"ios": "iOS", "macos": "macOS", "tvos": "tvOS", "watchos": "watchOS", "visionos": "visionOS"}
# The versions that the package asks for. The list leaves out what every supported version has.
DEPLOYMENT = {"ios": (18, 0), "macos": (15, 0), "tvos": (18, 0), "watchos": (11, 0), "visionos": (2, 0)}

# SwiftUI, and the frameworks that add their own modifiers to SwiftUI's views.
FRAMEWORKS = [
    "SwiftUI", "SwiftUICore", "_AuthenticationServices_SwiftUI", "_AVKit_SwiftUI", "_PhotosUI_SwiftUI",
    "_RealityKit_SwiftUI",
]
# The kinds of thing that a style can change.
MODIFIED = {"View", "Text", "Image", "Shape", "InsettableShape", "DynamicViewContent"}
# Toolbar items and tabs have modifiers of their own. Of those that no view has, these are compared.
CONTENT = {"ToolbarContent", "CustomizableToolbarContent", "TabContent"}
OF_CONTENT = {
    "axisBehavior", "contentMarginsRemoved", "defaultSectionExpansion", "sharedBackgroundVisibility", "visibilityPriority",
}
# Not modifiers, although they are public methods of these types.
NOT_MODIFIERS = {"body", "path"}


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


def labels(declaration):
    """The argument labels of a method, such as `("_", "edges")`, and those of the views that it takes. A view comes as
    code, which a page gives as a template. Other code, such as an action, is left out."""
    level, started, part, parts = 0, False, "", []
    rest = declaration[declaration.index("func ") + 5:]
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
    values, views = [], []
    for part in parts + [part]:
        label, _, kind = part.partition(":")
        words = [word for word in label.split() if not word.startswith("@")]
        if not words:
            continue
        # An autoclosure is a value to whoever calls the method, such as the item that `draggable` drags.
        if "->" not in kind or "@autoclosure" in kind:
            values.append(words[0])
        elif "Builder" in label:
            views.append(words[0])
    return tuple(values), tuple(views)


def declarations(source, conforms):
    """Yields (type, member or None, attributes, line) for the public structs and the methods of types.

    Adds to `conforms` what each type and protocol at the top level conforms to."""
    attributes, stack, depth = [], [], 0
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
        if not line:
            continue

        opened = re.match(r'(?:[\w()]+ )*?(extension|struct|protocol|class|enum) ([\w.]+)', line)
        opens, closes = code.count("{"), code.count("}")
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
            modifies = type_name in MODIFIED or method and type_name in CONTENT and method.group(1) in OF_CONTENT
            if method and modifies and "public" in words and "static" not in words and method.group(1) not in NOT_MODIFIERS:
                yield type_name, method.group(1), stack[-1][2] + attributes, line
        depth += opens - closes
        while stack and depth <= stack[-1][0]:
            stack.pop()
        attributes = []


def add(table, name, platform, introduced, deprecated):
    """A name or a form is as old as its first declaration, and it is deprecated only when each of them is."""
    found = table.setdefault(name, {})
    introduced = introduced or (0, 0)
    if platform in found:
        introduced = min(introduced, found[platform][0])
        deprecated = deprecated and found[platform][1]
    found[platform] = (introduced, deprecated)


def read_sdks():
    """Returns the modifiers, the public structs and the forms of the modifiers, each as
    {name: {platform: (version, deprecated)}}, the names of the structs that are views, and the views of each form."""
    modifiers, structs, rows, forms, taken_views, conforms = {}, {}, {}, {}, {}, {}
    for platform, sdk in PLATFORMS.items():
        for file in interface_files(sdk):
            for type_name, member, attributes, line in declarations(file.read_text(), conforms):
                introduced, deprecated, unavailable = availability(attributes, platform)
                if unavailable:
                    continue
                if member is None:
                    add(structs, type_name, platform, introduced, deprecated)
                    continue
                # What the rows of a list can do counts only for names that a view does not have.
                add(rows if type_name == "DynamicViewContent" else modifiers, member, platform, introduced, deprecated)
                values, builders = labels(line)
                form = f"{member}({''.join(label + ':' for label in values)})"
                add(forms, form, platform, introduced, deprecated)
                if builders:
                    taken_views.setdefault(form, set()).add(" ".join(builders))
    # A view conforms to `View`, or to a protocol that does, such as `Shape`.
    views = {"View"}
    while found := {name for name, names in conforms.items() if names & views} - views:
        views |= found
    return rows | modifiers, structs, views & structs.keys(), forms, taken_views


def platform_words(found):
    words = []
    for platform in PLATFORMS:
        if platform in found:
            introduced = found[platform][0]
            newer = introduced > DEPLOYMENT[platform]
            number = f":{introduced[0]}.{introduced[1]}".removesuffix(".0")
            words.append(platform + (number if newer else ""))
    return " ".join(words)


def read_list():
    """The sections of the list, each as {name: (platforms, note)}."""
    sections, section = {"modifiers": {}, "elements": {}, "forms": {}}, None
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


def main():
    modifiers, structs, views, forms, taken_views = read_sdks()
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
    for name in elements:
        previous, note = old["elements"].get(name, ("", ""))
        platforms = platform_words(structs[name]) if name in structs and not note.startswith("own") else previous
        if not note and name in views and all(deprecated for _, deprecated in structs[name].values()):
            note = "old name"
        lines.append(row(name, platforms, note))

    # The platforms on which a form is not deprecated. A form that is deprecated everywhere is left out.
    current = {
        form: {platform: value for platform, value in found.items() if not value[1]} for form, found in forms.items()
    }
    current = {form: platform_words(found) for form, found in current.items() if found}
    # Written by hand, and kept here as long as the SDK has the form.
    lines += ["", "[forms]"]
    for form in sorted(old["forms"].keys() & current.keys(), key=str.lower):
        lines.append(row(form, current[form], old["forms"][form][1]))
    LIST.write_text("\n".join(lines).strip() + "\n")
    lines = [
        "# Every form of SwiftUI's modifiers, written by scripts/swiftui-coverage.py. Do not edit.",
        "# A form is its argument labels, without those that take code. After the bar come the labels of the views",
        "# that it takes, which a page gives as templates.", "", "[forms]",
    ]
    for form in sorted(current, key=str.lower):
        note = "views " + ", ".join(sorted(taken_views[form])) if form in taken_views else ""
        lines.append(row(form, current[form], note))
    FORMS.write_text("\n".join(lines) + "\n")
    print(f"Wrote {len(modifiers)} modifiers, {len(elements)} elements and {len(current)} forms to {LIST.parent}")


if __name__ == "__main__":
    main()
