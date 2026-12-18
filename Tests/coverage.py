"""Require full LLVM coverage for every production Swift file."""
import json
from pathlib import Path
import sys

root = Path.cwd()
excluded = {"Tests", "backup", "build", ".git"}
expected = set(root.glob("*.swift"))
for folder in root.iterdir():
    if folder.is_dir() and folder.name not in excluded:
        expected.update(folder.rglob("*.swift"))
files = json.loads(Path(sys.argv[1]).read_text())["data"][0]["files"]
actual = {Path(item["filename"]).resolve(): item["summary"] for item in files}
if not expected or set(actual) != expected:
    sys.exit(f"Coverage source list mismatch: {set(actual) ^ expected}")

# Compare raw counts. A rounded 100.00% can still hide untested code.
failed = False
for path, summary in actual.items():
    for metric in ("lines", "functions", "regions"):
        counts = summary[metric]
        if not counts["count"] or counts["covered"] != counts["count"]:
            print(f"{path.relative_to(root)}: {counts['covered']}/{counts['count']} {metric} covered",
                  file=sys.stderr)
            failed = True
if failed:
    sys.exit("100% line, function and region coverage required")
print(f"100% line, function and region coverage across {len(actual)} Swift files")
