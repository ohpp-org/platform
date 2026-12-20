"""Create a disposable Resolver or native test workspace."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
APPENDIX = "demo/mock-apps/dotnet/bank/tests/Bank.Tests.OfflineStrict/FrozenAppendix.json"
PINS = {
    "sdk-dotnet": "de290cdc51fe59648813b4ae59375729830b6806",
    "world": "b7941ab3c606cf42fa68e4b866c830f7784e7a68",
}


def git(repo, *args):
    return subprocess.check_output(["git", "--no-replace-objects", "-C", repo, *args])


def export(name, destination, *paths):
    pin = PINS[name]
    with tempfile.TemporaryDirectory() as scratch:
        mirror = os.environ.get("OHPP_REPOS")
        if mirror is None:
            repo = Path(scratch) / name
            git(ROOT, "init", "-q", "--bare", repo)
            git(repo, "fetch", "--depth=1", "--no-tags",
                f"https://github.com/ohpp-org/{name}.git", pin)
        else:
            repo = Path(mirror) / name
        if git(repo, "rev-parse", "--verify", pin + "^{commit}").decode().strip() != pin:
            raise ValueError(f"Missing pinned {name} commit")
        archive = Path(scratch) / "source.tar"
        git(repo, "archive", "--format=tar", f"--output={archive}", pin, "--", *paths)
        with tarfile.open(archive) as files:
            for member in files:
                if not (member.isfile() or member.isdir()):
                    raise ValueError(f"Unexpected archive entry {member.name}")
                files.extract(member, destination, filter="data")


def assemble(destination, tests=False, *, native=False, integration=False):
    destination = destination.absolute()
    if any(p.is_symlink() for p in (destination, *destination.parents)):
        raise ValueError("Use a physical directory path without symbolic links")
    if destination.resolve().is_relative_to(ROOT):
        raise ValueError("Choose a new directory outside this checkout")
    destination.mkdir(parents=True, exist_ok=False)
    if native:
        paths = ["client-app/ios/StrictNativeCore"]
    else:
        paths = ["Directory.Build.props", "global.json", "resolver/src",
                 "resolver/Resolver.sln", "resolver/Dockerfile", "lab/OHPP.Lab.PostgreSql"]
        if integration:
            paths.extend(["resolver/tests", "client-app", "lab/OHPP.Lab.Tests.Unit"])
        elif tests:
            paths.extend(["resolver/tests", "lab/OHPP.Lab.Tests.Unit",
                          ":(exclude)resolver/tests/OHPP.Tests.LabComposition"])
    for entry in git(ROOT, "ls-files", "-z", "--", *paths).decode().split("\0")[:-1]:
        src = ROOT / entry
        if src.is_symlink() or src.resolve() != src:
            raise ValueError(f"Unexpected link in {entry}")
        if not src.exists():
            continue
        if not src.is_file():
            raise ValueError(f"Expected regular file at {entry}")
        target = destination / ("platform" if "/" in entry else "") / entry
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, target)
    if native:
        export("world", destination, APPENDIX)
        return
    export("sdk-dotnet", destination / "sdks/dotnet", "src")
    if integration:
        export("world", destination, "demo", "scripts/world.mk", "integration/Makefile")
        (destination / "integration/Makefile").rename(destination / "Makefile")
    elif tests:
        export("world", destination, "demo/client-cli/src", APPENDIX)

    if tests or integration:
        client = destination / "demo/client-cli/src/OHPP.Cli.Infrastructure/Generated/ResolverApiClient.cs"
        if not client.is_file():
            raise ValueError("Missing pinned World CLI client")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--native", action="store_true")
    mode.add_argument("--tests", action="store_true")
    mode.add_argument("--integration", action="store_true")
    args = parser.parse_args()
    assemble(args.destination, args.tests, native=args.native, integration=args.integration)
