#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TARGET_ROOT="${1:-$REPO_ROOT}"

STATUS=0

python3 - "$TARGET_ROOT" <<'PY' || STATUS=1
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1]).resolve()
sources = root / "Sources"
violations = []


def add_violation(path, line, check, message):
    try:
        rel = path.relative_to(root).as_posix()
    except ValueError:
        rel = str(path)
    violations.append((rel, line, check, message))


def strip_swift_comments_and_strings(text):
    """Replace comments and string interiors with spaces while keeping exact line breaks."""
    n = len(text)
    out = []
    i = 0
    # Stack entries: ("interp", hashes, multiline, paren_depth)
    string_stack = []

    def enter_string(idx):
        hashes = 0
        j = idx
        while j < n and text[j] == "#":
            hashes += 1
            j += 1
        if j >= n or text[j] != '"':
            return None
        multiline = text[j : j + 3] == '"""'
        delim_len = 3 if multiline else 1
        out.append(" " * (hashes + delim_len))
        return j + delim_len, hashes, multiline

    def scan_string(idx, hashes, multiline):
        while idx < n:
            ch = text[idx]
            if ch == "\n":
                out.append("\n")
                idx += 1
                if not multiline:
                    return idx, False
                continue
            if ch == "\\":
                if text[idx + 1 : idx + 1 + hashes] == "#" * hashes:
                    after = idx + 1 + hashes
                    if after < n and text[after] == "(":
                        out.append(" " * (after - idx + 1))
                        string_stack.append((hashes, multiline, 1))
                        return after + 1, True
                    if after < n and text[after] != "\n":
                        out.append(" " * (after - idx + 1))
                        idx = after + 1
                        continue
            if multiline:
                if text[idx : idx + 3] == '"""' and text[idx + 3 : idx + 3 + hashes] == "#" * hashes:
                    out.append(" " * (3 + hashes))
                    return idx + 3 + hashes, False
            else:
                if ch == '"' and text[idx + 1 : idx + 1 + hashes] == "#" * hashes:
                    out.append(" " * (1 + hashes))
                    return idx + 1 + hashes, False
            out.append(" ")
            idx += 1
        return idx, False

    while i < n:
        ch = text[i]
        # Inside string interpolation expression: track parentheses to resume string.
        if string_stack:
            hashes, multiline, depth = string_stack[-1]
            if ch == "(":
                string_stack[-1] = (hashes, multiline, depth + 1)
                out.append(ch)
                i += 1
                continue
            if ch == ")":
                if depth == 1:
                    string_stack.pop()
                    out.append(" ")
                    i, entered_interp = scan_string(i + 1, hashes, multiline)
                    continue
                string_stack[-1] = (hashes, multiline, depth - 1)
                out.append(ch)
                i += 1
                continue

        # Line comment
        if ch == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                out.append(" ")
                i += 1
            continue

        # Nested block comment
        if ch == "/" and i + 1 < n and text[i + 1] == "*":
            depth = 1
            out.append("  ")
            i += 2
            while i < n and depth > 0:
                if text[i] == "/" and i + 1 < n and text[i + 1] == "*":
                    depth += 1
                    out.append("  ")
                    i += 2
                elif text[i] == "*" and i + 1 < n and text[i + 1] == "/":
                    depth -= 1
                    out.append("  ")
                    i += 2
                elif text[i] == "\n":
                    out.append("\n")
                    i += 1
                else:
                    out.append(" ")
                    i += 1
            continue

        # String literal (regular, multiline, or raw #*"..."#*)
        if ch == '"' or ch == "#":
            started = enter_string(i)
            if started is not None:
                next_i, hashes, multiline = started
                i, _ = scan_string(next_i, hashes, multiline)
                continue

        out.append(ch)
        i += 1

    return "".join(out)


def line_number_at(text, offset):
    return text.count("\n", 0, offset) + 1


def extract_balanced(text, open_idx, open_ch, close_ch):
    """Return (inner_text, close_idx) for balanced delimiters starting at open_idx."""
    depth = 0
    for idx in range(open_idx, len(text)):
        c = text[idx]
        if c == open_ch:
            depth += 1
        elif c == close_ch:
            depth -= 1
            if depth == 0:
                return text[open_idx + 1 : idx], idx
    return text[open_idx + 1 :], len(text)


