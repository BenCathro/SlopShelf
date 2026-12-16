// Optional 1-click Feedback → GitHub Issues proxy for Cloudflare Workers (free tier).
// Lets non-technical friends/colleagues file GitHub issues straight from Slop Shelf
// without needing a GitHub account.
//
// Secrets to configure in Cloudflare Workers:
//   GITHUB_TOKEN  = Fine-grained PAT with ONLY "Issues: Read and write" on your repo
//   GITHUB_REPO   = "BenCathro/SlopShelf"

export default {
  async fetch(request, env) {
    if (request.method !== "POST") {
      return new Response("Method Not Allowed", { status: 405 });
    }

    let payload;
    try {
      payload = await request.json();
    } catch {
      return new Response("Invalid JSON", { status: 400 });
    }

    const title = String(payload.title || "User Feedback").slice(0, 140);
    const body = String(payload.body || "").slice(0, 12000);
    const category = String(payload.category || "bug");
    const allowedLabels = new Set(["bug", "enhancement", "tool-request", "feedback"]);
    const label = allowedLabels.has(category) ? category : "feedback";

    if (!body.trim()) {
      return new Response("Empty feedback", { status: 400 });
    }

    const ghResp = await fetch(`https://api.github.com/repos/${env.GITHUB_REPO}/issues`, {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${env.GITHUB_TOKEN}`,
        "Accept": "application/vnd.github+json",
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
      return new Response(`GitHub API error: ${errText}`, { status: 502 });
    }

    const issue = await ghResp.json();
    return Response.json({
      ok: true,
      number: issue.number,
      url: issue.html_url,
    });
  },
};
