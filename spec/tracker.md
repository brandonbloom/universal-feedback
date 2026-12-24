# Tracker spec

Edition 2026.12.22, unstable.

A **tracker** is a [sink](sink.md) that also lets people follow what they sent. Sending works exactly as the sink spec says. This spec adds what happens afterwards, and drafts kept on the receiver.

Every part except section 1 is optional. How a team works through its queue is out of scope: assignment, workflow, privacy review and agent access are up to each tracker.

The sink spec's words, compatibility promise and reading rules apply here too.

## 1. The answer to a report

A tracker adds two fields to the 2xx answer.

```json
{
  "ref": "Corkboard #45",
  "page": "https://example.org/my-feedback/45"
}
```

| Field | Meaning |
| --- | --- |
| `ref` | A short name people can say to each other. Never grants access. |
| `page` | A web page where the reporter can follow the report. |
| `report` | The report's address in the API below, if there is one. |

A tracker with nothing more than a web page is complete. The composer shows the reference and offers **Track this**.

## 2. Access

A tracker MUST check who is asking before it shows, changes or removes anything. Through the API, a reporter sees only their own reports. An `id`, a `ref` or a copy of the bundle is never enough.

- **Signed in:** a website can use its own session. Other software signs in as the [identity spec](identity.md) describes, and a 401 SHOULD point the way.
- **From a known device:** a tracker can also accept [proof from a device](identity.md#7-proof-from-a-device). Then the device is the reporter.
- **Not signed in:** a tracker MAY give `page` and `report` addresses that are hard to guess and work for that one report. The sender keeps them private.

Anyone with a copy of a bundle can send it again. So when an unsigned report is repeated, the answer MUST leave out `page` and `report`. A guest who loses the first answer loses the link, but the report is still delivered.

An answer for a report that isn't yours MUST be 404, the same as for one that doesn't exist.

**Access and visibility are different.** Access is what the reporter can do with their own report. [Visibility](sink.md#32-who-can-read-a-report) is who else can read it. A public tracker MAY show reports to anyone on its web pages. Only the reporter and the team can reply to a report, remove it or change it, and the rules above still hold for the API and for guest links. Drafts are never public.

## 3. Following a report

The site description lists what a tracker offers.

```json
{
  "tracker": {
    "page": "https://example.org/my-feedback",
    "reports": "https://example.org/api/reports",
    "drafts": "https://example.org/api/drafts"
  }
}
```

`GET` on `reports` lists the reporter's own reports, newest first, as `{"reports": [...], "next": "..."}`. `next` is the address of the following page, if there is one.

`GET` on a report's address returns one report.

```json
{
  "report": "https://example.org/api/reports/45",
  "id": "192e61c0-5fc0-482a-a038-e660781455f2",
  "ref": "Corkboard #45",
  "page": "https://example.org/my-feedback/45",
  "subject": "Captions freeze",
  "received": "2026-12-21T19:04:12-08:00",
  "status": "Fixed in 2.5",
  "needsReply": false,
  "missing": [],
  "bundle": "https://example.org/api/reports/45/bundle",
  "messages": [
    {
      "id": "5f0c4c0e-54a3-4c9c-9b7e-3a3ce9f2a911",
      "time": "2026-12-22T09:30:00-08:00",
      "from": "team",
      "text": "This is fixed in 2.5. Could you try again?"
    }
  ]
}
```

| Field | Meaning |
| --- | --- |
| `visibility` | `public` or `private`, if this report's visibility isn't the one in the site description. |
| `status` | A few words for the reporter to read. Trackers choose their own. |
| `needsReply` | `true` when the team is waiting for the reporter. |
| `missing` | Files marked `later` that haven't arrived. |
| `bundle` | Where to download the report as it was sent. |
| `messages` | The conversation, oldest first. `from` is `reporter` or `team`. A message with files has its own `bundle` to download. |

Lists leave out `messages`. Only `report` and `received` are always present. The original report never changes: replies and late files are added beside it.

## 4. Replying

To reply, POST to the report's address. The body is a report, exactly as in the sink spec: a Markdown sentence, or a bundle with files. The same answers, retries and late files apply.

A reply can be read by the same people as the report it answers. The composer shows that visibility before sending the reply: the report's own `visibility`, or else the one in the site description. They differ when a site has changed its mind, because [earlier reports keep their visibility](sink.md#32-who-can-read-a-report).

```sh
curl -H 'Content-Type: text/markdown' -d 'Yes, it works now.' https://example.org/api/reports/45
```

If a report includes a `reply` address, the team's messages MAY be sent there too. Those emails SHOULD leave out the original report.

## 5. Removing

`DELETE` on a report's address removes the report, its files and its messages, and answers 204. The tracker keeps only the `id`, so that sending it again gets 410. A tracker MUST NOT claim to have removed copies it doesn't control, such as forwarded emails.

## 6. Drafts

A draft lets someone start on one device and finish on another, or upload a recording while it is being made. Data leaves the device before Send, so a composer MUST ask first, name the destination, and say when the draft expires.

A draft is a bundle that isn't finished. It may be empty.

| Request | Effect |
| --- | --- |
| `POST` on `drafts` | Starts a draft from a bundle or `feedback.md`. Answers 201 with `{"draft": "...", "expires": "..."}`. |
| `GET` on `drafts` | Lists the reporter's drafts as `{"drafts": [...], "next": "..."}`. |
| `GET` on a draft | Returns it as a bundle. |
| `PUT` on a draft | Replaces all of it. |
| `PUT` on `{draft}/attachments/{name}` or `{draft}/data/{name}` | Adds or replaces one file. |
| `DELETE` on either | Removes that file, or the whole draft. |
| `POST` on `{draft}/send` | Sends it. Answers like any other report. |

The tracker MUST:

- keep drafts away from the team, notifications and automatic processing
- delete a draft when it expires or is discarded, and after it is sent
- give each draft an [`ETag`](https://www.rfc-editor.org/rfc/rfc9110#name-etag), changed by every edit
- refuse to send without an `If-Match` header that matches it

The last rule means a reporter sends exactly what they last saw, even if another device changed the draft. A mismatch gets 412, and the composer shows the newer draft. Senders SHOULD use `If-Match` for edits too.

A file marked `later` can stay that way when the draft is sent. It then arrives as in the sink spec.
