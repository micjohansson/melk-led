#!/usr/bin/env python3
"""Interactive API hardware checks with human observations saved after each result."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import urllib.error
import urllib.parse
import urllib.request
import uuid


class API:
    def __init__(self, base_url):
        self.base_url = base_url.rstrip("/")

    def request(self, path, body=None):
        request = urllib.request.Request(self.base_url + path,
            data=json.dumps(body).encode() if body is not None else None,
            headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=70) as response:
                return json.load(response)
        except urllib.error.HTTPError as exc:
            raise ValueError(f"HTTP {exc.code}: {exc.read().decode()}") from exc


def action(op, **params):
    return {"op": op, **params}


def translate(step):
    """Map the scene's documented primitive to the corresponding REST control."""
    op = step.get("op")
    fields = {
        "on": ("on", ()), "off": ("off", ()),
        "color": ("color", ("r", "g", "b")),
        "brightness": ("brightness", ("percent",)),
        "white": ("white", ("warm_percent",)),
        "effect": ("effect", ("effect_id",)),
        "effect_speed": ("effect-speed", ("percent",)),
        "scene": ("scene", ("name",)),
    }
    if op not in fields:
        raise ValueError(f"Unsupported scene operation: {op!r}")
    endpoint, names = fields[op]
    try:
        body = {("effect" if name == "effect_id" else name): step[name] for name in names}
    except KeyError as exc:
        raise ValueError(f"Missing scene argument: {exc}") from exc
    return f"/lights/{endpoint}", body


def describe(step, white_modes=None):
    op = step.get("op")
    if op == "on":
        return "Light is powered on (this alone may keep its previous colour/mode)."
    if op == "off":
        return "Light turns completely off."
    if op == "color":
        return f"Static RGB colour ({step.get('r')}, {step.get('g')}, {step.get('b')})."
    if op == "brightness":
        return f"Brightness changes to {step.get('percent')}% of the current mode."
    if op == "white":
        warm = step.get("warm_percent")
        if white_modes:
            modes = set(white_modes.values())
            if modes == {"rgb"}:
                return f"Simulated RGB white tint: {warm}% warm (0 cool blue tint, 50 RGB white, 100 warm amber tint). No dedicated white channels."
            if len(modes) > 1:
                return f"White {warm}% warm: per-controller modes {white_modes}; RGB is simulated, temperature requires supported hardware."
        return f"White-temperature mode: {warm}% warm (0 cool, 50 neutral, 100 warm). Model support is unverified."
    if op == "effect":
        return f"Controller runs effect ID {step.get('effect_id')}; exact animation is model-dependent."
    if op == "effect_speed":
        return f"Current effect runs at speed {step.get('percent')}%; compare its animation, not brightness."
    return str(step)


# A known reference removes previous effects/latched-white state before each case.
# Every request is recorded separately from the command being evaluated.
BASELINE = [action("off"), action("on"), action("color", r=255, g=255, b=255), action("brightness", percent=30)]


def controls(white_modes=None):
    cases = [
        ("power-off", "Power off", [action("off")], "Light turns completely off."),
        ("power-on", "Power on", [action("off"), action("on")], "Light ends powered on."),
        ("red", "Red", [action("color", r=255, g=0, b=0)], "Static red light."),
        ("green", "Green", [action("color", r=0, g=255, b=0)], "Static green light."),
        ("blue", "Blue", [action("color", r=0, g=0, b=255)], "Static blue light."),
        ("dim", "Brightness 10%", [action("brightness", percent=10)], "White RGB light dims relative to the 30% reference."),
        ("bright", "Brightness 70%", [action("brightness", percent=70)], "White RGB light brightens relative to the 30% reference."),
        ("white-cool", "Cool white", [action("white", warm_percent=0)], "Cool white, distinct from warm white if supported."),
        ("white-neutral", "Neutral white", [action("white", warm_percent=50)], "Neutral white, distinct from the cool/warm endpoints if supported."),
        ("white-warm", "Warm white", [action("white", warm_percent=100)], "Warm white, distinct from cool white if supported."),
        ("effect-slow", "Rainbow slow", [action("effect", effect_id=16), action("effect_speed", percent=20)], "Rainbow animation at a relatively slow speed; watch for several seconds."),
        ("effect-fast", "Rainbow fast", [action("effect", effect_id=16), action("effect_speed", percent=80)], "Rainbow animation faster than the previous slow test."),
    ]
    return [{"id": key, "title": title, "commands": commands,
             "expected": describe(commands[0], white_modes) if key.startswith("white-") else expected}
            for key, title, commands, expected in cases]


