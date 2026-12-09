#!/usr/bin/env bash
# Sync the add-on's app/ tree from the sources it packages: server/bdzbridge and web/.
# The HA add-on build context is only the addon/ folder, so the server package and the
# web app must live inside it. Run this after changing server/ or web/, and commit the
# result together with the source change. Never edit addon/app/ by hand.
set -euo pipefail
cd "$(dirname "$0")/.."

rm -rf addon/app
mkdir -p addon/app/server addon/app/web

# Server package (the API + recorder client). Tests and the EW510 probe script stay out.
cp -r server/bdzbridge addon/app/server/bdzbridge
find addon/app/server -name __pycache__ -type d -prune -exec rm -rf {} +

# Web app sources the Dockerfile's node stage builds (dist is built in the image).
cp web/package.json web/package-lock.json web/index.html web/vite.config.js addon/app/web/
cp -r web/src addon/app/web/src
if [ -d web/public ]; then cp -r web/public addon/app/web/public; fi

echo "synced: $(find addon/app -type f | wc -l) files"
