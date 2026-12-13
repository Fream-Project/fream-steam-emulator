# For MinGW builds: write overloaded virtual functions of every class in sdk/steam/*.h in MSVC's vtable order
# (all overloads of a name grouped at the first one's position, in reverse declaration order), so the emulator's
# vtables match the games' (MSVC). Each change is wrapped in #if defined( __MINGW32__ ); MSVC builds are unchanged.
import re, glob, sys
MINGW = "#if defined( __MINGW32__ ) // MSVC vtable order of overloads (grouped, reversed)"

def class_spans(s):
    for m in re.finditer(r"\b(class|struct)\s+(\w+)\s*(?::[^{;]*)?\{", s):
        i = m.end(); depth = 1; j = i
        while depth and j < len(s):
            if s[j] == '{': depth += 1
            elif s[j] == '}': depth -= 1
            j += 1
        yield m.group(2), i, j - 1

def decls(lines):
    """(start, end, name) of virtual function declarations (line ranges, end inclusive)."""
    out = []; k = 0
    while k < len(lines):
        t = lines[k].strip()
        if t.startswith("virtual ") and "(" in t:
            name = re.search(r"\b(\w+)\s*\(", t[len("virtual "):]).group(1)
            e = k
            depth = 0
            while True:
                depth += lines[e].count("{") - lines[e].count("}")
                if (";" in lines[e] and depth <= 0) or (depth == 0 and "}" in lines[e]):
                    break
                e += 1
            out.append((k, e, name)); k = e + 1
        else:
            k += 1
    return out

def transform(body):
    lines = body.split("\n")
    ds = decls(lines)
    groups = {}
    for d in ds: groups.setdefault(d[2], []).append(d)
    groups = {n: g for n, g in groups.items() if len(g) > 1}
    if not groups: return body, 0
    first = {g[0][0]: g for g in groups.values()}
    later = {d[0]: d for g in groups.values() for d in g[1:]}
    out = []; k = 0
    while k < len(lines):
        if k in first:
            g = first[k]; s0, e0, _ = g[0]
            ind = re.match(r"\s*", lines[s0]).group(0)
            out.append(MINGW)
            for s, e, _ in reversed(g): out += lines[s:e+1]
            out.append("#else"); out += lines[s0:e0+1]; out.append("#endif")
            k = e0 + 1
        elif k in later:
            s, e, _ = later[k]
            out.append("#if !defined( __MINGW32__ )"); out += lines[s:e+1]; out.append("#endif")
            k = e + 1
        else:
            out.append(lines[k]); k += 1
    return "\n".join(out), len(groups)

total = 0
for f in sorted(glob.glob(sys.argv[1] + "/sdk/steam/*.h")):
    s = open(f, encoding="latin-1").read()
    if MINGW in s: continue
    spans = list(class_spans(s))
    # innermost-last: process from the end so offsets stay valid; skip nested duplicates by handling outer only
    new = s; changed = 0
    for name, i, j in sorted(spans, key=lambda x: -x[1]):
        body, n = transform(new[i:j])
        if n: new = new[:i] + body + new[j:]; changed += n
    if changed:
        open(f, "w", encoding="latin-1").write(new); total += changed
        print(f.split('/')[-1], changed)
print("groups", total)
