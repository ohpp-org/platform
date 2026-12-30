# OHPP Flutter client

This client works with the [reference provider](../resolver/README.md). Use one account with unrelated services. Review an invitation in **Services**, answer in **Questions** and check the provider’s record in **History**. Each service decides what happens after you send a reply.

## Choose an edition

Use Flutter 3.47.0. From this directory, replace the example HTTPS address and operator name with your provider’s public details. Build settings are public. Keep credentials and invitation links out of them.

```sh
flutter pub get
flutter run --dart-define=RESOLVER_URL=https://provider.example \
  --dart-define=PROVIDER_NAME=North
```

The default edition is **Participation**, the configurable reference client. `RESOLVER_URL` sets its initial provider. A saved choice survives app updates.

**Saysoh** connects only to the Saysoh backend. Supply its exact HTTPS origin, including any port, as `RESOLVER_URL` at build time. Changing it requires a new build. Leave `PROVIDER_NAME` unset or use `Saysoh`. Check the address in **About Saysoh**. **Open Saysoh on the web** uses that same origin. Invitations can link unrelated services without changing the provider.

For Saysoh, add `--dart-define=APP_BRAND=saysoh`. Android reads the flag for its launcher too. On iOS also set the Xcode configuration file for the native name, permission prompts and app icon.

```sh
XCODE_XCCONFIG_FILE="$PWD/ios/Flutter/Saysoh.xcconfig" \
  flutter build ios --simulator --debug --dart-define=APP_BRAND=saysoh \
  --dart-define=RESOLVER_URL=https://provider.example

flutter build apk --debug --target-platform android-arm64 \
  --dart-define=APP_BRAND=saysoh --dart-define=RESOLVER_URL=https://provider.example
```

Both editions use the same default app identifiers. Use separate identifiers for side-by-side installations. Before replacing a configurable build, finish outstanding work at the original provider. Saysoh ignores any saved choice of a different provider and leaves its credentials, keys and unfinished work in place. Use a compatible client with that provider to recover access.

## Change provider

These steps apply to the reference client only.

1. Finish waiting questions, including assignments, and check any interrupted submissions with the original provider. Sign out while online. You can sign out offline, but switching stays blocked until you sign in again to each affected account and sign out after a successful status check.
2. From sign-in, choose **Change provider**. Verify the HTTPS origin, including any port, with a provider you trust before sending credentials. Enter the origin without a path. **Open web app** opens that origin for account creation or recovery. Use another provider if the account or device API is incompatible.
3. Sign in, review the phone link and connect each service separately. A different provider gets a separate installation and signing key, even for the same account ID. Grants, settings, history and pending requests stay at the previous provider. When you return, confirm before the app checks the old binding and replaces its device token. To reply on the web instead, review and revoke the active signing device in **Devices**.

### Updating an existing installation

For an upgrade from an older build with unscoped device keys, the publisher must set `--dart-define=LEGACY_PROVIDER_ORIGIN=<previous-HTTPS-origin>` from its own prior distribution records. This is an assertion about the original installation. Never infer it from the new default, an email address or a typed provider address. If installs with different origins cannot be distinguished reliably, omit the setting.

Saysoh accepts this setting only when it matches the configured Saysoh origin. An existing reference client installation starts at the pinned previous provider even if the new default differs. Sign in there. Only a matching account, installation and key can resume. Switching stays blocked until the original account and installation are identified and its waiting work is clear. If the key changed or was revoked, sign out after checking your account or explicitly set up a new scoped key. With no trusted previous origin, old material stays untouched and fresh setup uses a separate key. Contact the original operator for a trusted upgrade or recovery before revoking a device or changing providers. Unresolved submissions may block switching until recovered.

## Link a phone

Before choosing **Add** or **Relink**, review the effect on your account. An active device with a signing key stops browser replies and assignments. Signing out leaves the device linked. Manage lost or replaced phones through **Devices** on the web. A question tied to an old key may need to be reissued by the service.

- iPhone uses a Secure Enclave key. An iPhone question requiring Face ID uses only the enrolled key and a local Face ID check.
- Android registration requests StrongBox and requires biometric authentication. Android 11 and later check for an enrolled strong biometric before linking. Android 10 uses the platform biometric availability check and a per-operation key. Ordinary replies use a biometric prompt bound to that operation. Android cannot answer a Face ID question.
- Resume checks the installation, account and existing key. Missing keys require explicit setup. Unreadable or legacy software keys can prevent setup. The app will not delete or silently replace them. Contact your provider before changing a device registration.

## Review and recover

Open an `ohpp://register?challenge=…` link, scan the service’s QR code or choose **Paste link** when camera access is unavailable. A link can claim a familiar domain. Review the domain and what will be shared before choosing **Connect**. If the result is uncertain, check Connected services and confirm with the service before using a fresh invitation. An existing connection can predate this attempt.

Review the answer, edit it or close without sending. For an interrupted send the app keeps only the request and service references in secure storage, scoped to the provider and account. On return, refresh Questions or check the matching record. A fresh eligible question requires another review. The app never automatically resends a stored answer. Questions use a content-free change event and an authenticated refresh. Open Questions and refresh if there was no notification.

## Host checks

Run `make mobile` at the Platform root for analysis, widget tests and visual comparisons. On macOS, run `make native` for Swift review logic and `make test-phone-host` for the host rehearsal. See [Contributing](../CONTRIBUTING.md) and [World](https://github.com/ohpp-org/world) for integration checks.

The default signer uses the device. Isolated simulator fixtures may explicitly set `--dart-define=OHPP_ANTI_AGENT_MODE=test` in debug builds only. This selects a software test signer and simulated authentication. Use disposable test accounts only. It cannot exercise the protected Face ID path. Hardware signing, camera permissions, biometric cancellation and key continuity require separate checks on eligible physical phones. A signed reply alone cannot establish who was present.

### Distribution checks

Android and iOS release builds require a public HTTPS provider and the real signer. Only public branding, origin and signer settings belong in the build. Use platform TLS trust. Development roots, test modes, custom pin settings and lab configuration are excluded. Android release packaging now defaults to unsigned. Debug builds retain development signing. Do not distribute debug-signed packages. Obtain the operator’s distribution signing configuration and verify the final app identifiers, certificates, association files, hardware and recovery on eligible devices before release.

## Where to look

- [App composition](lib/main.dart) selects the provider and signer.
- [Device registration](lib/core/device/) handles enrolment with this provider.
- [Service connections](lib/features/apps/) handle invitation review.
- [Questions](lib/features/pending/) render typed requests and collect answers.
- [History](lib/features/history/) shows previous responses.
