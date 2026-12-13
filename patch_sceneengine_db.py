#!/usr/bin/env python3
"""
Inspect or patch `sceneengine.db` from `com.voyah_invent.scenario`.

The `skills` table stores a serialized Protobuf `iauto.engine.proto.skill.SkillList`
message in the `content` BLOB column. When `SkillCtrl` initializes on a PHEV
vehicle (`ID_CONFIG_POWER_MODE == 2`), `com.voyah_invent.valserver` leaves
`"BU03": 0`, so `SkillCtrl` strips all `BU03` skills before persisting
`sceneengine.db`.

This tool:
1. Strips field 7 (`property`) from matching existing skills in `sceneengine.db`.
2. Injects (appends) missing target skills (by default the 5 `BU03` skills,
   including `42485` Energy Mode / EV-REV-Fuel Priority) serialized into exact
   `iauto.engine.proto.skill.Skill` Protobuf wire format with `property` cleared.
"""

import argparse
import json
import os
import shutil
import sqlite3
import sys
from typing import Dict, Iterator, List, Optional, Set, Tuple

# Exact built-in definitions extracted from libsceneenginectrl_jni.so (H53A3632802AS)
BUILTIN_BU03_SKILLS: List[dict] = [
    {
        "name": "油箱口盖",
        "version": "H53A3632802AS",
        "type": 0,
        "steps": [
            {
                "type": 1,
                "judgement": "",
                "expression": {},
                "serviceId": "0x0006",
                "methodId": "0x000A",
                "service": "EntryLocks",
                "instance": 1,
                "method": "setFuelPort",
                "params": [
                    {"name": "open_close", "value": "1", "isinput": False},
                    {"name": "result", "value": "0", "isinput": False},
                ],
            }
        ],
        "sort": "5,1,4",
        "id": 41988,
        "category": "门窗,车门",
        "desc": "油箱口盖解锁",
        "property": "BU03",
        "inargs": [],
        "outargs": [],
    },
    {
        "name": "能源模式",
        "version": "H53A3632802AS",
        "type": 0,
        "steps": [
            {
                "type": 1,
                "judgement": "",
                "expression": {},
                "serviceId": "0x0004",
                "methodId": "0x0007",
                "service": "Driving",
                "instance": 1,
                "method": "setDrvSocset",
                "params": [
                    {"name": "soc_mode", "value": "0", "isinput": True},
                    {"name": "result", "value": "0", "isinput": False},
                ],
            }
        ],
        "sort": "7,0,5",
        "id": 42485,
        "category": "驾驶",
        "desc": "能源模式%d",
        "property": "BU03",
        "inargs": [
            {
                "name": "drvSocset",
                "type": 7,
                "desc": "int,radiolistvel,智能模式:0*纯电:1*燃油:2",
                "value": "0",
            }
        ],
        "outargs": [],
    },
    {
        "name": "燃油续航",
        "version": "H53A3632802AS",
        "type": 3,
        "steps": [
            {
                "type": 0,
                "judgement": "<<notifyFuelRemainRange.mileage>> operator <<skill.currentMileageStandard>>",
                "expression": {
                    "leftexp": {"type": 2, "value": "0"},
                    "rightexp": {"type": 1, "value": "1"},
                    "op": {"type": 1, "value": 0},
                },
                "serviceId": "0x0005",
                "methodId": "0x0004",
                "service": "ElecPower",
                "instance": 1,
                "method": "notifyFuelRemainRange",
                "params": [{"name": "mileage", "value": "1", "isinput": True}],
            },
            {
                "type": 1,
                "judgement": "<<getFuelRemainRange.mileage>> operator <<skill.currentMileageStandard>>",
                "expression": {
                    "leftexp": {"type": 2, "value": "0"},
                    "rightexp": {"type": 1, "value": "1"},
                    "op": {"type": 1, "value": 0},
                },
                "serviceId": "0x0005",
                "methodId": "0x0003",
                "service": "ElecPower",
                "instance": 1,
                "method": "getFuelRemainRange",
                "params": [{"name": "mileage", "value": "1", "isinput": True}],
            },
        ],
        "sort": "4,0,4",
        "id": 62214,
        "category": "驾驶",
        "desc": "燃油续航%d%f",
        "property": "BU03",
        "inargs": [
            {
                "name": "operator",
                "type": 7,
                "desc": "int,radiolistvel,小于:3*等于:0*大于:2",
                "value": "0",
            },
            {
                "name": "currentMileageStandard",
                "type": 9,
                "desc": "int,input,0～800,km",
                "value": "请输入里程：0～800 km",
            },
        ],
        "outargs": [],
    },
    {
        "name": "剩余油量",
        "version": "H53A3632802AS",
        "type": 3,
        "steps": [
            {
                "type": 0,
                "judgement": "<<notifyFuelPercent.percent>> operator <<skill.currentFuelPercent>>",
                "expression": {
                    "leftexp": {"type": 2, "value": "0"},
                    "rightexp": {"type": 1, "value": "1"},
                    "op": {"type": 1, "value": 0},
                },
                "serviceId": "0x0005",
                "methodId": "0x0006",
                "service": "ElecPower",
                "instance": 1,
                "method": "notifyFuelPercent",
                "params": [{"name": "percent", "value": "1", "isinput": True}],
            },
            {
                "type": 1,
                "judgement": "<<getFuelPercent.percent>> operator <<skill.currentFuelPercent>>",
                "expression": {
                    "leftexp": {"type": 2, "value": "0"},
                    "rightexp": {"type": 1, "value": "1"},
                    "op": {"type": 1, "value": 0},
                },
                "serviceId": "0x0005",
                "methodId": "0x0005",
                "service": "ElecPower",
                "instance": 1,
                "method": "getFuelPercent",
                "params": [{"name": "percent", "value": "1", "isinput": True}],
            },
        ],
        "sort": "4,0,6",
        "id": 62215,
        "category": "驾驶",
        "desc": "剩余油量%d%d",
        "property": "BU03",
        "inargs": [
            {
                "name": "operator",
                "type": 7,
                "desc": "int,radiolistvel,小于:3*等于:0*大于:2",
                "value": "0",
            },
            {
                "name": "currentFuelPercent",
                "type": 7,
                "desc": "int,radiolistvel,"
                + "*".join(f"{i}%:{i}" for i in range(101)),
                "value": "0",
            },
        ],
        "outargs": [],
    },
    {
        "name": "油箱盖",
        "version": "H53A3632802AS",
        "type": 3,
        "steps": [
            {
                "type": 0,
                "judgement": "<<notifyFuelPort.open_close>> == <<skill.currentFuelPort>>",
                "expression": {
                    "leftexp": {"type": 2, "value": "0"},
                    "rightexp": {"type": 1, "value": "0"},
                    "op": {"type": 0, "value": 0},
                },
                "serviceId": "0x0006",
                "methodId": "0x000C",
                "service": "EntryLocks",
                "instance": 1,
                "method": "notifyFuelPort",
                "params": [{"name": "open_close", "value": "0", "isinput": True}],
            },
            {
                "type": 1,
                "judgement": "<<getFuelPort.open_close>> == <<skill.currentFuelPort>>",
                "expression": {
                    "leftexp": {"type": 2, "value": "0"},
                    "rightexp": {"type": 1, "value": "0"},
                    "op": {"type": 0, "value": 0},
                },
                "serviceId": "0x0006",
                "methodId": "0x000B",
                "service": "EntryLocks",
                "instance": 1,
                "method": "getFuelPort",
                "params": [{"name": "open_close", "value": "0", "isinput": True}],
            },
        ],
        "sort": "6,0,8",
        "id": 62728,
        "category": "车门",
        "desc": "油箱盖%d",
        "property": "BU03",
        "inargs": [
            {
                "name": "currentFuelPort",
                "type": 7,
                "desc": "int,radio,关闭:0*打开:1",
                "value": "0",
            }
        ],
        "outargs": [],
    },
    {
        "name": "近光灯高度",
        "version": "H53A3632802AS",
        "type": 0,
        "steps": [
            {
                "type": 1,
                "judgement": "",
                "expression": {},
                "serviceId": "0x0008",
                "methodId": "0x0003",
                "service": "Lighting",
                "instance": 1,
                "method": "setExtLightHeightAuto",
                "params": [
                    {"name": "height", "value": "0", "isinput": True},
                    {"name": "result", "value": "0", "isinput": False},
                ],
            }
        ],
        "sort": "6,1,2",
        "id": 42242,
        "category": "车灯,外灯",
        "desc": "近光灯高度%d",
        "property": "FD01",
        "inargs": [
            {
                "name": "extLightHeight",
                "type": 7,
                "desc": "int,radiolistvel,低:1*中低:2*中:3*中高:4*高:5",
                "value": "3",
            }
        ],
        "outargs": [],
    },
    {
        "name": "主屏开关",
        "version": "H53A3632802AS",
        "type": 0,
        "steps": [
            {
                "type": 1,
                "judgement": "",
                "expression": {},
                "serviceId": "0x0004",
                "methodId": "0x0011",
                "service": "Driving",
                "instance": 1,
                "method": "setMainScreenOnOffMode",
                "params": [
                    {"name": "onoff", "value": "0", "isinput": True},
                    {"name": "result", "value": "0", "isinput": False},
                ],
            }
        ],
        "sort": "8,1,3",
        "id": 45059,
        "category": "设置,显示",
        "desc": "主屏开关%d",
        "property": "SCREENS",
        "inargs": [
            {
                "name": "mainScreenOnOff",
                "type": 7,
                "desc": "int,radio,息屏:0*亮屏:1",
                "value": "0",
            }
        ],
        "outargs": [],
    },
    {
        "name": "副屏开关",
        "version": "H53A3632802AS",
        "type": 0,
        "steps": [
            {
                "type": 1,
                "judgement": "",
                "expression": {},
                "serviceId": "0x0004",
                "methodId": "0x0012",
                "service": "Driving",
                "instance": 1,
                "method": "setSecondScreenOnOffMode",
                "params": [
                    {"name": "onoff", "value": "0", "isinput": True},
                    {"name": "result", "value": "0", "isinput": False},
                ],
            }
        ],
        "sort": "8,1,4",
        "id": 45060,
        "category": "设置,显示",
        "desc": "副屏开关%d",
        "property": "SCREENS",
        "inargs": [
            {
                "name": "secondScreenOnOff",
                "type": 7,
                "desc": "int,radio,息屏:0*亮屏:1",
                "value": "0",
            }
        ],
        "outargs": [],
    },
]


