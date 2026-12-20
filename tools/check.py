"""Validate public navigation and select independent host suites for a change."""
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BACKEND = {"resolver", "production", "storage", "transport", "offline"}
ALL = BACKEND | {"portal", "mobile", "native"}


def suites(paths):
    requested = set()
    for path in paths:
        if path.endswith(".md") or path in {".github/CODEOWNERS", "LICENSE", ".gitignore"}:
            continue
        if path == ".devcontainer/Dockerfile":
            requested.add("mobile")
        elif path == "tools/workspace.py":
            requested.update(BACKEND | {"native"})
        elif path.startswith("portal/"):
            requested.add("portal")
        elif path.startswith("client-app/"):
            if path.startswith("client-app/ios/"):
                requested.add("native")
            if not path.startswith("client-app/ios/StrictNativeCore/"):
                requested.add("mobile")
        elif path == "resolver/swagger.json":
            requested.add("portal")
        elif path.startswith("resolver/tests/OHPP.Tests.LabComposition/"):
            requested.add("transport")
            if not path.endswith((".sh", "/PaymentJourneyTests.cs")):
                requested.add("storage")
        elif path.startswith("resolver/tests/OfflineStrictIntegration/"):
            requested.add("offline")
        elif path.startswith(("resolver/tests/", "lab/OHPP.Lab.Tests.Unit/")) or path in {
            "resolver/Resolver.sln", "tools/results.py"
        }:
            requested.add("resolver")
        elif path.startswith(("resolver/", "lab/")) or path in {"Directory.Build.props", "global.json"}:
            requested.update(BACKEND)
        elif path.startswith(("ca/", "observability/")):
            continue  # configuration checks always run
        else:
            return ALL
    return requested


def changed(base):
    if not base or not re.fullmatch("[0-9a-f]{40}", base) or not base.strip("0"):
        return ALL
    try:
        diff = subprocess.check_output(
            ["git", "diff", "--name-only", "--no-renames", "-z", base, "HEAD", "--"], cwd=ROOT
        )
    except subprocess.CalledProcessError:
        return ALL
    return suites(diff.decode().split("\0")[:-1])


def check():
    for name in ("global.json", "resolver/swagger.json", "portal/package.json"):
        json.loads((ROOT / name).read_text())
    for file in (ROOT / "observability").rglob("*.json"):
        json.loads(file.read_text())
    seed = ROOT / "observability/glitchtip/seed.py"
    compile(seed.read_bytes(), str(seed), "exec")
    for file in ["README.md", "CONTRIBUTING.md", "resolver/README.md",
                 "client-app/README.md", "observability/README.md"]:
        for link in re.findall(r"\]\(([^)]+)\)", (ROOT / file).read_text()):
            path = link.split("#")[0]
            if path and "://" not in path and not (ROOT / file).parent.joinpath(path).exists():
                raise SystemExit(f"{file} has a missing link to {path}")


if __name__ == "__main__":
    if len(sys.argv) == 1:
        check()
    else:
        requested = changed(sys.argv[1])
        lanes = sorted(requested & {"storage", "transport", "offline"})
        print("lanes=" + json.dumps(lanes))
        for suite in sorted(ALL):
            print(f"{suite}={'true' if suite in requested else 'false'}")
