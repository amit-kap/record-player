#!/bin/bash
# Deploys the landing page (landing/v3) as Cloudflare Workers static assets,
# Worker "record-player", served at https://record-player.amitkap.com (wrangler.jsonc).
# The DMG is not part of the site: the download buttons fetch the newest GitHub
# release (scripts/release.sh --publish). .assetsignore keeps the README out.
#
#   scripts/deploy-site.sh
#
# Needs, once per Mac: `npx wrangler login` (opens the browser).
set -euo pipefail
cd "$(dirname "$0")/.."
npx --yes wrangler@4 deploy
