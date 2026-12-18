#!/bin/bash
# Ephemeral GitHub-hosted macOS runner only. Never create or revoke a developer identity.
set -euo pipefail
umask 077
: "${RUNNER_TEMP:?}" "${TEAM:?}" "${P12:?}" "${P12_PASSWORD:?}" "${PROFILE:?}"
dir="$RUNNER_TEMP/board-signing"
mkdir -p "$dir"
printf '%s' "$P12" | base64 -D > "$dir/distribution.p12"
printf '%s' "$PROFILE" | base64 -D > "$dir/app.mobileprovision"
if ! security cms -D -i "$dir/app.mobileprovision" > "$dir/profile.plist"; then
  # Restricted keychain environments may reject CMS certificate import.
  openssl pkcs7 -inform DER -in "$dir/app.mobileprovision" -print_certs |
    awk '/BEGIN CERT/{n++} n==3 {print}' > "$dir/root.pem"
  root_hash=$(openssl x509 -in "$dir/root.pem" -outform DER | shasum -a 256 | awk '{print $1}')
  [[ "$root_hash" == b0b1730ecbc7ff4505142c49f1295e6eda6bcaed7e2c68c5be91b5a11001f024 ]] || exit 1
  openssl smime -verify -inform DER -in "$dir/app.mobileprovision" -purpose any -CAfile "$dir/root.pem" -out "$dir/profile.plist"
fi
uuid=$(python3 - "$dir/profile.plist" <<'PY'
import datetime, os, plistlib, sys, uuid
with open(sys.argv[1], 'rb') as f:
    p=plistlib.load(f)
e=p['Entitlements']
if p['ExpirationDate'] <= datetime.datetime.utcnow():
    sys.exit('Expired iOS profile')
if os.environ['TEAM'] not in p['TeamIdentifier'] or e['application-identifier'] != os.environ['TEAM']+'.com.unsugaredatelier.boardapp':
    sys.exit('Wrong team or bundle ID')
if e.get('get-task-allow') or p.get('ProvisionedDevices') or p.get('ProvisionsAllDevices'):
    sys.exit('Expected an App Store distribution profile')
if 'iCloud.com.unsugaredatelier.boardapp' not in e.get('com.apple.developer.icloud-container-identifiers',[]):
    sys.exit('Missing iCloud container')
uuid.UUID(p['UUID'])
print(p['UUID'])
PY
)
keychain="$dir/signing.keychain-db"
pw=$(openssl rand -hex 32)
security create-keychain -p "$pw" "$keychain"
security set-keychain-settings -lut 5400 "$keychain"
security unlock-keychain -p "$pw" "$keychain"
security import "$dir/distribution.p12" -k "$keychain" -P "$P12_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pw" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"
security find-identity -v -p codesigning "$keychain" | grep -q 'Apple Distribution:' || exit 1
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
legacy="$HOME/Library/MobileDevice/Provisioning Profiles"
mkdir -p "$profiles" "$legacy"
cp "$dir/app.mobileprovision" "$legacy/$uuid.mobileprovision"
cp "$dir/app.mobileprovision" "$profiles/$uuid.mobileprovision"
printf 'IOS_PROFILE_UUID=%s\n' "$uuid" >> "$GITHUB_ENV"
buddy=/usr/libexec/PlistBuddy
"$buddy" -c 'Set :signingStyle manual' ci/ExportOptions.plist
"$buddy" -c 'Add :signingCertificate string Apple Distribution' ci/ExportOptions.plist
"$buddy" -c 'Add :provisioningProfiles dict' ci/ExportOptions.plist
"$buddy" -c "Add :provisioningProfiles:com.unsugaredatelier.boardapp string $uuid" ci/ExportOptions.plist
