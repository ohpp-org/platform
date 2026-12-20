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
| `Resolver__EncryptionKey` | AES key for private key encryption (min 32 chars) | Required |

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