all_swift_files = sorted(sources.rglob("*.swift")) if sources.exists() else []
raw_cache = {}
stripped_cache = {}
for path in all_swift_files:
    raw = path.read_text(encoding="utf-8")
    raw_cache[path] = raw
    stripped_cache[path] = strip_swift_comments_and_strings(raw)


# Check 1: filename-convention
for path in all_swift_files:
    name = path.name
    if name != "main.swift" and not re.match(r"^[A-Z]", name):
        add_violation(
            path,
            1,
            "filename-convention",
            f"Swift filename '{name}' must start with an uppercase letter (PascalCase)",
        )
    if name.endswith("Extensions.swift") or (name.endswith("Extension.swift") and "+" not in name):
        add_violation(
            path,
            1,
            "filename-convention",
            f"Extension file '{name}' must use '+' naming (e.g. Type+Feature.swift)",
        )


# Check 2: indentation-spaces
for path in all_swift_files:
    for lineno, line in enumerate(raw_cache[path].splitlines(), 1):
        if line.startswith("\t"):
            add_violation(
                path,
                lineno,
                "indentation-spaces",
                "Leading tab character found; indent with 4 spaces",
            )


# Check 3: swiftui-sync-layout
swiftui_dir = sources / "MarkdownView" / "MarkdownView+SwiftUI"
if swiftui_dir.exists():
    for path in sorted(swiftui_dir.rglob("*.swift")):
        stripped = stripped_cache[path]
        state_lines = set()
        for m in re.finditer(r"@State\b[^\n]*height", stripped, re.IGNORECASE):
            state_lines.add(line_number_at(stripped, m.start()))
        for m in re.finditer(
            r"@State(?:\s*\([^)]*\))?(?:\s+(?:private|fileprivate|internal|public|nonisolated))*\s+(?:var|let)\s+\w*height\w*",
            stripped,
            re.IGNORECASE,
        ):
            state_lines.add(line_number_at(stripped, m.start()))
        for lineno in sorted(state_lines):
            add_violation(
                path,
                lineno,
                "swiftui-sync-layout",
                "Do not mirror measured height in @State; report size synchronously from sizeThatFits(_:)",
            )
        for m in re.finditer(r"\.frame\s*\(", stripped):
            open_paren = stripped.find("(", m.start())
            args, _ = extract_balanced(stripped, open_paren, "(", ")")
            if re.search(r"\bminHeight\s*:", args):
                add_violation(
                    path,
                    line_number_at(stripped, m.start()),
                    "swiftui-sync-layout",
                    "Do not feed measured height back through .frame(...minHeight:); report size synchronously from sizeThatFits(_:)",
                )


# Check 4: single-build-theme-content
mdview_dir = sources / "MarkdownView"
THEME_ASSIGN_RE = re.compile(
    r"(?<![.\w])(?:(?P<recv>[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)\.)?theme\s*=(?!=)"
)
CONTENT_CALL_RE = re.compile(
    r"(?<![.\w])(?:(?P<recv>[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)\.)?(?P<method>setContent|setContentImmediately|setMarkdown|setMarkdownManually)\s*\("
)
DECL_PREFIX_RE = re.compile(r"(?:^|[;\s{(,])(?:var|let|func|case)\s+$")
BOUNDARY_RE = re.compile(r"^\s*(?:(?:public|internal|private|fileprivate|open|override|final|static|class|mutating|nonisolated|@\w+(?:\([^)]*\))?)\s+)*(?:func|init|deinit|class|struct|enum|extension|case)\b")


def receivers_match(theme_recv, call_recv):
    if theme_recv in (None, "self"):
        return call_recv in (None, "self", "super")
    return call_recv == theme_recv


def check_call_segment(segment, theme_recv, rest_of_file=""):
    for cm in CONTENT_CALL_RE.finditer(segment):
        prefix = segment[: cm.start()]
        if re.search(r"\bfunc\s+$", prefix):
            continue
        if not receivers_match(theme_recv, cm.group("recv")):
            continue
        method = cm.group("method")
        open_paren = segment.find("(", cm.start())
        combined = segment + ("\n" + rest_of_file if rest_of_file else "")
        args, _ = extract_balanced(combined, open_paren, "(", ")")
        # CodeView.theme only sets needsTextRebuild = true and defers rendering to setContent(_:highlightMap:highlightKey:).
        if method == "setContent" and re.search(r"\bhighlightMap\s*:", args):
            continue
        return method
    return None


