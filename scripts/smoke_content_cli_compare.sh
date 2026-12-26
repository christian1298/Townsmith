#!/usr/bin/env bash
# Deterministic twice-run smoke for `townsmith-content compare` (docs/91/92).
#
# Runs the real CLI on the committed base and mods (identical sources), direct
# packs, temporary root fixtures covering added/removed/changed definitions and
# nested authored-field diffs, bounded strings/arrays/entry counts, strict JSON,
# stable error codes/exit 2, read-only inputs, and no success path leaks.
# Ends with:
#
#   CONTENT_CLI_COMPARE status=ok checks=<n> identical=1 pack=1 base=1 added=2 removed=1 changed=3 fields=5 nested=1 bounded=1 errors=8 deterministic=1 readonly=1 checksum=blake3:<64 hex>
#   CONTENT_CLI_COMPARE_SMOKE OK
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

BIN="${CARGO_TARGET_DIR:-$ROOT/target}/debug/townsmith-content"
if [[ ! -x "$BIN" ]]; then
	cargo build -q -p townsmith-content
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-content-compare-smoke.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

FIXTURES="$TMP/fixtures"
mkdir -p "$FIXTURES"

python3 - "$FIXTURES" <<'PY'
import json
import pathlib
import sys

root = pathlib.Path(sys.argv[1])


def write_json(path: pathlib.Path, value) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, separators=(",", ":")), encoding="utf-8")


def pack(root_name: str, pack_dir: str, pack_id: str, version: str = "1.0.0") -> pathlib.Path:
    directory = root / root_name / pack_dir
    write_json(
        directory / "mod.json",
        {"format_version": 1, "id": pack_id, "version": version},
    )
    return directory


def material(material_id, name_key, cost, color, tags):
    return {
        "id": material_id,
        "name_key": name_key,
        "category": "metal",
        "density_kg_m3": 7850,
        "color": color,
        "cost_per_litre": cost,
        "tags": tags,
        "draft": False,
    }


# --- a/b: added, removed, changed material/recipe/building ------------------
for side in ("a", "b"):
    pack_dir = pack(side, "pack", "compare:pack")
    write_json(pack_dir / "rooms.json", {
        "format_version": 1,
        "rooms": [{
            "id": "compare:room",
            "name_key": "content.room.test",
            "category": "living",
            "min_area_m2": 9,
            "required_tags": ["bed"],
            "draft": False,
        }],
    })
    write_json(pack_dir / "props.json", {
        "format_version": 1,
        "props": [{
            "id": "compare:bench",
            "name_key": "content.prop.test",
            "footprint_m": [1.6, 2.0],
            "height_m": 0.6,
            "cost": 10,
            "allowed_rooms": ["compare:room"],
            "tags": ["sleep"],
            "draft": False,
        }],
    })
    write_json(pack_dir / "tech.json", {
        "format_version": 1,
        "tech": [{
            "id": "compare:tech",
            "name_key": "content.tech.test",
            "cost": 100,
            "requires": [],
            "unlocks": ["compare:shed"],
        }],
    })

write_json(root / "a" / "pack" / "materials.json", {
    "format_version": 1,
    "materials": [
        material("compare:steel", "content.material.steel", 1.0, [0.5, 0.5, 0.5], ["a", "b"]),
        material("compare:wood", "content.material.wood", 0.5, [0.6, 0.4, 0.2], []),
        material("compare:extra", "content.material.extra", 0.2, [0.1, 0.1, 0.1], []),
    ],
})
write_json(root / "b" / "pack" / "materials.json", {
    "format_version": 1,
    "materials": [
        material("compare:steel", "content.material.steel", 1.25, [0.5, 0.5, 0.6], ["a", "b", "c"]),
        material("compare:wood", "content.material.wood", 0.5, [0.6, 0.4, 0.2], []),
        material("compare:new", "content.material.new", 0.3, [0.2, 0.3, 0.4], []),
        material(
            "compare:array",
            "content.material.array",
            0.4,
            [0.4, 0.4, 0.4],
            [f"tag{index:03}" for index in range(40)],
        ),
    ],
})
write_json(root / "a" / "pack" / "recipes.json", {
    "format_version": 1,
    "recipes": [{
        "id": "compare:make",
        "name_key": "content.recipe.test",
        "inputs": [{"material": "compare:steel", "quantity": 2}],
        "outputs": [{"material": "compare:wood", "quantity": 1}],
        "seconds": 10,
    }],
})
write_json(root / "b" / "pack" / "recipes.json", {
    "format_version": 1,
    "recipes": [{
        "id": "compare:make",
        "name_key": "content.recipe.test",
        "inputs": [{"material": "compare:steel", "quantity": 3}],
        "outputs": [{"material": "compare:wood", "quantity": 1}],
        "seconds": 10,
    }],
})
write_json(root / "a" / "pack" / "buildings.json", {
    "format_version": 1,
    "buildings": [{
        "id": "compare:shed",
        "name_key": "content.building.test",
        "footprint": [2, 2],
        "stories": 1,
        "rooms": ["compare:room"],
        "materials": [{"material": "compare:steel", "quantity": 4}],
    }],
})
write_json(root / "b" / "pack" / "buildings.json", {
    "format_version": 1,
    "buildings": [{
        "id": "compare:shed",
        "name_key": "content.building.test",
        "footprint": [2, 2],
        "stories": 1,
        "rooms": ["compare:room"],
        "materials": [{"material": "compare:steel", "quantity": 5}],
    }],
})

