// Slop Shelf 1-Click Feedback → GitHub Issues Cloudflare Worker.
// Lets friends and colleagues without GitHub accounts submit bugs/ideas straight from the Shelf.
//
// Required Worker secret:
//   npx wrangler secret put GITHUB_TOKEN
//   (Fine-grained GitHub PAT scoped ONLY to Issues: Read & Write on BenCathro/SlopShelf)

const ALLOWED_LABELS = new Set(["bug", "enhancement", "tool-request", "feedback"]);

export default {
  async fetch(request, env) {
    if (request.method === "GET") {
      return Response.json({ ok: true, service: "slopshelf-feedback", repo: env.GITHUB_REPO });
    }

    if (request.method !== "POST") {
      return Response.json({ ok: false, error: "Method Not Allowed" }, { status: 405 });
    }

    if (!env.GITHUB_TOKEN || !env.GITHUB_REPO) {
      return Response.json({ ok: false, error: "Worker secrets not configured" }, { status: 500 });
    }

    let payload;
    try {
      payload = await request.json();
    } catch {
      return Response.json({ ok: false, error: "Invalid JSON payload" }, { status: 400 });
    }

    const title = String(payload.title || "Feedback from Slop Shelf").trim().slice(0, 140);
    const body = String(payload.body || "").trim().slice(0, 14000);
    const category = String(payload.category || "feedback").toLowerCase();
    const label = ALLOWED_LABELS.has(category) ? category : "feedback";

    if (!body) {
      return Response.json({ ok: false, error: "Feedback body cannot be empty" }, { status: 400 });
    }

    const ghResp = await fetch(`https://api.github.com/repos/${env.GITHUB_REPO}/issues`, {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${env.GITHUB_TOKEN}`,
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "SlopShelf-Feedback-Worker",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        title,
        body,
        labels: [label, "from-app"],
      }),
    });

    if (!ghResp.ok) {
      const errText = await ghResp.text();
      return Response.json({ ok: false, error: `GitHub API (${ghResp.status}): ${errText.slice(0, 300)}` }, { status: 502 });
    }

    const issue = await ghResp.json();
    return Response.json({
      ok: true,
      number: issue.number,
      url: issue.html_url,
    });
  },
};