if mdview_dir.exists():
    for path in sorted(mdview_dir.rglob("*.swift")):
        stripped = stripped_cache[path]
        lines = stripped.splitlines()
        for idx, line in enumerate(lines):
            for tm in THEME_ASSIGN_RE.finditer(line):
                recv = tm.group("recv")
                if recv is None and DECL_PREFIX_RE.search(line[: tm.start()]):
                    continue
                if recv is None and re.search(r":\s*[^=]*$", line[: tm.start()]):
                    continue

                # Check same line after ';' first.
                tail = line[tm.end() :]
                if ";" in tail:
                    after_semi = tail.split(";", 1)[1]
                    hit = check_call_segment(after_semi, recv, "\n".join(lines[idx + 1 : idx + 6]))
                    if hit:
                        add_violation(
                            path,
                            idx + 1,
                            "single-build-theme-content",
                            f"Assigning '.theme =' followed by '{hit}(...)' triggers two builds; use setContentImmediately(_:theme:) or applyWithoutRebuilding(theme:)",
                        )
                        continue

                # Check next up to 3 non-blank stripped lines within the same block.
                seen = 0
                brace_balance = 0
                for j in range(idx + 1, len(lines)):
                    next_line = lines[j]
                    if not next_line.strip():
                        continue
                    if BOUNDARY_RE.match(next_line):
                        break
                    # Stop if an earlier closing brace exits the current scope.
                    if next_line.lstrip().startswith("}"):
                        break
                    seen += 1
                    hit = check_call_segment(next_line, recv, "\n".join(lines[j + 1 : j + 6]))
                    if hit:
                        add_violation(
                            path,
                            idx + 1,
                            "single-build-theme-content",
                            f"Assigning '.theme =' followed within {seen} non-blank line(s) by '{hit}(...)' triggers two builds; use setContentImmediately(_:theme:) or applyWithoutRebuilding(theme:)",
                        )
                        break
                    brace_balance += next_line.count("{") - next_line.count("}")
                    if brace_balance < 0:
                        break
                    if seen >= 3:
                        break


# Check 5: catalyst-uikit-first
if mdview_dir.exists():
    for path in sorted(mdview_dir.rglob("*.swift")):
        lines = stripped_cache[path].splitlines()
        stack = []
        for lineno, line in enumerate(lines, 1):
            s = line.strip()
            if re.match(r"^#if\b", s):
                stack.append([(lineno, s)])
            elif re.match(r"^#elseif\b", s):
                if stack:
                    stack[-1].append((lineno, s))
            elif re.match(r"^#else\b", s):
                if stack:
                    stack[-1].append((lineno, s))
            elif re.match(r"^#endif\b", s):
                if stack:
                    chain = stack.pop()
                    appkit_idx = [
                        (i, ln)
                        for i, (ln, cond) in enumerate(chain)
                        if re.search(r"(?<!!)\bcanImport\s*\(\s*AppKit\s*\)", cond)
                    ]
                    uikit_idx = [
                        (i, ln)
                        for i, (ln, cond) in enumerate(chain)
                        if re.search(r"(?<!!)\bcanImport\s*\(\s*UIKit\s*\)", cond)
                    ]
                    if appkit_idx and uikit_idx and appkit_idx[0][0] < uikit_idx[0][0]:
                        add_violation(
                            path,
                            appkit_idx[0][1],
                            "catalyst-uikit-first",
                            "'canImport(AppKit)' checked before 'canImport(UIKit)'; check 'canImport(UIKit)' first because Mac Catalyst defines both",
                        )


# Check 6: nsobject-attributed-values
NSOBJECT_TARGETS = (
    "HolderAttachment",
    "ContextViewAttachment",
    "BlockquoteGroup",
    "MarkLineDrawingAction",
    "InlineCodeBackground",
)
ALLOWED_BASES = {"NSObject", "TextLabel.Attachment", "TextLabel.LineDrawingAction"}
FORBIDDEN_CONFORMANCES = {"Equatable", "Hashable"}
NSOBJECT_DECL_RE = re.compile(
    r"\b(?P<kind>class|struct|enum|actor)\s+(?P<name>"
    + "|".join(NSOBJECT_TARGETS)
    + r")\b(?P<header>[^{]*)\{"
)
NSOBJECT_EXT_RE = re.compile(
    r"\bextension\s+(?:[A-Za-z_]\w*\.)*(?P<name>"
    + "|".join(NSOBJECT_TARGETS)
    + r")\s*:(?P<clause>[^{]*)\{"
)


