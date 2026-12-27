# OHPP reference platform

Run a participation service, manage your account in the browser and answer questions on a phone. The same client can display questions from unrelated services. A service owns the decision about what to do with an answer.

| Component | Start here |
| --- | --- |
| Resolver | [Service and endpoints](resolver/README.md) · [OpenAPI](resolver/swagger.json) |
| Web | [Portal](portal/) |
| Mobile | [Flutter app](client-app/README.md) |
| Local development | [Observability](observability/README.md) · [Local certificates](ca/) |
| Experimental checks | [Isolated lab](lab/) |

The [OHPP specification](https://github.com/ohpp-org/protocol/tree/main/docs/04-specification) defines the Requester–Resolver exchange. Account access, device enrolment and delivery to this client belong to the reference provider. You can implement a different provider or client.

## Build locally

Use Git, Python 3.12+, Make and the .NET 8 SDK. From this checkout, choose a new directory outside the repository with no symbolic links in its path.

```sh
make workspace DEST=../ohpp-build
dotnet build ../ohpp-build/platform/resolver/src/OHPP.Presentation.Api/OHPP.Presentation.Api.csproj -c Release
```

When building Portal, set the optional `VITE_PROVIDER_NAME` environment variable or Docker build argument to the operator’s public name. Answer reviews and records show the Portal host when this is unset. The requester’s domain is shown separately.

## What gets built

[The workspace tool](tools/workspace.py) copies current tracked Resolver and lab production sources, shared build settings and the pinned .NET SDK sources into the layout expected by project references. Stage new files before assembling. Deleted and untracked files stay out. Use a fresh destination after edits. If a fetch fails, the partial directory remains. Retry with a new destination and use that same path for the build. Build the API project directly because the solution includes test projects.

`make resolver` creates its own temporary test tree with the additional CLI sources and frozen appendix from World. Full stack and database exercises belong in [World](https://github.com/ohpp-org/world). Portal and Flutter checks run directly here. `make native` tests StrictNativeCore in a temporary tree with only the frozen appendix from pinned World. It skips the .NET SDK checkout.

Leave `OHPP_REPOS` unset to fetch the commits pinned in [tools/workspace.py](tools/workspace.py) directly from [ohpp-org/sdk-dotnet](https://github.com/ohpp-org/sdk-dotnet) and [ohpp-org/world](https://github.com/ohpp-org/world) as needed. The API build uses only the SDK. To use local mirrors instead, set `OHPP_REPOS` to an absolute directory containing the required Git repositories named `sdk-dotnet` and `world`. A missing pin fails the command.

Start with [contribution and test guidance](CONTRIBUTING.md). Ask questions in [OHPP Discussions](https://github.com/orgs/ohpp-org/discussions).