# --- long-a/long-b: bounded author strings and control escaping -------------
control_name = "content.material.line1\nline2\t\"q\"\\end"
long_a = pack("long-a", "pack", "bound:pack")
long_b = pack("long-b", "pack", "bound:pack")
write_json(long_a / "materials.json", {
    "format_version": 1,
    "materials": [material("bound:000_long", control_name, 1.0, [0.5, 0.5, 0.5], ["a" * 500])],
})
write_json(long_b / "materials.json", {
    "format_version": 1,
    "materials": [material("bound:000_long", "content.material.other", 1.5, [0.5, 0.5, 0.5], ["b" * 500])],
})

# --- fields-a/fields-b: per-entry field diff truncation ---------------------
fields_a = pack("fields-a", "pack", "fields:pack")
fields_b = pack("fields-b", "pack", "fields:pack")
write_json(fields_a / "materials.json", {
    "format_version": 1,
    "materials": [
        material(
            "fields:one",
            "content.material.one",
            1.0,
            [0.5, 0.5, 0.5],
            [f"before_{index:02}" for index in range(50)],
        )
    ],
})
write_json(fields_b / "materials.json", {
    "format_version": 1,
    "materials": [
        material(
            "fields:one",
            "content.material.one",
            1.0,
            [0.5, 0.5, 0.5],
            [f"after_{index:02}" for index in range(51)],
        )
    ],
})

# --- many-a/many-b: entry-list truncation -----------------------------------
many_a = pack("many-a", "pack", "many:pack")
many_b = pack("many-b", "pack", "many:pack")
write_json(many_a / "materials.json", {
    "format_version": 1,
    "materials": [
        material(f"many:r{index:03}", "content.material.item", 1.0, [0.5, 0.5, 0.5], [])
        for index in range(300)
    ],
})
write_json(many_b / "materials.json", {
    "format_version": 1,
    "materials": [
        material(f"many:a{index:03}", "content.material.item", 1.0, [0.5, 0.5, 0.5], [])
        for index in range(300)
    ],
})

# --- error fixtures ---------------------------------------------------------
bad_manifest = root / "bad-manifest" / "broken"
bad_manifest.mkdir(parents=True, exist_ok=True)
(bad_manifest / "mod.json").write_text("{bad", encoding="utf-8")

bad_doc = root / "bad-doc" / "broken"
write_json(bad_doc / "mod.json", {"format_version": 1, "id": "broken:pack", "version": "1.0.0"})
(bad_doc / "materials.json").write_text("{bad", encoding="utf-8")

bad_ref = root / "bad-ref" / "broken"
write_json(bad_ref / "mod.json", {"format_version": 1, "id": "broken:pack", "version": "1.0.0"})
write_json(bad_ref / "recipes.json", {
    "format_version": 1,
    "recipes": [{
        "id": "broken:recipe",
        "name_key": "content.recipe.test",
        "inputs": [{"material": "broken:missing", "quantity": 1}],
        "outputs": [{"material": "broken:missing", "quantity": 1}],
        "seconds": 1,
    }],
})
(root / "not-a-dir.json").write_text("{}", encoding="utf-8")
PY