def parse_conformances(clause):
    clause = re.split(r"\bwhere\b", clause, maxsplit=1)[0]
    items = []
    for raw_item in clause.split(","):
        cleaned = re.sub(r"@\w+(?:\([^)]*\))?", "", raw_item).strip()
        if cleaned:
            items.append(cleaned)
    return items


nsobject_dirs = [d for d in (sources / "MarkdownView", sources / "WatchMarkdownView") if d.exists()]
found_nsobject_types = set()
for d in nsobject_dirs:
    for path in sorted(d.rglob("*.swift")):
        stripped = stripped_cache[path]
        for m in NSOBJECT_DECL_RE.finditer(stripped):
            kind = m.group("kind")
            name = m.group("name")
            header = m.group("header")
            lineno = line_number_at(stripped, m.start())
            found_nsobject_types.add(name)
            if kind != "class":
                add_violation(
                    path,
                    lineno,
                    "nsobject-attributed-values",
                    f"'{name}' must be an NSObject class subclass, not '{kind}' (FlowDown #452)",
                )
                continue
            clause = header.split(":", 1)[1] if ":" in header else ""
            conformances = parse_conformances(clause)
            if not any(c in ALLOWED_BASES for c in conformances):
                add_violation(
                    path,
                    lineno,
                    "nsobject-attributed-values",
                    f"'{name}' must inherit from NSObject, TextLabel.Attachment, or TextLabel.LineDrawingAction (FlowDown #452)",
                )
            for c in conformances:
                short = c.split(".")[-1]
                if short in FORBIDDEN_CONFORMANCES:
                    add_violation(
                        path,
                        lineno,
                        "nsobject-attributed-values",
                        f"'{name}' must not declare Swift '{short}' conformance; override NSObject isEqual(_:)/hash instead (FlowDown #452)",
                    )
        for m in NSOBJECT_EXT_RE.finditer(stripped):
            name = m.group("name")
            lineno = line_number_at(stripped, m.start())
            for c in parse_conformances(m.group("clause")):
                short = c.split(".")[-1]
                if short in FORBIDDEN_CONFORMANCES:
                    add_violation(
                        path,
                        lineno,
                        "nsobject-attributed-values",
                        f"extension on '{name}' must not declare Swift '{short}' conformance (FlowDown #452)",
                    )

if (sources / "MarkdownView").exists():
    for name in NSOBJECT_TARGETS:
        if name not in found_nsobject_types:
            add_violation(
                sources / "MarkdownView",
                1,
                "nsobject-attributed-values",
                f"Expected NSObject attribute type '{name}' not found under Sources/MarkdownView or Sources/WatchMarkdownView",
            )


# Check 7: table-intrinsic-width
table_dir = sources / "MarkdownView" / "Components" / "TableView"
if table_dir.exists():
    found_intrinsic = False
    for path in sorted(table_dir.rglob("*.swift")):
        stripped = stripped_cache[path]
        for tm in re.finditer(r"\b(?:class|extension)\s+TableView\b[^{]*\{", stripped):
            open_brace = stripped.find("{", tm.start())
            body, _ = extract_balanced(stripped, open_brace, "{", "}")
            body_start = open_brace + 1
            for im in re.finditer(r"\bvar\s+intrinsicContentSize\s*:\s*CGSize\s*\{", body):
                found_intrinsic = True
                prop_brace = body.find("{", im.start())
                prop_body, _ = extract_balanced(body, prop_brace, "{", "}")
                lineno = line_number_at(stripped, body_start + im.start())
                if not re.search(
                    r"\bwidth\s*:\s*(?:[A-Za-z_]\w*\.)?\.?noIntrinsicMetric\b",
                    prop_body,
                ):
                    add_violation(
                        path,
                        lineno,
                        "table-intrinsic-width",
                        "TableView.intrinsicContentSize must keep noIntrinsicMetric for width so host windows remain horizontally resizable",
                    )
    if not found_intrinsic:
        add_violation(
            table_dir,
            1,
            "table-intrinsic-width",
            "TableView.intrinsicContentSize declaration not found under Sources/MarkdownView/Components/TableView/",
        )


