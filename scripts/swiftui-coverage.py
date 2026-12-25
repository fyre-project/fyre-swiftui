#!/usr/bin/env python3
"""Writes Tests/FyreSwiftUITests/SwiftUICoverage.txt from the SDKs of the installed Xcode.

The list says on which platforms Apple has each modifier and element. Run this after a new Xcode arrives.
It keeps the notes of the list, which are written by hand, and adds new modifiers and views without one.
CoverageTests then fails until each new one is registered or has a note.
"""

import pathlib
import re
import subprocess

LIST = pathlib.Path(__file__).resolve().parent.parent / "Tests/FyreSwiftUITests/SwiftUICoverage.txt"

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


def declarations(source, conforms):
    """Yields (type, member or None, attributes) for the public structs and the methods of types.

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
                yield name, None, attributes
            if opens > closes:
                stack.append((depth, name, attributes))
        elif stack and depth == stack[-1][0] + 1:
            method = re.match(r'(?:[\w()]+ )*?func ([a-z]\w*)', line)
            words = line.split("func ")[0].split()
            type_name = stack[-1][1]
            modifies = type_name in MODIFIED or method and type_name in CONTENT and method.group(1) in OF_CONTENT
            if method and modifies and "public" in words and "static" not in words and method.group(1) not in NOT_MODIFIERS:
                yield type_name, method.group(1), stack[-1][2] + attributes
        depth += opens - closes
        while stack and depth <= stack[-1][0]:
            stack.pop()
        attributes = []


def read_sdks():
    """Returns the modifiers and the public structs, each as {name: {platform: (version, deprecated)}}, and the names of
    the structs that are views."""
    modifiers, structs, rows, conforms = {}, {}, {}, {}
    for platform, sdk in PLATFORMS.items():
        for file in interface_files(sdk):
            for type_name, member, attributes in declarations(file.read_text(), conforms):
                introduced, deprecated, unavailable = availability(attributes, platform)
                if unavailable:
                    continue
                if member is None:
                    table, name = structs, type_name
                else:
                    # What the rows of a list can do counts only for names that a view does not have.
                    table, name = rows if type_name == "DynamicViewContent" else modifiers, member
                found = table.setdefault(name, {})
                introduced = introduced or (0, 0)
                if platform in found:
                    # A name is as old as its first form, and it is an old name only when each form is.
                    introduced = min(introduced, found[platform][0])
                    deprecated = deprecated and found[platform][1]
                found[platform] = (introduced, deprecated)
    # A view conforms to `View`, or to a protocol that does, such as `Shape`.
    views = {"View"}
    while found := {name for name, names in conforms.items() if names & views} - views:
        views |= found
    return rows | modifiers, structs, views & structs.keys()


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
    sections, section = {"modifiers": {}, "elements": {}}, None
    if LIST.exists():
        for line in LIST.read_text().splitlines():
            if line.startswith("["):
                section = line.strip("[]")
            elif line and not line.startswith("#"):
                head, _, note = line.partition("|")
                name, *platforms = head.split()
                sections[section][name] = (" ".join(platforms), note.strip())
    return sections


def main():
    modifiers, structs, views = read_sdks()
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
        lines.append(f"{name:<46}{platforms:<48}{'| ' + note if note else ''}".rstrip())
    # Every public view of SwiftUI, and the elements of the client that are something else, such as `Tab`. Add one of
    # these by hand, then run this.
    lines += ["", "[elements]"]
    elements = sorted(views | old["elements"].keys(), key=str.lower)
    for name in elements:
        previous, note = old["elements"].get(name, ("", ""))
        platforms = platform_words(structs[name]) if name in structs and not note.startswith("own") else previous
        if not note and name in views and all(deprecated for _, deprecated in structs[name].values()):
            note = "old name"
        lines.append(f"{name:<46}{platforms:<48}{'| ' + note if note else ''}".rstrip())
    LIST.write_text("\n".join(lines).strip() + "\n")
    print(f"Wrote {len(modifiers)} modifiers and {len(elements)} elements to {LIST}")


if __name__ == "__main__":
    main()
