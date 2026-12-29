#!/usr/bin/env python3
"""Print the UDID of an available iPhone simulator on the newest iOS runtime
of a given major version, creating one if the image has none. With --new it
always creates one, so tests on a personal Mac leave its simulators alone.

    python3 scripts/ci/pick_simulator.py 26 [--new]
"""

import json
import re
import subprocess
import sys


def simctl(*args: str) -> str:
    return subprocess.run(["xcrun", "simctl", *args], check=True, stdout=subprocess.PIPE, text=True).stdout


def main() -> int:
    major = int(sys.argv[1])
    runtimes = [
        r for r in json.loads(simctl("list", "runtimes", "--json"))["runtimes"]
        if r.get("isAvailable") and re.fullmatch(rf"iOS {major}(\.\d+)*", r["name"])
    ]
    runtimes.sort(key=lambda r: [int(n) for n in r["version"].split(".")], reverse=True)
    if not runtimes:
        print(f"error: no available iOS {major} simulator runtime", file=sys.stderr)
        return 1

    devices = {}
    if "--new" not in sys.argv[2:]:
        devices = json.loads(simctl("list", "devices", "available", "--json"))["devices"]
    for runtime in runtimes:
        phones = [d for d in devices.get(runtime["identifier"], []) if d["name"].startswith("iPhone")]
        if phones:
            phone = min(phones, key=lambda d: d["name"])
            print(f"Using {phone['name']} on {runtime['name']}", file=sys.stderr)
            print(phone["udid"])
            return 0

    for runtime in runtimes:
        for device_type in runtime.get("supportedDeviceTypes", []):
            if device_type["name"].startswith("iPhone"):
                print(f"Creating {device_type['name']} on {runtime['name']}", file=sys.stderr)
                print(simctl("create", "CI iPhone", device_type["identifier"], runtime["identifier"]).strip())
                return 0
    print(f"error: no iPhone simulator can be created for iOS {major}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