def read_varint(buf: bytes, pos: int) -> Tuple[int, int]:
    """Decode a Protobuf base-128 varint starting at `pos`."""
    result = 0
    shift = 0
    while True:
        if pos >= len(buf):
            raise ValueError(f"Truncated varint at offset {pos}")
        b = buf[pos]
        pos += 1
        result |= (b & 0x7F) << shift
        if not (b & 0x80):
            return result, pos
        shift += 7
        if shift > 63:
            raise ValueError(f"Varint too long at offset {pos}")


def encode_varint(value: int) -> bytes:
    """Encode an integer as a Protobuf base-128 varint (handles negative int32 as 10-byte two's complement)."""
    if value < 0:
        value &= (1 << 64) - 1
    out = bytearray()
    while True:
        to_write = value & 0x7F
        value >>= 7
        if value:
            out.append(to_write | 0x80)
        else:
            out.append(to_write)
            return bytes(out)


def pb_varint(field_num: int, val: int, emit_zero: bool = False) -> bytes:
    if not emit_zero and val == 0:
        return b""
    return encode_varint((field_num << 3) | 0) + encode_varint(val)


def pb_string(field_num: int, val: str) -> bytes:
    if not val:
        return b""
    raw = val.encode("utf-8")
    return encode_varint((field_num << 3) | 2) + encode_varint(len(raw)) + raw


