# Destination discovery

**Being replaced.** The [sink spec](sink.html) is the new format. This page describes what the SDKs, apps and receivers use until they move to it.

A **destination** is an address for feedback. A **tracker** is an optional way to check a submission later. A site can accept feedback without exposing a tracker, history, or any details of what happens after delivery.

Discovery does not establish trust or promise a private audience. See the [proposal for audience and forwarding disclosures](vision.html#trust-and-audience).

If you already know the exact submission URL and method, use them directly. To find a destination from a domain or the page open in a browser, fetch the site's public description.

## Publish a send-only destination

Serve `GET https://example.org/.well-known/ufb.json` as `application/json`. This example advertises a simple [form](delivery.html#form) for text and files. A site that accepts only text can omit `"files"` from the list.

```json
{
  "$schema": "https://brandonbloom.github.io/universal-feedback/spec/2026.12.20/destination.schema.json",
  "organization": "Example Labs",
  "name": "Website feedback",
  "sendChecks": [
    {
      "id": "layout-screenshot",
      "whenContains": "layout",
      "ifMissing": "image",
      "message": "A screenshot can help us reproduce layout problems."
    }
  ],
  "delivery": [
    {
      "method": "form",
      "url": "/feedback",
      "accepts": ["text", "files"],
      "maxBodyBytes": 8388608,
      "auth": "none"
    }
  ]
}
```

The `$schema` URL identifies the exact draft and points editors to its [JSON Schema](spec/2026.12.20/destination.schema.json). The GitHub Pages address is provisional. The versioned schema is also included in the offline handbook. Clients compare the full URL locally without fetching it.

This draft uses the [well-known URI convention](https://www.rfc-editor.org/rfc/rfc8615.html). The suffix is a project proposal. Review registration before public standardization.

<h2 id="email">Email destinations</h2>

A site without a submission server can publish a single mailbox in `/.well-known/ufb.json`.

```json
{
  "$schema": "https://brandonbloom.github.io/universal-feedback/spec/2026.12.20/destination.schema.json",
  "email": "feedback@example.org"
}
```

Use a plain address, without a display name, `mailto:` prefix, extra recipients or header parameters. The schema accepts a conservative ASCII subset, including plus tags. Show the address in **To** even when the site also supplies a friendly name.

Use `email` only when the `delivery` key is absent. If both are present, use the server routes. An empty list, unsupported method, failed upload or sign-in problem must never switch a report to email. Clients without [email delivery](delivery.html#email-delivery) can offer **Save bundle**.

## Name the destination

Use the optional top-level `organization` for the team or company and `name` for the destination. Each label applies to every method in the description. Publish 1–80 Unicode scalar values with no surrounding whitespace. Exclude control characters (U+0000–001F and U+007F–009F), line and paragraph separators, and bidirectional controls (U+061C, U+200E–200F, U+202A–202E and U+2066–2069).

Show these labels as isolated plain text alongside the actual delivery URL. The site supplies both labels. Never use them to establish trust, choose a route or skip Send checks. Clients can trim surrounding whitespace and ignore invalid labels independently. Fall back to the URL when labels are absent.

## Say who can read reports and what helps

Three optional top-level fields come from the [sink spec](sink.html). A standalone composer, such as the [browser extension](extension.html), uses them.

- `audience` is `public` or `private`. The composer shows it beside the address, and says so if it is missing.
- `privacy` links to your privacy policy.
- `form` asks for [details](web.html#form). The composer shows it when your destination accepts files, because answers travel in `details.json`.

<h2 id="send-checks">Send checks</h2>

The example above warns when the message mentions “layout” and the reporter has included no image. Adding a screenshot clears the warning. A suggested screenshot counts only after the reporter includes it.

A destination can publish up to 16 optional rules in `sendChecks`. They apply to every delivery method in this description. SDK callers can also supply local rules without publishing a description.

| Field | Meaning |
|---|---|
| `id` | A stable name within this list. Start with a lowercase ASCII letter. Use up to 48 lowercase letters, digits or hyphens in total. |
| `whenContains` | Optional literal substring of the message, up to 64 Unicode scalar values. Match ASCII letters case-insensitively. Omit to check every draft. |
| `ifMissing` | Warn if the message is blank (`message`), no file is included (`file`), or no included file has the requested media type prefix (`image` for `image/`, `video` for `video/`). |
| `message` | Plain text to display, up to 200 Unicode scalar values. Identify the destination as the source. |

Use a single nonblank line for each text field. Exclude ASCII controls, DEL, next line (U+0085), line separator (U+2028) and paragraph separator (U+2029). Ignore a malformed rule, including one with unknown fields. Use the first valid occurrence of each ID within a list. Ignore an oversized list. A bad advisory rule must not prevent delivery.

Evaluate locally against the outgoing message and selected media types. Keep local checks first and destination checks separate, even if their IDs match. Discard destination rules when switching sites. A rule cannot run code, inspect file contents, collect evidence, contact the destination or grant consent. Never render its text as markup. The reporter can cancel to edit or continue without changes. See [draft suggestions](builder.html#suggestions).

<h2 id="routing">Choose a destination locally</h2>

A reporter who opens feedback on a site should see where that site accepts reports. A saved draft about another site must never inherit the open tab’s destination. Use this order when choosing where to send.

1. **Retry.** Keep the exact destination, signed-in account and report ID together. If that route is unavailable, preserve the draft and offer a retry or export.
2. **Existing draft.** Honor the reporter’s choice for that draft. If the app did not retain a recipient, ask for one before sending.
3. **New draft.** Use a local preference scoped to this context. In a browser, look up the active site when the reporter opens the extension. In a native app, offer the configured collector or a destination the reporter chose for this context.
4. **No compatible destination.** Keep the report local. Offer a manual choice or **Save bundle**.

Show the actual recipient beside **Send**. Treat changes of scheme, host, port, path or account as a new route. A site can suggest a route but cannot give itself permission to receive a screenshot. Use [Send checks](discovery.html#send-checks) to call out unfamiliar recipients, sensitive attachments or a changed destination. Let the reporter return to the draft without losing work. Never transfer credentials or site-specific rules to a different recipient.

## Resolve a site

1. Treat a bare domain as HTTPS. For a page URL keep its exact origin, including a non-default port. Discard the path, query and fragment. Never try a parent domain. Allow HTTP only for loopback testing.
2. Fetch `/.well-known/ufb.json` when the reporter asks to find a destination or opens feedback for that site. Omit credentials, referrer and report data. The request itself reveals a visit to the site. Reject redirects, responses over 32 KiB and unknown schema URLs.
3. If `delivery` is absent, check for an [email destination](#email). Otherwise read `delivery` in preference order. Skip unknown methods. Each URL must be a root-relative path or an absolute URL on the same origin. Reject credentials, queries and fragments. Cross-origin delegation needs a separate trust design.
4. Show the resolved destination and method. Verify that the method accepts all selected content before sending. An unavailable site, missing method or unsupported sign-in must leave the draft intact. Never silently drop a file or send to a fallback address.

For `form`, the URL is the exact POST target and `maxBodyBytes` bounds the entire encoded request. For `resumable`, the URL is the API base. Read its [capabilities](delivery.html#resumable) and append `/submissions` to create a submission. Neither method requires a bundle upload.

## UFB documentation trial

The [UFB documentation site](https://www.brandonbloom.name/universal-feedback/) shares its host with other projects. It advertises a [project description](https://www.brandonbloom.name/universal-feedback/.well-known/ufb.json) using a relative `<link rel="ufb" type="application/json">` in the page head. The advertised resumable delivery address is `http://127.0.0.1:57704/ufb`. That points to the **reader's own machine**. A visitor without the local collector can still save a bundle. Sending to a local collector does not send anything to the site owner.

For a direct send, the [docs composer](start.html) and browser extension use a separate write-only form at `http://127.0.0.1:57704/ufb/form`. The [local collector](receiver.html) must opt in with `-docs-feedback`. Only **Send** contacts the collector. The form allows up to 8 MiB including encoding. Save a bundle for larger files or to preserve collector profiles.

This is a temporary exception for this project. Keep ordinary discovery origin-wide and same-origin. A client testing the exception must restrict it to the exact documentation site, project path and local endpoint. The documentation is moving to `https://ufb.brandonbloom.name/`, so UFB’s own tools accept both addresses. Show the destination before delivery. Never automatically probe a local service based on instructions from a website. See the [release checklist](review.html#release-checklist).

## Authorization and tracking

Each endpoint declares its own authorization requirements. For example, a site can accept guest reports and require sign-in to track them. Add this optional top-level member to the example above.

```json
{
  "tracker": {
    "url": "/my-feedback",
    "auth": "oauth2",
    "resourceMetadata": "/.well-known/oauth-protected-resource/my-feedback"
  }
}
```

`none` permits an unauthenticated request. `oauth2` requires a separate authorization flow. The metadata URL identifies [OAuth protected resource metadata](https://www.rfc-editor.org/rfc/rfc9728.html). The discovery document never carries tokens or client secrets. A report ID or receipt grants no access. Separate submission, tracking, reply and deletion permissions.

The Web SDK recognizes OAuth requirements. The app stops before sending to a protected endpoint. Sign-in, client registration and scope names remain open. The proposed interactive flow uses authorization code with PKCE, checks the resource and trusted issuer, and limits tokens to their intended audience. See [OAuth security best practices](https://www.rfc-editor.org/rfc/rfc9700.html).

## Test the integration

The [web app](web-app.html) accepts a domain. The [extension](extension.html) looks up the active site when opened. In a web page, the destination must permit browser access to public metadata and separately allow the intended delivery origin, methods and headers. The local receivers allow other sites to read only the public description. Submissions require the same origin by default. The documentation trial above permits a write-only exception.

```javascript
import { discover } from './web/discovery.js';

const site = await discover('example.org');
showChoices(site.delivery, site.tracker);
```
