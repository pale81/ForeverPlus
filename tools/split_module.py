"""Splits a large Lua file of the addon into files of at most MAX lines and checks that the tests behave the same.

The parts share file-local names through a table `ns.<Name>Private` (P):
- constants and functions are exported at the end of their file (`P.X = X`) and imported at the top of the
  files loaded after it (`local X = P.X`), so tests reaching them through upvalues keep working;
- names assigned again after their declaration (state) live in P only (`P.X`) in every part.

Commands (run in the addon folder):
  python3 tools/split_module.py split <file> [--max 900]
      Splits <file> (e.g. Modules/Talents.lua) at its section comments, adds the parts to ForeverPlus.toc after it.
  python3 tools/split_module.py verify <base checkout> [--private <Name>]
      Runs the tests here and in <base checkout> (same tests before the split) with every upvalue lookup that
      finds nothing logged, compares output and lookups. With --private, test calls uv/setuv/upvalue that now
      miss a name moved into ns.<Name>Private are rewritten to use that table, and the run is repeated.
  python3 tools/split_module.py audit
      Checks all split modules for what the tests may miss: a name other files keep a copy of that is set again,
      a name living in P used without P., an earlier file's local used as a global. Part of tools/check.sh.
Afterwards: luacheck, sh tools/check.sh, a look at the diff.
"""
import argparse
import collections
import os
import re
import subprocess
import sys
import tempfile