# Check 8: deployment-target-observable
for path in all_swift_files:
    stripped = stripped_cache[path]
    lines = stripped.splitlines()
    for lineno, line in enumerate(lines, 1):
        m = re.search(r"@Observable\b", line)
        if not m:
            continue
        before_on_line = line[: m.start()]
        guarded = "@available(" in before_on_line
        if not guarded:
            checked = 0
            for prev_idx in range(lineno - 2, -1, -1):
                prev = lines[prev_idx].strip()
                if not prev:
                    continue
                if "@available(" in prev:
                    guarded = True
                    break
                if any(tok in prev for tok in ("{", "}", ";")):
                    break
                if not prev.startswith("@"):
                    break
                checked += 1
                if checked >= 4:
                    break
        if not guarded:
            add_violation(
                path,
                lineno,
                "deployment-target-observable",
                "Unconditional @Observable is incompatible with Package.swift deployment targets (iOS 16 / macOS 13 / watchOS 8)",
            )


# Check 9: watch-no-uikit-appkit
watch_dir = sources / "WatchMarkdownView"
WATCH_IMPORT_RE = re.compile(
    r"^\s*(?:@[A-Za-z_]\w*(?:\([^)]*\))?\s+)*(?:(?:public|internal|private|fileprivate|package)\s+)?import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?(UIKit|AppKit)\b"
)
if watch_dir.exists():
    for path in sorted(watch_dir.rglob("*.swift")):
        for lineno, line in enumerate(stripped_cache[path].splitlines(), 1):
            m = WATCH_IMPORT_RE.match(line)
            if m:
                add_violation(
                    path,
                    lineno,
                    "watch-no-uikit-appkit",
                    f"WatchMarkdownView must not import {m.group(1)}",
                )


# Check 10: nonisolated-static-constants (prevents Swift 6 @MainActor default-arg isolation traps)
MAIN_ACTOR_TYPE_RE = re.compile(
    r"@MainActor\s+(?:(?:public|internal|private|fileprivate|package|open|final)\s+)*(?:enum|struct|class)\s+(?P<name>[A-Za-z_]\w*)[^{]*\{"
)
SCALAR_STATIC_LET_RE = re.compile(
    r"^\s*(?:(?:public|internal|private|fileprivate|package)\s+)?static\s+let\s+[A-Za-z_]\w*\s*:\s*(?:CGFloat|Int|Double|Float|Bool|String|TimeInterval)\s*="
)
for path in all_swift_files:
    stripped = stripped_cache[path]
    for tm in MAIN_ACTOR_TYPE_RE.finditer(stripped):
        open_brace = stripped.find("{", tm.start())
        body, _ = extract_balanced(stripped, open_brace, "{", "}")
        body_start_line = line_number_at(stripped, open_brace)
        for rel_idx, line in enumerate(body.splitlines()):
            if "nonisolated" in line:
                continue
            if SCALAR_STATIC_LET_RE.match(line):
                add_violation(
                    path,
                    body_start_line + rel_idx,
                    "nonisolated-static-constants",
                    f"Pure scalar 'static let' inside @MainActor type '{tm.group('name')}' must be 'nonisolated' so nonisolated callers/default args compile under Swift 6",
                )


for rel, lineno, check, message in sorted(violations):
    print(f"{rel}:{lineno}: [{check}] {message}")

if violations:
    sys.exit(1)
PY

# Check 11: swiftlint
SWIFTLINT_STATE="ran"
if command -v swiftlint >/dev/null 2>&1; then
    if [ -f "$TARGET_ROOT/.swiftlint.yml" ]; then
        if ! (cd "$TARGET_ROOT" && swiftlint lint --config .swiftlint.yml --strict --quiet); then
            STATUS=1
        fi
    else
        echo "[warn] [swiftlint] $TARGET_ROOT/.swiftlint.yml not found; skipping" >&2
        SWIFTLINT_STATE="skipped"
    fi
else
    echo "[warn] [swiftlint] swiftlint not found on PATH; skipping" >&2
    SWIFTLINT_STATE="skipped"
fi

if [ "$STATUS" -ne 0 ]; then
    echo "[!] lint failed" >&2
    exit 1
fi

if [ "$SWIFTLINT_STATE" = "ran" ]; then
    echo "[*] lint passed (11 checks)"
else
    echo "[*] lint passed (10 checks; swiftlint skipped)"
fi
