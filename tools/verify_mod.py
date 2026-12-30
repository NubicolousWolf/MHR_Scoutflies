import json
import re
from pathlib import Path

ROOT = Path(r"d:\我的AI助手\MHR_Scoutflies")
LUA_PATH = ROOT / "scripts" / "rise_scoutflies.lua"

via = json.loads((ROOT / "analysis" / "nav_via_types.json").read_text(encoding="utf-8"))
snow = json.loads((ROOT / "analysis" / "nav_snow_refs.json").read_text(encoding="utf-8"))
rt = json.loads((ROOT / "analysis" / "runtime_api_refs.json").read_text(encoding="utf-8"))
ALL = {**via, **snow, **rt}

print("=== 1. FILE CHECK ===")
print(f"  {LUA_PATH.name}: exists={LUA_PATH.exists()}, size={LUA_PATH.stat().st_size if LUA_PATH.exists() else 0} bytes")
if not LUA_PATH.exists():
    raise SystemExit(1)
src = LUA_PATH.read_text(encoding="utf-8")

print("\n=== 2. LUA 5.4 SYNTAX & SANITY CHECK ===")
for bad in (r"\bffi\.", r"\bbit\.", r"\brequire\s*\(\s*['\"]ffi", r"\brequire\s*\(\s*['\"]bit"):
    hits = re.findall(bad, src)
    if hits:
        print(f"  FAIL: LuaJIT-only token found: {hits}")

tokens = []
i, n = 0, len(src)
line_no = 1
errors = 0
while i < n:
    c = src[i]
    if c == "\n":
        line_no += 1
        i += 1
    elif c.isspace():
        i += 1
    elif src.startswith("--", i):
        if src.startswith("--[[", i):
            end = src.find("]]", i + 4)
            if end == -1:
                print(f"  FAIL: Unclosed block comment at line {line_no}")
                errors += 1
                break
            line_no += src.count("\n", i, end + 2)
            i = end + 2
        else:
            end = src.find("\n", i)
            i = n if end == -1 else end
    elif c in ('"', "'"):
        q = c
        j = i + 1
        while j < n:
            if src[j] == "\\":
                j += 2
            elif src[j] == q:
                break
            else:
                if src[j] == "\n":
                    print(f"  FAIL: Unterminated string at line {line_no}")
                    errors += 1
                j += 1
        i = j + 1
    elif c in "(){}[]":
        tokens.append(("punct", c, line_no))
        i += 1
    elif c.isalpha() or c == "_":
        j = i + 1
        while j < n and (src[j].isalnum() or src[j] == "_"):
            j += 1
        tokens.append(("word", src[i:j], line_no))
        i = j
    else:
        i += 1

stack = []
pairs = {")": "(", "}": "{", "]": "["}
for kind, val, ln in tokens:
    if kind != "punct":
        continue
    if val in "({[":
        stack.append((val, ln))
    elif val in ")}]":
        if not stack or stack[-1][0] != pairs[val]:
            print(f"  FAIL: Mismatched bracket '{val}' at line {ln}")
            errors += 1
        else:
            stack.pop()
if stack:
    print(f"  FAIL: Unclosed brackets: {stack}")
    errors += 1
else:
    print("  Brackets: OK")

opens = {"function", "do", "if", "repeat"}
bstack = []
for kind, val, ln in tokens:
    if kind != "word":
        continue
    if val in opens:
        bstack.append((val, ln))
    elif val == "end":
        if not bstack or bstack[-1][0] == "repeat":
            print(f"  FAIL: Unexpected 'end' at line {ln}")
            errors += 1
        else:
            bstack.pop()
    elif val == "until":
        if not bstack or bstack[-1][0] != "repeat":
            print(f"  FAIL: Unexpected 'until' at line {ln}")
            errors += 1
        else:
            bstack.pop()
if bstack:
    print(f"  FAIL: Unclosed blocks: {bstack}")
    errors += 1
else:
    print("  Block balance: OK")

print("\n=== 3. TDB SYMBOL CROSS-CHECK ===")
all_method_sigs = {}
all_method_names = set()
all_field_names = set()
for tname, d in ALL.items():
    for mv in d.get("methods", {}).values():
        mn = mv["name"]
        all_method_names.add(mn)
        ptypes = [p.get("type", "") for p in mv.get("params", [])]
        sig = f"{mn}({', '.join(ptypes)})"
        all_method_sigs.setdefault(sig, []).append(tname)
    for fk in d.get("fields", {}):
        all_field_names.add(fk)