def pb_bytes(field_num: int, raw: bytes, emit_empty: bool = False) -> bytes:
    if not emit_empty and len(raw) == 0:
        return b""
    return encode_varint((field_num << 3) | 2) + encode_varint(len(raw)) + raw


def encode_exp_op(d: dict) -> bytes:
    out = bytearray()
    out.extend(pb_varint(1, int(d.get("type", 0))))
    out.extend(pb_varint(2, int(d.get("value", 0))))
    return bytes(out)


def encode_expression(d: dict) -> bytes:
    out = bytearray()
    if "op" in d and d["op"] is not None:
        out.extend(pb_bytes(1, encode_exp_op(d["op"]), emit_empty=True))
    out.extend(pb_varint(2, int(d.get("type", 0))))
    out.extend(pb_string(3, d.get("value", "")))
    if "leftexp" in d and d["leftexp"] is not None:
        out.extend(pb_bytes(4, encode_expression(d["leftexp"]), emit_empty=True))
    if "rightexp" in d and d["rightexp"] is not None:
        out.extend(pb_bytes(5, encode_expression(d["rightexp"]), emit_empty=True))
    return bytes(out)


def encode_soa_param(d: dict) -> bytes:
    out = bytearray()
    out.extend(pb_string(1, d.get("name", "")))
    out.extend(pb_varint(2, 1 if d.get("isinput") else 0))
    out.extend(pb_string(3, d.get("value", "")))
    return bytes(out)


