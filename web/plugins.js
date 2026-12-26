/** @module plugins */

const mailbox = /^(?=.{1,64}@)[A-Za-z0-9_+-]+(?:\.[A-Za-z0-9_+-]+)*@(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$/;

/** Require one ASCII mailbox with no display name or header syntax. */
export function validateMailbox(email) {
  if (typeof email !== "string" || email.length > 254 || !mailbox.test(email))
    throw Error("Enter an email address, such as sam@example.org.");
  return email;
}

/** The mailbox this text names, if it is complete. */
export function typedMailbox(text) {
  try {
    return validateMailbox(text.trim().replace(/^mailto:/i, ""));
  } catch { /* Not finished, or a website. */ }
}

const reservedOwners = new Set([
  "settings", "orgs", "users", "search", "topics", "marketplace", "login", "notifications",
  "features", "explore", "sponsors", "collections", "enterprise", "about", "apps", "organizations",
]);
const repositoryPages = new Set(["issues", "pull", "tree", "blob", "releases", "commit", "discussions", "actions"]);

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

function website(text) {
  if (text.includes("@") || /\s/.test(text)) return;
  try {
    const site = new URL(text.includes("://") ? text : "https://" + text);
    if (!["https:", "http:"].includes(site.protocol) || site.username || site.password) return;
    if (!text.includes("://") && !site.hostname.includes(".") && site.hostname !== "localhost") return;
    return { title: site.host, url: site.origin };
  } catch { /* Still typing. */ }
}

/**
 * The kinds of place a report can go. This is code of the composer's own. What others
 * publish about a kind of address is only its matching rules, as in spec/destinations.md.
 *
 * - match(text) recognizes an address without asking anyone. It returns a title and a canonical url.
 * - place(match) makes a destination from that, if nobody has to be asked where feedback goes.
 * - delivery is how a report gets there. Without it, the composer recognizes the place and offers to save.
 *   takes(place) says whether a destination is of this kind. name and recipient describe one, and
 *   address gives its canonical url. action, icon and ask are the words for the button and the check
 *   before it, and past is for a history. learns is what the receiver finds out about the person. leaves means that
 *   another app or page takes over, signs that a signature goes along, and quiet that nobody has to
 *   be told who can read it.
 *   deliver(place, report, { signature, opening, stored }) returns { said } to tell the person what
 *   is left to do, or { receipt } once the report has arrived.
 */
export const destinationPlugins = [
  {
    id: "email", name: "Email", scheme: "mailto",
    icon: "M2 4h16v12H2z M2 4l8 6 8-6",
    patterns: ["name@example.org", "mailto:name@example.org"],
    match(text) {
      const title = typedMailbox(text);
      if (title) return { title, url: "mailto:" + title };
    },
    place: ({ title }) => ({ email: title }),
    delivery: {
      takes: place => Boolean(place.email),
      name: place => place.email,
      recipient: place => place.email,
      action: "Open email", icon: "mail", ask: name => `Email ${name}?`, past: "Opened an email to",
      learns: "Your email address", quiet: true, signs: true, leaves: true,
      async deliver({ email }, report, { signature, opening }) {
        const { openEmail } = await import("./mail.js");
        const said = await openEmail({ to: email, report, signature });
        opening?.();
        return { said };
      },
    },
  },
  {
    id: "github", name: "GitHub Issues", scheme: "ufb+github",
    // GitHub’s mark, from its MIT-licensed Octicons.
    solid: true, icon: "M8.61 13.74C6.29 13.46 4.66 11.79 4.66 9.63C4.66 8.75 4.97 7.8 5.5 7.17C5.27 6.59 5.31 5.36 5.57 4.85C6.27 4.76 7.22 5.13 7.78 5.64C8.45 5.43 9.16 5.32 10.02 5.32C10.88 5.32 11.58 5.43 12.22 5.62C12.76 5.13 13.73 4.76 14.43 4.85C14.68 5.32 14.71 6.55 14.48 7.15C15.04 7.82 15.34 8.72 15.34 9.63C15.34 11.79 13.71 13.43 11.35 13.73C11.95 14.11 12.35 14.96 12.35 15.92L12.35 17.75C12.35 18.28 12.79 18.58 13.32 18.37C16.5 17.15 19 13.97 19 10.03C19 5.06 14.96 1 9.98 1C5.01 1 1 5.06 1 10.03C0.99 11.86 1.55 13.63 2.59 15.13C3.63 16.62 5.11 17.76 6.82 18.38C7.29 18.56 7.75 18.24 7.75 17.77L7.75 16.36C7.5 16.47 7.19 16.54 6.91 16.54C5.75 16.54 5.06 15.91 4.57 14.73C4.38 14.25 4.16 13.97 3.76 13.92C3.55 13.9 3.48 13.81 3.48 13.71C3.48 13.5 3.83 13.34 4.18 13.34C4.69 13.34 5.13 13.66 5.59 14.31C5.94 14.82 6.31 15.04 6.75 15.04C7.19 15.04 7.47 14.89 7.87 14.48C8.17 14.18 8.4 13.92 8.61 13.74z",
    patterns: ["owner/repo", "github.com/owner/repo", "https://github.com/owner/repo",
      ...Array.from(repositoryPages, page => "github.com/owner/repo/" + page),
      "ufb+github://github.com/owner/repo"],
    match: matchRepository,
    place: ({ title }) => ({ github: title }),
    delivery: {
      takes: place => Boolean(place.github),
      name: place => place.github,
      recipient: place => "https://github.com/" + place.github,
      address: place => "ufb+github://github.com/" + place.github.toLowerCase(),
      action: "Open issue", icon: "send", ask: name => `Open an issue on ${name}?`, past: "Opened an issue on",
      learns: "Your GitHub account", leaves: true,
      async deliver({ github }, report, { opening }) {
        const { openIssue } = await import("./issue.js");
        return { said: await openIssue({ repository: github, report, opening }) };
      },
    },
  },
  {
    id: "website", name: "Website", scheme: "https", fallback: true,
    // The plug from UFB's own mark.
    icon: "M6.7 1L13.3 1L13.3 5.2L6.7 5.2zM4.8 5.8L15.2 5.8L15.2 15.2L14.2 16.2L10.5 16.2L7.3 19L7.3 16.2L5.8 16.2L4.8 15.2zM7.9 3.8L9.2 3.8L9.2 2.4L7.9 2.4zM10.8 3.8L12.1 3.8L12.1 2.4L10.8 2.4zM6.9 10.3L13.1 10.3L13.1 9.1L6.9 9.1zM6.9 12.8L10.8 12.8L10.8 11.6L6.9 11.6z", solid: true,
    patterns: ["example.org", "https://example.org/page"],
    match: website,
    // The host asks the site where its feedback goes, so an address alone is not a place yet.
    delivery: {
      takes: place => Boolean(place.url ?? place.send),
      name: place => new URL(place.origin ?? place.url, location.origin).host,
      recipient: place => new URL(place.url ?? place.send.url, location.origin).href,
      action: "Send", icon: "send", ask: name => `Send to ${name}?`, past: "Sent to",
      async deliver(place, report, { stored }) {
        const { sendReport } = await import("./sink.js");
        return { receipt: await sendReport({ send: { ...place, url: new URL(place.url, location.origin).href } }, report, {
          transport: place.transport, stored,
        }) };
      },
    },
  },
];

/** Local candidates only. The host still checks website permissions and discovers the sink. */
export function resolveDestinations(input, registry = destinationPlugins) {
  const text = input.trim();
  if (!text) return [];
  const scheme = /^(mailto|ufb\+[^:]*):/i.exec(text)?.[1].toLowerCase();
  const matches = [];
  for (const plugin of registry) {
    if (scheme && plugin.scheme !== scheme) continue;
    const match = plugin.match(text);
    if (match) matches.push({ plugin, ...match });
  }
  const compare = (a, b) => a < b ? -1 : a > b ? 1 : 0;
  const specific = matches.filter(item => !item.plugin.fallback);
  const choices = specific.length ? specific : matches;
  choices.sort((a, b) => compare(a.plugin.name, b.plugin.name) || compare(a.title, b.title) ||
    compare(a.url, b.url) || compare(a.plugin.id, b.plugin.id));
  const seen = new Set();
  return choices.filter(({ url }) => !seen.has(url) && seen.add(url));
}

/** The destination this address names, unless a website has to be asked first. */
export function typedPlace(text) {
  const matches = resolveDestinations(text);
  return matches.length === 1 ? matches[0].plugin.place?.(matches[0]) : undefined;
}

/** How a report gets to this destination. A site or an app's own address is the usual kind. */
export function deliveryFor(place) {
  return (destinationPlugins.find(({ delivery }) => place && delivery?.takes(place)) ??
    destinationPlugins.find(({ id }) => id === "website")).delivery;
}

/** The kind of place that a destination or its canonical address belongs to. */
export function pluginFor(place) {
  if (typeof place === "string") return resolveDestinations(place)[0]?.plugin;
  const delivery = deliveryFor(place);
  return destinationPlugins.find(plugin => plugin.delivery === delivery);
}
