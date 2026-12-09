#!/usr/bin/env bash
# Ship the version in project.yml to App Store review in one go. Irreversible at the last
# step (submission), so it is run by a person, not by an agent:
#
#   tools/release-update.sh            # MARKETING_VERSION / CURRENT_PROJECT_VERSION from project.yml
#   SKIP_UPLOAD=1 tools/release-update.sh   # build already processed (VALID); resume at step 2
#
# 1. make testflight  (archive, sign, export, upload, wait for processing)
# 2. create the App Store version, copying metadata from the live one
# 3. push every locale (whats-new.txt included) with docs/store/metadata/locales/push.sh
# 4. attach the build and submit for review
set -euo pipefail
cd "$(dirname "$0")/.."
APP=6801191027
VERSION="$(sed -nE 's/^ *MARKETING_VERSION: "([^"]+)"/\1/p' project.yml)"
BUILD="$(sed -nE 's/^ *CURRENT_PROJECT_VERSION: "([^"]+)"/\1/p' project.yml)"
echo "== Starlapse $VERSION ($BUILD)"

[[ "${SKIP_UPLOAD:-}" == 1 ]] || make testflight

LIVE="$(asc versions list --app "$APP" --platform IOS --limit 1 --output json \
  | python3 -c 'import sys,json; r=sys.stdin.read(); print(json.loads(r[r.find("{"):])["data"][0]["attributes"]["versionString"])')"
if [[ "$LIVE" != "$VERSION" ]]; then
  asc versions create --app "$APP" --version "$VERSION" --platform IOS --copy-metadata-from "$LIVE" --if-exists skip >/dev/null
fi
VERSION_ID="$(asc versions list --app "$APP" --platform IOS --limit 5 --output json \
  | V="$VERSION" python3 -c 'import os,sys,json; r=sys.stdin.read(); print(next(v["id"] for v in json.loads(r[r.find("{"):])["data"] if v["attributes"]["versionString"]==os.environ["V"]))')"
echo "== version id $VERSION_ID"

docs/store/metadata/locales/push.sh "$VERSION_ID"

asc review submit --app "$APP" --version-id "$VERSION_ID" --build-number "$BUILD" --wait --dry-run
asc review submit --app "$APP" --version-id "$VERSION_ID" --build-number "$BUILD" --wait --confirm
