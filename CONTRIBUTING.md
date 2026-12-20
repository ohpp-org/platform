# Contributing to the reference platform

Read the [community guide](https://github.com/ohpp-org/.github/blob/main/CONTRIBUTING.md). For suspected vulnerabilities use [private reporting](https://github.com/ohpp-org/.github/blob/main/SECURITY.md). Share synthetic reproductions without account data, keys, tokens or live invitations.

## Choose the smallest useful check

Run the matching command from this checkout. Use Python 3.12+, Git, GNU Make and realpath. A fresh install needs network access to fetch dependencies.

| Change | Command | Tools |
| --- | --- | --- |
| Service and lab | `make production` and `make resolver` | .NET 8 SDK |
| Portal | `make portal` | Node.js 22 and npm |
| Flutter | `make mobile` | Flutter 3.47.0 |
| Native review logic | `make native` | macOS with Swift |
| Phone host rehearsal | `make test-phone-host` | macOS, Swift, Flutter 3.47.0 and .NET 8 SDK |
| Documentation and configuration | `make config` | Python, Ruby with YAML, sh and Bash |

`make verify` runs the portable checks. Native review tests run separately on macOS. See [workspace prerequisites](README.md#what-gets-built) for the Resolver checks. Swift uses a temporary build directory. CI compares Flutter screenshots using the pinned Linux image. No personal device, live account or signing profile is required for these checks.

For a bug, add a failing test near the behaviour first. Use a database or end-to-end check only for wiring the smaller test cannot exercise. Explain what a user should see, the affected component and any unverified behaviour. For a protocol change, discuss interoperability and compatibility in [OHPP Discussions](https://github.com/orgs/ohpp-org/discussions) before depending on it here.

If you update either source pin in `tools/workspace.py`, check the SDK and fixture changes together, including their provenance. Never include deployment credentials or private certificate material.


Use the World mirror for native checks and both mirrors for Resolver tests and phone rehearsal. The rehearsal installs Flutter dependencies in a temporary workspace and checks Swift exports through Resolver HTTP. Run it explicitly on a provisioned Mac.

Linux CI assembles the same candidate with `python3 tools/workspace.py --integration DEST` for relevant offline, storage and transport checks. Storage and transport require Docker. The production build uses only the SDK mirror. Portal checks regenerate types and reject drift from the committed schema.