DECL = re.compile(r"^local\s+(function\s+)?([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)*)\s*(=|\(|--|$)")
GLOBAL = re.compile(r":(\d+):\d+: \(W(11[123])\) .*'(\w+)'")
STRINGS = re.compile(r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|\[\[.*?\]\]|--.*$')
NS_LINE = re.compile(r"^local\s+\w+\s*,\s*ns\s*=\s*\.\.\.")
MODULE_LINE = re.compile(r'^local\s+(\w+)\s*=\s*ns:NewModule\("(\w+)"')
NO_START = re.compile(r"^(end\b|\}|\)|else\b|elseif\b|until\b|\s|$)")
DEV = os.environ.get("FP_DEV", os.path.expanduser("~/ForeverPlus-dev"))
LUA = os.path.join(DEV, "lua51", "bin", "lua")
LUAC = os.path.join(DEV, "lua51", "bin", "luac")


def names_of(match):
    return re.split(r"\s*,\s*", match.group(2))


def sub_code(line, fn):
    """Applies fn to the code of a line, not to its strings and comments."""
    out, pos = [], 0
    for m in STRINGS.finditer(line):
        out.append(fn(line[pos:m.start()]))
        out.append(m.group(0))
        pos = m.end()
    out.append(fn(line[pos:]))
    return "".join(out)


def rename_in_code(line, pattern, repl):
    """Replaces pattern in the code of a line, but not table keys: `{ x = ...` / `, x = ...` inside braces on
    the line, or `x = ...,` as a line of a table spread over several lines."""
    out, pos, depth = [], 0, 0
    field = re.match(r"^\s*([A-Za-z_]\w*)\s*=(?!=).*,\s*(--.*)?$", line)
    field_end = field.end(1) if field else -1

    def code(segment):
        nonlocal depth
        result, last = [], 0
        for m in pattern.finditer(segment):
            before = segment[last:m.start()]
            depth_here = depth + before.count("{") - before.count("}")
            is_key = (depth_here > 0 and re.match(r"\s*=(?!=)", segment[m.end():])) or (pos == 0 and m.end() == field_end)
            result.append(before + (m.group(0) if is_key else m.expand(repl)))
            depth, last = depth_here, m.end()
        tail = segment[last:]
        depth += tail.count("{") - tail.count("}")
        result.append(tail)
        return "".join(result)

    for m in STRINGS.finditer(line):
        out.append(code(line[pos:m.start()]))
        out.append(m.group(0))
        pos = m.end()
    out.append(code(line[pos:]))
    return "".join(out)


ASSIGN = re.compile(r"(?:^|;|\bthen\b|\bdo\b|\belse\b|\bend\b|\))\s*"
                    r"((?:[A-Za-z_][\w.]*(?:\[[^\]]*\])*\s*,\s*)*[A-Za-z_][\w.]*(?:\[[^\]]*\])*)\s*=(?!=)")


def assigned_names(line):
    """Plain names (not fields) assigned on a line, also in a list (`a, b = ...`) or `function name(`."""
    code = code_only(line)
    if re.match(r"^\s*local\b", code):
        code = re.sub(r"^\s*local\s+(function\s+)?[\w\s,]*", "", code)
    out = set(re.findall(r"^\s*function\s+([A-Za-z_]\w*)\s*\(", code))
    for m in ASSIGN.finditer(code):
        for target in re.split(r"\s*,\s*", m.group(1)):
            if re.fullmatch(r"[A-Za-z_]\w*", target):
                out.add(target)
    return out


def code_only(line):
    """The code of a line without strings and comments."""
    return STRINGS.sub(lambda m: "" if m.group(0).startswith("--") else '""', line)


def indent(line):
    return len(line) - len(line.lstrip("\t"))


def local_lines(chunk, nm, strict=True):
    """Lines where nm means a local of a function (its scope by indentation), not the top-level name. Raises
    ValueError for `local nm = ... nm ...`, where the same line means both."""
    shadow = re.compile(r"^(\t+)local\s[^=]*\b%s\b|function\s*[\w.:]*\s*\([^)]*\b%s\b|^(\t*)for\s+[\w\s,]*\b%s\b[\w\s,]*(=|\bin\b)"
                        % ((re.escape(nm),) * 3))
    out = set()
    for no, line in enumerate(chunk):
        code = code_only(line)
        if not shadow.search(code):
            continue
        own = indent(line)
        is_local = code.lstrip().startswith("local")
        if strict and is_local and re.search(r"=.*\b%s\b" % re.escape(nm), code):
            raise ValueError("%d: `local %s = ... %s ...`" % (no + 1, nm, nm))
        out.add(no)
        for later in range(no + 1, len(chunk)):
            text = chunk[later]
            if text.strip() == "" or text.lstrip().startswith("--"):
                out.add(later)
                continue
            if (indent(text) < own) if is_local else (indent(text) <= own):
                break
            out.add(later)
    return out


def compiles(lines):
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False, encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    try:
        return subprocess.run([LUAC, "-p", f.name], capture_output=True).returncode == 0
    finally:
        os.unlink(f.name)


# ---------------------------------------------------------------------------------------------------------------
# Cut points
# ---------------------------------------------------------------------------------------------------------------
def cut_score(lines, i):
    """How good a part start line i is: 3 a section heading, 2 a comment after a blank line, 1 any top-level
    statement after a blank line or an end, 0 not possible."""
    line, prev = lines[i], lines[i - 1]
    if NO_START.match(line):
        return 0
    if line.startswith("----") and i + 1 < len(lines) and lines[i + 1].startswith("-- "):
        return 3
    if prev.strip() == "" and line.startswith("--"):
        return 2
    if prev.strip() == "" or re.match(r"^(end\)?\)?|\})\s*$", prev):
        return 1
    return 0


def choose_cuts(lines, maximum):
    target = maximum * 2 // 3
    cuts = [0]
    while len(lines) - cuts[-1] > maximum:
        start = cuts[-1]
        best, best_key = None, None
        for i in range(start + 150, min(start + maximum, len(lines) - 100)):
            s = cut_score(lines, i)
            if not s:
                continue
            key = (s, -abs(i - start - target))
            if (best_key is None or key > best_key) and compiles(lines[start:i]):
                best, best_key = i, key
        if best is None:
            sys.exit("no place to cut after line %d" % (start + 1))
        cuts.append(best)
    if not compiles(lines[cuts[-1]:]):
        sys.exit("the last part does not compile on its own")
    return cuts


def part_name(stem, chunk, used):
    heading = next((l[2:].strip() for l in chunk if re.match(r"^-- \w", l)), "")
    text = re.split(r"[:(,.;]", heading)[0]
    words = [w for w in re.findall(r"[A-Za-z]+", text) if w.lower() not in ("the", "a", "an", "of", "and")]
    word = "".join(w[:1].upper() + w[1:] for w in words[:2])[:20] or "Part"
    name = stem + word
    n = 2
    while name in used:
        name, n = "%s%s%d" % (stem, word, n), n + 1
    used.add(name)
    return name, heading


# ---------------------------------------------------------------------------------------------------------------
# Split
# ---------------------------------------------------------------------------------------------------------------
def declarations(chunk):
    out = {}
    for no, line in enumerate(chunk):
        m = DECL.match(line)
        if m:
            for nm in names_of(m):
                out.setdefault(nm, no)
    return out


def split(args):
    src = args.file
    folder, base = os.path.split(src)
    stem = base[:-4]
    lines = open(src, encoding="utf-8").read().split("\n")
    if lines[-1] == "":
        lines.pop()
    priv = "ns.%sPrivate" % stem
    if priv in "\n".join(lines):
        sys.exit("%s is used already" % priv)
    ns_at = next((i for i, l in enumerate(lines) if NS_LINE.match(l)), None)
    if ns_at is None:
        sys.exit("no `local _, ns = ...` line")
    module = next((MODULE_LINE.match(l) for l in lines if MODULE_LINE.match(l)), None)
    has_l = any(l == "local L = ns.L" for l in lines[:ns_at + 5])

    cuts = choose_cuts(lines, args.max)
    chunks = [lines[a:b] for a, b in zip(cuts, cuts[1:] + [len(lines)])]
    used = {stem}
    parts = [(base, None)]
    for chunk in chunks[1:]:
        name, heading = part_name(stem, chunk, used)
        parts.append((name + ".lua", heading))
    files = [p[0] for p in parts]

    header = ["local _, ns = ..."] + (["local L = ns.L"] if has_l else [])
    if module:
        header.append('local %s = ns:GetModule("%s")' % (module.group(1), module.group(2)))
    header.append("local P = %s" % priv)

    def body(k, chunk):
        return chunk if k == 0 else header + [""] + chunk

    def lint(k, chunk):
        path = os.path.join(folder, files[k])
        with open(path, "w", encoding="utf-8") as f:
            f.write("\n".join(body(k, chunk)) + "\n")
        res = subprocess.run(["luacheck", "--no-config", "--std", "none", "--formatter", "plain", "--codes", "--", path], capture_output=True, text=True)
        return [(m.group(2), m.group(3)) for m in GLOBAL.finditer(res.stdout)]

    def cross_names(chs):
        owner = {}
        for k, chunk in enumerate(chs):
            for nm in declarations(chunk):
                owner.setdefault(nm, k)
        cross, assigned = collections.defaultdict(set), set()
        for k, chunk in enumerate(chs):
            for code, nm in lint(k, chunk):
                if nm in owner and owner[nm] < k:  # later uses only; an earlier use was a global already
                    cross[nm].add(k)
                    if code == "111":  # set, not a field of it changed
                        assigned.add(nm)
        return owner, cross, assigned

    owner, cross, assigned = cross_names(chunks)

    # Names assigned again after their declaration live in P.
    def rebound(nm):
        for chunk in chunks:
            for line in chunk:
                m = DECL.match(line)
                if m and nm in names_of(m):
                    continue
                if re.match(r"^\s*%s\s*=.*,\s*(--.*)?$" % re.escape(nm), line):
                    continue  # a field of a table constructor
                if nm in assigned_names(line):
                    return True
        return False

    mutable = sorted(nm for nm in cross if nm in assigned or rebound(nm))
    mutable_re = re.compile(r"(?<![\w.:])(%s)\b" % "|".join(mutable or ["\0none"]))

    for k, chunk in enumerate(chunks):
        skip = {}
        for nm in mutable:
            try:
                skip[nm] = local_lines(chunk, nm)
            except ValueError as err:
                sys.exit("%s line %s; rename that local first" % (files[k], err))
        new = []
        for no, line in enumerate(chunk):
            names_here = [nm for nm in mutable if no not in skip[nm]]
            line_re = re.compile(r"(?<![\w.:])(%s)\b" % "|".join(names_here or ["\0none"]))
            m = DECL.match(line)
            if m and any(v in mutable for v in names_of(m)):
                vars_ = names_of(m)
                keep = [v for v in vars_ if v not in mutable]
                rest = line[m.end(3):] if m.group(3) == "=" else ""
                if m.group(1):
                    line = rename_in_code(line.replace("local function ", "function ", 1), line_re, r"P.\1")
                elif rest and keep:
                    code, comment = (rest.split("--", 1) + [None])[:2]
                    values = [v.strip() for v in code.split(",")]
                    if len(values) != len(vars_):
                        sys.exit("cannot split the declaration: %s" % line)
                    own = [(v, x) for v, x in zip(vars_, values) if v not in mutable]
                    shared = [(v, x) for v, x in zip(vars_, values) if v in mutable]
                    line = "local %s = %s; %s = %s" % (", ".join(v for v, _ in own), ", ".join(x for _, x in own),
                                                       ", ".join("P." + v for v, _ in shared), ", ".join(x for _, x in shared))
                    if comment is not None:
                        line += " --" + comment
                elif rest:
                    line = "%s =%s" % (", ".join("P." + v for v in vars_), rest)
                elif keep:
                    line = "local " + ", ".join(keep)
                else:
                    continue
            else:
                line = rename_in_code(line, line_re, r"P.\1")
            new.append(line)
        chunks[k] = new

    owner, cross, _ = cross_names(chunks)

    def wrap(names):
        out, left, right = [], [], []
        for nm in names:
            left.append(nm)
            right.append("P." + nm)
            if len(", ".join(left)) + len(", ".join(right)) > 90:
                out.append("local %s = %s" % (", ".join(left), ", ".join(right)))
                left, right = [], []
        if left:
            out.append("local %s = %s" % (", ".join(left), ", ".join(right)))
        return out

    title = stem
    for k, chunk in enumerate(chunks):
        exports = sorted(nm for nm in cross if owner[nm] == k)
        imports = sorted(nm for nm in cross if k in cross[nm])
        if k == 0:
            out = list(chunk)
            at = next(i for i, l in enumerate(out) if NS_LINE.match(l)) + 1
            out[at:at] = ["local P = {} -- shared with the %s*.lua files after this one in ForeverPlus.toc" % stem,
                          "%s = P" % priv]
        else:
            text = "\n".join(chunk)
            out = ["-- %s: %s" % (title, parts[k][1] or "part %d" % (k + 1)), "local _, ns = ..."]
            if has_l and re.search(r"(?<![\w.:])L\b", text):
                out.append("local L = ns.L")
            if module and re.search(r"(?<![\w.:])%s\b" % module.group(1), text):
                out.append('local %s = ns:GetModule("%s")' % (module.group(1), module.group(2)))
            if mutable_re.search(text) or imports or exports or "P." in text:
                out.append("local P = %s" % priv)
            out += wrap(imports) + [""] + chunk
        if exports:
            while out and out[-1] == "":
                out.pop()
            out += ["", "-- For the %s*.lua files loaded after this one." % stem]
            out += ["P.%s = %s" % (n, n) for n in exports]
        with open(os.path.join(folder, files[k]), "w", encoding="utf-8") as f:
            f.write("\n".join(out) + "\n")
        if not compiles(out):
            sys.exit("%s does not compile" % files[k])
        print("%5d %s" % (len(out), os.path.join(folder, files[k])))
    print("shared: %d, state in P: %s" % (len(cross), ", ".join(mutable) or "none"))

    # The module variable may be unused in the first file now: keep the call, drop the name.
    if module:
        first = os.path.join(folder, files[0])
        res = subprocess.run(["luacheck", "--formatter", "plain", "--codes", "--", first], capture_output=True, text=True)
        if "(W211) unused variable '%s'" % module.group(1) in res.stdout:
            text = open(first, encoding="utf-8").read()
            text = re.sub(r"(?m)^local %s\s*=\s*ns:NewModule\(" % module.group(1), "ns:NewModule(", text, count=1)
            open(first, "w", encoding="utf-8").write(text)

    # Every use of a name moved into P must say P.: a bare one would be a global now.
    left = []
    for f in files:
        path = os.path.join(folder, f)
        res = subprocess.run(["luacheck", "--no-config", "--std", "none", "--formatter", "plain", "--codes", "--", path],
                             capture_output=True, text=True)
        left += ["%s:%s %s" % (path, m.group(1), m.group(3)) for m in GLOBAL.finditer(res.stdout) if m.group(3) in mutable]
    if left:
        sys.exit("moved names still used without P.:\n  " + "\n  ".join(left))

    toc = open("ForeverPlus.toc", encoding="utf-8").read()
    entry = (folder + "\\" + base).replace("/", "\\")
    if entry + "\n" not in toc:
        sys.exit("%s not in ForeverPlus.toc" % entry)
    toc = toc.replace(entry + "\n", "".join((folder + "\\" + f).replace("/", "\\") + "\n" for f in files), 1)
    open("ForeverPlus.toc", "w", encoding="utf-8").write(toc)


# ---------------------------------------------------------------------------------------------------------------
# Verify
# ---------------------------------------------------------------------------------------------------------------
LOG_MISS = ('if not n then io.stderr:write("UVMISS ", tostring(name), " ", '
            '(debug.traceback("", 2):gsub("\\n%s*", "|")):sub(1, 200), "\\n") KIND end')
COUNTER = """local real, n = assert, 0
assert = function(...) n = n + 1 return real(...) end
local realexit = os.exit
local p = newproxy(true)
getmetatable(p).__gc = function() io.stderr:write("ASSERTS " .. n .. "\\n") end
ASSERT_COUNTER_KEEP = p
os.exit = function(...) io.stderr:write("ASSERTS " .. n .. "\\n") return realexit(...) end
"""


def test_files(root):
    tests = os.path.join(root, "tests")
    out = [os.path.join(tests, f) for f in os.listdir(tests) if f.endswith(".lua")]
    suite = os.path.join(tests, "suite")
    if os.path.isdir(suite):
        out += [os.path.join(suite, f) for f in os.listdir(suite) if f.endswith(".lua")]
    return out


def run_logged(root, counter):
    saved = {}
    for path in test_files(root):
        text = open(path, encoding="utf-8").read()
        logged = re.sub(r"if not n then (return|break) end", lambda m: LOG_MISS.replace("KIND", m.group(1)), text)
        if logged != text:
            saved[path] = text
            open(path, "w", encoding="utf-8").write(logged)
    try:
        env = dict(os.environ, LUA_INIT="@" + counter, QUESTIEDB=os.environ.get("QUESTIEDB", os.path.join(DEV, "QuestieDB") + "/"))
        res = subprocess.run([LUA, "run.lua", ".."], cwd=os.path.join(root, "tests"), env=env, capture_output=True, text=True)
    finally:
        for path, text in saved.items():
            open(path, "w", encoding="utf-8").write(text)
    output = re.sub(r"0x[0-9a-f]+", "ADDR", res.stdout + res.stderr)
    output = re.sub(r"\([0-9.]+ ms\)", "(MS)", output)
    misses = collections.Counter(l for l in output.split("\n") if l.startswith("UVMISS "))
    rest = [l for l in output.split("\n") if not l.startswith("UVMISS ") and not l.startswith("ASSERTS ")]
    asserts = re.findall(r"ASSERTS (\d+)", output)
    return res.returncode, rest, misses, asserts[-1] if asserts else "?"


def moved_state(root, private):
    """Names that live in ns.<private>Private as state (not the exported constants and functions)."""
    marker = "ns.%sPrivate" % private
    used, exported = set(), set()
    for folder in ("Modules", "Core"):
        if not os.path.isdir(os.path.join(root, folder)):
            continue
        for f in os.listdir(os.path.join(root, folder)):
            path = os.path.join(root, folder, f)
            if f.startswith(private) and f.endswith(".lua"):
                text = open(path, encoding="utf-8").read()
                if marker in text:
                    used |= set(re.findall(r"(?<![\w.:])P\.(\w+)", text))
                    exported |= set(re.findall(r"^P\.(\w+) = \1$", text, re.M))
    return used - exported


def call_args(text, start):
    """Arguments of the call whose "(" ends just before start, and the index after its ")"."""
    depth, args, cur, i, quote = 0, [], start, start, None
    while i < len(text):
        c = text[i]
        if quote:
            if c == "\\":
                i += 1
            elif c == quote:
                quote = None
        elif c in "\"'":
            quote = c
        elif c in "({[":
            depth += 1
        elif c in ")}]":
            if depth == 0:
                args.append(text[cur:i].strip())
                return args, i + 1
            depth -= 1
        elif c == "," and depth == 0:
            args.append(text[cur:i].strip())
            cur = i + 1
        i += 1
    return None, None


def rewrite_calls(line, name, target, first=0, last=None):
    """uv(f, "name") / upvalue(f, "name") -> target; setuv(f, "name", v) -> target = v. Only calls that start
    between first and last (character positions) are rewritten; they may run on past last."""
    last = len(line) if last is None else last
    out, pos, n = [], 0, 0
    for m in re.finditer(r"(?<![\w.:])(uv|setuv|upvalue)\(", line):
        if m.start() < pos or m.start() < first or m.start() >= last:
            continue
        args, end = call_args(line, m.end())
        if not args or len(args) < 2 or args[1] != '"%s"' % name:
            continue
        if m.group(1) == "setuv" and len(args) == 3:
            new = "%s = %s" % (target, args[2])
        elif m.group(1) != "setuv" and len(args) == 2:
            new = target
        else:
            continue
        out.append(line[pos:m.start()] + new)
        pos, n = end, n + 1
    out.append(line[pos:])
    return "".join(out), n


def retarget(root, misses, private):
    """Rewrites the test calls behind the given misses of moved state to use ns.<private>Private."""
    state = moved_state(root, private)
    where = collections.defaultdict(set)
    for line in misses:
        m = re.match(r"UVMISS (\w+) \|stack traceback:\|(suite/[\w.]+|[\w.]+):(\d+):", line)
        if m and m.group(1) in state:
            where[(m.group(2), int(m.group(3)))].add(m.group(1))
    changed = 0
    for (rel, lineno), names in where.items():
        path = os.path.join(root, "tests", rel)
        text = open(path, encoding="utf-8").read()
        for nm in names:
            lines = text.split("\n")
            first = sum(len(l) + 1 for l in lines[:lineno - 1])
            text, n = rewrite_calls(text, nm, "ns.%sPrivate.%s" % (private, nm), first, first + len(lines[lineno - 1]))
            changed += n
        open(path, "w", encoding="utf-8").write(text)
    return changed


def without_lines(misses):
    """Miss counts keyed without line numbers (edited tests move lines)."""
    out = collections.Counter()
    for line, n in misses.items():
        out[re.sub(r":\d+(?=[:>|])", "", line)] += n
    return out


def new_misses(miss, base_miss):
    now, before = without_lines(miss), without_lines(base_miss)
    grown = {k for k in now if now[k] > before.get(k, 0)}
    return [m for m in miss if re.sub(r":\d+(?=[:>|])", "", m) in grown]


def verify(args):
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False) as f:
        f.write(COUNTER)
        counter = f.name
    try:
        base_code, base_out, base_miss, base_asserts = run_logged(args.base, counter)
        for _ in range(8):
            code, out, miss, asserts = run_logged(".", counter)
            new = new_misses(miss, base_miss)
            if not args.private or not new:
                break
            if not retarget(".", new, args.private):
                break
        diff = [l for l in out if l not in base_out] + ["(missing) " + l for l in base_out if l not in out]
        print("exit: base %d, now %d; asserts: base %s, now %s" % (base_code, code, base_asserts, asserts))
        print("output differences: %d" % len(diff))
        for l in diff[:20]:
            print("  " + l[:200])
        new = new_misses(miss, base_miss)
        print("new upvalue misses: %d" % len(new))
        for m in new[:20]:
            print("  " + m[:200])
    finally:
        os.unlink(counter)


