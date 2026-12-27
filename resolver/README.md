# OHPP Resolver

See [Contributing](../CONTRIBUTING.md) for local checks and [World](https://github.com/ohpp-org/world) for integration.

The reference implementation of an OHPP Participation Service (Resolver). Routes participation requests from Requester apps to users' devices, manages attestation signing, and serves the protocol endpoints.

## Architecture

The reference service separates request handling from provider infrastructure.

```
Presentation.Api → Services → Domain ← Infrastructure
                                     ← Infrastructure.PostgreSQL
                                     ← Infrastructure.Firebase
                                     ← Infrastructure.DotNet
```

Uses the **OHPP.Sdk.Server** for protocol endpoints (metadata, JWKS, participate, status, cancel).

## Building locally

Follow the [API build instructions](../README.md#build-locally). Running the service also needs provider configuration and a database.

### Configuration

| Variable | Description | Default |
|----------|-------------|---------|
| `ConnectionStrings__PostgreSQL` | PostgreSQL connection string | Required |
| `Resolver__BaseUrl` | Public URL of this Resolver | Deployment-specific |
| `Resolver__Name` | Display name | `OHPP Resolver` |
| `Resolver__EncryptionKey` | Signing-key encryption secret (hosted deployments require 32 random bytes in Base64) | Required |

## Hosted operators

Use the Production environment. Development, Docker and Testing are local harnesses with different trust assumptions. Keep their images, certificates, fixture accounts and lab settings out of hosted deployments. Run the checks below in an isolated environment before admitting traffic. Startup validation covers configuration and active signing material. An operator must separately verify provisioning, access controls, retention and restoration.

### Identity and access

- Set `Auth__Provider=Keycloak`. Use a dedicated realm with unique emails, email verification, SMTP and password policy. Disable alternate unverified registration paths. Keep administrative and token endpoints private to the broker. Serve account actions and OpenID discovery on the actual issuer’s HTTPS origin.
- Under `Auth__Keycloak__`, set `Realm`, `Authority` (exact issuer ending in `/realms/<realm>`), `RequireVerifiedEmail=true`, `Audience` and `TokenClientId`. Configure that public client for the broker’s direct grant. Include the audience, verified email and stable subject in access tokens. Limit access tokens to five minutes. A separate HTTPS `ServerBaseUrl` can route backchannel traffic to the same issuer.
- Use a separate confidential `AdminClientId` and protected `AdminClientSecret` for the realm service account. Grant only the user lookup, creation and action-email access it needs. Omit admin usernames and passwords. Use separate identity and application databases per issuer because subjects are unique within an issuer.
- Set `ActionLifetimeSeconds` between 1 and 900 (default 900). Verify that setup and reset actions expire, reject reuse, invalidate the old password and end affected refresh sessions. **Forgot password** also retries a missing setup email. The generic accepted response discloses neither account existence nor delivery. Monitor delivery failures and test outage recovery with a local mail sink.
- Configure brute-force protection, limited refresh/session lifetimes and revocation. Logout revokes the refresh session when reachable. Previously issued access tokens can remain valid until expiry with 30 seconds of clock tolerance. Device access is separate. Revoke lost devices explicitly.

### Network and public files

Set `Resolver__BaseUrl` to the provider’s public HTTPS origin. Terminate public TLS at a trusted edge. Keep the [Portal proxy](../portal/nginx.conf) on a private network. Set `OHPP_TLS_CERT_PATH` to the Resolver’s current PEM chain for the internal name `resolver` and `OHPP_TLS_KEY_PATH` to its protected private key. The proxy uses HTTPS port 8443 and an operator CA at `/certs/root_ca.crt`. Verify all trust stores and certificate chains, including PostgreSQL and issuer backchannels. Never mount development CAs.

Enforce per-client limits at the first trusted edge, particularly ahead of shared proxies. Proxy and API limits count the connecting peer. Restrict direct access to the API, and remove credentials, action URLs, query strings, invitations, answers and evidence from all logs, tracing and crash reporting. Keep telemetry disabled unless redaction is independently verified. Restrict outbound requester discovery and callbacks to public HTTPS destinations. Check network policy against private and metadata addresses.

Check `/.well-known/ohpp/metadata` and `/.well-known/ohpp/keys` on the public origin against the expected endpoints and signing keys. Mount operator-supplied `apple-app-site-association` and `assetlinks.json` under `/usr/share/nginx/html/.well-known/` only for signed applications you control. Absent files return 404. Verify JSON, identifiers and fingerprints at the final origin and test real OS association separately.

### Storage and recovery

- Provision PostgreSQL through `ConnectionStrings__PostgreSQL` with a dedicated account, unique password, `SSL Mode=VerifyFull`, trusted CA and no parameter or error detail logging. Apply migrations out of band. Protect the encryption secret separately from the database and backups. Changing the secret requires a controlled key migration.
- Provision exactly one active ES256 signing key and pin its ID with `Resolver__ExpectedSigningKeyId`. Hosted startup refuses missing migrations or a missing, wrong or unusable key. Rotate under change control and retain prior public keys. Verify receipts from before and after rotation against the published JWKS.
- Before accepting real accounts, approve retention periods and an authenticated deletion procedure covering identity, device access, grants, rules, answers, logs and backup expiry. Test revocation and deletion, including how to prevent a restore from reviving deleted accounts. Restrict backup access, encrypt backups and rehearse isolated restoration of database, issuer and keys. Check previous and new receipts after restore. Stop deployment if any check fails.

## Tests

Run `make resolver` from the Platform root for host tests and lab unit tests. Database integration runs separately in World.

## API endpoints

### Protocol (via SDK Server)
- `GET /.well-known/ohpp/metadata` — service discovery
- `GET /.well-known/ohpp/keys` — JWKS for attestation verification
- `POST /api/participate` — submit participation request
- `GET /api/participate/{id}/status` — poll request status
- `POST /api/participate/{id}/cancel` — cancel request

### Portal (user management)
- `POST /api/users/me` — create/get user profile
- `GET /api/users/me/summary` — dashboard stats
- `GET /api/history` — participation history
- `GET/POST /api/devices` — device management
- `GET/DELETE /api/registrations/apps` — registered app management

### Device (client operations)
- `POST /api/devices/me/keys` — register public key
- `GET /api/devices/me/events` — SSE stream for real-time requests
- `GET /api/devices/me/pending` — fetch pending requests
- `POST /api/devices/me/attestations` — submit signed attestation
