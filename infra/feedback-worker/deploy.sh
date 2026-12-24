#!/bin/zsh
# Interactive 1-command deploy for the Slop Shelf Cloudflare Feedback Worker.
set -euo pipefail
cd "${0:A:h}"

echo "1/3 Authenticating with Cloudflare (opens browser if needed)…"
npx --yes wrangler whoami >/dev/null 2>&1 || npx --yes wrangler login

echo ""
echo "2/3 Deploying slopshelf-feedback Worker…"
npx --yes wrangler deploy

echo ""
echo "3/3 Setting GITHUB_TOKEN secret (paste a Fine-Grained PAT with Issues, Contents and Pull requests: Read & Write on BenCathro/SlopShelf)…"
echo "    Create one at: https://github.com/settings/personal-access-tokens/new"
npx --yes wrangler secret put GITHUB_TOKEN

echo ""
echo "Done! Copy your https://slopshelf-feedback.<subdomain>.workers.dev URL into:"
echo "  Sources/ShelfCore/ShelfConfig.swift -> feedbackEndpoint"
echo "Then run ./scripts/release.sh to ship 1-click zero-login feedback to everyone."