# ---------------------------------------------------------------------------------------------------------------
# Audit (run by tools/check.sh)
# ---------------------------------------------------------------------------------------------------------------
def split_groups(root):
    """Files sharing a ns.<Name>Private table, in ForeverPlus.toc order: {Name: [path, ...]}."""
    groups = collections.OrderedDict()
    for line in open(os.path.join(root, "ForeverPlus.toc"), encoding="utf-8"):
        path = line.strip().replace("\\", "/")
        full = os.path.join(root, path)
        if path.endswith(".lua") and os.path.isfile(full):
            for stem in sorted(set(re.findall(r"ns\.(\w+)Private", open(full, encoding="utf-8").read()))):
                groups.setdefault(stem, []).append(path)
    return groups


def brace_depths(lines):
    """Depth of { } at the start of each line (inside a table constructor when > 0)."""
    out, depth = [], 0
    for line in lines:
        out.append(depth)
        code = code_only(line)
        depth = max(0, depth + code.count("{") - code.count("}"))
    return out


def undefined(paths):
    """{path: [(line, name), ...]}: globals each file reads or sets, with no standard library known."""
    res = subprocess.run(["luacheck", "--no-config", "--std", "none", "--formatter", "plain", "--codes", "--"] + paths,
                         capture_output=True, text=True)
    out = {p: [] for p in paths}
    for line in res.stdout.split("\n"):
        m = re.match(r"^(.*?):(\d+):\d+: \(W11[123]\) .*'(\w+)'", line)
        if m and m.group(1) in out:
            out[m.group(1)].append((int(m.group(2)), m.group(3)))
    return out


