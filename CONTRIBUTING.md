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

`make verify` runs config, portal, resolver and mobile. The production build and macOS checks run separately. See [workspace prerequisites](README.md#what-gets-built) for the Resolver checks. Portal checks regenerate API types and reject schema drift. Resolver tests exclude cases marked `RequiresDocker`.

For a bug, add a failing test near the behaviour first. Use a database or end-to-end check only for wiring the smaller test cannot exercise. Explain what a user should see, the affected component and any unverified behaviour. For a protocol change, discuss interoperability and compatibility in [OHPP Discussions](https://github.com/orgs/ohpp-org/discussions) before depending on it here.

If you update either source pin in `tools/workspace.py`, check the SDK and fixture changes together, including their provenance. Never include deployment credentials or private certificate material.

## What verification covers

The [Platform workflow](.github/workflows/verify.yml) runs configuration checks and selects additional checks by change. A passing **Platform verification** covers only the selected checks.

- Linux runs the portal checks, production build and Resolver tests as selected. Flutter analysis, widget tests and screenshot comparisons use the pinned Linux image. Offline, storage and transport checks use a workspace assembled with `tools/workspace.py --integration`. Storage and transport require Docker.
- macOS runs Swift tests for StrictNativeCore. Run `make test-phone-host` separately on a provisioned Mac to check Swift exports through Resolver HTTP.

These host checks do not exercise Android or iOS journeys on a simulator or phone, establish human presence or verify hardware-backed signing. See the [client guide](client-app/README.md#host-checks).

GitHub code scanning runs separately. For native changes, check the repository’s [Security view](https://github.com/ohpp-org/platform/security) or ask a maintainer to confirm which languages were analysed. Flutter checks alone do not establish CodeQL coverage of Android’s Kotlin sources.
