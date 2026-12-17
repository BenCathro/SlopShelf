// Slop Shelf Cloudflare Worker:
//   POST /               -> 1-click Feedback / Bug / Feature GitHub Issues (supports optional `toolID` -> `tool:<id>` label)
//   GET  /tool-issues    -> Fetches open GitHub Issues for `tool:<id>` (works while BenCathro/SlopShelf is private!)
//   POST /submit-tool    -> Option B: Creates a branch `submissions/<id>-<ts>`, commits `community-tools/<id>/*`, and opens a GitHub PR
//
// Required Worker secrets:
//   npx wrangler secret put GITHUB_TOKEN
//   Fine-grained GitHub PAT on BenCathro/SlopShelf with:
//     - Issues: Read & Write
//     - Contents: Read & Write         (for /submit-tool branches & commits)
//     - Pull requests: Read & Write    (for /submit-tool PRs)

const ALLOWED_LABELS = new Set(["bug", "enhancement", "tool-request", "feedback"]);
const SAFE_TOOL_ID_RE = /^[a-z0-9][a-z0-9_-]{0,47}$/;
const MAX_SUBMISSION_FILES = 40;
const MAX_TOTAL_B64_CHARS = 2_200_000; // ~1.6 MB raw

function ghHeaders(env) {
  return {
    Authorization: `Bearer ${env.GITHUB_TOKEN}`,
    Accept: "application/vnd.github+json",
    "X-GitHub-Api-Version": "2022-11-28",
    "User-Agent": "SlopShelf-Worker",
    "Content-Type": "application/json",
  };
}

function sanitizeToolID(raw) {
  if (typeof raw !== "string") return null;
  const clean = raw.toLowerCase().replace(/[^a-z0-9_-]/g, "").slice(0, 48);
  return SAFE_TOOL_ID_RE.test(clean) ? clean : null;
}

function sanitizeRelPath(raw) {
  if (typeof raw !== "string") return null;
  const cleaned = raw.replace(/^\/+/, "").trim();
  if (!cleaned || cleaned.includes("..") || cleaned.includes("\\") || cleaned.startsWith(".")) {
    return null;
  }
  return cleaned;
}

async function handleFeedback(request, env) {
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
  const toolID = sanitizeToolID(payload.toolID);

  if (!body) {
    return Response.json({ ok: false, error: "Feedback body cannot be empty" }, { status: 400 });
  }

  const labels = [label, "from-app"];
  if (toolID) labels.push(`tool:${toolID}`);

  const ghResp = await fetch(`https://api.github.com/repos/${env.GITHUB_REPO}/issues`, {
    method: "POST",
    headers: ghHeaders(env),
    body: JSON.stringify({ title, body, labels }),
  });

  if (!ghResp.ok) {
    const errText = await ghResp.text();
    return Response.json({ ok: false, error: `GitHub API (${ghResp.status}): ${errText.slice(0, 300)}` }, { status: 502 });
  }

  const issue = await ghResp.json();
  return Response.json({ ok: true, number: issue.number, url: issue.html_url });
}

async function handleToolIssues(url, env) {
  const toolID = sanitizeToolID(url.searchParams.get("tool"));
  if (!toolID) {
    return Response.json({ ok: false, error: "Missing or invalid 'tool' parameter" }, { status: 400 });
  }

  const apiURL = `https://api.github.com/repos/${env.GITHUB_REPO}/issues?labels=${encodeURIComponent(`tool:${toolID}`)}&state=open&per_page=20`;
  const ghResp = await fetch(apiURL, { headers: ghHeaders(env) });
  if (!ghResp.ok) {
    const errText = await ghResp.text();
    return Response.json({ ok: false, error: `GitHub API (${ghResp.status}): ${errText.slice(0, 200)}` }, { status: 502 });
  }

  const raw = await ghResp.json();
  const issues = (Array.isArray(raw) ? raw : [])
    .filter((i) => !i.pull_request)
    .map((i) => ({
      number: i.number,
      title: String(i.title || ""),
      body: String(i.body || "").slice(0, 2000),
      url: String(i.html_url || ""),
      createdAt: String(i.created_at || ""),
      labels: (i.labels || []).map((l) => String(l.name || "")).filter(Boolean),
    }));

  return Response.json({ ok: true, toolID, issues });
}

