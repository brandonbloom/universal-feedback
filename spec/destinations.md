# Destination resolution

Someone pastes `https://github.com/Owner/Repo/issues/42` into **To**. A composer can recognize the repository without contacting GitHub. It can show **GitHub Issues · owner/repo** and keep `ufb+github://github.com/owner/repo` in the draft. The issue number identifies the page the person came from. It does not direct a reply to issue 42.

This optional draft describes how independent composers can recognize the same address. Using it requires no changes to a website, repository, [sink](sink.md) or [tracker](tracker.md). A composer can support a subset of destinations.

## Integrations

A destination plugin is a set of matching rules. It can be built into a client. Independent authors can publish rules and examples without shipping executable code to reporters.

For each integration, document its stable identifier, display name, address patterns with examples, canonical URL syntax, and what it can do with a match. Specify which parts of the input identify the recipient, which parts may be discarded, and which inputs to reject. Include examples of matches and near misses. A host SHOULD expose the patterns grouped by integration so a person can see how an address will be interpreted.

A match carries the integration identifier, a display name and a canonical URL. The URL identifies the destination independently of the signed-in account. It MUST NOT contain credentials, report contents or authorization decisions. It is data. Recognizing a URL MUST NOT launch a handler or issue a network request.

| Integration | Example input | Canonical URL |
| --- | --- | --- |
| Email | `sam@example.org` | `mailto:sam@example.org` |
| Website | `example.org` | `https://example.org` |
| GitHub Issues | `owner/repo` | `ufb+github://github.com/owner/repo` |

The website URL identifies the origin to ask for a [site description](sink.md). The eventual POST address may differ. Keep existing schemes where they identify the destination precisely. The GitHub scheme below is a convention for exchanging addresses in UFB clients. It requires no operating system registration. Hosts decide which plugins to trust. Third-party plugins should use distinct identifiers and avoid claiming another integration’s scheme. An unknown scheme stays unresolved.

## Choosing a destination

1. Trim outer whitespace. For an explicit scheme, consider only integrations that handle it. Multiple integrations can recognize HTTPS links. A dedicated scheme such as `ufb+github` selects only its own integration.
2. Run applicable matchers locally on the address alone. Preserve the original address while the person edits it. A general website rule that discards paths is a fallback. Use its results only if no specific integration matched.
3. Collapse identical canonical URLs. Sort by integration display name, destination display name, then canonical URL. Do not use registration order to pick a recipient.
4. With no matches, keep the draft editable. With one match, the composer may select it. With several distinct matches, show the choices and require a selection. Highlighting the first row does not choose it.
5. Editing the address invalidates the selection. Restoring a saved address must not silently switch to another recipient when a plugin is missing.

Resolution establishes neither availability nor [visibility](sink.md#32-who-can-read-a-report). Inspection, authorization and [delivery](sink.md) are separate operations. A composer that recognizes an address but cannot deliver there should say so and let the person change the address or save the report. Never fall back to sending elsewhere. Preserve the separate [security reporting flow](sink.md#31-security-problems).

## GitHub Issues

The `github` integration identifies a repository’s issue tracker on GitHub.com. Its canonical address is `ufb+github://github.com/owner/repo`, with both components in lowercase ASCII. The hostname is part of the identity. No port, user information, query, fragment or additional path belongs in this address.

Accept the canonical address, `owner/repo`, and repository links starting with `https://github.com/` or `github.com/`. A repository link can also point into `issues`, `pull`, `tree`, `blob`, `releases`, `commit`, `discussions` or `actions`. Drop the page suffix, query and fragment when forming the destination. Never import issue text from a link.

Match the literal owner and repository segments before URL normalization. Reject credentials, ports, encoded names, dot segments and lookalike hosts. Owners use 1–39 ASCII letters, digits or hyphens with a letter or digit at each end. Repository names use 1–100 ASCII letters, digits, periods, underscores or hyphens. Exclude clone addresses ending in `.git`. For all three forms, exclude the following owner names regardless of case to avoid matching GitHub navigation pages.

`about`, `apps`, `collections`, `enterprise`, `explore`, `features`, `login`, `marketplace`, `notifications`, `organizations`, `orgs`, `search`, `settings`, `sponsors`, `topics`, `users`.

**Delivery.** Without access to the person’s account, a composer can open `https://github.com/owner/repo/issues/new` with the report in its `title` and `body` parameters. The person submits it there, so a composer MUST NOT say that the issue was created. It names any files that the person has to add, and never cuts a report that is too long for the address. A security problem never goes there.

Run the [shared examples](examples/destinations.json) against the GitHub matcher. Each input has an expected canonical URL or `null` for no GitHub match. Other integrations may still recognize the input. The examples exercise address parsing without repository access, a GitHub account or a UFB service.
