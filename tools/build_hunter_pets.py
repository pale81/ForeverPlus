#!/usr/bin/env python3
"""Generate Data/HunterPets.lua from Efficient Games hunter_pets.json exports.

Source: Efficient Games (https://efficient.games, CC BY 4.0,
https://github.com/JIVESCORP/eg-link-output-wowf).

Usage:
    python3 tools/build_hunter_pets.py ~/ForeverPlus-dev/eg
    python3 tools/build_hunter_pets.py ~/ForeverPlus-dev/eg/data/wowf/1.60.1.70959/hunter_pets.json --merge-builds
"""
import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PRODUCTS = ("wow_classic_beta", "wowf")


def parse_build(build_name):
    parts = []
    for token in build_name.split("."):
        parts.append(int(token) if token.isdigit() else token)
    return tuple(parts)


def collect_files(source, merge_builds=False):
    path = Path(source).expanduser().resolve()
    if path.is_file():
        if not merge_builds:
            return [path]
        # Walk up to data/ if path looks like .../data/<product>/<build>/hunter_pets.json.
        build_dir = path.parent
        product_dir = build_dir.parent
        data_dir = product_dir.parent
        if product_dir.name in PRODUCTS and data_dir.is_dir():
            target_build = parse_build(build_dir.name)
            files = []
            for product in PRODUCTS:
                pdir = data_dir / product
                if not pdir.is_dir():
                    continue
                for bdir in sorted(pdir.iterdir(), key=lambda p: parse_build(p.name)):
                    candidate = bdir / "hunter_pets.json"
                    if candidate.is_file() and parse_build(bdir.name) <= target_build:
                        files.append(candidate)
            return files or [path]
        return [path]

    data_dir = path / "data" if (path / "data").is_dir() else path
    files = []
    for product in PRODUCTS:
        pdir = data_dir / product
        if pdir.is_dir():
            for bdir in sorted(pdir.iterdir(), key=lambda p: parse_build(p.name)):
                candidate = bdir / "hunter_pets.json"
                if candidate.is_file():
                    files.append(candidate)
    if not files:
        files = sorted(path.rglob("hunter_pets.json"))
    if not files:
        raise FileNotFoundError(f"No hunter_pets.json found under {path}")
    return files


def pick_cost(costs):
    if not isinstance(costs, dict) or not costs:
        return 0
    numeric = []
    for raw_cost, count in costs.items():
        if str(raw_cost).isdigit():
            numeric.append((int(count or 0), int(raw_cost)))
    if not numeric:
        return 0
    # Prefer the most frequently recorded cost; break ties by lowest non-zero, then lowest.
    numeric.sort(key=lambda item: (-item[0], 0 if item[1] > 0 else 1, item[1]))
    return numeric[0][1]


def build_data(files):
    beast_spells = {}  # creature_id -> { spell_id: passive_bool }
    beast_families = {}  # creature_id -> family_id
    training = {}  # spell_id -> (level, cost)
    builds = []

    for filepath in files:
        payload = json.loads(filepath.read_text(encoding="utf-8"))
        build = (payload.get("meta") or {}).get("clientBuild") or filepath.parent.name
        builds.append(build)

        for raw_cid, row in (payload.get("beasts") or {}).items():
            if not str(raw_cid).isdigit() or not isinstance(row, dict):
                continue
            cid = int(raw_cid)
            tames = row.get("tames")
            if not isinstance(tames, dict):
                continue
            families = tames.get("families")
            if isinstance(families, dict) and families:
                best_fam = max(
                    ((int(cnt or 0), int(fid)) for fid, cnt in families.items() if str(fid).isdigit()),
                    default=None,
                )
                if best_fam:
                    beast_families[cid] = best_fam[1]
            spells = tames.get("spells")
            if not isinstance(spells, dict):
                continue
            bucket = beast_spells.setdefault(cid, {})
            for raw_sid, info in spells.items():
                if not str(raw_sid).isdigit() or not isinstance(info, dict):
                    continue
                # Newest build wins for the passive flag (per EG DATASETS.md).
                bucket[int(raw_sid)] = bool(info.get("passive"))

        for raw_sid, info in (payload.get("training") or {}).items():
            if not str(raw_sid).isdigit() or not isinstance(info, dict):
                continue
            sid = int(raw_sid)
            level = int(info.get("level") or 0)
            cost = pick_cost(info.get("costs"))
            prev = training.get(sid)
            if prev:
                level = level or prev[0]
                if cost == 0 and prev[1] > 0:
                    cost = prev[1]
            training[sid] = (level, cost)

    beasts = {}
    for cid, spells in beast_spells.items():
        active = sorted(sid for sid, is_passive in spells.items() if not is_passive)
        if active:
            beasts[cid] = active

    return builds, beasts, beast_families, training


def render_lua(builds, beasts, beast_families, training):
    if len(builds) == 1:
        build_desc = f"build {builds[0]}"
    else:
        build_desc = f"builds {builds[0]} to {builds[-1]}"
    latest = builds[-1] if builds else ""
    lines = [
        "-- Generated by tools/build_hunter_pets.py. See DATA-SOURCES.md.",
        f"-- Efficient Games hunter_pets data (https://github.com/JIVESCORP/eg-link-output-wowf, CC BY 4.0, {build_desc}).",
        "-- beasts[creatureID] = { spellID, ... } (non-passive pet abilities observed on tamed beasts)",
        "-- families[creatureID] = CreatureFamily ID (when recorded)",
        "-- training[spellID] = { level, cost } (pet level and training point cost from Beast Training)",
        "local _, ns = ...",
        "",
        "ns.HunterPetsData = {",
        f'\tbuild = "{latest}",',
        "\tbeasts = {",
    ]
    for cid in sorted(beasts):
        spell_list = ", ".join(str(sid) for sid in beasts[cid])
        lines.append(f"\t\t[{cid}] = {{ {spell_list} }},")
    lines.append("\t},")
    lines.append("\tfamilies = {")
    for cid in sorted(beasts):
        if cid in beast_families:
            lines.append(f"\t\t[{cid}] = {beast_families[cid]},")
    lines.append("\t},")
    lines.append("\ttraining = {")
    for sid in sorted(training):
        level, cost = training[sid]
        lines.append(f"\t\t[{sid}] = {{ {level}, {cost} }},")
    lines.extend(["\t},", "}", ""])
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description="Build Data/HunterPets.lua from Efficient Games hunter_pets.json")
    parser.add_argument("source", help="Path to EG checkout directory or a hunter_pets.json file")
    parser.add_argument(
        "--merge-builds",
        action="store_true",
        help="When given a single hunter_pets.json inside an EG checkout, also merge earlier builds up to it",
    )
    parser.add_argument(
        "--output",
        default=str(ROOT / "Data" / "HunterPets.lua"),
        help="Output Lua file path (default: Data/HunterPets.lua)",
    )
    args = parser.parse_args()

    files = collect_files(args.source, merge_builds=args.merge_builds)
    builds, beasts, beast_families, training = build_data(files)
    out_path = Path(args.output)
    out_path.write_text(render_lua(builds, beasts, beast_families, training), encoding="utf-8")
    print(f"{len(beasts)} beasts, {len(training)} training spells ({len(files)} files, latest {builds[-1]})")


if __name__ == "__main__":
    main()
