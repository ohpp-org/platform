# OHPP Flutter client

This client works with the [reference provider](../resolver/README.md). Use one account with unrelated services. Review an invitation in **Services**, answer in **Questions** and check the provider’s record in **History**. Each service decides what happens after you send a reply.

## Choose an edition

Use Flutter 3.47.0. From this directory, replace the example HTTPS address and operator name with your provider’s public details. Build settings are public. Keep credentials and invitation links out of them.

```sh
flutter pub get
flutter run --dart-define=RESOLVER_URL=https://provider.example \
  --dart-define=PROVIDER_NAME=North
```

The default edition is **Participation**, with a neutral envelope and the actual provider address. For **Saysoh**, add `--dart-define=APP_BRAND=saysoh`. Android reads the flag for its launcher too. On iOS also set the Xcode configuration file for the native name, permission prompts and app icon.

```sh
XCODE_XCCONFIG_FILE="$PWD/ios/Flutter/Saysoh.xcconfig" \
  flutter build ios --simulator --debug --dart-define=APP_BRAND=saysoh \
  --dart-define=RESOLVER_URL=https://provider.example --dart-define=PROVIDER_NAME=North

flutter build apk --debug --target-platform android-arm64 \
  --dart-define=APP_BRAND=saysoh --dart-define=RESOLVER_URL=https://provider.example \
  --dart-define=PROVIDER_NAME=North
```

Both editions share app identifiers and provider-specific transport. Rebuild to change providers. Sign out first and explicitly link the account at the new provider. For password recovery, contact your provider through its own support channel.

## Link a phone

Before choosing **Add** or **Relink**, review the effect on your account. An active device with a signing key stops browser replies and assignments. Signing out leaves the device linked. Manage lost or replaced phones through **Devices** on the web. A question tied to an old key may need to be reissued by the service.

- iPhone uses a Secure Enclave key. An iPhone question requiring Face ID uses only the enrolled key and a local Face ID check.
- Android registration requests StrongBox and requires biometric authentication. Android 11 and later check for an enrolled strong biometric before linking. Android 10 uses the platform biometric availability check and a per-operation key. Ordinary replies use a biometric prompt bound to that operation. Android cannot answer a Face ID question.
- Resume checks the installation, account and existing key. Missing keys require explicit setup. Unreadable or legacy software keys can prevent setup. The app will not delete or silently replace them. Contact your provider before changing a device registration.

## Review and recover

Open an `ohpp://register?challenge=…` link, scan the service’s QR code or choose **Paste link** when camera access is unavailable. A link can claim a familiar domain. Review the domain and what will be shared before choosing **Connect**. If the result is uncertain, check Connected services and confirm with the service before using a fresh invitation. An existing connection can predate this attempt.

Review the answer, edit it or close without sending. For an interrupted send the app keeps only the request and service references in secure storage, scoped to the provider and account. On return, refresh Questions or check the matching record. A fresh eligible question requires another review. The app never automatically resends a stored answer. Protected questions use a content-free change event and an authenticated refresh. Open Questions and refresh if there was no notification.

## Host checks

Run `make mobile` at the Platform root for analysis, widget tests and visual comparisons. On macOS, run `make native` for Swift review logic and `make test-phone-host` for the host rehearsal. See [Contributing](../CONTRIBUTING.md) and [World](https://github.com/ohpp-org/world) for integration checks.

The default signer uses the device. Isolated simulator fixtures may explicitly set `--dart-define=OHPP_ANTI_AGENT_MODE=test` in debug builds only. This selects a software test signer and simulated authentication. Use disposable test accounts only. It cannot exercise the protected Face ID path. Hardware signing, camera permissions, biometric cancellation and key continuity require separate checks on eligible physical phones. A signed reply alone cannot establish who was present.

## Where to look

- [App composition](lib/main.dart) selects the provider and signer.
- [Device registration](lib/core/device/) handles enrolment with this provider.
- [Service connections](lib/features/apps/) handle invitation review.
- [Questions](lib/features/pending/) render typed requests and collect answers.
- [History](lib/features/history/) shows previous responses.