def encode_soa_invoke_info(d: dict) -> bytes:
    out = bytearray()
    out.extend(pb_string(1, d.get("service", "")))
    out.extend(pb_varint(2, int(d.get("instance", 0))))
    out.extend(pb_string(3, d.get("method", "")))
    out.extend(pb_varint(4, int(d.get("type", 0))))
    for param in d.get("params", []):
        out.extend(pb_bytes(5, encode_soa_param(param), emit_empty=True))
    if "expression" in d and d["expression"] is not None:
        out.extend(pb_bytes(6, encode_expression(d["expression"]), emit_empty=True))
    out.extend(pb_string(7, d.get("judgement", "")))
    return bytes(out)


def encode_skill_arg(d: dict) -> bytes:
    out = bytearray()
    out.extend(pb_string(1, d.get("name", "")))
    out.extend(pb_varint(2, int(d.get("type", 0))))
    out.extend(pb_string(3, d.get("value", "")))
    out.extend(pb_string(4, d.get("desc", "")))
    return bytes(out)


def encode_skill(d: dict, clear_property: bool = True) -> bytes:
    """Encode a skill dict into `iauto.engine.proto.skill.Skill` Protobuf bytes."""
    out = bytearray()
    out.extend(pb_varint(1, int(d.get("id", 0))))
    out.extend(pb_string(2, d.get("category", "")))
    out.extend(pb_string(3, d.get("name", "")))
    out.extend(pb_string(4, d.get("desc", "")))
    out.extend(pb_string(5, d.get("version", "")))
    out.extend(pb_varint(6, int(d.get("type", 0))))
    if not clear_property:
        out.extend(pb_string(7, d.get("property", "")))
    for arg in d.get("inargs", []):
        out.extend(pb_bytes(8, encode_skill_arg(arg), emit_empty=True))
    for arg in d.get("outargs", []):
        out.extend(pb_bytes(9, encode_skill_arg(arg), emit_empty=True))
    for step in d.get("steps", []):
        out.extend(pb_bytes(10, encode_soa_invoke_info(step), emit_empty=True))
    out.extend(pb_string(11, d.get("sort", "")))
    return bytes(out)


def iter_fields(buf: bytes) -> Iterator[Tuple[int, int, int, int, int, bytes]]:
    """Yield `(field_num, wire_type, raw_start, raw_end, val_int, val_bytes)`."""
    pos = 0
    end = len(buf)
    while pos < end:
        raw_start = pos
        tag, pos = read_varint(buf, pos)
        field_num = tag >> 3
        wire_type = tag & 0x07
        if field_num == 0:
            raise ValueError(f"Invalid field number 0 at offset {raw_start}")
        if wire_type == 0:
            val_int, pos = read_varint(buf, pos)
            yield field_num, wire_type, raw_start, pos, val_int, b""
        elif wire_type == 1:
            if pos + 8 > end:
                raise ValueError(f"Truncated 64-bit field at offset {pos}")
            val_bytes = buf[pos : pos + 8]
            pos += 8
            yield field_num, wire_type, raw_start, pos, 0, val_bytes
        elif wire_type == 2:
            length, pos = read_varint(buf, pos)
            if pos + length > end:
                raise ValueError(f"Truncated length-delimited field at offset {pos}")
            val_bytes = buf[pos : pos + length]
            pos += length
            yield field_num, wire_type, raw_start, pos, length, val_bytes
        elif wire_type == 5:
            if pos + 4 > end:
                raise ValueError(f"Truncated 32-bit field at offset {pos}")
            val_bytes = buf[pos : pos + 4]
            pos += 4
            yield field_num, wire_type, raw_start, pos, 0, val_bytes
        else:
            raise ValueError(f"Unsupported wire type {wire_type} at offset {raw_start}")