snapshot_inputs() {
	find content/mods content/base examples/mod "$FIXTURES" -type f -print0 |
		sort -z | xargs -0 sha256sum
}
snapshot_inputs >"$TMP/before.sha"

run_twice_json() {
	local label="$1"
	shift
	"$BIN" "$@" --json >"$TMP/$label.a.json"
	"$BIN" "$@" --json >"$TMP/$label.b.json"
	if ! cmp -s "$TMP/$label.a.json" "$TMP/$label.b.json"; then
		echo "smoke_content_cli_compare: $label JSON is not deterministic" >&2
		exit 1
	fi
}

run_twice_text() {
	local label="$1"
	shift
	"$BIN" "$@" >"$TMP/$label.a.txt"
	"$BIN" "$@" >"$TMP/$label.b.txt"
	if ! cmp -s "$TMP/$label.a.txt" "$TMP/$label.b.txt"; then
		echo "smoke_content_cli_compare: $label text is not deterministic" >&2
		exit 1
	fi
}

run_twice_json same compare "$ROOT/content/mods" "$ROOT/content/mods"
run_twice_json same-explicit compare \
	--a-root "$ROOT/content/mods" --b-root "$ROOT/content/mods"
run_twice_text same-txt compare "$ROOT/content/mods" "$ROOT/content/mods"
run_twice_json pack compare \
	"$ROOT/content/mods/copper-age" "$ROOT/content/mods/copper-age"
run_twice_json pack-explicit compare \
	--a-pack-dir "$ROOT/content/mods/copper-age" \
	--b-pack-dir "$ROOT/content/mods/copper-age"
run_twice_json base compare \
	--a-base "$ROOT/content/base" --b-base "$ROOT/content/base"
run_twice_json diff compare "$FIXTURES/a" "$FIXTURES/b"
run_twice_json reverse compare "$FIXTURES/b" "$FIXTURES/a"
run_twice_text diff-txt compare "$FIXTURES/a" "$FIXTURES/b"
run_twice_json long compare "$FIXTURES/long-a" "$FIXTURES/long-b"
run_twice_text long-txt compare "$FIXTURES/long-a" "$FIXTURES/long-b"
run_twice_json fields compare "$FIXTURES/fields-a" "$FIXTURES/fields-b"
run_twice_json many compare "$FIXTURES/many-a" "$FIXTURES/many-b"

if ! cmp -s "$TMP/same.a.json" "$TMP/same-explicit.a.json"; then
	echo "smoke_content_cli_compare: auto and explicit root disagree" >&2
	exit 1
fi
if ! cmp -s "$TMP/pack.a.json" "$TMP/pack-explicit.a.json"; then
	echo "smoke_content_cli_compare: auto and explicit pack-dir disagree" >&2
	exit 1
fi

run_capture_status() {
	local label="$1"
	shift
	set +e
	"$@" >"$TMP/$label.out" 2>"$TMP/$label.err"
	local status=$?
	set -e
	printf '%s' "$status" >"$TMP/$label.status"
}

run_capture_status usage-missing "$BIN" compare
run_capture_status usage-unknown \
	"$BIN" compare "$ROOT/content/base" "$ROOT/content/base" --bogus
run_capture_status usage-too-many \
	"$BIN" compare "$ROOT/content/base" "$ROOT/content/base" "$ROOT/content/base"
run_capture_status missing-a \
	"$BIN" compare "$TMP/does-not-exist" "$ROOT/content/base" --json
run_capture_status not-a-dir \
	"$BIN" compare "$ROOT/content/base" "$FIXTURES/not-a-dir.json" --json
run_capture_status bad-manifest \
	"$BIN" compare "$FIXTURES/bad-manifest" "$ROOT/content/base" --json
run_capture_status bad-doc \
	"$BIN" compare "$ROOT/content/base" "$FIXTURES/bad-doc" --json
run_capture_status bad-ref \
	"$BIN" compare "$FIXTURES/bad-ref" "$ROOT/content/base" --json

snapshot_inputs >"$TMP/after.sha"
if ! diff -u "$TMP/before.sha" "$TMP/after.sha"; then
	echo "smoke_content_cli_compare: input content changed" >&2
	exit 1
fi

python3 - "$TMP" <<'PY'
import json
import math
import os
import pathlib
import sys

tmp = pathlib.Path(sys.argv[1])
repo = os.getcwd()
checks = 0


