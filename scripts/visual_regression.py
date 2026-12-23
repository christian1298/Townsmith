#!/usr/bin/env python3
"""Image math for the UI screenshot regression harness.

`scripts/visual_regression.sh` renders the UI states and owns the baseline
directory; this helper owns the deterministic parts:

- ``manifest`` reads the baseline PNGs and writes the committed JSON manifest
  (sha256, byte size, dimensions, mean luma per image). PNGs stay out of git.
- ``compare`` renders are compared against that manifest. A byte-identical
  image passes on the hash alone; otherwise the PNG is decoded and the
  per-image mean absolute difference (MAD, RGB, 0..255 normalized to percent)
  is compared with the threshold.
- ``self-test`` builds synthetic images and proves identical passes while a
  tiny perturbation fails at the threshold, without Godot or a display.

The PNG reader is a small stdlib-only decoder for 8-bit RGB/RGBA non-interlaced
images (Godot's output). No NumPy or Pillow is required.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import struct
import sys
import tempfile
import zlib
from pathlib import Path

MARKER = "VISUAL"
MANIFEST_SCHEMA = 1
MANIFEST_SUITE = "ui_visual"
DEFAULT_THRESHOLD = 0.5
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


class VisualError(Exception):
    """A usage, manifest, or image failure with a bounded reason."""


# --- PNG -------------------------------------------------------------------


def read_png(path: Path) -> tuple[int, int, int, bytes]:
    """Return (width, height, channels, raw 8-bit rows) for one PNG."""
    try:
        data = path.read_bytes()
    except OSError as error:
        raise VisualError(f"unreadable path={path.name} reason={error.strerror}")
    if not data.startswith(PNG_SIGNATURE):
        raise VisualError(f"not_png path={path.name}")
    pos = len(PNG_SIGNATURE)
    idat = bytearray()
    header: tuple[int, int, int, int, int, int, int] | None = None
    while pos + 8 <= len(data):
        length = struct.unpack(">I", data[pos : pos + 4])[0]
        kind = data[pos + 4 : pos + 8]
        chunk = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if kind == b"IHDR":
            if length != 13:
                raise VisualError(f"bad_ihdr path={path.name}")
            header = struct.unpack(">IIBBBBB", chunk)
        elif kind == b"IDAT":
            idat += chunk
        elif kind == b"IEND":
            break
    if header is None:
        raise VisualError(f"no_ihdr path={path.name}")
    width, height, depth, color, compression, filter_method, interlace = header
    if depth != 8 or interlace != 0 or compression != 0 or filter_method != 0:
        raise VisualError(f"unsupported_png path={path.name}")
    if color not in (2, 6):
        raise VisualError(f"unsupported_color path={path.name} color={color}")
    channels = 3 if color == 2 else 4
    try:
        raw = zlib.decompress(bytes(idat))
    except zlib.error:
        raise VisualError(f"bad_idat path={path.name}")
    stride = width * channels
    if len(raw) != height * (stride + 1):
        raise VisualError(f"bad_size path={path.name}")
    rows = bytearray(height * stride)
    src = 0
    dst = 0
    for _y in range(height):
        kind = raw[src]
        src += 1
        line = bytearray(raw[src : src + stride])
        src += stride
        if kind == 1:  # Sub
            for i in range(channels, stride):
                line[i] = (line[i] + line[i - channels]) & 0xFF
        elif kind == 2:  # Up
            prev = rows[dst - stride : dst] if dst else b""
            if prev:
                line = bytearray((a + b) & 0xFF for a, b in zip(line, prev))
        elif kind == 3:  # Average
            prev = rows[dst - stride : dst] if dst else bytes(stride)
            for i in range(stride):
                left = line[i - channels] if i >= channels else 0
                line[i] = (line[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif kind == 4:  # Paeth
            prev = rows[dst - stride : dst] if dst else bytes(stride)
            for i in range(stride):
                a = line[i - channels] if i >= channels else 0
                b = prev[i]
                c = prev[i - channels] if i >= channels else 0
                p = a + b - c
                pa = abs(p - a)
                pb = abs(p - b)
                pc = abs(p - c)
                if pa <= pb and pa <= pc:
                    predictor = a
                elif pb <= pc:
                    predictor = b
                else:
                    predictor = c
                line[i] = (line[i] + predictor) & 0xFF
        elif kind != 0:
            raise VisualError(f"bad_filter path={path.name} filter={kind}")
        rows[dst : dst + stride] = line
        dst += stride
    return width, height, channels, bytes(rows)


def write_png(path: Path, width: int, height: int, rgba: bytes) -> None:
    """Write an 8-bit RGBA, filter-0 PNG (self-test fixtures only)."""

    def chunk(kind: bytes, payload: bytes) -> bytes:
        return (
            struct.pack(">I", len(payload))
            + kind
            + payload
            + struct.pack(">I", zlib.crc32(kind + payload) & 0xFFFFFFFF)
        )

    stride = width * 4
    rows = b"".join(b"\x00" + rgba[y * stride : (y + 1) * stride] for y in range(height))
    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    path.write_bytes(
        PNG_SIGNATURE
        + chunk(b"IHDR", header)
        + chunk(b"IDAT", zlib.compress(rows, 9))
        + chunk(b"IEND", b"")
    )


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def mean_luma(width: int, height: int, channels: int, data: bytes) -> float:
    count = width * height
    if count == 0:
        return 0.0
    total = 0
    for offset in range(3):
        total += sum(data[offset::channels])
    return round(total / (3.0 * count), 3)


def mean_absolute_difference(
    base: tuple[int, int, int, bytes], candidate: tuple[int, int, int, bytes]
) -> float:
    """Mean |a-b| over RGB channels, as a percentage of the 0..255 range."""
    base_w, base_h, base_c, base_data = base
    cand_w, cand_h, cand_c, cand_data = candidate
    if (base_w, base_h) != (cand_w, cand_h):
        raise VisualError("size_mismatch")
    pixels = base_w * base_h
    if pixels == 0:
        return 0.0
    total = 0
    for offset in range(3):
        total += sum(
            abs(a - b)
            for a, b in zip(base_data[offset::base_c], cand_data[offset::cand_c])
        )
    return round(100.0 * total / (3.0 * pixels * 255.0), 6)


# --- Manifest and comparison ----------------------------------------------


def load_manifest(path: Path) -> dict:
    try:
        manifest = json.loads(path.read_text(encoding="utf-8"))
    except OSError as error:
        raise VisualError(f"unreadable_manifest path={path.name} reason={error.strerror}")
    except json.JSONDecodeError as error:
        raise VisualError(f"invalid_manifest path={path.name} reason={error.msg}")
    if not isinstance(manifest, dict) or manifest.get("suite") != MANIFEST_SUITE:
        raise VisualError(f"not_a_ui_manifest path={path.name}")
    if not isinstance(manifest.get("images"), list):
        raise VisualError(f"manifest_images path={path.name}")
    return manifest


def build_manifest(directory: Path, threshold: float, godot: str) -> dict:
    pngs = sorted(directory.glob("*.png"))
    if not pngs:
        raise VisualError(f"no_pngs dir={directory}")
    images = []
    for path in pngs:
        width, height, channels, data = read_png(path)
        images.append(
            {
                "name": path.stem,
                "sha256": sha256_file(path),
                "bytes": path.stat().st_size,
                "width": width,
                "height": height,
                "mean_luma": mean_luma(width, height, channels, data),
            }
        )
    first = images[0]
    return {
        "schema": MANIFEST_SCHEMA,
        "suite": MANIFEST_SUITE,
        "viewport": {"width": first["width"], "height": first["height"]},
        "threshold_percent": threshold,
        "godot": godot,
        "images": images,
    }


def write_manifest(path: Path, manifest: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )


def compare(
    manifest: dict,
    baseline_dir: Path,
    current_dir: Path,
    threshold: float,
) -> dict:
    entries = {
        str(entry.get("name", "")): entry
        for entry in manifest.get("images", [])
        if isinstance(entry, dict)
    }
    if not entries:
        raise VisualError("manifest_empty")
    results = []
    for name in sorted(entries):
        entry = entries[name]
        current = current_dir / f"{name}.png"
        baseline = baseline_dir / f"{name}.png"
        result = {"name": name, "status": "ok", "mad": 0.0, "reason": ""}
        if not current.is_file():
            result.update(status="changed", reason="missing")
            results.append(result)
            continue
        current_hash = sha256_file(current)
        if current_hash == entry.get("sha256"):
            results.append(result)
            continue
        if not baseline.is_file():
            result.update(status="changed", reason="manifest_hash")
            results.append(result)
            continue
        try:
            mad = mean_absolute_difference(read_png(baseline), read_png(current))
        except VisualError as error:
            result.update(status="changed", reason=str(error))
            results.append(result)
            continue
        result["mad"] = mad
        if mad > threshold:
            result.update(status="changed", reason="mad")
        results.append(result)
    known = set(entries)
    for path in sorted(current_dir.glob("*.png")):
        if path.stem not in known:
            results.append(
                {"name": path.stem, "status": "changed", "mad": 0.0, "reason": "unexpected"}
            )
    changed = sorted(item["name"] for item in results if item["status"] != "ok")
    return {
        "status": "error" if changed else "ok",
        "images": len(entries),
        "changed": len(changed),
        "names": changed,
        "max_mad": round(max((item["mad"] for item in results), default=0.0), 3),
        "threshold": threshold,
        "results": results,
    }


def summary_text(report: dict) -> str:
    parts = [
        MARKER,
        f"status={report['status']}",
        f"images={report['images']}",
        f"changed={report['changed']}",
    ]
    if report["changed"]:
        parts.append(f"names={','.join(report['names'])}")
    parts.append(f"max_mad={report['max_mad']:.3f}")
    parts.append(f"threshold={report['threshold']}")
    return " ".join(parts)


# --- CLI -------------------------------------------------------------------


def emit(payload: dict, as_json: bool, exit_code: int) -> int:
    if as_json:
        print(json.dumps(payload, sort_keys=True, separators=(",", ":")))
    else:
        print(summary_text(payload))
    return exit_code


def error_exit(code: str, detail: str, as_json: bool) -> int:
    if as_json:
        print(
            json.dumps({"code": code, "error": detail, "status": "error"}, sort_keys=True),
            file=sys.stderr,
        )
    else:
        print(f"{MARKER} status=error code={code} {detail}".rstrip(), file=sys.stderr)
    return 1 if code not in ("usage",) else 2


def run_compare(args: argparse.Namespace) -> int:
    try:
        manifest = load_manifest(Path(args.manifest))
        threshold = (
            float(args.threshold)
            if args.threshold is not None
            else float(manifest.get("threshold_percent", DEFAULT_THRESHOLD))
        )
        report = compare(
            manifest, Path(args.baseline_dir), Path(args.current_dir), threshold
        )
    except (VisualError, ValueError) as error:
        return error_exit("visual_compare", str(error), args.json)
    return emit(report, args.json, 0 if report["status"] == "ok" else 1)


def run_manifest(args: argparse.Namespace) -> int:
    try:
        manifest = build_manifest(Path(args.dir), float(args.threshold), args.godot)
        write_manifest(Path(args.out), manifest)
    except (VisualError, ValueError) as error:
        return error_exit("visual_manifest", str(error), args.json)
    payload = {
        "status": "ok",
        "images": len(manifest["images"]),
        "path": args.out,
        "threshold": manifest["threshold_percent"],
        "changed": 0,
    }
    if args.json:
        print(json.dumps(payload, sort_keys=True, separators=(",", ":")))
    else:
        print(
            "VISUAL_MANIFEST status=ok images=%d threshold=%s path=%s"
            % (payload["images"], payload["threshold"], args.out)
        )
    return 0


def build_fixture(width: int, height: int) -> bytes:
    data = bytearray()
    for y in range(height):
        for x in range(width):
            data += bytes(
                (
                    (x * 255) // max(1, width - 1),
                    (y * 255) // max(1, height - 1),
                    (x * 7 + y * 11) & 0xFF,
                    255,
                )
            )
    return bytes(data)


def run_self_test(args: argparse.Namespace) -> int:
    cases = 0
    with tempfile.TemporaryDirectory() as raw_dir:
        directory = Path(raw_dir)
        width, height = 64, 48
        base = build_fixture(width, height)
        base_png = directory / "base.png"
        write_png(base_png, width, height, base)
        baseline_dir = directory / "baseline"
        current_dir = directory / "current"
        baseline_dir.mkdir()
        current_dir.mkdir()
        (baseline_dir / "view.png").write_bytes(base_png.read_bytes())
        manifest = {
            "suite": MANIFEST_SUITE,
            "images": [
                {
                    "name": "view",
                    "sha256": sha256_file(baseline_dir / "view.png"),
                }
            ],
        }

        def check(label: str, expected_ok: bool) -> None:
            nonlocal cases
            cases += 1
            report = compare(manifest, baseline_dir, current_dir, DEFAULT_THRESHOLD)
            actual_ok = report["status"] == "ok"
            if actual_ok != expected_ok:
                raise SystemExit(
                    f"self-test case {label!r} failed: expected ok={expected_ok}, "
                    f"got {report['status']} names={report['names']}"
                )

        # Identical bytes pass on the hash alone.
        (current_dir / "view.png").write_bytes(base_png.read_bytes())
        check("identical", True)

        # A one-level change on one pixel is below the threshold.
        tiny = bytearray(base)
        tiny[0] = (tiny[0] + 1) & 0xFF
        write_png(current_dir / "view.png", width, height, bytes(tiny))
        check("tiny_perturbation", True)

        # One percent of the pixels fully inverted is above a 0.5% threshold.
        loud = bytearray(base)
        changed = max(1, (width * height) // 100)
        for index in range(changed):
            offset = index * 4
            loud[offset : offset + 3] = bytes((255 - loud[offset], 255 - loud[offset + 1], 255 - loud[offset + 2]))
        write_png(current_dir / "view.png", width, height, bytes(loud))
        check("threshold_exceeded", False)

        # A size change can never be compared as a pass.
        write_png(current_dir / "view.png", width // 2, height, build_fixture(width // 2, height))
        check("size_mismatch", False)

        # A missing render is a regression, not a skip.
        (current_dir / "view.png").unlink()
        check("missing", False)

        # An extra render that the manifest does not know is a regression too.
        (current_dir / "view.png").write_bytes(base_png.read_bytes())
        (current_dir / "extra.png").write_bytes(base_png.read_bytes())
        check("unexpected", False)

        # The manifest round-trips through its committed JSON form.
        cases += 1
        manifest_path = directory / "manifest.json"
        write_manifest(manifest_path, build_manifest(baseline_dir, DEFAULT_THRESHOLD, "test"))
        loaded = load_manifest(manifest_path)
        if loaded["images"][0]["name"] != "view":
            raise SystemExit("self-test manifest round-trip failed")
    payload = {"cases": cases, "status": "ok"}
    if args.json:
        print(json.dumps(payload, sort_keys=True, separators=(",", ":")))
    else:
        print(f"VISUAL_SELFTEST cases={cases} status=ok")
    return 0


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description="Image math for the UI screenshot regression harness."
    )
    sub = parser.add_subparsers(dest="command", required=True)

    compare_parser = sub.add_parser("compare", help="compare renders with the manifest")
    compare_parser.add_argument("--manifest", required=True)
    compare_parser.add_argument("--baseline-dir", required=True)
    compare_parser.add_argument("--current-dir", required=True)
    compare_parser.add_argument("--threshold", type=float, default=None)
    compare_parser.add_argument("--json", action="store_true")
    compare_parser.set_defaults(func=run_compare)

    manifest_parser = sub.add_parser("manifest", help="write the PNG fingerprint manifest")
    manifest_parser.add_argument("--dir", required=True)
    manifest_parser.add_argument("--out", required=True)
    manifest_parser.add_argument("--threshold", type=float, default=DEFAULT_THRESHOLD)
    manifest_parser.add_argument("--godot", default="unknown")
    manifest_parser.add_argument("--json", action="store_true")
    manifest_parser.set_defaults(func=run_manifest)

    self_parser = sub.add_parser("self-test", help="deterministic image-math cases")
    self_parser.add_argument("--json", action="store_true")
    self_parser.set_defaults(func=run_self_test)

    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