def audit_findings(root):
    """Mistakes a later change can make in a split module, which the tests may not notice."""
    findings = []
    groups = split_groups(root)
    globals_of = undefined(sorted({os.path.join(root, f) for files in groups.values() for f in files}))
    for stem, files in groups.items():
        lines = {f: open(os.path.join(root, f), encoding="utf-8").read().split("\n") for f in files}
        owner, imported, declared = {}, set(), {}
        for k, f in enumerate(files):
            for line in lines[f]:
                m = re.match(r"^P\.(\w+) = (\w+)$", line)
                if m and m.group(1) == m.group(2):
                    owner[m.group(1)] = f
                m = re.match(r"^local ([\w, ]+) = (P\.\w+(?:, P\.\w+)*)$", line)
                if m:
                    imported |= set(re.split(r"\s*,\s*", m.group(1)))
                m = DECL.match(line)
                if m:
                    for nm in names_of(m):
                        declared.setdefault(nm, k)
        # 1. A name other files keep a copy of must not be set again once loaded.
        for f in files:
            depths = brace_depths(lines[f])
            sets = [assigned_names(line) & imported for line in lines[f]]
            for nm in sorted(set().union(*sets)):
                scope = local_lines(lines[f], nm, strict=False)
                for no, line in enumerate(lines[f]):
                    if no in scope or nm not in sets[no]:
                        continue
                    m = DECL.match(line)
                    if m and nm in names_of(m):
                        continue
                    if depths[no] > 0 and re.match(r"^\s*%s\s*=(?!=)" % re.escape(nm), code_only(line)):
                        continue  # a field of a table constructor
                    if f == owner.get(nm) and indent(line) == 0:
                        continue  # set while the file loads, before it is exported
                    findings.append("%s:%d: %s is set again, but other %s*.lua files keep a copy of it "
                                    "(local %s = P.%s); keep it as P.%s everywhere" % (f, no + 1, nm, stem, nm, nm, nm))
        # 2. Names that live in P must not be used bare. 3. A later file must not use an earlier one's local.
        text = "\n".join("\n".join(l) for l in lines.values())
        state = set(re.findall(r"(?<![\w.:])P\.(\w+)", text)) - set(owner)
        for k, f in enumerate(files):
            for no, nm in globals_of[os.path.join(root, f)]:
                if nm in state:
                    findings.append("%s:%d: %s lives in P now; write P.%s" % (f, no, nm, nm))
                elif declared.get(nm, k) < k:
                    findings.append("%s:%d: %s is a local of an earlier %s*.lua file; import it (local %s = P.%s) "
                                    "and export it there (P.%s = %s)" % (f, no, nm, stem, nm, nm, nm, nm))
    return findings


def audit(args):
    findings = audit_findings(".")
    for line in findings:
        print(line)
    if findings:
        sys.exit("split modules: %d problem(s)" % len(findings))
    print("split modules: %d groups OK" % len(split_groups(".")))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("split")
    s.add_argument("file")
    s.add_argument("--max", type=int, default=900)
    v = sub.add_parser("verify")
    v.add_argument("base")
    v.add_argument("--private")
    sub.add_parser("audit")
    args = parser.parse_args()
    {"split": split, "verify": verify, "audit": audit}[args.cmd](args)


if __name__ == "__main__":
    main()
