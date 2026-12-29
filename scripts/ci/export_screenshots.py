#!/usr/bin/env python3
"""Copy the named screenshots out of a result bundle.

    python3 scripts/ci/export_screenshots.py Screens.xcresult output-folder
"""

import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def main() -> int:
    bundle, output = sys.argv[1], Path(sys.argv[2])
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as raw:
        subprocess.run(
            ["xcrun", "xcresulttool", "export", "attachments", "--path", bundle, "--output-path", raw],
            check=True, stdout=subprocess.DEVNULL,
        )
        count = 0
        for test in json.loads((Path(raw) / "manifest.json").read_text()):
            for item in test.get("attachments", []):
                # Xcode appends "_<index>_<uuid>" to the name the test gave.
                name = re.match(r"\d\d-[a-z-]+", item.get("suggestedHumanReadableName", ""))
                if name:
                    source = Path(raw) / item["exportedFileName"]
                    shutil.copy(source, output / f"{name.group()}{source.suffix}")
                    count += 1
    print(f"Exported {count} screenshots to {output}")
    return 0 if count else 1


if __name__ == "__main__":
    sys.exit(main())
