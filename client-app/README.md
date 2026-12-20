# OHPP Flutter client

See [Contributing](../CONTRIBUTING.md) for local checks and [World](https://github.com/ohpp-org/world) for integration.

This is a reference client for the OHPP participation service. Link each Requester in **Apps**, answer a question in **Pending** and check the result in **History**.

## Host checks

Run `make mobile` from the Platform root for analysis, widget tests and visual comparisons. On macOS, run `make native` for Swift review logic. Simulator and phone journeys require separate integration setup.

The automated path cannot establish human presence. A release build alone does not establish hardware-backed signing. For a manual run, record the observed prompt separately from the verified device response.

## Where to look

- [App composition](lib/main.dart) selects the Resolver and signing mode.
- [Device registration](lib/core/device/) handles enrollment with this provider.
- [App links](lib/features/apps/) handle registration. Use **Paste link** in the walkthrough.
- [Pending requests](lib/features/pending/) render typed questions and collect answers.
- [History](lib/features/history/) shows previous responses.

Client delivery and enrollment are provider-specific. Keep requester business rules in the requesting service.