def target_white_modes(configuration, target, visiting=()):
    """Resolve mode labels for nested groups, matching the backend's address lookup."""
    if target in visiting:
        raise ValueError("Cyclic target group in configuration")
    devices = configuration.get("devices", {})
    modes = configuration.get("white_modes", {})
    if target in devices:
        return {target: modes.get(target, "temperature")}
    if target in configuration.get("groups", {}):
        result = {}
        for member in configuration["groups"][target]:
            result.update(target_white_modes(configuration, member, (*visiting, target)))
        return result
    for alias, address in devices.items():
        if address.lower() == target.lower():
            return {alias: modes.get(alias, "temperature")}
    return {target: "temperature"}


class Session:
    def __init__(self, api, target, report, output, *, ask=input, show=print, white_modes=None):
        self.api, self.target, self.report, self.output = api, target, report, output
        self.ask, self.show = ask, show
        self.sent_any = False
        self.white_modes = white_modes

    def save(self):
        self.output.parent.mkdir(parents=True, exist_ok=True)
        temporary = self.output.with_suffix(self.output.suffix + ".tmp")
        temporary.write_text(json.dumps(self.report, indent=2) + "\n")
        temporary.replace(self.output)

    def send(self, step, record, phase):
        path, body = translate(step)
        request = {"path": path, "body": {"target": self.target, **body}, "phase": phase}
        record["requests"].append(request)
        self.save()
        try:
            self.sent_any = True
            response = self.api.request(path, request["body"])
            request["response"] = response
            if response.get("status") != "ok":
                raise ValueError(f"Unexpected API response: {response}")
        except (OSError, ValueError) as exc:
            request["error"] = str(exc)
            raise
        finally:
            self.save()

    def case(self, case, *, baseline=True):
        """Return the final observed outcome; retries remain in the report."""
        while True:
            self.show(f"\n{case['title']} — target: {self.target}")
            self.show("Expected: " + case["expected"])
            if baseline:
                self.show("First resets target off/on, then RGB white at 30% brightness.")
            answer = self.ask("Enter = run, s = skip, q = save and quit: ").strip().lower()
            if answer == "q":
                raise KeyboardInterrupt
            if answer not in ("", "s"):
                self.show("Choose Enter, s or q.")
                continue
            record = {**case, "requests": [], "outcome": "skipped" if answer == "s" else "in_progress"}
            self.report["results"].append(record)
            self.save()
            if answer == "s":
                return "skipped"
            try:
                for step in BASELINE if baseline else []:
                    self.send(step, record, "baseline")
                if baseline:
                    while True:
                        reference = self.ask("Reference looks RGB-white at 30%? Enter = yes, n = no, q = quit: ").strip().lower()
                        if reference == "q":
                            raise KeyboardInterrupt
                        if reference in ("", "n"):
                            break
                    record["reference_matches"] = reference == ""
                    self.save()
                    if reference == "n":
                        record["reference_notes"] = self.ask("What differs in the reference? ")
                        self.save()
                        self.show("Continuing with test command; the reference issue is recorded separately.")
                for step in case["commands"]:
                    self.send(step, record, "test")
            except (OSError, ValueError) as exc:
                record["outcome"] = "api_error"
                record["error"] = str(exc)
                self.save()
                self.show(f"API error (not a visual verdict): {exc}")
                choice = self.ask("r = retry, Enter = continue, q = quit: ").strip().lower()
                if choice == "q":
                    raise KeyboardInterrupt
                if choice == "r":
                    continue
                return "api_error"
            while True:
                choice = self.ask("Observed? y = works, p = partial, n = failed, r = retry, s = unobserved, q = quit: ").strip().lower()
                if choice == "q":
                    record["outcome"] = "unobserved"
                    self.save()
                    raise KeyboardInterrupt
                if choice in ("y", "p", "n", "r", "s"):
                    break
            record["outcome"] = {"y": "pass", "p": "partial", "n": "fail", "r": "retry", "s": "unobserved"}[choice]
            self.save()
            record["notes"] = self.ask("Notes (optional; for groups, say which light differed): ")
            self.save()
            if choice != "r":
                return record["outcome"]

    def diagnose(self, scene):
        self.show("\nStep-by-step diagnosis: setup and steps are rated separately. No reset between scene steps.")
        self.case({"id": f"scene:{scene['name']}:reference", "title": "Scene diagnostic reference",
                   "commands": BASELINE, "expected": "RGB white at 30% brightness."}, baseline=False)
        for index, step in enumerate(scene["steps"], 1):
            self.case({"id": f"scene:{scene['name']}:step:{index}",
                       "title": f"{scene['name']} step {index}: {step.get('op')}",
                       "commands": [step], "expected": describe(step, self.white_modes)}, baseline=False)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", required=True, help="Device alias or group to observe")
    parser.add_argument("--base-url", default="http://127.0.0.1:8765")
    parser.add_argument("--only", choices=["controls", "scenes", "all"], default="all")
    parser.add_argument("--scenes", nargs="+", help="Only these named scenes (default: all API scenes)")
    parser.add_argument("--off-after", action="store_true", help="Turn target off on completion or interruption")
    parser.add_argument("--output", type=Path, help="JSON report (default: hardware-test-results/<timestamp>-<id>.json)")
    args = parser.parse_args(argv)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    output = args.output or Path(__file__).resolve().parents[1] / "hardware-test-results" / f"{stamp}-{uuid.uuid4().hex[:6]}.json"
    if output.exists():
        parser.error("Output file already exists; choose a new filename to preserve observations.")
    api = API(args.base_url)
    report = {"started_utc": stamp, "target": args.target, "api": args.base_url,
              "status": "initialising", "results": []}
    session = Session(api, args.target, report, output)
    try:
        devices = api.request("/devices")
        report["configuration"] = devices
        if "white_modes" not in devices:
            raise ValueError("API does not report white modes. Restart the updated API before testing.")
        if args.target not in devices.get("devices", {}) and args.target not in devices.get("groups", {}):
            raise ValueError("Choose an alias/group from GET /devices so the report identifies the target.")
        session.white_modes = target_white_modes(devices, args.target)
        report["white_modes"] = session.white_modes
        scenes = []
        if args.only != "controls":
            names = args.scenes or api.request("/scenes")["scenes"]
            scenes = [api.request("/scenes/" + urllib.parse.quote(name, safe="")) for name in names]
        print("Interactive checks will change the selected lights only after you choose to run each case.")
        print("Baselines reset off/on to clear previous modes. Scenes may set brightness up to 100% or run animations.")
        print("API success is separate from your visual verdict. Previous state cannot be restored.")
        print("Target:", args.target, "Group members:", devices.get("groups", {}).get(args.target, "single light"))
        print("White modes:", session.white_modes, "(rgb = simulated white temperature)")
        print("Report:", output)
        report["status"] = "running"
        session.save()
        if args.only != "scenes":
            for case in controls(session.white_modes):
                session.case(case)
        for scene in scenes:
            print("\nScene steps:")
            for step in scene["steps"]:
                print(" -", describe(step, session.white_modes))
            outcome = session.case({"id": f"scene:{scene['name']}", "title": f"Scene: {scene['name']}",
                "custom": scene.get("custom", False), "steps": scene["steps"],
                "commands": [action("scene", name=scene["name"])],
                "expected": " Then ".join(describe(step, session.white_modes) for step in scene["steps"]) or "No steps; no change expected."})
            if outcome in ("partial", "fail", "api_error"):
                if input("Diagnose this scene one step at a time? [y/N]: ").strip().lower() == "y":
                    session.diagnose(scene)
        report["status"] = "completed"
    except (KeyboardInterrupt, EOFError):
        report["status"] = "interrupted"
    except (OSError, ValueError, KeyError, TypeError) as exc:
        report["status"] = "error"
        report["error"] = str(exc)
        print("Could not continue:", exc, "\nCheck that the updated API is running from this checkout.")
    finally:
        for result in report["results"]:
            if result["outcome"] == "in_progress":
                result["outcome"] = "interrupted"
        if session.sent_any and args.off_after:
            cleanup = {"requests": []}
            report["cleanup"] = cleanup
            try:
                session.send(action("off"), cleanup, "cleanup")
            except (OSError, ValueError) as exc:
                cleanup["error"] = str(exc)
        report["finished_utc"] = datetime.now(timezone.utc).isoformat()
        session.save()
        counts = {}
        for result in report["results"]:
            counts[result["outcome"]] = counts.get(result["outcome"], 0) + 1
        print("\nSession:", report["status"], "Results:", counts, "\nSaved:", output)
        if session.sent_any and not args.off_after:
            print("Lights remain at the last tested state; use the API or app to change them.")
    return 1 if report["status"] == "error" or report.get("cleanup", {}).get("error") else 0


if __name__ == "__main__":
    raise SystemExit(main())