def check(condition: bool, label: str) -> None:
    global checks
    if not condition:
        raise SystemExit(f"compare smoke mismatch at {label}")
    checks += 1


def strict_json(name: str):
    path = tmp / name
    raw = path.read_bytes()
    check(raw.endswith(b"\n"), f"{name} ends with newline")
    check(raw.count(b"\n") == 1, f"{name} is one line")
    text = raw[:-1].decode("utf-8")
    check("NaN" not in text and "Infinity" not in text, f"{name} finite")
    doc = json.loads(text)
    check(isinstance(doc, dict), f"{name} object")

    def finite(value):
        if isinstance(value, float):
            check(math.isfinite(value), f"{name} finite number")
        elif isinstance(value, dict):
            for item in value.values():
                finite(item)
        elif isinstance(value, list):
            for item in value:
                finite(item)

    finite(doc)
    return doc


def success_text(name: str):
    raw = (tmp / name).read_bytes()
    check(raw.endswith(b"\n"), f"{name} ends with newline")
    text = raw.decode("utf-8")
    check(str(tmp) not in text, f"{name} no temp path")
    check(repo not in text, f"{name} no repo path")
    return text


def status_of(label: str) -> int:
    return int((tmp / f"{label}.status").read_text().strip())


def error_doc(label: str, code: str):
    check(status_of(label) == 2, f"{label} exit 2")
    stderr = (tmp / f"{label}.err").read_text()
    check(f"code={code}" in stderr, f"{label} stderr code")
    out = (tmp / f"{label}.out").read_bytes()
    if out:
        doc = strict_json(f"{label}.out")
        check(doc.get("status") == "error", f"{label} status error")
        check(doc.get("code") == code, f"{label} json code")
        check(isinstance(doc.get("message"), str), f"{label} message")
    return out


def success_lines(text: str, label: str):
    lines = text.splitlines()
    check(len(lines) >= 1, f"{label} has lines")
    for line in lines:
        check(
            line.startswith("CONTENT_COMPARE_") or line.startswith("CONTENT_COMPARE "),
            f"{label} marker line {line[:40]!r}",
        )
    return lines


MODS_CHECKSUM = "blake3:e19727bb71e409a2fda51a5392d296c757e6bf8b82aab7bdb01e7e9e707f69d2"
BASE_CHECKSUM = "blake3:e449fa76577877b7bf93575ab8c3aa56bf222fb51f24e8e6508ae69820f720fe"
PACK_CHECKSUM = "blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0"

# --- identical mods root ----------------------------------------------------
same = strict_json("same.a.json")
check(same["status"] == "ok", "same status")
check(same["identical"] is True, "same identical")
check(same["added"] == 0 and same["removed"] == 0 and same["changed"] == 0, "same counts")
check(same["total_changes"] == 0, "same total changes")
check(same["listed"] == 0 and same["omitted"] == 0, "same listed")
check(same["truncated"] is False and same["limit"] == 256, "same bounded metadata")
check(same["entries"] == [], "same entries")
check(same["field_diffs"] == 0 and same["field_diffs_listed"] == 0, "same field diffs")
check(same["field_diffs_truncated"] is False, "same field truncated")
check(same["field_diffs_limit_per_entry"] == 32, "same field limit")
for side in ("a", "b"):
    report = same[side]
    check(
        set(report) == {"source", "packs", "order", "pack_identities", "definitions", "kinds", "checksum"},
        f"same side {side} fields",
    )
    check(report["source"] == "root", f"same source {side}")
    check(report["packs"] == 2, f"same packs {side}")
    check(report["order"] == ["copper:age", "example:copper_age"], f"same order {side}")
    check(
        report["pack_identities"]
        == [
            {"id": "copper:age", "version": "0.1.0", "namespace": "copper"},
            {"id": "example:copper_age", "version": "0.1.0", "namespace": "example"},
        ],
        f"same identities {side}",
    )
    check(report["definitions"] == 19, f"same definitions {side}")
    check(
        report["kinds"]
        == {"materials": 6, "props": 6, "rooms": 4, "recipes": 1, "buildings": 1, "tech": 1},
        f"same kinds {side}",
    )
    check(report["checksum"] == MODS_CHECKSUM, f"same checksum {side}")
check((tmp / "same.a.json").read_bytes() == (tmp / "same-explicit.a.json").read_bytes(), "auto vs explicit root")

