# You received feedback

Did an email you received end with “Sent with UFB”? Someone used UFB, a free tool for giving feedback, to write to you. **You don’t need to install anything or sign up.**

- **Reply as usual.** It’s an ordinary email from the person’s own address, so your answer goes straight to them.
- **Open the files as usual.** Screenshots and recordings are normal attachments. Any lines at the end, such as the app version, are details the person chose to share.
- **Take the same care as with any email.** Anyone can type that line, so it doesn’t prove who wrote to you. UFB doesn’t see the message, and it isn’t a mailing list.

<h2 id="address">Tell people where to send feedback</h2>

If you have a website, a small file can point feedback to the right mailbox, so people don’t have to guess an address.

```json
{
  "name": "Example Labs",
  "email": "feedback@example.org"
}
```

1. Save that as `ufb.json`, with your own name and address in it.
2. Put it on your site at `/.well-known/ufb.json`, so that `https://example.org/.well-known/ufb.json` opens it. Use your own domain, and put a copy on each subdomain where people might look.
3. Open the [UFB web app](app/index.html), choose **To** and enter your site. It should show your address.

The browser extension checks for this file when someone opens it on your site. The Mac and iPhone apps don’t look for it yet, so people type your address there.

Anyone can read the file, so use an address you’re happy to make public.

**If the web app doesn’t find it:**

- Open the file’s address in a browser. It should load directly, without a redirect. Some hosts skip folders whose names start with a dot until you change a setting.
- Browsers also need your site’s permission to let another site read the file. Add the header `Access-Control-Allow-Origin: *` to this one file. The extension doesn’t need it when someone is already on your site.

People may also need to tell you about a security problem without the whole world reading it. [Add a private contact](security.html#contact) for that.

<h2 id="more">When you want more</h2>

An email address may be all you ever need. You can also add a feedback form to your app, ask for details such as a version number, or run your own receiver. Each step [works without the next one](vision.html#adoption). UFB is an early version, so expect changes. It is free under the [MIT license](LICENSE.txt).

Have feedback for someone else? [Send some yourself](start.html).
