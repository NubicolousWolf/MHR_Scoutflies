import json
import re
import time
from pathlib import Path

DUMP_PATH = Path(r"F:\steam\steamapps\common\MonsterHunterRise\il2cpp_dump.json")
OUT_DIR = Path(r"d:\我的AI助手\MHR_Scoutflies\analysis")
OUT_DIR.mkdir(parents=True, exist_ok=True)

TOP_OPEN_RE = re.compile(rb'^    "([^"]+)": \{\r?\n$')
TOP_CLOSE_SET = {b'    },\r\n', b'    }\r\n', b'    },\n', b'    }\n'}

EXTRA_TYPES = {
    "snow.TrialNaviSignData",
    "snow.TrialNaviSignToTargetMonster",
    "snow.TrialNaviSignToTargetMonster.NaviDisplayCondition",
    "snow.TrialNaviSignToTargetMonster.NaviCalcResult",
    "snow.TrialNaviSignToTargetMonster.NaviSignEffect",
    "snow.player.PlayerManager",
    "snow.player.PlayerBase",
    "snow.player.PlayerQuestBase",
    "snow.player.PlayerAIControlNavi",
    "snow.player.PlayerAIControl",
    "snow.enemy.EnemyManager",
    "snow.enemy.EnemyCharacterBase",
    "snow.QuestMapManager",
    "snow.QuestManager",
    "snow.stage.StageManager",
    "snow.stage.pop.WireLongJumpUnlock",
    "snow.otomo.OtomoManager",
    "snow.otomo.OtomoBase",
    "via.SceneManager",
    "via.Scene",
    "via.GameObject",
    "via.Transform",
    "via.Component",
    "via.physics.System",
    "via.physics.CastRayQuery",
    "via.physics.CastRayResult",
}

def is_clutter_type(name: str) -> bool:
    if name.endswith("[]"):
        return True
    if "WrappedArrayContainer_" in name:
        return True
    if "<GetEnumerator>" in name:
        return True
    return False

def parse_entry(lines: list[bytes]) -> dict:
    # Wrap in outer braces so json.loads parses the single key-value entry
    raw = b"{\n" + b"".join(lines)
    # Strip trailing comma if present
    raw_stripped = raw.rstrip()
    if raw_stripped.endswith(b","):
        raw_stripped = raw_stripped[:-1]
    raw_stripped += b"\n}"
    obj = json.loads(raw_stripped.decode("utf-8", errors="replace"))
    return next(iter(obj.values()))

def strip_method_id(mkey: str, mval: dict) -> str:
    mid = mval.get("id")
    if mid is not None:
        suffix = str(mid)
        if mkey.endswith(suffix) and len(mkey) > len(suffix):
            return mkey[: -len(suffix)]
    return mkey

def format_method(mkey: str, mval: dict) -> str:
    name = strip_method_id(mkey, mval)
    params = mval.get("params") or []
    pstrs = []
    for p in params:
        ptype = p.get("type", "?")
        pname = p.get("name", "")
        pstrs.append(f"{ptype} {pname}".strip())
    ret = (mval.get("returns") or {}).get("type", "?")
    flags = mval.get("flags", "")
    impl = mval.get("impl_flags", "")
    tags = []
    if "Static" in flags:
        tags.append("static")
    if "Native" in impl:
        tags.append("native")
    if "Virtual" in flags:
        tags.append("virtual")
    tag_s = f" [{', '.join(tags)}]" if tags else ""
    return f"{name}({', '.join(pstrs)}) -> {ret}{tag_s}"

def clean_type_entry(entry: dict) -> dict:
    # Keep compact but faithful schema (methods, fields, properties, parent/hierarchy, flags)
    out = {}
    for k in ("parent", "flags", "id", "fqn", "name_hierarchy", "is_generic_type"):
        if k in entry:
            out[k] = entry[k]
    if "deserializer_chain" in entry:
        out["deserializer_chain"] = [d.get("name") for d in entry["deserializer_chain"] if isinstance(d, dict)]
    if "fields" in entry and isinstance(entry["fields"], dict):
        out["fields"] = {
            fk: {
                "type": fv.get("type", ""),
                "flags": fv.get("flags", ""),
                "offset": fv.get("offset_from_base", ""),
                **({"default": fv["default"]} if "default" in fv else {}),
            }
            for fk, fv in entry["fields"].items()
        }
    if "methods" in entry and isinstance(entry["methods"], dict):
        out["methods"] = {
            mk: {
                "name": strip_method_id(mk, mv),
                "id": mv.get("id"),
                "flags": mv.get("flags", ""),
                "impl_flags": mv.get("impl_flags", ""),
                "params": mv.get("params", []),
                "returns": mv.get("returns", {}),
            }
            for mk, mv in entry["methods"].items()
        }
    if "properties" in entry and isinstance(entry["properties"], dict):
        out["properties"] = list(entry["properties"].keys())
    return out

