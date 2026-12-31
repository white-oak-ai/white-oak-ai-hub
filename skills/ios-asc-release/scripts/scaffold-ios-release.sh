#!/usr/bin/env bash
# scaffold-ios-release.sh
# Scaffolds iOS App Store Connect release workflows, signing scripts, and export configurations into a target repo.
set -euo pipefail

usage() {
  local exit_code="${1:-1}"
  cat <<EOF
Usage: $0 --target <path-to-ios-repo> [options]

Options:
  --target <path>           Path to the root of the iOS git repository (required)
  --platform <name>         CI platform: github (default), forgejo, or both
  --app-id <apple-id>       Numeric Apple App ID from App Store Connect (optional)
  --bundle-id <bundle-id>   iOS App Bundle Identifier (e.g., com.company.app) (optional)
  --scheme <scheme-name>    Xcode Scheme name to build (e.g., MyApp) (optional)
  --profile <profile-name>  App Store Provisioning Profile Name (optional)
  -h, --help                Show this help message

Example:
  $0 --target ~/Development/MyCoolApp \\
     --platform both \\
     --app-id 6478901234 \\
     --bundle-id com.company.mycoolapp \\
     --scheme MyCoolApp \\
     --profile "MyCoolApp AppStore"
EOF
  exit "$exit_code"
}

TARGET_DIR=""
PLATFORM="github"
APP_ID=""
BUNDLE_ID=""
SCHEME=""
PROFILE_NAME=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target) TARGET_DIR="$2"; shift 2 ;;
    --platform) PLATFORM="$2"; shift 2 ;;
    --app-id) APP_ID="$2"; shift 2 ;;
    --bundle-id) BUNDLE_ID="$2"; shift 2 ;;
    --scheme) SCHEME="$2"; shift 2 ;;
    --profile) PROFILE_NAME="$2"; shift 2 ;;
    -h|--help) usage 0 ;;
    *) echo "Unknown option: $1" >&2; usage 1 ;;
  esac
done

case "$PLATFORM" in
  github|forgejo|both) ;;
  *) echo "Error: --platform must be 'github', 'forgejo', or 'both'." >&2; exit 1 ;;
esac

if [[ -z "$TARGET_DIR" ]]; then
  echo "Error: --target is required." >&2
  usage
fi

if [[ ! -d "$TARGET_DIR" ]]; then
  echo "Error: Target directory $TARGET_DIR does not exist." >&2
  exit 1
fi

SKILL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ASSETS_DIR="$SKILL_DIR/assets"

echo "==> Scaffolding iOS ASC Release configuration ($PLATFORM) into $TARGET_DIR..."

mkdir -p "$TARGET_DIR/ci"

# 1. Copy ci/setup-signing.sh
cp "$ASSETS_DIR/setup-signing.sh" "$TARGET_DIR/ci/setup-signing.sh"
chmod +x "$TARGET_DIR/ci/setup-signing.sh"

cp "$ASSETS_DIR/check-release-issues.sh" "$TARGET_DIR/ci/check-release-issues.sh"
chmod +x "$TARGET_DIR/ci/check-release-issues.sh"

# 2. Copy and customize ci/ExportOptions.plist
BUNDLE_ID_VAL="${BUNDLE_ID:-com.yourcompany.myapp}"
PROFILE_VAL="${PROFILE_NAME:-MyApp AppStore Profile}"

sed -e "s/BUNDLE_IDENTIFIER_PLACEHOLDER/$BUNDLE_ID_VAL/g" \
    -e "s/PROVISIONING_PROFILE_NAME_PLACEHOLDER/$PROFILE_VAL/g" \
    "$ASSETS_DIR/ExportOptions.plist" > "$TARGET_DIR/ci/ExportOptions.plist"

# 3. Copy and customize workflows for selected platform(s)
install_workflows() {
  local wf_dir="$1"
  mkdir -p "$wf_dir"
  cp "$ASSETS_DIR/workflows/testflight-internal.yml" "$wf_dir/testflight-internal.yml"
  cp "$ASSETS_DIR/workflows/testflight-external.yml" "$wf_dir/testflight-external.yml"
  cp "$ASSETS_DIR/workflows/appstore-release.yml" "$wf_dir/appstore-release.yml"

  if [[ -n "$SCHEME" ]]; then
    sed -e "s/SCHEME: \"MyApp\"/SCHEME: \"$SCHEME\"/g" \
        -e "s/MyApp.xcworkspace/$SCHEME.xcworkspace/g" \
        -e "s/MyApp.xcarchive/$SCHEME.xcarchive/g" \
        "$wf_dir/testflight-internal.yml" > "$wf_dir/testflight-internal.yml.tmp"
    mv "$wf_dir/testflight-internal.yml.tmp" "$wf_dir/testflight-internal.yml"
  fi

  if [[ -n "$BUNDLE_ID" ]]; then
    sed -e "s/BUNDLE_ID: \"com.yourcompany.myapp\"/BUNDLE_ID: \"$BUNDLE_ID\"/g" \
        "$wf_dir/testflight-internal.yml" > "$wf_dir/testflight-internal.yml.tmp"
    mv "$wf_dir/testflight-internal.yml.tmp" "$wf_dir/testflight-internal.yml"
  fi
}

WORKFLOW_DIRS=()
if [[ "$PLATFORM" == "github" || "$PLATFORM" == "both" ]]; then
  install_workflows "$TARGET_DIR/.github/workflows"
  WORKFLOW_DIRS+=(".github/workflows/")
fi
if [[ "$PLATFORM" == "forgejo" || "$PLATFORM" == "both" ]]; then
  install_workflows "$TARGET_DIR/.forgejo/workflows"
  WORKFLOW_DIRS+=(".forgejo/workflows/")
fi

cat <<EOF

==============================================================
SUCCESS! iOS Release Automation scaffolded successfully.
==============================================================

Next Steps:
1. Ensure your iOS project's Info.plist contains:
   <key>ITSAppUsesNonExemptEncryption</key>
   <false/>

2. Configure these Repository Secrets (GitHub & Forgejo):
   - ASC_KEY_ID: App Store Connect API Key ID (10 chars)
   - ASC_ISSUER_ID: App Store Connect Issuer UUID
   - ASC_KEY_P8_BASE64: base64-encoded AuthKey_XXXXXX.p8
   - APPLE_CERTIFICATE_P12_BASE64: base64-encoded Distribution .p12
   - APPLE_CERTIFICATE_PASSWORD: password for the .p12 certificate
   - PROVISIONING_PROFILE_BASE64: base64-encoded .mobileprovision

3. Configure these Repository Variables (or Secrets on older Forgejo):
   - ASC_APP_APPLE_ID: ${APP_ID:-"<Your numeric Apple App ID>"}
   - MACOS_RUNNER: macOS runner label (defaults to 'macos-14' if unset; set for Forgejo self-hosted macOS runners)

   - RELEASE_BLOCKER_LABELS: labels that hold an App Store release (defaults to 'bug,user-reported')
     Create the 'user-reported' label in the repository and use it for reports from users.
   - RELEASE_OVERRIDE_ACTORS: logins allowed to use release_override (empty means nobody)

4. Commit and push the created files:
   git add ${WORKFLOW_DIRS[*]} ci/
   git commit -m "ci: add iOS release automation with asc cli"
   git push origin <branch>
EOF