type_refs = set()
for m in re.finditer(r'(?:find_type_definition|get_managed_singleton|get_native_singleton|create_instance|typeof)\s*\(\s*"([^"]+)"', src):
    type_refs.add(m.group(1))
for m in re.finditer(r'\b(?:snow|via)\.[A-Za-z0-9_.]+', src):
    cand = m.group(0)
    if cand in ALL:
        type_refs.add(cand)

for t in sorted(type_refs):
    ok = t in ALL
    if not ok:
        errors += 1
    print(f"  TYPE {t}: {'OK' if ok else 'MISSING!'}")

for kind, pat in (
    ("CALL", r':call\s*\(\s*"([^"]+)"'),
    ("CALL_NATIVE", r'call_native_func\s*\([^,]+,[^,]+,\s*"([^"]+)"'),
    ("GET_METHOD", r':get_method\s*\(\s*"([^"]+)"'),
    ("GET_FIELD", r':get_field\s*\(\s*"([^"]+)"'),
):
    items = sorted(set(re.findall(pat, src)))
    if not items:
        continue
    print(f"\n  --- {kind} ---")
    for x in items:
        if kind == "GET_FIELD":
            ok = x in all_field_names
            owners = [t for t, d in ALL.items() if x in d.get("fields", {})][:3]
        elif "(" in x:
            ok = x in all_method_sigs
            owners = all_method_sigs.get(x, [])[:3]
        else:
            ok = x in all_method_names
            owners = [t for t, d in ALL.items() if any(mv["name"] == x for mv in d.get("methods", {}).values())][:3]
        if not ok:
            errors += 1
        print(f"    {x}: {'OK ' + str(owners) if ok else 'MISMATCH!'}")

print("\n=== 4. REFRAMEWORK DRAW API ARG COUNT CHECK ===")
def find_calls(name):
    res = []
    for m in re.finditer(rf"\b{re.escape(name)}\s*\(", src):
        start = m.end()
        depth = 1
        j = start
        in_str = None
        while j < len(src) and depth > 0:
            ch = src[j]
            if in_str:
                if ch == "\\":
                    j += 2
                    continue
                if ch == in_str:
                    in_str = None
            else:
                if ch in ('"', "'"):
                    in_str = ch
                elif ch == "(":
                    depth += 1
                elif ch == ")":
                    depth -= 1
            j += 1
        args_s = src[start:j - 1].strip()
        if not args_s:
            argc = 0
        else:
            argc = 1
            d2 = 0
            in_s = None
            k = 0
            while k < len(args_s):
                ch = args_s[k]
                if in_s:
                    if ch == "\\":
                        k += 2
                        continue
                    if ch == in_s:
                        in_s = None
                else:
                    if ch in ('"', "'"):
                        in_s = ch
                    elif ch in "([{":
                        d2 += 1
                    elif ch in ")]}":
                        d2 -= 1
                    elif ch == "," and d2 == 0:
                        argc += 1
                k += 1
        ln = src.count("\n", 0, m.start()) + 1
        res.append((ln, argc, args_s[:80]))
    return res

expected_draw = {
    "draw.line": {5},
    "draw.text": {4},
    "draw.filled_rect": {5},
    "draw.filled_circle": {5},
    "draw.world_to_screen": {1},
}
for fn, allowed in expected_draw.items():
    for ln, argc, preview in find_calls(fn):
        ok = argc in allowed
        if not ok:
            errors += 1
        print(f"  L{ln} {fn} ({argc} args): {'OK' if ok else 'BAD ARG COUNT!'} | {preview}")

print("\n=== 5. LIFECYCLE / LEAK CHECK ===")
create_hits = re.findall(r'create_instance\s*\(\s*"via\.navigation\.PathQueryReport"\s*\)', src)
addref_hits = re.findall(r':add_ref\s*\(', src)
print(f"  PathQueryReport create_instance count: {len(create_hits)} | add_ref count: {len(addref_hits)}")
print(f"  Has isActiveQuest gate: {'isActiveQuest' in src}")
print(f"  Has get_IsMapSwitching gate: {'get_IsMapSwitching' in src}")
print(f"  Has get_Playing cutscene gate: {'get_Playing' in src}")
print(f"  Has queryPathSync: {'queryPathSync' in src}")
print(f"\nTOTAL ERRORS: {errors}")
raise SystemExit(1 if errors else 0)