same_text = success_text("same-txt.a.txt")
same_lines = success_lines(same_text, "same-txt")
check(len(same_lines) == 7, "same text line count")
check(
    "CONTENT_COMPARE status=ok a_source=root b_source=root a_packs=2 b_packs=2"
    in same_text,
    "same text summary",
)
check("added=0 removed=0 changed=0 total_changes=0" in same_text, "same text counts")
check("identical=1" in same_text, "same text identical")
check("CONTENT_COMPARE_IDENTITY side=a id=copper:age version=0.1.0 namespace=copper" in same_text, "same identity line")

# --- direct pack and base ---------------------------------------------------
pack = strict_json("pack.a.json")
check(pack["status"] == "ok" and pack["identical"] is True, "pack identical")
check(pack["a"]["source"] == "pack" and pack["b"]["source"] == "pack", "pack source")
check(pack["a"]["packs"] == 1 and pack["a"]["order"] == ["copper:age"], "pack identity order")
check(
    pack["a"]["pack_identities"]
    == [{"id": "copper:age", "version": "0.1.0", "namespace": "copper"}],
    "pack identity record",
)
check(pack["a"]["definitions"] == 11, "pack definitions")
check(pack["a"]["checksum"] == PACK_CHECKSUM, "pack checksum")
check((tmp / "pack.a.json").read_bytes() == (tmp / "pack-explicit.a.json").read_bytes(), "auto vs explicit pack")

base = strict_json("base.a.json")
check(base["status"] == "ok" and base["identical"] is True, "base identical")
check(base["a"]["source"] == "base" and base["b"]["source"] == "base", "base source")
check(base["a"]["packs"] == 0 and base["a"]["order"] == [], "base packs/order")
check(base["a"]["pack_identities"] == [], "base identities")
check(base["a"]["definitions"] == 23, "base definitions")
check(
    base["a"]["kinds"]
    == {"materials": 8, "props": 8, "rooms": 7, "recipes": 0, "buildings": 0, "tech": 0},
    "base kinds",
)
check(base["a"]["checksum"] == BASE_CHECKSUM, "base checksum")

# --- added/removed/changed with nested authored-field diffs -----------------
diff = strict_json("diff.a.json")
check(diff["status"] == "ok", "diff status")
check(diff["identical"] is False, "diff not identical")
check(diff["added"] == 2 and diff["removed"] == 1 and diff["changed"] == 3, "diff counts")
check(diff["total_changes"] == 6 and diff["listed"] == 6, "diff totals")
check(diff["omitted"] == 0 and diff["truncated"] is False, "diff untruncated")
check(diff["limit"] == 256, "diff limit")
check(
    diff["field_diffs"] == 5
    and diff["field_diffs_listed"] == 5
    and diff["field_diffs_truncated"] is False,
    "diff field counts",
)
check(diff["field_diffs_limit_per_entry"] == 32, "diff field limit")
check(diff["a"]["definitions"] == 8 and diff["b"]["definitions"] == 9, "diff definitions")
check(diff["a"]["source"] == "root" and diff["a"]["packs"] == 1, "diff side a source")
check(diff["a"]["order"] == ["compare:pack"], "diff side a order")
check(
    diff["a"]["pack_identities"]
    == [{"id": "compare:pack", "version": "1.0.0", "namespace": "compare"}],
    "diff side a identity",
)
check(diff["a"]["checksum"].startswith("blake3:") and len(diff["a"]["checksum"]) == 71, "diff side a checksum")
check(diff["b"]["checksum"].startswith("blake3:") and len(diff["b"]["checksum"]) == 71, "diff side b checksum")
check(diff["a"]["checksum"] != diff["b"]["checksum"], "diff checksums differ")

entries = diff["entries"]
check(
    [(entry["kind"], entry["id"], entry["change"]) for entry in entries]
    == [
        ("materials", "compare:array", "added"),
        ("materials", "compare:extra", "removed"),
        ("materials", "compare:new", "added"),
        ("materials", "compare:steel", "changed"),
        ("recipes", "compare:make", "changed"),
        ("buildings", "compare:shed", "changed"),
    ],
    "diff entry order and changes",
)
array_entry = entries[0]
check(set(array_entry) == {"kind", "id", "change", "pack_id", "pack_version", "name", "definition"}, "added fields")
check(array_entry["pack_id"] == "compare:pack" and array_entry["pack_version"] == "1.0.0", "added provenance")
check(array_entry["name"] == "content.material.array", "added name")
check(len(array_entry["definition"]["tags"]) == 33, "added bounded tags")
check("omitted" in array_entry["definition"]["tags"][32], "added tag marker")
check(entries[1]["change"] == "removed" and entries[1]["pack_id"] == "compare:pack", "removed provenance")
check(entries[1]["definition"]["id"] == "compare:extra", "removed definition")
check(entries[2]["definition"]["id"] == "compare:new", "added definition")

