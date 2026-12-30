import json
import re
from pathlib import Path

ROOT = Path(r"d:\我的AI助手\MHR_Scoutflies")
LUA_PATH = ROOT / "scripts" / "scoutflies_probe.lua"
MD_PATH = ROOT / "analysis" / "tdb_findings_and_plan.md"

via = json.loads((ROOT / "analysis" / "nav_via_types.json").read_text(encoding="utf-8"))
snow = json.loads((ROOT / "analysis" / "nav_snow_refs.json").read_text(encoding="utf-8"))
ALL = {**via, **snow}

print("=== 1. FILE CHECK ===")
for p in (MD_PATH, LUA_PATH):
    print(f"  {p.name}: exists={p.exists()}, size={p.stat().st_size if p.exists() else 0} bytes")

src = LUA_PATH.read_text(encoding="utf-8")

print("\n=== 2. LUA 5.4 SANITY CHECK ===")
# Check LuaJIT-only APIs
for bad in (r"\bffi\.", r"\bbit\.", r"\brequire\s*\(\s*['\"]ffi", r"\brequire\s*\(\s*['\"]bit"):
    hits = re.findall(bad, src)
    if hits:
        print(f"  FAIL: LuaJIT-only token found: {hits}")

# Simple Lua lexer for strings/comments + block balance
tokens = []
i, n = 0, len(src)
line_no = 1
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

# Bracket matching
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
        else:
            stack.pop()
if stack:
    print(f"  FAIL: Unclosed brackets: {stack}")
else:
    print("  Brackets: OK")

# Block keyword balance (function / do / if / repeat ... end / until)
# Note: in Lua `for ... do ... end` and `while ... do ... end` each have 1 `do` and 1 `end`.
# `if ... then ... elseif ... then ... else ... end` has 1 `if` and 1 `end`.
# `function ... end` has 1 `function` and 1 `end`.
opens = {"function", "do", "if", "repeat"}
bstack = []
for idx, (kind, val, ln) in enumerate(tokens):
    if kind != "word":
        continue
    if val in opens:
        bstack.append((val, ln))
    elif val == "end":
        if not bstack or bstack[-1][0] == "repeat":
            print(f"  FAIL: Unexpected 'end' at line {ln} (top={bstack[-1] if bstack else None})")
        else:
            bstack.pop()
    elif val == "until":
        if not bstack or bstack[-1][0] != "repeat":
            print(f"  FAIL: Unexpected 'until' at line {ln}")
        else:
            bstack.pop()
if bstack:
    print(f"  FAIL: Unclosed blocks: {bstack}")
else:
    print("  Block balance (if/for/while/function/end): OK")

print("\n=== 3. TDB SYMBOL CROSS-CHECK ===")
# Build lookup including inheritance via deserializer_chain/parent
def get_all_methods(tname):
    seen = set()
    res = {}
    cur = tname
    while cur and cur not in seen:
        seen.add(cur)
        d = ALL.get(cur)
        if not d:
            break
        for mv in d.get("methods", {}).values():
            mn = mv["name"]
            ptypes = [p.get("type", "") for p in mv.get("params", [])]
            sig = f"{mn}({', '.join(ptypes)})"
            res.setdefault(mn, []).append((cur, sig, mv.get("returns", {}).get("type", ""), mv.get("flags", "")))
        # Walk parent or deserializer_chain
        nxt = d.get("parent")
        if not nxt and d.get("deserializer_chain"):
            chain = d["deserializer_chain"]
            if cur in chain:
                idx = chain.index(cur)
                if idx > 0:
                    nxt = chain[idx - 1]
        cur = nxt
    return res

def get_all_fields(tname):
    seen = set()
    res = {}
    cur = tname
    while cur and cur not in seen:
        seen.add(cur)
        d = ALL.get(cur)
        if not d:
            break
        for fk, fv in d.get("fields", {}).items():
            res.setdefault(fk, (cur, fv.get("type", "")))
        nxt = d.get("parent")
        if not nxt and d.get("deserializer_chain"):
            chain = d["deserializer_chain"]
            if cur in chain:
                idx = chain.index(cur)
                if idx > 0:
                    nxt = chain[idx - 1]
        cur = nxt
    return res

# Extract all string literals that look like full type names
type_consts = {
    "via.navigation.AIMap",
    "via.navigation.AIMapSection",
    "via.navigation.NavigationSurface",
    "via.navigation.PathQueryReport",
    "snow.TrialNaviSignToTargetMonster",
    "snow.player.PlayerManager",
    "snow.enemy.EnemyManager",
    "snow.otomo.OtomoManager",
    "snow.stage.StageManager",
    "snow.QuestMapManager",
    "via.SceneManager",
}
for m in re.finditer(r'(?:find_type_definition|get_managed_singleton|get_native_singleton|create_instance|typeof)\s*\(\s*"([^"]+)"', src):
    type_consts.add(m.group(1))

for t in sorted(type_consts):
    ok = t in ALL
    print(f"  TYPE {t}: {'OK' if ok else 'MISSING!'}")

# Collect every :call("..."), :get_field("..."), :get_method("...")
calls = sorted(set(re.findall(r':call\s*\(\s*"([^"]+)"', src)))
fields = sorted(set(re.findall(r':get_field\s*\(\s*"([^"]+)"', src)))
methods = sorted(set(re.findall(r':get_method\s*\(\s*"([^"]+)"', src)))

# Also check if each call/field/method exists in ANY extracted type (including inherited)
all_method_sigs = {}
all_method_names = set()
all_field_names = set()
for tname in ALL:
    for mv in ALL[tname].get("methods", {}).values():
        mn = mv["name"]
        all_method_names.add(mn)
        ptypes = [p.get("type", "") for p in mv.get("params", [])]
        sig = f"{mn}({', '.join(ptypes)})"
        all_method_sigs.setdefault(sig, []).append(tname)
    for fk in ALL[tname].get("fields", {}):
        all_field_names.add(fk)

