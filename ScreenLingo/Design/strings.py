#!/usr/bin/env python3
"""Lists the texts of the interface found in the Swift sources, as the keys Xcode gives them.

`strings.py` prints those a catalogue lacks; `strings.py --all` prints every one.
"""
import json, pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
FOLDERS = ["App/Sources", "Extensions/Common", "Extensions/Share", "Extensions/SelectedText", "Extensions/Widgets"]
SKIP = re.compile(
    r"systemImage:\s*$|systemName:\s*$|image:\s*$|verbatim:\s*$|identifier:\s*$|forKey:\s*$|named:\s*$|path:\s*$|kind:\s*$|"
    r"AppStorage\($|URL\(string:\s*$|\.host\(\)\s*==\s*$|case\s$|hasPrefix\($|code:\s*$|contains\($|withExtension:\s*$|"
    r"separator:\s*$|separatedBy:\s*$|joined\(separator:\s*$|forIdentifiers:\s*\[$|suiteName:\s*$|pathExtension:\s*$|label:\s*$|dateFormat\s*=\s*$|"
    r"filenameExtension:\s*$|scheme\s*==\s*$|name:\s*\"?$(?<!Locale)"
)

def literals(text):
    """Yields (what stands before, the literal with its interpolations) for every string in a file."""
    i, n = 0, len(text)
    while i < n:
        if text.startswith("//", i):
            i = text.find("\n", i) if "\n" in text[i:] else n
        elif text.startswith("/*", i):
            i = text.index("*/", i) + 2
        elif text.startswith('"""', i):
            i = text.index('"""', i + 3) + 3
        elif text[i] == '"':
            start, parts, j = i, [""], i + 1
            while text[j] != '"':
                if text.startswith("\\(", j):
                    depth, k = 1, j + 2
                    while depth:
                        if text[k] == '"':
                            k = text.index('"', k + 1)
                        depth += {"(": 1, ")": -1}.get(text[k], 0)
                        k += 1
                    parts += [("arg", text[j + 2:k - 1]), ""]
                    j = k
                elif text[j] == "\\":
                    parts[-1] += {"n": "\n", '"': '"', "t": "\t"}.get(text[j + 1], text[j + 1])
                    j += 2
                else:
                    parts[-1] += text[j]
                    j += 1
            yield text[max(0, start - 60):start], parts
            i = j + 1
        else:
            i += 1

def specifier(argument):
    if "format:" in argument:
        return "%@"
    whole = r"(\.count|\bcount|number|pages?|\+ 1|Tokens|characters|seconds|minutes|index|limit)\)?$"
    return "%lld" if re.search(whole, argument.strip()) else "%@"

def keys():
    found = {}
    for folder in FOLDERS:
        for file in sorted((ROOT / folder).rglob("*.swift")):
            for before, parts in literals(file.read_text()):
                key = "".join(p if isinstance(p, str) else specifier(p[1]) for p in parts)
                words = "".join(p for p in parts if isinstance(p, str))
                if SKIP.search(before) or not re.search(r"[A-Za-z]{2}", words):
                    continue
                # Identifiers, symbols and codes; a text of the interface starts with a capital or has spaces.
                if not re.match(r"[A-Z^%]", key) and " " not in key:
                    continue
                found.setdefault(key, file.relative_to(ROOT).as_posix())
    return found

if __name__ == "__main__":
    catalogue = ROOT / "Resources/Localizable.xcstrings"
    known = json.loads(catalogue.read_text())["strings"] if catalogue.exists() and "--all" not in sys.argv else {}
    last = None
    for key, file in keys().items():
        if key in known:
            continue
        if file != last:
            print("#", last := file)
        print(key.replace("\n", "\\n"))