def parse_skill_summary(skill_bytes: bytes) -> Tuple[int, str, str, str]:
    """Return `(id, category, name, property)` from a serialized `Skill`."""
    skill_id = 0
    category = ""
    name = ""
    prop = ""
    for field_num, wire_type, _, _, val_int, val_bytes in iter_fields(skill_bytes):
        if field_num == 1 and wire_type == 0:
            skill_id = val_int
        elif field_num == 2 and wire_type == 2:
            category = val_bytes.decode("utf-8", errors="replace")
        elif field_num == 3 and wire_type == 2:
            name = val_bytes.decode("utf-8", errors="replace")
        elif field_num == 7 and wire_type == 2:
            prop = val_bytes.decode("utf-8", errors="replace")
    return skill_id, category, name, prop


def strip_property_from_skill(
    skill_bytes: bytes, target_flags: Set[str], clear_all: bool
) -> Tuple[bytes, Optional[Tuple[int, str, str, str]]]:
    """Remove field 7 (`property`) if it matches `target_flags` or `clear_all`."""
    skill_id, category, name, prop = parse_skill_summary(skill_bytes)
    if not prop:
        return skill_bytes, None
    if not clear_all and prop not in target_flags:
        return skill_bytes, None

    out = bytearray()
    for field_num, _, raw_start, raw_end, _, _ in iter_fields(skill_bytes):
        if field_num == 7:
            continue
        out.extend(skill_bytes[raw_start:raw_end])
    return bytes(out), (skill_id, category, name, prop)


def inspect_skill_list_blob(blob: bytes) -> Tuple[str, str, str, int, list, Set[int]]:
    """Inspect a `SkillList` Protobuf BLOB."""
    version = ""
    carseries = ""
    vehicletype = ""
    total_skills = 0
    gated = []
    skill_ids: Set[int] = set()
    for field_num, wire_type, _, _, _, val_bytes in iter_fields(blob):
        if field_num == 1 and wire_type == 2:
            version = val_bytes.decode("utf-8", errors="replace")
        elif field_num == 2 and wire_type == 2:
            carseries = val_bytes.decode("utf-8", errors="replace")
        elif field_num == 3 and wire_type == 2:
            vehicletype = val_bytes.decode("utf-8", errors="replace")
        elif field_num == 4 and wire_type == 2:
            total_skills += 1
            sid, cat, name, prop = parse_skill_summary(val_bytes)
            skill_ids.add(sid)
            if prop:
                gated.append((sid, cat, name, prop))
    return version, carseries, vehicletype, total_skills, gated, skill_ids


def load_candidate_skills(skills_json_path: Optional[str]) -> List[dict]:
    if not skills_json_path:
        return BUILTIN_BU03_SKILLS
    with open(skills_json_path, "r", encoding="utf-8") as f:
        obj = json.load(f)
    if isinstance(obj, dict) and "skills" in obj:
        return obj["skills"]
    if isinstance(obj, list):
        return obj
    raise ValueError(f"Unsupported skills JSON format in {skills_json_path}")


def patch_skill_list_blob(
    blob: bytes,
    target_flags: Set[str],
    clear_all: bool,
    candidate_skills: List[dict],
) -> Tuple[bytes, int, list, list, bytes]:
    """
    Patch a `SkillList` Protobuf BLOB:
    1) Strip field 7 (`property`) on existing matching skills.
    2) Encode & append any matching candidate skills missing from `blob`.
    Returns `(new_blob, total_skills_after, stripped_list, injected_list, appended_bytes)`.
    """
    out = bytearray()
    existing_ids: Set[int] = set()
    total_skills = 0
    stripped = []
    skill_tag = encode_varint((4 << 3) | 2)

    for field_num, wire_type, raw_start, raw_end, _, val_bytes in iter_fields(blob):
        if field_num == 4 and wire_type == 2:
            total_skills += 1
            sid, _, _, _ = parse_skill_summary(val_bytes)
            existing_ids.add(sid)
            new_skill, changed_info = strip_property_from_skill(
                val_bytes, target_flags, clear_all
            )
            if changed_info is not None:
                stripped.append(changed_info)
                out.extend(skill_tag)
                out.extend(encode_varint(len(new_skill)))
                out.extend(new_skill)
                continue
        out.extend(blob[raw_start:raw_end])

    injected = []
    appended_bytes = bytearray()
    for s in candidate_skills:
        sid = int(s["id"])
        prop = s.get("property", "")
        if sid in existing_ids:
            continue
        if not clear_all and prop not in target_flags:
            continue
        encoded_skill = encode_skill(s, clear_property=True)
        record = skill_tag + encode_varint(len(encoded_skill)) + encoded_skill
        out.extend(record)
        appended_bytes.extend(record)
        existing_ids.add(sid)
        total_skills += 1
        injected.append((sid, s.get("category", ""), s.get("name", ""), prop))

    return bytes(out), total_skills, stripped, injected, bytes(appended_bytes)