print("\n  --- :call(...) check ---")
for c in calls:
    if "(" in c:
        ok = c in all_method_sigs
        owners = all_method_sigs.get(c, [])[:3]
        print(f"    {c}: {'OK ' + str(owners) if ok else 'MISMATCH!'}")
    else:
        ok = c in all_method_names
        # Find matching owners
        owners = [t for t, d in ALL.items() if any(mv["name"] == c for mv in d.get("methods", {}).values())][:3]
        print(f"    {c}: {'OK ' + str(owners) if ok else 'MISMATCH!'}")

print("\n  --- :get_method(...) check ---")
for m in methods:
    ok = m in all_method_names
    owners = [t for t, d in ALL.items() if any(mv["name"] == m for mv in d.get("methods", {}).values())][:3]
    print(f"    {m}: {'OK ' + str(owners) if ok else 'MISMATCH!'}")

print("\n  --- :get_field(...) check ---")
for f in fields:
    ok = f in all_field_names
    owners = [t for t, d in ALL.items() if f in d.get("fields", {})][:3]
    print(f"    {f}: {'OK ' + str(owners) if ok else 'MISMATCH!'}")

print("\n=== 4. IMPORTANT CHECK: EXACT OVERLOADS & ARGS ===")
# Check specific potentially tricky calls:
checks = [
    ("via.navigation.AIMap", "getMapsCount"),
    ("via.navigation.AIMap", "getMaps"),
    ("via.navigation.AIMapSection", "getMapsCount"),
    ("via.navigation.AIMapSection", "getMaps"),
    ("via.navigation.NavigationSurface", "get_MapName"),
    ("via.navigation.NavigationSurface", "hasValidMap"),
    ("via.navigation.NavigationSurface", "queryPathSync"),
    ("via.navigation.PathQueryReport", "get_Exist"),
    ("via.navigation.PathQueryReport", "get_ChangedMap"),
    ("via.navigation.PathQueryReport", "get_PathInfo"),
    ("via.navigation.PathQueryReport", "get_FailReport"),
    ("via.navigation.map.PathInfo", "get_PathPointCount"),
    ("via.navigation.map.PathInfo", "getPathPointInfo"),
    ("via.navigation.map.NodeInfo", "get_ID"),
    ("via.navigation.map.NodeInfo", "get_Pos"),
    ("via.navigation.map.NodeInfo", "get_Enabled"),
    ("via.navigation.map.NodeInfo", "get_Wall"),
    ("via.navigation.map.NodeInfo", "get_Attribute"),
    ("via.navigation.map.NodeInfo", "getGlobalVertexCount"),
    ("via.navigation.map.NodeInfo", "getGlobalVertex"),
    ("via.navigation.map.NodeInfo", "queryLinks"),
    ("via.navigation.map.NodeInfo", "isSame"),
    ("via.navigation.map.NodeInfoList", "getNodeCount"),
    ("via.navigation.map.NodeInfoList", "getNode"),
    ("via.navigation.map.LinkInfoList", "getLinkCount"),
    ("via.navigation.map.LinkInfoList", "getLink"),
    ("via.navigation.map.LinkInfo", "get_Enabled"),
    ("via.navigation.map.LinkInfo", "get_Extra"),
    ("via.navigation.map.LinkInfo", "queryFromNode"),
    ("via.navigation.map.LinkInfo", "queryToNode"),
    ("via.navigation.MapHandleBase", "get_MapName"),
    ("via.navigation.MapHandleBase", "get_SectionID"),
    ("via.navigation.MapHandleBase", "queryClosestNode"),
    ("via.navigation.MapHandleBase", "queryNode"),
    ("snow.player.PlayerManager", "findMasterPlayer"),
    ("snow.player.PlayerManager", "getMasterPlayerAreaNo"),
    ("snow.enemy.EnemyManager", "getBossEnemyCount"),
    ("snow.enemy.EnemyManager", "getBossEnemy"),
    ("snow.otomo.OtomoManager", "getOtomoNum"),
    ("snow.QuestMapManager", "get_CurrentMapNo"),
    ("snow.stage.StageManager", "get_CurrentTimeSituation"),
    ("snow.stage.StageManager", "get_IsQuestOnline"),
    ("via.SceneManager", "get_CurrentScene"),
    ("via.Scene", "findComponents"),
    ("via.GameObject", "get_Transform"),
    ("via.Transform", "get_Position"),
]
for tname, mname in checks:
    ms = get_all_methods(tname).get(mname, [])
    if not ms:
        print(f"  MISSING: {tname}.{mname}")
    else:
        for owner, sig, ret, flg in ms:
            print(f"  {tname} -> {owner}.{sig} -> {ret}")

print("\n=== 5. NO AUTO-CALLS IN LOAD / on_frame CHECK ===")
# Ensure re.on_frame body does not call query/find/extract/create_instance
m_frame = re.search(r"re\.on_frame\s*\(function\s*\(\)(.*?)\nend\)", src, re.S)
if m_frame:
    body = m_frame.group(1)
    risky = re.findall(r"query|findComponents|create_instance|sdk\.call|get_managed_singleton", body)
    print(f"  re.on_frame risky tokens: {risky if risky else 'NONE (clean)'}")
    # Also check draw.line arg count
    dl = re.findall(r"draw\.line\([^)]*\)", body)
    print(f"  draw.line calls: {dl}")
else:
    print("  WARN: could not locate re.on_frame block")
