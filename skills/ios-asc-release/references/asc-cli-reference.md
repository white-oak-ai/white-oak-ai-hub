# App Store Connect (asc) CLI Command Reference

This reference documents the subcommands and usage patterns for Apple's App Store Connect CLI (`asc`) across the complete iOS release lifecycle. Install with `brew install asc`. Checked against `asc` 7.19.2; run `asc <command> --help` to confirm flags on your version.

---

## 1. Authentication & Configuration

The `asc` CLI authenticates using App Store Connect API Keys (`.p8`).

### Environment Variables
Set these variables in CI (or your local environment) to authenticate without passing flags to every command:

```bash
export ASC_KEY_ID="XXXXXXXXXX"
export ASC_ISSUER_ID="xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
export ASC_PRIVATE_KEY_PATH="$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"
```

Alternatively, on your own machine, store the key once in the keychain:
```bash
asc auth login --name "MyKey" --key-id "$ASC_KEY_ID" --issuer-id "$ASC_ISSUER_ID" --private-key "$ASC_PRIVATE_KEY_PATH"
```

---

## 2. Managing Builds

### Upload an IPA
Upload a signed `.ipa` archive to App Store Connect:
```bash
asc builds upload \
  --app "<APP_APPLE_ID>" \
  --ipa "path/to/MyApp.ipa"
```

### Check Build Status
Query the status of uploaded builds (e.g., `PROCESSING`, `VALID`, `FAILED`):
```bash
asc builds list \
  --app "<APP_APPLE_ID>" \
  --processing-state all \
  --sort -uploadedDate \
  --limit 5
```

### Wait for Processing
Apple processes uploaded builds (symbol extraction, bitcode/asset validation, encryption checks) before they can be assigned to TestFlight:
```bash
asc builds wait \
  --app "<APP_APPLE_ID>" \
  --build-number "<BUILD_NUMBER>" \
  --platform IOS \
  --timeout 30m
```

---

## 3. TestFlight Internal Testers

Internal groups consist of App Store Connect team members. Builds assigned to internal groups do **not** require Apple Beta Review and become available immediately after processing completes.

### List TestFlight Groups
```bash
asc testflight groups list --app "<APP_APPLE_ID>"
```

### Upload and Add to an Internal Group
Uploads, waits for processing and assigns the build. Internal groups that already get every build are skipped:
```bash
asc publish testflight \
  --app "<APP_APPLE_ID>" \
  --ipa "path/to/MyApp.ipa" \
  --group "App Store Connect Users" \
  --wait
```

To add an already uploaded build to a group:
```bash
asc builds add-groups \
  --app "<APP_APPLE_ID>" \
  --build-number "<BUILD_NUMBER>" \
  --platform IOS \
  --group "<GROUP_NAME_OR_ID>"
```

---

## 4. TestFlight External Testers & Beta Review

External groups allow public beta testing (up to 10,000 testers via public link or email invitation). The first build for each marketing version (`CFBundleShortVersionString`) submitted to an external group requires **TestFlight Beta Review**.

### Promote a Build to an External Group
Sets "What to Test", adds the build to the group and submits it for beta review:
```bash
asc publish testflight \
  --app "<APP_APPLE_ID>" \
  --build-number "<BUILD_NUMBER>" \
  --platform IOS \
  --group "Public Beta" \
  --test-notes "Resolved login crash and improved performance on iPad." \
  --locale "en-US" \
  --wait \
  --submit \
  --confirm
```

### Monitor Beta Review Status
```bash
asc testflight review submissions list --app "<APP_APPLE_ID>"
```

---

## 5. Production App Store Release

### Create App Store Version
Create a new version container if it does not already exist:
```bash
asc versions create \
  --app "<APP_APPLE_ID>" \
  --version "1.2.0" \
  --platform IOS \
  --if-exists skip
```

### Set Release Notes ("What's New in This Version")
One call per locale. An app's first version has no What's New field. List the version's locales first:
```bash
asc localizations list --app "<APP_APPLE_ID>" --version "1.2.0" --platform IOS
asc localizations update \
  --app "<APP_APPLE_ID>" \
  --version "1.2.0" \
  --platform IOS \
  --locale "en-US" \
  --whats-new "Exciting new features and stability enhancements."
```

### Attach Processed Build to Version
```bash
asc versions attach-build \
  --app "<APP_APPLE_ID>" \
  --version "1.2.0" \
  --platform IOS \
  --build-number "<BUILD_NUMBER>"
```

### Enable Phased Release (7-Day Rollout)
Recommended for production to mitigate undetected regressions. Phased release commands take the version ID, not the version string. The rollout starts when the version is released:
```bash
asc versions list --app "<APP_APPLE_ID>" --version "1.2.0" --platform IOS
asc versions phased-release create --version-id "<VERSION_ID>"
```

### Submit for App Store Review
```bash
asc review submit \
  --app "<APP_APPLE_ID>" \
  --version "1.2.0" \
  --platform IOS \
  --build-number "<BUILD_NUMBER>" \
  --confirm
```
