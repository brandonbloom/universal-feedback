/** @module destination-names */
const reservedOwners = new Set([
  "settings", "orgs", "users", "search", "topics", "marketplace", "login", "notifications",
  "features", "explore", "sponsors", "collections", "enterprise", "about", "apps", "organizations",
]);
export const repositoryPages = new Set(["issues", "pull", "tree", "blob", "releases", "commit", "discussions", "actions"]);

/** Recognize a GitHub repository from its name or a link to it, without asking GitHub. */
export function matchRepository(text) {
  // Inspect the original path. URL parsing collapses dot segments and default ports.
  if (/[\s\p{Cc}]/u.test(text)) return;
  const web = /^(?:https:\/\/)?github\.com\//i.test(text);
  const canonical = /^ufb\+github:\/\/github\.com\//i.test(text);
  let path = text.replace(/^(?:(?:https|ufb\+github):\/\/)?github\.com\//i, "");
  if (web) path = path.split(/[?#]/, 1)[0];
  if (!canonical) path = path.replace(/\/$/, "");
  const [owner, repo, ...rest] = path.split("/");
  if (!/^[a-z0-9](?:[a-z0-9-]{0,37}[a-z0-9])?$/i.test(owner) || reservedOwners.has(owner.toLowerCase()) ||
      !repo || !/^[a-z0-9_.-]{1,100}$/i.test(repo) || repo === "." || repo === ".." || /\.git$/i.test(repo)) return;
  if (rest.length && (!web || !repositoryPages.has(rest[0]))) return;
  try {
    if (rest.some(part => !part || /^(?:\.|\.\.)$|[\/\\]/.test(decodeURIComponent(part)))) return;
  } catch { return; }
  const title = (owner + "/" + repo).toLowerCase();
  return { title, url: "ufb+github://github.com/" + title, page: "https://github.com/" + title };
}

/** The web page of a repository such as owner/repo, if that is one. */
export function repositoryPage(name) {
  return matchRepository(name)?.page;
}