async function handleSubmitToolPR(request, env) {
  let payload;
  try {
    payload = await request.json();
  } catch {
    return Response.json({ ok: false, error: "Invalid JSON payload" }, { status: 400 });
  }

  const toolID = sanitizeToolID(payload.toolID);
  if (!toolID) {
    return Response.json({ ok: false, error: "Invalid toolID (use lowercase letters, numbers, hyphens)" }, { status: 400 });
  }

  const name = String(payload.name || toolID).trim().slice(0, 80);
  const version = String(payload.version || "1.0.0").trim().slice(0, 32);
  const tagline = String(payload.tagline || "").trim().slice(0, 200);
  const author = String(payload.author || "Slop Shelf Creator").trim().slice(0, 80);
  const summary = String(payload.summary || "").trim().slice(0, 2000);
  const closesIssue = Number.isInteger(payload.closesIssue) && payload.closesIssue > 0 ? payload.closesIssue : null;
  const files = Array.isArray(payload.files) ? payload.files : [];

  if (files.length === 0 || files.length > MAX_SUBMISSION_FILES) {
    return Response.json({ ok: false, error: `Submission must include 1..${MAX_SUBMISSION_FILES} files.` }, { status: 400 });
  }

  let totalB64 = 0;
  const normalizedFiles = [];
  for (const f of files) {
    const relPath = sanitizeRelPath(f?.path);
    const content = typeof f?.content === "string" ? f.content : "";
    if (!relPath || !content) {
      return Response.json({ ok: false, error: `Invalid file entry: ${String(f?.path || "unknown")}` }, { status: 400 });
    }
    totalB64 += content.length;
    if (totalB64 > MAX_TOTAL_B64_CHARS) {
      return Response.json({ ok: false, error: "Submission exceeds maximum total size (~1.5 MB)." }, { status: 413 });
    }
    normalizedFiles.push({
      path: `community-tools/${toolID}/${relPath}`,
      content,
      encoding: f?.encoding === "utf-8" ? "utf-8" : "base64",
    });
  }

  const headers = ghHeaders(env);
  const repoAPI = `https://api.github.com/repos/${env.GITHUB_REPO}`;

  // 1. Resolve default branch & HEAD commit SHA
  const repoResp = await fetch(repoAPI, { headers });
  if (!repoResp.ok) {
    return Response.json({ ok: false, error: `Couldn't read repo metadata (${repoResp.status})` }, { status: 502 });
  }
  const repoMeta = await repoResp.json();
  const defaultBranch = repoMeta.default_branch || "main";

  const refResp = await fetch(`${repoAPI}/git/ref/heads/${encodeURIComponent(defaultBranch)}`, { headers });
  if (!refResp.ok) {
    return Response.json({ ok: false, error: `Couldn't read ${defaultBranch} ref (${refResp.status})` }, { status: 502 });
  }
  const baseCommitSHA = (await refResp.json()).object.sha;

  const commitResp = await fetch(`${repoAPI}/git/commits/${baseCommitSHA}`, { headers });
  if (!commitResp.ok) {
    return Response.json({ ok: false, error: `Couldn't read base commit (${commitResp.status})` }, { status: 502 });
  }
  const baseTreeSHA = (await commitResp.json()).tree.sha;

  // 2. Create Git blobs for each submitted file
  const treeItems = [];
  for (const file of normalizedFiles) {
    const blobResp = await fetch(`${repoAPI}/git/blobs`, {
      method: "POST",
      headers,
      body: JSON.stringify({ content: file.content, encoding: file.encoding }),
    });
    if (!blobResp.ok) {
      const t = await blobResp.text();
      return Response.json({ ok: false, error: `Blob upload failed (${blobResp.status}): ${t.slice(0, 200)}` }, { status: 502 });
    }
    const blob = await blobResp.json();
    const isScript = /\.(py|sh|zsh|rb|command)$/i.test(file.path);
    treeItems.push({
      path: file.path,
      mode: isScript ? "100755" : "100644",
      type: "blob",
      sha: blob.sha,
    });
  }

  // 3. Create tree + commit + branch
  const treeResp = await fetch(`${repoAPI}/git/trees`, {
    method: "POST",
    headers,
    body: JSON.stringify({ base_tree: baseTreeSHA, tree: treeItems }),
  });
  if (!treeResp.ok) {
    const t = await treeResp.text();
    return Response.json({ ok: false, error: `Tree creation failed (${treeResp.status}): ${t.slice(0, 200)}` }, { status: 502 });
  }
  const newTreeSHA = (await treeResp.json()).sha;

  const commitMsg = `Slop Store submission: ${name} v${version} (${toolID})`;
  const newCommitResp = await fetch(`${repoAPI}/git/commits`, {
    method: "POST",
    headers,
    body: JSON.stringify({
      message: commitMsg,
      tree: newTreeSHA,
      parents: [baseCommitSHA],
    }),
  });
  if (!newCommitResp.ok) {
    const t = await newCommitResp.text();
    return Response.json({ ok: false, error: `Commit creation failed (${newCommitResp.status}): ${t.slice(0, 200)}` }, { status: 502 });
  }
  const newCommitSHA = (await newCommitResp.json()).sha;

  const branchName = `submissions/${toolID}-${Date.now()}`;
  const createRefResp = await fetch(`${repoAPI}/git/refs`, {
    method: "POST",
    headers,
    body: JSON.stringify({ ref: `refs/heads/${branchName}`, sha: newCommitSHA }),
  });
  if (!createRefResp.ok) {
    const t = await createRefResp.text();
    return Response.json({ ok: false, error: `Branch creation failed (${createRefResp.status}): ${t.slice(0, 200)}` }, { status: 502 });
  }

  // 4. Open Pull Request on BenCathro/SlopShelf
  const prBodyLines = [
    `### Slop Store Submission: **${name}** (\`${toolID}\` v${version})`,
    tagline ? `> ${tagline}` : "",
    "",
    `- **Submitted by:** ${author}`,
    `- **Files:** ${normalizedFiles.length}`,
    summary ? `\n### Notes\n${summary}` : "",
    closesIssue ? `\nCloses #${closesIssue}` : "",
    "\n---\n*Submitted directly from Sloppr. Merging this PR automatically packages the tool and updates `registry.json`.*",
  ].filter(Boolean);

  const prResp = await fetch(`${repoAPI}/pulls`, {
    method: "POST",
    headers,
    body: JSON.stringify({
      title: `[Slop Store] ${name} v${version}`,
      head: branchName,
      base: defaultBranch,
      body: prBodyLines.join("\n"),
    }),
  });
  if (!prResp.ok) {
    const t = await prResp.text();
    return Response.json({ ok: false, error: `PR creation failed (${prResp.status}): ${t.slice(0, 250)}` }, { status: 502 });
  }
  const pr = await prResp.json();

  // Best-effort label tagging (`tool-submission`, `tool:<id>`)
  await fetch(`${repoAPI}/issues/${pr.number}/labels`, {
    method: "POST",
    headers,
    body: JSON.stringify({ labels: ["tool-submission", `tool:${toolID}`] }),
  }).catch(() => {});

  return Response.json({
    ok: true,
    number: pr.number,
    url: pr.html_url,
    branch: branchName,
  });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";

    if (!env.GITHUB_TOKEN || !env.GITHUB_REPO) {
      return Response.json({ ok: false, error: "Worker secrets not configured" }, { status: 500 });
    }

    if (request.method === "GET" && path === "/") {
      return Response.json({ ok: true, service: "slopshelf-feedback", repo: env.GITHUB_REPO });
    }
    if (request.method === "GET" && path === "/tool-issues") {
      return handleToolIssues(url, env);
    }
    if (request.method === "POST" && path === "/submit-tool") {
      return handleSubmitToolPR(request, env);
    }
    if (request.method === "POST" && path === "/") {
      return handleFeedback(request, env);
    }

    return Response.json({ ok: false, error: "Not Found" }, { status: 404 });
  },
};