steel = entries[3]
check(steel["a"]["pack_id"] == "compare:pack" and steel["b"]["pack_id"] == "compare:pack", "changed provenance")
check(steel["a"]["name"] == "content.material.steel" and steel["b"]["name"] == "content.material.steel", "changed name")
check(
    [(item["path"], item["operation"]) for item in steel["field_diffs"]]
    == [("color[2]", "changed"), ("cost_per_litre", "changed"), ("tags[2]", "added")],
    "steel field diffs",
)
check(steel["field_diffs"][0]["before"] == 0.5 and steel["field_diffs"][0]["after"] == 0.6, "color diff")
check(steel["field_diffs"][1]["before"] == 1.0 and steel["field_diffs"][1]["after"] == 1.25, "cost diff")
check(steel["field_diffs"][2]["before"] is None and steel["field_diffs"][2]["after"] == "c", "tags diff")
check(steel["field_diffs_total"] == 3 and steel["field_diffs_truncated"] is False, "steel diff metadata")
check(
    entries[4]["field_diffs"]
    == [{"path": "inputs[0].quantity", "operation": "changed", "before": 2, "after": 3}],
    "recipe nested diff",
)
check(
    entries[5]["field_diffs"]
    == [{"path": "materials[0].quantity", "operation": "changed", "before": 4, "after": 5}],
    "building nested diff",
)

reverse = strict_json("reverse.a.json")
check(reverse["added"] == 1 and reverse["removed"] == 2 and reverse["changed"] == 3, "reverse counts")
check(reverse["total_changes"] == 6 and reverse["field_diffs"] == 5, "reverse totals")
reverse_entries = reverse["entries"]
check(
    [(entry["kind"], entry["id"], entry["change"]) for entry in reverse_entries]
    == [
        ("materials", "compare:array", "removed"),
        ("materials", "compare:extra", "added"),
        ("materials", "compare:new", "removed"),
        ("materials", "compare:steel", "changed"),
        ("recipes", "compare:make", "changed"),
        ("buildings", "compare:shed", "changed"),
    ],
    "reverse entry order",
)
reverse_steel = reverse_entries[3]
check(reverse_steel["field_diffs"][0]["path"] == "color[2]", "reverse color path")
check(reverse_steel["field_diffs"][1]["before"] == 1.25 and reverse_steel["field_diffs"][1]["after"] == 1.0, "reverse cost")
check(reverse_steel["field_diffs"][2]["operation"] == "removed", "reverse tags op")
check(reverse_steel["field_diffs"][2]["before"] == "c" and reverse_steel["field_diffs"][2]["after"] is None, "reverse tags")

diff_text = success_text("diff-txt.a.txt")
diff_lines = success_lines(diff_text, "diff-txt")
check(len(diff_lines) == 16, "diff text line count")
check("CONTENT_COMPARE_ADDED kind=materials id=compare:new" in diff_text, "diff text added")
check("CONTENT_COMPARE_REMOVED kind=materials id=compare:extra" in diff_text, "diff text removed")
check(
    "CONTENT_COMPARE_CHANGED kind=materials id=compare:steel fields=3 total=3 truncated=0"
    in diff_text,
    "diff text changed",
)
check(
    "CONTENT_COMPARE_FIELD kind=materials id=compare:steel path=cost_per_litre op=changed before=1.0 after=1.25"
    in diff_text,
    "diff text field",
)
check("path=inputs[0].quantity op=changed before=2 after=3" in diff_text, "diff text nested recipe")
check("path=materials[0].quantity op=changed before=4 after=5" in diff_text, "diff text nested building")
check(
    "added=2 removed=1 changed=3 total_changes=6 listed=6 omitted=0 truncated=0"
    in diff_text,
    "diff text summary",
)
check("identical=0" in diff_text, "diff text identical flag")
success_text("diff.a.json")
success_text("reverse.a.json")

