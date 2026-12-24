# GitHub Setup, Updates & 1-Click Feedback

## 1. Repository Configuration

Configured in `Sources/ShelfCore/ShelfConfig.swift`:
- `githubRepo`: `BenCathro/SlopShelf`, used for updates and issues
- `toolsRegistryURL`: [registry.json](../registry.json) on `main`, the Slop Store's list
- `feedbackEndpoint`: the Cloudflare Worker that files reports

Drop-in tools can be listed directly in `registry.json` at the root of `BenCathro/SlopShelf` (or moved to a dedicated tools repo later).

---

## 2. Shipping Releases & Seamless Updates

With your work merged into `main`, run:

```zsh
./scripts/release.sh <version> "<what changed, in one sentence>"
```

It runs every test, sets the version in `scripts/build.sh`, builds and signs `dist/SlopShelf.zip`, commits, tags and pushes, then publishes the GitHub Release. It stops before pushing if a test or the build fails.

- **Version numbers:** raise the last number for a fix (1.6.0 → 1.6.1) and the middle one for a feature (1.6.0 → 1.7.0).
- **What people see:** a gold update notice in the shelf, with the update button in Settings.
- **First install only:** people click **Open Anyway** once. Slop Shelf downloads later updates itself, so macOS doesn't quarantine them. Avoiding that first step would need a paid Developer ID and notarisation.
- **Direct download:** `https://github.com/BenCathro/SlopShelf/releases/latest/download/SlopShelf.zip` always gives the newest version.

### Signing certificate
Releases are signed with a self-signed certificate called **Slop Shelf** in the maintainer's login keychain. `scripts/build.sh` pins its fingerprint and stops if it is missing, or if a signature contains an email address.

- **Back it up:** Keychain Access → login → My Certificates → right-click **Slop Shelf** → Export, then keep the `.p12` file and its password in a password manager. Never commit it.
- **Why it matters:** macOS ties each user's permissions to this certificate. Signing with a new one makes everyone grant them again.
- **Building without it:** `CODESIGN_IDENTITY=- ./scripts/build.sh` makes a local-only build.

---

## 3. 1-Click Feedback → GitHub Issues

**Report Issue** sends the report to a Cloudflare Worker, which files a labelled GitHub Issue, so nobody needs a GitHub account. If the Worker can't be reached, the app shows an error and keeps what was typed. A pre-filled GitHub page opens in the browser only when no `feedbackEndpoint` is set.

Reports can include the macOS version, Mac model, displays, enabled tools and recent log lines. The home folder path and internet addresses are hidden first (`ShelfLogger.redactForSharing`). Issues are public.

### The Worker
It lives in `infra/feedback-worker/` and also passes tools submitted to the Slop Store on as pull requests. To deploy a change, run:

```zsh
./infra/feedback-worker/deploy.sh
```

It asks for a fine-grained GitHub access token for `BenCathro/SlopShelf`, with read and write access to **Issues**, **Contents** and **Pull requests**. The last two are only for tool submissions. If the Worker's address changes, update `feedbackEndpoint` in `ShelfConfig.swift`.

---

## 4. `registry.json` Format (the Slop Store's list)

```json
{
  "tools": [
    {
      "id": "pdf-shrink",
      "name": "PDF Shrink",
      "version": "1.0.0",
      "tagline": "Compress PDFs locally",
      "symbol": "doc.zipper",
      "author": "bcathro",
      "repo": "bcathro/slop-shelf-tools",
      "archiveURL": "https://github.com/bcathro/slop-shelf-tools/releases/download/pdf-shrink-v1.0.0/pdf-shrink.zip"
    }
  ]
}
```
