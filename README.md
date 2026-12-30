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

The [reference mobile app](client-app/README.md#change-provider) can select a compatible HTTPS provider before sign-in. The Saysoh edition connects only to the Saysoh provider configured at build time. Either edition can connect to many independent requesting services. Each provider hosts its own Portal and keeps its own accounts, connections, rules, devices and records. A client needs that provider’s account, enrolment and delivery APIs. The public OHPP interface alone does not establish client compatibility.

## Build locally

Use Git, Python 3.12+, Make and the .NET 8 SDK. From this checkout, choose a new directory outside the repository with no symbolic links in its path.

```sh
make workspace DEST=../ohpp-build
dotnet build ../ohpp-build/platform/resolver/src/OHPP.Presentation.Api/OHPP.Presentation.Api.csproj -c Release
```

## Preview the web app

Portal uses a neutral identity by default. Set `VITE_PORTAL_BRAND=saysoh` for the Saysoh edition. Both use the same routes, account controls and Resolver API. Each service remains responsible for what happens after a reply.

With Node.js 22 and npm, run these commands from the repository root to preview Saysoh locally.

```sh
npm --prefix portal ci
VITE_PORTAL_BRAND=saysoh npm --prefix portal run build
npm --prefix portal run preview -- --host 127.0.0.1
```

Open `/login` on the displayed local URL. Preview serves static files. Sign-in and other account actions need the provider’s same-origin API and identity service. For development with a local Resolver on port 5000, use `VITE_PORTAL_BRAND=saysoh npm --prefix portal run dev`. Omit the brand setting to build or run the neutral edition.

These optional values are public. Pass them as environment variables when running Vite or as Docker build arguments when building the Portal image. Rebuild after changing them. Never include secrets or personal data.

| Setting | Purpose |
| --- | --- |
| `VITE_PORTAL_BRAND` | Only `saysoh` selects the Saysoh name, artwork and icon. |
| `VITE_PROVIDER_NAME` | Neutral edition operator’s public name. Defaults to the Portal host. For Saysoh, omit this setting or use `Saysoh`. The requester’s domain appears separately. |
| `VITE_RECOVERY_URL` | Optional public HTTPS support page for providers without email recovery. Portal opens it without sending a referrer or adding account or invitation data. Without a valid URL, the neutral Portal suggests contacting the provider. Saysoh reminds people to use only trusted recovery links. |

### Account sessions

[Hosted operators](resolver/README.md#hosted-operators) use Keycloak to email a short-lived link for **Create account** and **Forgot password**. Complete the action at the issuer, then sign in again at the provider. If an email does not arrive, retry through **Forgot password** or contact the operator. Local providers without email setup retain password registration.

Portal keeps tokens in the current tab’s memory. Refreshing a token can continue an open session. **Reloading the page or opening another tab requires sign-in.** Signing in elsewhere in the same browser ends the prior tab’s session. Reopen an interrupted invitation and review it before connecting. Signing out clears the local view immediately and asks the provider to end the session. If it cannot confirm, check active sessions with the provider.

## What gets built

[The workspace tool](tools/workspace.py) copies current tracked Resolver and lab production sources, shared build settings and the pinned .NET SDK sources into the layout expected by project references. Stage new files before assembling. Deleted and untracked files stay out. Use a fresh destination after edits. If a fetch fails, the partial directory remains. Retry with a new destination and use that same path for the build. Build the API project directly because the solution includes test projects.

`make resolver` creates its own temporary test tree with the additional CLI sources and frozen appendix from World. Full stack and database exercises belong in [World](https://github.com/ohpp-org/world). Portal and Flutter checks run directly here. `make native` tests StrictNativeCore in a temporary tree with only the frozen appendix from pinned World. It skips the .NET SDK checkout.

Leave `OHPP_REPOS` unset to fetch the commits pinned in [tools/workspace.py](tools/workspace.py) directly from [ohpp-org/sdk-dotnet](https://github.com/ohpp-org/sdk-dotnet) and [ohpp-org/world](https://github.com/ohpp-org/world) as needed. The API build uses only the SDK. To use local mirrors instead, set `OHPP_REPOS` to an absolute directory containing the required Git repositories named `sdk-dotnet` and `world`. A missing pin fails the command.

Start with [contribution and test guidance](CONTRIBUTING.md). Ask questions in [OHPP Discussions](https://github.com/orgs/ohpp-org/discussions).