# --- bounded authored strings and control escaping --------------------------
long = strict_json("long.a.json")
check(long["changed"] == 1 and long["field_diffs"] == 3, "long counts")
long_entry = long["entries"][0]
check(long_entry["id"] == "bound:000_long" and long_entry["change"] == "changed", "long entry")
long_diffs = long_entry["field_diffs"]
check([item["path"] for item in long_diffs] == ["cost_per_litre", "name_key", "tags[0]"], "long paths")
control_name = "content.material.line1\nline2\t\"q\"\\end"
name_diff = long_diffs[1]
check(name_diff["before"] == control_name, "control before roundtrip")
check(name_diff["after"] == "content.material.other", "control after roundtrip")
for value in (long_diffs[2]["before"], long_diffs[2]["after"]):
    check(isinstance(value, str), "long tag string")
    check(len(value) <= 160, "long tag bounded")
    check(value.endswith("..."), "long tag marker")
success_text("long.a.json")
long_text = success_text("long-txt.a.txt")
long_lines = success_lines(long_text, "long-txt")
check(len(long_lines) == 9, "long text line count")
check(
    "CONTENT_COMPARE_FIELD kind=materials id=bound:000_long path=name_key"
    in long_text,
    "long text name field",
)
check("\\n" in long_text, "long text newline escaped")
check("\x1b" not in long_text, "long text no escape control")

# --- per-entry and entry-list bounds ----------------------------------------
fields = strict_json("fields.a.json")
check(fields["changed"] == 1, "fields changed")
check(fields["field_diffs"] == 51, "fields total")
check(fields["field_diffs_listed"] == 32, "fields listed")
check(fields["field_diffs_truncated"] is True, "fields truncated")
fields_entry = fields["entries"][0]
check(len(fields_entry["field_diffs"]) == 32, "fields entry listed")
check(fields_entry["field_diffs_total"] == 51, "fields entry total")
check(fields_entry["field_diffs_truncated"] is True, "fields entry truncated")

many = strict_json("many.a.json")
check(many["added"] == 300 and many["removed"] == 300, "many counts")
check(many["total_changes"] == 600, "many total")
check(many["listed"] == 256 and many["omitted"] == 344, "many listed/omitted")
check(many["truncated"] is True and many["limit"] == 256, "many truncated")
many_entries = many["entries"]
check(len(many_entries) == 256, "many entries length")
check(many_entries[0]["id"] == "many:a000", "many first")
check(many_entries[255]["id"] == "many:a255", "many last")
check(all(entry["change"] == "added" for entry in many_entries), "many entries added")
check((tmp / "many.a.json").stat().st_size < 512 * 1024, "many JSON bounded size")
success_text("many.a.json")
success_text("fields.a.json")

# --- strict error codes and exit 2 ------------------------------------------
for label in ("usage-missing", "usage-unknown", "usage-too-many"):
    check(status_of(label) == 2, f"{label} exit 2")
    check((tmp / f"{label}.out").read_bytes() == b"", f"{label} stdout empty")
    stderr = (tmp / f"{label}.err").read_text()
    check("CONTENT_CLI status=error code=usage" in stderr, f"{label} usage marker")

error_doc("missing-a", "content.directory_missing")
check("source a:" in (tmp / "missing-a.out").read_text(), "missing-a side prefix")
error_doc("not-a-dir", "content.not_a_directory")
check("source b:" in (tmp / "not-a-dir.out").read_text(), "not-a-dir side prefix")
error_doc("bad-manifest", "content.invalid_manifest")
error_doc("bad-doc", "docs.invalid_json")
error_doc("bad-ref", "docs.unknown_material")
for label, code in (
    ("missing-a", "content.directory_missing"),
    ("bad-manifest", "content.invalid_manifest"),
):
    stderr = (tmp / f"{label}.err").read_text()
    check(f"CONTENT_COMPARE status=error code={code}" in stderr, f"{label} stderr marker")

print(
    "CONTENT_CLI_COMPARE status=ok"
    f" checks={checks}"
    " identical=1 pack=1 base=1 added=2 removed=1 changed=3 fields=5"
    " nested=1 bounded=1 errors=8 deterministic=1 readonly=1"
    f" checksum={MODS_CHECKSUM}"
)
PY

echo "CONTENT_CLI_COMPARE_SMOKE OK"