def inspect_db(db_path: str) -> int:
    conn = sqlite3.connect(db_path)
    try:
        cur = conn.cursor()
        rows = cur.execute("SELECT id, version, content FROM skills ORDER BY id").fetchall()
        print(f"DB: {db_path}")
        print(f"Rows in skills table: {len(rows)}")
        for row_id, row_ver, blob in rows:
            blob_bytes = bytes(blob)
            pb_ver, series, vtype, total, gated, skill_ids = inspect_skill_list_blob(blob_bytes)
            print(
                f"Row id={row_id} | sql_version={row_ver!r} | pb_version={pb_ver!r} "
                f"| carseries={series!r} | vehicletype={vtype!r} | blob_size={len(blob_bytes)} bytes"
            )
            bu03_present = [sid for sid in (41988, 42485, 62214, 62215, 62728) if sid in skill_ids]
            print(f"Total skills in SkillList: {total} | BU03 IDs present: {bu03_present}")
            print(f"Skills with non-empty property: {len(gated)}")
            for sid, cat, name, prop in gated:
                print(f"  - id={sid:<6} property={prop:<6} [{cat}] {name}")
    finally:
        conn.close()
    return 0


def self_test(so_path: str, db_path: str) -> int:
    with open(so_path, "rb") as f:
        data = f.read()
    idx = data.find(b'"property": "SA03"')
    if idx == -1:
        print("ERROR: Built-in skills JSON not found in .so", file=sys.stderr)
        return 1
    start = data.rfind(b"\x00", 0, idx) + 1
    end = data.find(b"\x00", idx)
    so_skills: Dict[int, dict] = {
        s["id"]: s for s in json.loads(data[start:end].decode("utf-8"))["skills"]
    }

    conn = sqlite3.connect(db_path)
    blob = bytes(conn.execute("SELECT content FROM skills WHERE id=1").fetchone()[0])
    conn.close()

    db_skill_bytes: Dict[int, bytes] = {}
    for fn, wt, _, _, _, vb in iter_fields(blob):
        if fn == 4 and wt == 2:
            sid, _, _, _ = parse_skill_summary(vb)
            db_skill_bytes[sid] = vb

    mismatches = 0
    checked = 0
    for sid, expected_bytes in sorted(db_skill_bytes.items()):
        if sid not in so_skills:
            continue
        encoded = encode_skill(so_skills[sid], clear_property=False)
        checked += 1
        if encoded != expected_bytes:
            mismatches += 1
            print(
                f"MISMATCH id={sid} ({so_skills[sid]['name']}): "
                f"encoded={len(encoded)}B vs db={len(expected_bytes)}B"
            )
            if mismatches <= 3:
                print("  encoded:", encoded.hex()[:200])
                print("  db     :", expected_bytes.hex()[:200])

    print(f"Self-test checked {checked} overlapping skills against DB: {mismatches} mismatches.")
    return 0 if mismatches == 0 else 2


