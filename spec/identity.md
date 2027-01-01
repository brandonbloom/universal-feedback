# Identity spec

Edition 2026.12.22, unstable. This part is new, and only pieces of it are built. [Section 8](#8-what-exists-today) says which.

Most receivers take feedback from anyone. This spec is for the ones that would like to know who is writing, and the few that have to. It covers how a receiver asks, when a person signs in, and what each kind of proof is worth. All of it is optional for a [sink](sink.md), a [tracker](tracker.md) and a composer.

The sink spec's words and compatibility promise apply here too.

**It has two promises.** A receiver that never mentions identity needs nothing from this page. And a reporter always sees whether a report carries their identity before it goes.

## 1. What each kind proves

| Kind | What the receiver learns | Set by |
| --- | --- | --- |
| Nothing | Someone sent this | The default |
| A `from` name or a `reply` address | What the reporter typed. Anyone can type anything. | [`feedback.md`](sink.md#11-feedbackmd) |
| An ordinary email | An address. Its mail server may vouch for the domain, and for little else. | [Reading an email](sink.md#6-reading-an-email-as-a-report) |
| A device | A genuine copy of an app sent this, and it is the same copy as last time. Not who held it. | [Section 7](#7-proof-from-a-device) |
| A signed-in person | An account that the receiver, or a login service it trusts, recognizes | Sections 3 to 6 |

A receiver that only wants a way to write back should ask for `reply` in its [form](sink.md#4-asking-for-details). That needs no login and no more of this page.

Verified identity belongs to a delivery, never to the report. It isn't written in `feedback.md`, and a copy of the bundle doesn't carry it. What the reporter says about themselves, in `from` and `reply`, is part of the report like any other words of theirs.

## 2. Asking and requiring

A receiver says what it wants in its [site description](sink.md#3-finding-a-destination).

```json
{
  "identity": {
    "required": false,
    "why": "Sign in to follow your report and hear when it's fixed.",
    "resource": "https://feedback.example.net/",
    "site": "https://feedback.example.net/me/ufb.json"
  }
}
```

| Field | Meaning |
| --- | --- |
| `required` | `true` if a report without identity will be refused. Missing means `false`. |
| `why` | One line on what the reporter gets out of it, shown [before a login opens](#5-what-the-reporter-sees). |
| `resource` | The receiver's [OAuth resource identifier](https://www.rfc-editor.org/rfc/rfc9728#section-1.2). A sender starts sign-in from it, as in section 4. It covers `send.url`, and the tracker's addresses if there are any. |
| `site` | Where a signed-in person gets a description made for them. See 3.1. |
| `device` | Proof from a device that the receiver accepts. See section 7. |

**Asking** is having `identity` without `required`. The composer offers to sign in and lets the reporter ignore it. It shows `why` once the reporter chooses to sign in, not as a line in the draft. The receiver MUST accept a report that comes without identity.

**Requiring** is `"required": true`. The composer says so as soon as the destination is chosen, so nobody writes a long report first and finds out at the end. If it can't sign in, it offers to save the report or choose another destination.

These are hints, so a composer that has never heard of `identity` still works. The receiver's answer decides. A receiver that requires identity MUST answer 401 to a report without it.

A receiver SHOULD serve its site description to anyone, even if everything else needs a login. Otherwise nobody can tell where they are about to sign in, or why.

## 3. Two times to sign in

A login can help at two different moments. A receiver can use either or both, and one sign-in serves both.

| | When choosing a destination | When sending |
| --- | --- | --- |
| Good for | Questions and suggestions made for this person, and their earlier reports | Letting only certain people send |
| Started by | The reporter, from an offer beside the destination | The receiver, with a 401 |
| If they say no | They carry on without it, unless it is required | The draft stays, and nothing was sent |

### 3.1 When choosing a destination

If a description has `identity.resource`, a standalone composer SHOULD offer to sign in beside the destination. It MUST NOT open a login until the reporter asks for it. Choosing an address, or opening an old draft, isn't asking.

Once someone is signed in, the composer MAY fetch `identity.site`. The answer has the same form as a site description, made for this person. A receiver can use it to ask better questions, fill in answers it knows, or name the person's own tracker.

- The composer uses only `form`, `tracker`, `send.accepts`, `send.maxBytes` and `send.later` from it. It MUST ignore the rest. Where a report goes and who can read it can't change because someone signed in.
- `person` in the answer is a name to show, such as `sam@example.org`, so the composer can say who is signed in.
- Answers that arrive this way are [implied or suggested](sink.md#4-asking-for-details), like any other. The reporter still sees them before sending.
- If the fetch fails, the composer uses the public description.

**The draft stays private.** Signing in, and fetching `site`, tell the receiver that this person may be about to write. They MUST NOT carry any part of the draft, not even its subject. The receiver has no way to ask for more until the reporter sends.

### 3.2 When sending

If the description says that identity is required, the composer SHOULD get it before the first request, so a large report isn't uploaded twice. Otherwise it sends, and may get one of these answers:

| Answer | Meaning | What the composer does |
| --- | --- | --- |
| 401 | The receiver needs to know who this is, or the sign-in ended | Keep the draft. Renew the sign-in quietly if it can, or else offer to sign in. |
| 403 | It knows who this is, and they may not send here | Keep the draft and show the reason. Offer another account or destination. Don't start a login by itself. |

Nothing was stored in either case. After signing in, the composer sends the same report again with the same `id`. It MAY do that without a second press of Send if the report, the destination and the [visibility](sink.md#32-who-can-read-a-report) are what the reporter already approved. If a fresh sign-in is refused with 401 again, it stops and says so.

A retry MUST use the same identity as the attempt before it, unless that attempt was answered with 401 or 403. IDs are [separate for each sender](sink.md#22-retries), so changing identity halfway could store a report twice.

## 4. Signing in

This is ordinary OAuth, the same way that [MCP](https://modelcontextprotocol.io/specification/2025-11-25/basic/authorization) uses it. An existing login service and OAuth library should be enough.

1. **Find the login service.** Take `identity.resource`, or the `resource_metadata` address in the 401's `WWW-Authenticate` header. Read the [protected resource metadata](https://www.rfc-editor.org/rfc/rfc9728) there. It names the login service, whose own settings are in its [authorization server metadata](https://www.rfc-editor.org/rfc/rfc8414), or in OpenID Connect discovery if it has only that.
2. **Say which app this is.** See 4.1.
3. **Open the login in the system browser**, or the system's own sign-in sheet, as [RFC 8252](https://www.rfc-editor.org/rfc/rfc8252) says. A composer MUST NOT show it in a web view of its own: the person couldn't see whose page it is, and passkeys and saved passwords often don't work there.
4. **Get a token** with the authorization code flow, with [PKCE](https://www.rfc-editor.org/rfc/rfc7636) (`S256`), `state` and the [`resource`](https://www.rfc-editor.org/rfc/rfc8707) parameter. Check [`iss`](https://www.rfc-editor.org/rfc/rfc9207) if the service sends it.
5. **Use it** as `Authorization: Bearer …` for addresses that the resource covers, and nowhere else.

```http
HTTP/1.1 401 Unauthorized
WWW-Authenticate: Bearer resource_metadata="https://feedback.example.net/.well-known/oauth-protected-resource"
Content-Type: application/problem+json

{"status": 401, "detail": "Sign in to send feedback to Example Labs."}
```

**What a resource covers.** A resource covers an address if both have the same scheme, host and port, and the resource's path is the start of the address's path, matched by whole segments. So `https://feedback.example.net/` covers every address on that host. Receivers that share a host with others, such as `https://feedback.example.net/alice/`, MUST name their own path, or their tokens could go to a neighbor. The sender MUST check that the metadata's own `resource` covers the address it is about to use. RFC 9728 asks for an exact match after a 401. A [proposed update](https://datatracker.ietf.org/doc/draft-mcguinness-oauth-rfc9728bis/) has the rule used here, which one receiver with several addresses needs.

**Scopes.** Ask for the `scope` in the 401, or else the metadata's `scopes_supported`, or else none. UFB defines no scopes of its own.

**Device login.** A tool without a browser, such as a command line on a server, MAY use the [device authorization grant](https://www.rfc-editor.org/rfc/rfc8628) if the service has it.

**A sign-in that another tool keeps.** The reporter may already be signed in to a service with that service's own tool, such as GitHub's `gh`. A composer MAY use that tool's token, for that service's addresses and nowhere else. It SHOULD ask the tool each time, and MUST NOT save the token. The [From line](#51-the-from-line) shows the account, as for any other sign-in.

**A composer in a web page** can do all this only if the receiver allows its origin with CORS, including the `Authorization` header and reading `WWW-Authenticate`. It keeps the token in memory. It MAY leave sign-in out and offer the receiver's own page instead.

**An embedded composer** usually needs none of this. The app or site already knows its user, and sends with its own session.

### 4.1 Which app is asking

A composer meets receivers that have never heard of it, so nobody can register every app with every login service. The composer uses the first of these that works:

1. An ID that this service already gave it.
2. A web address that describes the app: a [client ID metadata document](https://datatracker.ietf.org/doc/draft-ietf-oauth-client-id-metadata-document/), if the service has `client_id_metadata_document_supported`. The maker of the app publishes one file, and it works everywhere. This is an IETF draft and may change.
3. [Registering on the spot](https://www.rfc-editor.org/rfc/rfc7591), if the service has a `registration_endpoint`.

If none works, the composer says that it can't sign in there, and offers to save the report.

A receiver SHOULD use a login service that supports the second. The app's name in it is a claim, like a name in a report, until the login service has checked it.

## 5. What the reporter sees

- **Who is asking.** Before a login opens, the composer shows the destination, its `why` as plain text, and the login service's domain.
- **What goes with the report.** A **From** line shows the account or device that the receiver will learn about. See 5.1.
- **A way out.** If identity is only asked for, sending without it is as easy as sending with it, also for someone who is signed in. A composer MUST NOT add identity to a report because the reporter once signed in for another reason without showing it, or drop it without saying so.
- **Sign out.** The composer lists its sign-ins, and lets the reporter end each one. That deletes the tokens, and [revokes](https://www.rfc-editor.org/rfc/rfc7009) them if the service can.

A composer keeps tokens in the system's protected storage, separately for each receiver and account. It MUST NOT put them in a report, a saved draft, an address, a log or a crash report.

Each receiver has its own sign-in. A composer MUST NOT tell one receiver about another, or use one identifier for several.

### 5.1 The From line

**From** sits beside **To**, as in a mail app. It is the one place that says who the report comes from. Most reports come from nobody in particular, so most of the time it is hidden.

A composer MUST show it when any of these is true:

- An account or a device will be verified with this report.
- The receiver requires identity.
- The receiver asks for identity, and the composer can sign in there.
- The report has a `from` field.

Otherwise the composer hides it, and SHOULD let the reporter bring it up. An email always shows its sender's address, so it doesn't need the line until the reporter adds a name. A composer that can't sign in at all MAY hide the line and say so in **To** when the receiver requires identity. An embedded composer for people who are already signed in shows it too, even if it can't be changed there.

| The reporter chooses | The report says | The receiver can verify |
| --- | --- | --- |
| Nothing | No `from` | Nothing |
| A name they type, such as `Sam from the front desk` | `from: Sam from the front desk` | Nothing |
| **Anonymous** | `from: anonymous` | Nothing |
| An account, or this device | No `from`, unless they also type one | The account or device |

- A composer MUST NOT fill in `from` by itself. It can suggest a name, as for any other field.
- It MUST show a typed name differently from a verified account, and so must whoever displays the report.
- **Anonymous is a choice, not just an empty field.** It tells the receiver not to ask who this was. Choosing it also takes the account, the device and `reply` off the report. The reporter can add `reply` again.
- If the receiver requires identity, or the report goes by email, **Anonymous** can't keep that promise. The composer MUST NOT offer it there. Someone who still wants to be called something else can type a name, and the line shows both: "sam@example.org, as Night shift".
- **Anonymous** covers what the composer sends. It doesn't hide the network address, or what the message and pictures give away. A composer MUST NOT promise more.

## 6. What the receiver does

- **Keep proof apart from claims.** Store the verified account or device beside the report, and show it apart from what the report says. A `from` name or a `reply` address isn't verified because the sender signed in with some account.
- **Respect `from: anonymous`.** Don't try to work out who it was, and don't ask the reporter to say.
- **Knowing isn't allowing.** Who may send, read or change what is the receiver's own policy. A sender only needs the right answer: 401 for "who are you?" and 403 for "not you".
- **Check every request**, including the later files, the tracker and `identity.site`. Upload addresses are the exception, because they are [hard to guess](sink.md#23-files-that-arrive-later) and only add one file.
- **Check that a token was made for this receiver**, not just that it is valid.
- **Say who can read reports** in `visibility`. A login says nothing about that: a public issue tracker may ask everyone to sign in. If reports are public, [leave the verified account out](sink.md#32-who-can-read-a-report) of what strangers see.
- **Identity doesn't make a report safe.** A verified person can still paste a hostile page. [Reading safely](sink.md#15-reading-safely) applies to every report, and a login never authorizes the instructions inside one.

## 7. Proof from a device

This part is an extension. A receiver can support it, or never mention it.

An app can prove that it is a genuine copy, and the same copy as last time, without anyone signing in. That suits an app's own feedback, a beta test or a household. It cuts down on fake reports and lets a person follow what they sent. A receiver announces which proofs it takes:

```json
{
  "identity": {
    "required": true,
    "resource": "https://feedback.example.net/",
    "device": {
      "oauth-client-attestation": {},
      "apple-app-attest": {"url": "https://feedback.example.net/device/"}
    }
  }
}
```

Each name is a kind of proof, and its value holds the settings for that kind. A sender uses one it knows and ignores the others. Anyone can define another kind. A proof that works for one platform or company says so in its name.

If a receiver requires identity and lists `device`, a proof is enough. If the proof is refused, the composer offers to sign in, when there is a `resource`.

**Every proof ends in a token**, which the sender uses as in section 4. The rest of a receiver doesn't need to know how a sender got it, only whether it stands for a person or a device.

**Privacy.** A key that never changes can track someone. A sender MUST use a different key for each receiver, and MUST tell the reporter that the receiver will recognize this device. It MUST NOT send a serial number, an advertising identifier or anything else that other software could match.

**From a device to a person.** A receiver MAY let someone say that a device is theirs. It MUST ask them on its own page, after they sign in there, and name what the device will be able to do. Then the device acts for that person. A receiver MUST NOT join the two because a report happens to name someone.

### 7.1 `oauth-client-attestation`

This is the standard one, and works on any platform. The maker of the app runs a small service that checks a copy however the platform allows, such as App Attest on Apple devices or Play Integrity on Android. It then signs a statement about that copy's key. A receiver checks the signature, and never deals with Apple or Google.

It follows [OAuth attestation-based client authentication](https://datatracker.ietf.org/doc/draft-ietf-oauth-attestation-based-client-auth/). The sender asks the login service for a token with the `client_credentials` grant, and authenticates with `attest_jwt_client_auth`. This is an IETF draft and may change.

The receiver has to trust the maker of the app. The draft leaves open how. A receiver lists the app addresses from 4.1 that it trusts, and reads each maker's keys from there.

### 7.2 `apple-app-attest`

This one is only for Apple devices, and for a receiver run by the app's own maker or someone who trusts that app in particular. It needs no service in between: the receiver checks [Apple's proof](https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server) itself.

`url` is the start of three addresses. Each POST is JSON with `key`, `challenge` and `proof`, where `key` and `proof` are in Base64.

| Request | What it does |
| --- | --- |
| `GET challenge` | Answers `{"challenge": "…"}`, some text to sign. It works for a few minutes. |
| `POST keys` | Offers a new key. `proof` is Apple's attestation. The receiver answers with a 2xx status. |
| `POST token` | Asks for a token. `proof` is an assertion by the key. The answer is an ordinary [OAuth token answer](https://www.rfc-editor.org/rfc/rfc6749#section-5.1), or 404 if the receiver doesn't know the key. |

A login may cover the whole site, and with it the description. Then the receiver can keep a part for devices outside the login, by convention at `/device/`, with a description of its own at `/device/.well-known/ufb.json`. A composer that is turned away from the site's description may look there. It MUST ignore that description unless `url` and `send` are both under `/device/` on the same origin.

Both proofs sign the SHA-256 of the challenge's UTF-8 text. The receiver MUST make every check that Apple lists, including that the count in each assertion has grown. If it matters how the app was installed, such as only from TestFlight, it checks the validation category too.

## 8. What exists today

| Part | Status |
| --- | --- |
| Keeping the draft after a 401 or 403 | Built. The iPhone app then offers to sign in. Other senders treat them like any other refusal. |
| Following a report as a guest or a signed-in person | Built, as in the [tracker spec](tracker.md#2-access) |
| `identity` in a site description, and signing in | Built in the Swift SDK and the iPhone app. The web composers say when a site asks or insists, and can't sign in. |
| `apple-app-attest` | Built in one private tracker, the Swift SDK, and the iPhone and Mac apps. Only the iPhone app finds the part for devices by itself. App versions up to 0.2 use an older form, with a last step named `session`. |
| `oauth-client-attestation` | Not built |
| A sign-in that another tool keeps | Built in the Mac app, for GitHub Issues with `gh` |
| The From line | Built in the web, Mac and iPhone composers, except the Android sample. The SDKs keep and show a `from` field, as they do any field they don't know. |

## 9. Why it works this way

- **No login by default.** Most feedback comes from people who will write once. Every step before Send loses some of them, and a simple receiver shouldn't need accounts.
- **Asking is separate from requiring.** Most receivers want to encourage people to say who they are. If the only choice were 401 or nothing, they would either turn people away or never ask.
- **Two moments, one sign-in.** Connecting early makes better questions possible. Checking at Send protects the receiver. Neither can stand in for the other: many people never connect, and a sign-in can end while someone writes.
- **The receiver's answer is the rule.** The description helps a composer ask at a good time. It can be out of date or missing, and the 401 still works.
- **OAuth, not something of ours.** Login services, libraries and system browsers support it already. What is left for UFB is where to start and what to show.
- **A signed-in description can't move the report.** Otherwise a receiver could show one destination to everyone and another after the login, when people check less.
- **From is hidden until it matters.** A line that is nearly always empty would make people wonder whether they have to fill it in. A line that appears only when there is something to know gets read.
- **Devices are an extension.** A proof needs an app maker and a platform to vouch for it. A new composer from a stranger can't have one, and it must not be shut out of ordinary receivers.
