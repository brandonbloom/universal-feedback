# Security problems

Found a hole that could hurt people if everyone knew about it? Report it privately, and give the owner time to fix it before you tell others. You don’t need to be an expert.

<h2 id="report">Report one privately</h2>

1. Write your feedback as usual in the [browser extension](extension.html), [Bundle Studio](web-app.html), or the [Mac](macos.html#security) or [iPhone](ios.html#security) app.
2. In the browser extension, open the details at the end of **To** and choose **Security problem?**. In Bundle Studio, do the same. In the Mac and iPhone apps, it is in the menu beside **Send**. If you’re about to send a public report, the last check offers this too.
3. UFB looks for the site’s private contact and shows what it found. Nothing is sent yet.
4. Check the address, then send. Choose **Not a security problem** to go back to the usual destination.

| What UFB finds | What happens |
| --- | --- |
| An email address | It writes an ordinary [email](extension.html#email) from you. |
| A web page | You open the page and paste your message. For a GitHub repository, it is the project’s security page. |
| Only a private feedback address | It goes there, and UFB says that no security contact was found. |
| Nothing private | You can type an address you trust, or save a copy. A short public note that asks for a private contact also works. Leave out the details. |

Say what you did, what happened and what someone could do with it. Leave out other people’s data. Don’t test further than you need to.

The report carries one extra detail, `security: yes`, so whoever opens it can take care. That doesn’t keep it secret: email isn’t private from mail providers, and UFB doesn’t encrypt. If a site offers an encryption key, UFB links to it for use with another tool.

The extension leaves these reports out of its history. Studio doesn’t keep them once you close the page. The Mac and iPhone apps don’t keep them once they are sent. A draft you save yourself stays until you delete it.

<h2 id="contact">Tell people where to report</h2>

If you run a site or app, publish a private contact before someone needs it.

**Best: a `security.txt` file.** Many security tools and researchers [already look for it](https://www.rfc-editor.org/rfc/rfc9116). Put it at `/.well-known/security.txt`:

```text
Contact: mailto:security@example.org
Expires: 2027-12-01T00:00:00Z
```

Set `Expires` to less than a year away, and update the file before then. You can add `Policy:` with a link to what you promise people who report. Add the header `Access-Control-Allow-Origin: *` to this file, so that UFB tools in a web page can read it.

**Also: one line in `ufb.json`.** If you already have a [`ufb.json`](received.html#address), add an email address or a web page:

```json
{
  "name": "Example Labs",
  "email": "feedback@example.org",
  "security": "security@example.org"
}
```

If you have both, UFB uses `security.txt`.

**In your own form**, set [`delivery.security`](web.html#delivery). The form then lets people mark a security problem, and sends them there instead.

When a report arrives, answer soon, even if only to say that you got it. Agree on when to talk about it publicly. Ninety days is common. If others run your software, the fix may need a [CVE](https://www.cve.org/), a public number for the flaw. GitHub can assign one for a public repository.