def patch_db(
    db_path: str,
    target_flags: Set[str],
    clear_all: bool,
    candidate_skills: List[dict],
    db_version: Optional[str],
    output_path: Optional[str],
    no_backup: bool,
    dump_blob_path: Optional[str],
    dump_append_bin_path: Optional[str],
) -> int:
    if output_path:
        shutil.copy2(db_path, output_path)
        work_path = output_path
    else:
        if not no_backup:
            bak_path = f"{db_path}.bak"
            shutil.copy2(db_path, bak_path)
            print(f"Backup written: {bak_path}")
        work_path = db_path

    conn = sqlite3.connect(work_path)
    try:
        cur = conn.cursor()
        rows = cur.execute("SELECT id, version, content FROM skills ORDER BY id").fetchall()
        if not rows:
            print("ERROR: `skills` table is empty.", file=sys.stderr)
            return 2

        for row_id, row_ver, blob in rows:
            orig_bytes = bytes(blob)
            new_bytes, total_skills, stripped, injected, appended_bytes = patch_skill_list_blob(
                orig_bytes, target_flags, clear_all, candidate_skills
            )
            new_ver = db_version if (db_version and (target_flags or clear_all)) else row_ver
            cur.execute(
                "UPDATE skills SET version=?, content=? WHERE id=?",
                (new_ver, sqlite3.Binary(new_bytes), row_id),
            )
            print(
                f"Row id={row_id} (version {row_ver!r} -> {new_ver!r}): total_skills={total_skills}, "
                f"stripped={len(stripped)}, injected={len(injected)}, "
                f"size {len(orig_bytes)} -> {len(new_bytes)} bytes"
            )
            for sid, cat, name, prop in stripped:
                print(f"  ~ stripped property={prop:<6} id={sid:<6} [{cat}] {name}")
            for sid, cat, name, prop in injected:
                print(f"  + injected (was {prop:<6}) id={sid:<6} [{cat}] {name}")
            if dump_blob_path and row_id == rows[0][0]:
                with open(dump_blob_path, "wb") as bf:
                    bf.write(new_bytes)
                print(f"Patched Protobuf BLOB dumped to: {dump_blob_path}")
            if dump_append_bin_path and row_id == rows[0][0]:
                with open(dump_append_bin_path, "wb") as af:
                    af.write(appended_bytes)
                print(
                    f"Appended Skill records ({len(appended_bytes)} bytes) dumped to: {dump_append_bin_path}"
                )

        conn.commit()
    finally:
        conn.close()
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Inspect or patch property flags & missing skills inside sceneengine.db."
    )
    parser.add_argument("db_path", help="Path to sceneengine.db")
    parser.add_argument("--inspect", action="store_true", help="Inspect skills table without modifying")
    parser.add_argument(
        "--flags",
        default="BU03",
        help="Comma-separated property flags to unlock/inject (default: BU03). Use NONE for round-trip no-op.",
    )
    parser.add_argument(
        "--all-flags",
        action="store_true",
        help="Strip ALL non-empty property flags and inject all missing candidate skills",
    )
    parser.add_argument(
        "--skills-json",
        help="Optional JSON file containing full skill definitions (defaults to built-in 5 BU03 skills)",
    )
    parser.add_argument(
        "--db-version",
        default="99.0",
        help="Version string written to skills.version so createSkillList() preserves local DB (default: 99.0)",
    )
    parser.add_argument("--output", "-o", help="Write patched DB to a separate file")
    parser.add_argument("--no-backup", action="store_true", help="Do not create .bak when patching in-place")
    parser.add_argument("--dump-blob", help="Optional path to write the patched SkillList Protobuf BLOB")
    parser.add_argument(
        "--dump-append-bin",
        help="Optional path to write concatenated SkillList.skills Protobuf records for injected skills",
    )
    parser.add_argument(
        "--self-test",
        metavar="SO_PATH",
        help="Verify byte-for-byte encoder accuracy against all overlapping skills in db_path",
    )
    args = parser.parse_args()

    if not os.path.isfile(args.db_path):
        print(f"ERROR: File not found: {args.db_path}", file=sys.stderr)
        return 1

    if args.self_test:
        return self_test(args.self_test, args.db_path)

    if args.inspect:
        return inspect_db(args.db_path)

    if args.flags.strip().upper() == "NONE" and not args.all_flags:
        target_flags: Set[str] = set()
    else:
        target_flags = {f.strip() for f in args.flags.split(",") if f.strip()}

    candidates = load_candidate_skills(args.skills_json)

    return patch_db(
        args.db_path,
        target_flags=target_flags,
        clear_all=args.all_flags,
        candidate_skills=candidates,
        db_version=args.db_version,
        output_path=args.output,
        no_backup=args.no_backup,
        dump_blob_path=args.dump_blob,
        dump_append_bin_path=args.dump_append_bin,
    )


if __name__ == "__main__":
    raise SystemExit(main())
