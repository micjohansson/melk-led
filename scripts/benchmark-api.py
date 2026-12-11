#!/usr/bin/env python3
"""Measure sequential colour-command HTTP/write round trips, not visible LED latency."""

from __future__ import annotations

import argparse
import colorsys
import json
import math
from pathlib import Path
import statistics
import time
import urllib.error
import urllib.request


def measure(post, target, hz, seconds, *, clock=time.perf_counter, sleep=time.sleep):
    interval = 1 / hz
    start = clock()
    deadline = start + seconds
    samples = []
    error = None
    while clock() < deadline:
        sent = clock()
        hue = ((sent - start) / 30) % 1
        rgb = [round(v * 255) for v in colorsys.hsv_to_rgb(hue, 0.65, 1)]
        try:
            post("/lights/color", dict(target=target, r=rgb[0], g=rgb[1], b=rgb[2]))
        except (OSError, ValueError) as exc:
            error = str(exc)
            break
        elapsed = clock() - sent
        samples.append(elapsed)
        # Never queue a backlog or burst to catch up after a slow command.
        pause = min(interval - elapsed, deadline - clock())
        if pause > 0:
            sleep(pause)
    elapsed = clock() - start
    ordered = sorted(samples)
    return {
        "requested_hz": hz, "duration_seconds": round(elapsed, 3),
        "successful_commands": len(samples), "error": error,
        "achieved_hz": round(len(samples) / elapsed, 2) if elapsed else 0,
        "median_ms": round(statistics.median(samples) * 1000, 2) if samples else None,
        "p95_ms": round(ordered[math.ceil(len(samples) * .95) - 1] * 1000, 2) if samples else None,
        "over_interval": sum(sample > interval for sample in samples),
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", required=True, help="Explicit device alias or group")
    parser.add_argument("--base-url", default="http://127.0.0.1:8765")
    parser.add_argument("--rates", type=float, nargs="+", default=[1, 2, 5])
    parser.add_argument("--seconds", type=float, default=5, help="Duration per rate, 1–60")
    parser.add_argument("--brightness", type=int, default=20)
    parser.add_argument("--run", action="store_true", help="Actually change the lights; otherwise print the plan")
    parser.add_argument("--off-after", action="store_true", help="Turn target off when finished, including on error")
    parser.add_argument("--output", type=Path, help="Save JSON results locally")
    args = parser.parse_args(argv)
    if (any(not math.isfinite(hz) or not 0 < hz <= 10 for hz in args.rates)
            or not math.isfinite(args.seconds) or not 1 <= args.seconds <= 60
            or not 0 <= args.brightness <= 100):
        parser.error("rates must be >0 and <=10 Hz, seconds 1–60, brightness 0–100")
    print(f"Target {args.target}: {args.rates} Hz, {args.seconds}s each, brightness {args.brightness}%.")
    print("Measures HTTP/Bluetooth write completion, not visible response or frame delivery.")
    print("Powers target on and changes colours. Previous state cannot be read/restored.")
    if not args.run:
        print("Plan only. Add --run to execute; --off-after turns the target off afterward.")
        return 0

    def post(path, body):
        request = urllib.request.Request(args.base_url.rstrip("/") + path,
            data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=70) as response:
                result = json.load(response)
        except urllib.error.HTTPError as exc:
            raise ValueError(f"HTTP {exc.code}: {exc.read().decode()}") from exc
        if result.get("status") != "ok":
            raise ValueError(f"Unexpected API response: {result}")

    report = {"target": args.target, "measurement": "http_write_round_trip", "results": []}
    try:
        warmup = time.perf_counter()
        post("/lights/on", {"target": args.target})
        post("/lights/brightness", {"target": args.target, "percent": args.brightness})
        report["connection_setup_ms"] = round((time.perf_counter() - warmup) * 1000, 2)
        for hz in args.rates:
            result = measure(post, args.target, hz, args.seconds)
            report["results"].append(result)
            print(json.dumps(result), flush=True)
            if result["error"]:
                break
    except (OSError, ValueError) as exc:
        report["error"] = str(exc)
    except KeyboardInterrupt:
        report["error"] = "Interrupted"
    finally:
        if args.off_after:
            try:
                post("/lights/off", {"target": args.target})
            except (OSError, ValueError) as exc:
                report["cleanup_error"] = str(exc)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))
    return int(bool(report.get("error") or report.get("cleanup_error")
                    or any(r["error"] for r in report["results"])))


if __name__ == "__main__":
    raise SystemExit(main())
