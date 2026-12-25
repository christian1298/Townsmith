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
import math
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

MARKER = "VISUAL"
MANIFEST_SCHEMA = 1
MANIFEST_SUITE = "ui_visual"
DEFAULT_THRESHOLD = 0.5
MAX_THRESHOLD = 100.0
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


def validate_threshold(value: object, name: str = "threshold") -> float:
    """Return a finite threshold percentage in 0..100 or fail closed."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise VisualError(f"invalid_threshold name={name} reason=not_a_number")
    threshold = float(value)
    if not math.isfinite(threshold):
        raise VisualError(f"invalid_threshold name={name} reason=non_finite")
    if threshold < 0.0 or threshold > MAX_THRESHOLD:
        raise VisualError(
            f"invalid_threshold name={name} value={threshold:g} "
            f"range=0..{MAX_THRESHOLD:g}"
        )
    return threshold


def strict_json_loads(raw: str) -> object:
    """Parse JSON while rejecting NaN/Infinity literals and overflow floats."""

    def reject_constant(token: str) -> object:
        raise ValueError(f"non_finite_constant={token}")

    def finite_float(token: str) -> float:
        value = float(token)
        if not math.isfinite(value):
            raise ValueError(f"non_finite_number={token[:32]}")
        return value

    return json.loads(raw, parse_constant=reject_constant, parse_float=finite_float)


def load_manifest(path: Path) -> dict:
    try:
        manifest = strict_json_loads(path.read_text(encoding="utf-8"))
    except OSError as error:
        raise VisualError(f"unreadable_manifest path={path.name} reason={error.strerror}")
    except json.JSONDecodeError as error:
        raise VisualError(f"invalid_manifest path={path.name} reason={error.msg}")
    except ValueError as error:
        raise VisualError(f"invalid_manifest path={path.name} reason={error}")
    if not isinstance(manifest, dict) or manifest.get("suite") != MANIFEST_SUITE:
        raise VisualError(f"not_a_ui_manifest path={path.name}")
    if not isinstance(manifest.get("images"), list):
        raise VisualError(f"manifest_images path={path.name}")
    if "threshold_percent" in manifest:
        validate_threshold(manifest["threshold_percent"], "threshold_percent")
    return manifest


def build_manifest(directory: Path, threshold: float, godot: str) -> dict:
    threshold = validate_threshold(threshold, "threshold")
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
    if "threshold_percent" in manifest:
        validate_threshold(manifest["threshold_percent"], "threshold_percent")
    try:
        encoded = json.dumps(manifest, indent=2, sort_keys=True, allow_nan=False)
    except (TypeError, ValueError) as error:
        raise VisualError(f"invalid_manifest_json reason={error}")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(encoded + "\n", encoding="utf-8")


def compare(
    manifest: dict,
    baseline_dir: Path,
    current_dir: Path,
    threshold: float,
) -> dict:
    threshold = validate_threshold(threshold, "threshold")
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
        try:
            encoded = json.dumps(
                payload, sort_keys=True, separators=(",", ":"), allow_nan=False
            )
        except (TypeError, ValueError) as error:
            return error_exit(
                "visual_emit", f"invalid_json reason={error}", as_json
            )
        print(encoded)
    else:
        print(summary_text(payload))
    return exit_code


def error_exit(code: str, detail: str, as_json: bool) -> int:
    if as_json:
        print(
            json.dumps(
                {"code": code, "error": detail, "status": "error"},
                sort_keys=True,
                allow_nan=False,
            ),
            file=sys.stderr,
        )
    else:
        print(f"{MARKER} status=error code={code} {detail}".rstrip(), file=sys.stderr)
    return 1 if code not in ("usage",) else 2


def run_compare(args: argparse.Namespace) -> int:
    if args.threshold is not None:
        try:
            threshold = validate_threshold(args.threshold, "threshold")
        except VisualError as error:
            return error_exit("usage", str(error), args.json)
    else:
        threshold = None
    try:
        manifest = load_manifest(Path(args.manifest))
        if threshold is None:
            threshold = validate_threshold(
                manifest.get("threshold_percent", DEFAULT_THRESHOLD),
                "threshold_percent",
            )
        report = compare(
            manifest, Path(args.baseline_dir), Path(args.current_dir), threshold
        )
    except (VisualError, ValueError) as error:
        return error_exit("visual_compare", str(error), args.json)
    return emit(report, args.json, 0 if report["status"] == "ok" else 1)


def run_manifest(args: argparse.Namespace) -> int:
    try:
        threshold = validate_threshold(args.threshold, "threshold")
    except VisualError as error:
        return error_exit("usage", str(error), args.json)
    try:
        manifest = build_manifest(Path(args.dir), threshold, args.godot)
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
        print(
            json.dumps(
                payload, sort_keys=True, separators=(",", ":"), allow_nan=False
            )
        )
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

        # Non-finite or out-of-range thresholds must fail closed in compare().
        for label, value in (
            ("compare_nan", float("nan")),
            ("compare_inf", float("inf")),
            ("compare_neg_inf", float("-inf")),
            ("compare_negative", -1.0),
            ("compare_too_large", MAX_THRESHOLD + 1.0),
        ):
            cases += 1
            try:
                compare(manifest, baseline_dir, current_dir, value)
            except VisualError:
                pass
            else:
                raise SystemExit(
                    f"self-test case {label!r} failed: non-finite threshold accepted"
                )

        # Manifest building and writing refuse invalid or non-finite values.
        cases += 1
        try:
            build_manifest(baseline_dir, float("nan"), "test")
        except VisualError:
            pass
        else:
            raise SystemExit("self-test build_manifest accepted a NaN threshold")

        cases += 1
        try:
            write_manifest(
                directory / "bad_threshold.json",
                {
                    **manifest,
                    "threshold_percent": float("nan"),
                    "images": [{"name": "view", "sha256": "x"}],
                },
            )
        except VisualError:
            pass
        else:
            raise SystemExit("self-test write_manifest accepted a NaN threshold")

        cases += 1
        try:
            write_manifest(
                directory / "bad_value.json",
                {
                    **manifest,
                    "threshold_percent": DEFAULT_THRESHOLD,
                    "images": [{"name": "view", "sha256": "x", "mean_luma": float("inf")}],
                },
            )
        except VisualError:
            pass
        else:
            raise SystemExit("self-test write_manifest emitted a non-finite value")

        # Strict JSON CLI probes: errors stay non-ok with parseable JSON and
        # changed images still fail under a valid threshold.
        changed_dir = directory / "changed"
        changed_dir.mkdir()
        write_png(changed_dir / "view.png", width, height, bytes(loud))
        unchanged_dir = directory / "unchanged"
        unchanged_dir.mkdir()
        (unchanged_dir / "view.png").write_bytes(base_png.read_bytes())
        strict_manifest_path = directory / "strict_manifest.json"
        write_manifest(
            strict_manifest_path,
            build_manifest(baseline_dir, DEFAULT_THRESHOLD, "test"),
        )
        strict_manifest_text = strict_manifest_path.read_text(encoding="utf-8")

        def run_cli(*cli_args: str) -> subprocess.CompletedProcess[str]:
            return subprocess.run(
                [sys.executable, str(Path(__file__).resolve()), *cli_args],
                capture_output=True,
                text=True,
                check=False,
            )

        def check_error_json(
            label: str, process: subprocess.CompletedProcess[str], code: str
        ) -> None:
            nonlocal cases
            cases += 1
            if process.returncode == 0:
                raise SystemExit(f"self-test case {label!r} failed: exit 0")
            if process.stdout.strip():
                raise SystemExit(
                    f"self-test case {label!r} failed: unexpected stdout {process.stdout!r}"
                )
            try:
                document = strict_json_loads(process.stderr)
            except (ValueError, json.JSONDecodeError) as error:
                raise SystemExit(
                    f"self-test case {label!r} failed: invalid strict JSON {error}"
                )
            if (
                not isinstance(document, dict)
                or document.get("status") != "error"
                or document.get("code") != code
            ):
                raise SystemExit(
                    f"self-test case {label!r} failed: unexpected JSON {document!r}"
                )

        for label, token in (
            ("cli_nan", "nan"),
            ("cli_inf", "inf"),
            ("cli_neg_inf", "-inf"),
            ("cli_negative", "-1.0"),
        ):
            process = run_cli(
                "compare",
                "--manifest",
                str(strict_manifest_path),
                "--baseline-dir",
                str(baseline_dir),
                "--current-dir",
                str(changed_dir),
                "--threshold",
                token,
                "--json",
            )
            check_error_json(label, process, "usage")
            if process.returncode != 2:
                raise SystemExit(
                    f"self-test case {label!r} failed: expected exit 2, "
                    f"got {process.returncode}"
                )

        for label, token in (
            ("manifest_nan", "NaN"),
            ("manifest_inf", "Infinity"),
            ("manifest_neg_inf", "-Infinity"),
            ("manifest_negative", "-1.0"),
            ("manifest_overflow", "1e999"),
        ):
            cases += 1
            needle = f'"threshold_percent": {DEFAULT_THRESHOLD}'
            if needle not in strict_manifest_text:
                raise SystemExit("self-test manifest threshold fixture missing")
            bad_manifest_path = directory / f"{label}.json"
            bad_manifest_path.write_text(
                strict_manifest_text.replace(
                    needle, f'"threshold_percent": {token}', 1
                ),
                encoding="utf-8",
            )
            process = run_cli(
                "compare",
                "--manifest",
                str(bad_manifest_path),
                "--baseline-dir",
                str(baseline_dir),
                "--current-dir",
                str(changed_dir),
                "--json",
            )
            check_error_json(label, process, "visual_compare")

        for label, token in (
            ("manifest_cli_nan", "nan"),
            ("manifest_cli_inf", "inf"),
            ("manifest_cli_neg_inf", "-inf"),
            ("manifest_cli_negative", "-1.0"),
        ):
            out_path = directory / f"{label}_out.json"
            process = run_cli(
                "manifest",
                "--dir",
                str(baseline_dir),
                "--out",
                str(out_path),
                "--threshold",
                token,
                "--json",
            )
            check_error_json(label, process, "usage")
            if process.returncode != 2 or out_path.exists():
                raise SystemExit(
                    f"self-test case {label!r} failed: rc={process.returncode} "
                    f"wrote={out_path.exists()}"
                )

        cases += 1
        valid_compare = run_cli(
            "compare",
            "--manifest",
            str(strict_manifest_path),
            "--baseline-dir",
            str(baseline_dir),
            "--current-dir",
            str(changed_dir),
            "--threshold",
            "0.5",
            "--json",
        )
        if valid_compare.returncode != 1:
            raise SystemExit(
                "self-test valid changed compare failed: expected exit 1, "
                f"got {valid_compare.returncode}"
            )
        report = strict_json_loads(valid_compare.stdout)
        if (
            not isinstance(report, dict)
            or report.get("status") != "error"
            or report.get("changed") != 1
            or report.get("names") != ["view"]
        ):
            raise SystemExit(
                f"self-test valid changed compare failed: {report!r}"
            )

        cases += 1
        ok_compare = run_cli(
            "compare",
            "--manifest",
            str(strict_manifest_path),
            "--baseline-dir",
            str(baseline_dir),
            "--current-dir",
            str(unchanged_dir),
            "--threshold",
            "0.5",
            "--json",
        )
        if ok_compare.returncode != 0:
            raise SystemExit(
                "self-test identical compare failed: expected exit 0, "
                f"got {ok_compare.returncode}"
            )
        report = strict_json_loads(ok_compare.stdout)
        if not isinstance(report, dict) or report.get("status") != "ok":
            raise SystemExit(f"self-test identical compare failed: {report!r}")
    payload = {"cases": cases, "status": "ok"}
    if args.json:
        print(
            json.dumps(
                payload, sort_keys=True, separators=(",", ":"), allow_nan=False
            )
        )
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

    # argparse treats values like -inf as options; fold spaced threshold
    # values into --threshold=<value> so validation can report strict JSON.
    normalized: list[str] = []
    index = 0
    while index < len(argv):
        token = argv[index]
        if (
            token == "--threshold"
            and index + 1 < len(argv)
            and argv[index + 1].startswith("-")
            and not argv[index + 1].startswith("--")
        ):
            normalized.append(f"--threshold={argv[index + 1]}")
            index += 2
            continue
        normalized.append(token)
        index += 1
    args = parser.parse_args(normalized)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
