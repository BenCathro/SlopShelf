# GitHub Setup, Updates & 1-Click Feedback

## 1. Repository Configuration

Configured in `Sources/ShelfCore/ShelfConfig.swift`:
```swift
public static let githubRepo = "BenCathro/SlopShelf"
public static let toolsRegistryURL = URL(string: "https://raw.githubusercontent.com/BenCathro/SlopShelf/main/registry.json")!
```
Drop-in tools can be listed directly in `registry.json` at the root of `BenCathro/SlopShelf` (or moved to a dedicated tools repo later).

---

## 2. Shipping Releases & Seamless Updates

1. Bump `VERSION` in `scripts/build.sh` and `Info.plist`.
2. Run `./scripts/build.sh` to create `dist/SlopShelf.zip`.
3. Create a GitHub Release tagged `v1.0.0` (matching `VERSION`) and upload `dist/SlopShelf.zip`.
4. Friends & colleagues get an automatic update banner inside the Shelf. Because Slop Shelf downloads updates itself via `URLSession`, macOS does **not** re-quarantine updated builds — friends only need to click "Open Anyway" once on their very first install (until/unless you add a paid Developer ID + notarization).

---

### Signing certificate
Releases are signed with a self-signed certificate called **Slop Shelf** in the maintainer's login keychain. `scripts/build.sh` pins its fingerprint and stops if it is missing, or if a signature contains an email address.

- **Back it up:** Keychain Access → login → My Certificates → right-click **Slop Shelf** → Export, then keep the `.p12` file and its password in a password manager. Never commit it.
- **Why it matters:** macOS ties each user's permissions to this certificate. Signing with a new one makes everyone grant them again.
- **Building without it:** `CODESIGN_IDENTITY=- ./scripts/build.sh` makes a local-only build.

---

## 3. 1-Click Feedback → GitHub Issues

Slop Shelf's **Report Issue / Feedback** button works in two modes:

### Mode A: Immediate Zero-Setup (Default)
- If `ShelfConfig.feedbackEndpoint` is `nil`, clicking **Report Issue** opens a pre-filled `https://github.com/<your-user>/slop-shelf/issues/new?...` page with macOS version, Apple Silicon model, display info, enabled tools, and redacted recent logs already populated.

### Mode B: True 1-Click Inside the App (No GitHub Login Needed for Coworkers)
Deploy the 40-line Cloudflare Worker in [docs/feedback-worker.js](feedback-worker.js) on Cloudflare's free tier:
1. Create a fine-grained GitHub Personal Access Token scoped **only** to `Issues: Read & Write` on `<your-user>/slop-shelf`.
2. Deploy `docs/feedback-worker.js` to Cloudflare Workers with secrets `GITHUB_TOKEN` and `GITHUB_REPO`.
3. Set `ShelfConfig.feedbackEndpoint` to your Worker URL.
4. Now any friend or coworker can click **Report Issue → Send** inside Slop Shelf and it immediately creates a labelled GitHub Issue with full diagnostics — no GitHub account required!

---

## 4. `registry.json` Format (for `+` GitHub Tool Browser)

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