def main():
    t0 = time.time()
    via_types = {}
    snow_refs = {}
    total_scanned = 0
    nav_raw_count = 0

    with open(DUMP_PATH, "rb") as f:
        in_entry = False
        cur_name = None
        buf = []
        has_via_nav = False
        is_via_nav = False
        is_extra = False
        is_snow = False

        for line in f:
            if not in_entry:
                m = TOP_OPEN_RE.match(line)
                if m:
                    in_entry = True
                    cur_name = m.group(1).decode("utf-8", errors="replace")
                    total_scanned += 1
                    is_via_nav = cur_name.startswith("via.navigation.")
                    is_extra = cur_name in EXTRA_TYPES
                    is_snow = cur_name.startswith("snow.")
                    has_via_nav = False
                    if is_via_nav:
                        nav_raw_count += 1
                    # Keep buffer if it might be saved
                    if (is_via_nav and not is_clutter_type(cur_name)) or is_extra or is_snow:
                        buf = [line]
                    else:
                        buf = []
                continue

            # Inside an entry
            if buf:
                buf.append(line)
                if is_snow and not has_via_nav and b"via.navigation." in line:
                    has_via_nav = True

            if line in TOP_CLOSE_SET:
                if buf:
                    want_via = is_via_nav and not is_clutter_type(cur_name)
                    want_snow = is_extra or (is_snow and has_via_nav)
                    if want_via or want_snow:
                        try:
                            parsed = parse_entry(buf)
                            cleaned = clean_type_entry(parsed)
                            if want_via:
                                via_types[cur_name] = cleaned
                            if want_snow:
                                snow_refs[cur_name] = cleaned
                        except Exception as e:
                            print(f"WARN: failed to parse {cur_name}: {e}")
                in_entry = False
                cur_name = None
                buf = []

    via_path = OUT_DIR / "nav_via_types.json"
    snow_path = OUT_DIR / "nav_snow_refs.json"
    with open(via_path, "w", encoding="utf-8") as f:
        json.dump(via_types, f, ensure_ascii=False, indent=2)
    with open(snow_path, "w", encoding="utf-8") as f:
        json.dump(snow_refs, f, ensure_ascii=False, indent=2)

    # Also build compact nav_summary.md
    summary_via = [
        "via.navigation.AIMap",
        "via.navigation.AIMapSection",
        "via.navigation.MapHandle",
        "via.navigation.MapHandleBase",
        "via.navigation.SectionManagerHandle",
        "via.navigation.Navigation",
        "via.navigation.NavigationSurface",
        "via.navigation.NavigationWaypoint",
        "via.navigation.NavigationVolumeSpace",
        "via.navigation.PathQueryReport",
        "via.navigation.NodeQueryInfo",
        "via.navigation.ExtraLinkBoundaryHandle",
        "via.navigation.map.NodeInfo",
        "via.navigation.map.LinkInfo",
        "via.navigation.map.NodeArray",
        "via.navigation.map.LinkArray",
        "via.navigation.map.NodeInfoList",
        "via.navigation.map.LinkInfoList",
        "via.navigation.map.PathInfo",
        "via.navigation.map.PathInfo.PathPointInfo",
        "via.navigation.map.NodeVertices",
        "via.navigation.DrawNavMeshHandle",
        "via.navigation.DrawMapGraphHandle",
        "via.navigation.FailReport",
    ]
    summary_snow = [
        "snow.TrialNaviSignToTargetMonster",
        "snow.TrialNaviSignData",
        "snow.player.PlayerAIControlNavi",
        "snow.player.PlayerAIControl",
        "snow.stage.StageManager",
        "snow.stage.pop.WireLongJumpUnlock",
        "snow.otomo.OtomoBase",
        "snow.otomo.OtomoManager",
        "snow.enemy.EnemyCharacterBase",
        "snow.enemy.EnemyNaviParam.SnowNavigationInfo",
        "snow.enemy.EnemyNaviParam.SnowNodeInfo",
        "snow.enemy.EnemyNaviParam.SnowPathInfo",
        "snow.player.PlayerManager",
        "snow.enemy.EnemyManager",
        "snow.QuestMapManager",
    ]

    def write_type_section(out_lines: list[str], name: str, data: dict | None, filter_methods: bool = False):
        if data is None:
            out_lines.append(f"### `{name}`\n*(NOT FOUND in dump)*\n")
            return
        out_lines.append(f"### `{name}`")
        if data.get("parent"):
            out_lines.append(f"- Parent: `{data['parent']}`")
        if data.get("deserializer_chain"):
            out_lines.append(f"- Chain: `{' -> '.join(data['deserializer_chain'])}`")
        if data.get("flags"):
            out_lines.append(f"- Flags: `{data['flags']}`")

        fields = data.get("fields", {})
        if fields:
            out_lines.append(f"- Fields ({len(fields)}):")
            f_items = list(fields.items())
            if filter_methods and len(f_items) > 40:
                f_items = [(k, v) for k, v in f_items if any(w in k.lower() or w in v.get("type","").lower() for w in ("navi", "map", "pos", "stage", "otomo", "boss", "enemy", "player", "target", "floor", "ground", "air", "jump", "wire", "lock", "section", "path", "node", "quest", "area", "cam"))]
            for fk, fv in f_items[:60]:
                out_lines.append(f"  - `{fk}: {fv.get('type','')}`" + (f" ({fv['flags']})" if "Static" in fv.get("flags","") else ""))
            if len(f_items) > 60:
                out_lines.append(f"  - ... (+{len(f_items)-60} more in JSON)")

        methods = data.get("methods", {})
        if methods:
            m_items = list(methods.items())
            if filter_methods and len(m_items) > 50:
                m_items = [(k, v) for k, v in m_items if any(w in v.get("name","").lower() or w in str(v.get("returns",{})).lower() for w in ("navi", "map", "pos", "stage", "otomo", "boss", "enemy", "player", "target", "floor", "ground", "air", "jump", "wire", "lock", "section", "path", "node", "query", "find", "get_pos", "master", "area", "quest", "sign"))]
            out_lines.append(f"- Methods ({len(m_items)}/{len(methods)} shown):")
            for mk, mv in m_items[:80]:
                out_lines.append(f"  - `{format_method(mk, mv)}`")
            if len(m_items) > 80:
                out_lines.append(f"  - ... (+{len(m_items)-80} more in JSON)")
        out_lines.append("")

    md = [
        "# MHRise v16.0.2.0 Navigation TDB Summary",
        "",
        f"- Scanned `{total_scanned}` total types in `{time.time() - t0:.2f}s`",
        f"- Raw `via.navigation.*` types found: `{nav_raw_count}` (kept `{len(via_types)}` non-clutter in `nav_via_types.json`)",
        f"- `snow.*` refs + helper types kept: `{len(snow_refs)}` in `nav_snow_refs.json`",
        "",
        "## All Extracted `via.navigation.*` Type Names",
        "",
    ]
    md.extend([f"- `{k}`" for k in sorted(via_types.keys())])
    md.extend(["", "## All Extracted `snow.*` / Helper Type Names", ""])
    md.extend([f"- `{k}`" for k in sorted(snow_refs.keys())])
    md.extend(["", "## Key `via.navigation.*` Signatures", ""])
    for name in summary_via:
        write_type_section(md, name, via_types.get(name), filter_methods=False)
    md.extend(["## Key `snow.*` Signatures", ""])
    for name in summary_snow:
        write_type_section(md, name, snow_refs.get(name), filter_methods=True)

    summary_path = OUT_DIR / "nav_summary.md"
    summary_path.write_text("\n".join(md), encoding="utf-8")

    print(f"Done in {time.time() - t0:.2f}s")
    print(f"  nav_via_types.json : {len(via_types)} types, {via_path.stat().st_size:,} bytes")
    print(f"  nav_snow_refs.json : {len(snow_refs)} types, {snow_path.stat().st_size:,} bytes")
    print(f"  nav_summary.md     : {summary_path.stat().st_size:,} bytes")

if __name__ == "__main__":
    main()
