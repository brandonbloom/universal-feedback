# Roadmap

UFB aims to give every product, large or small, a feedback address that people and software can find. To get there, it has to be useful before the other side has heard of it. The [design goals](vision.html) explain why. These priorities can change as people try the alpha. See the [changelog](changelog.html) for features you can try.

## 1. Send feedback to anyone by email

Type an email address, write your feedback and send it. The person who gets it needs no account, app or special file.

- **It reads like an ordinary email.** Your words are the body. Screenshots and other files are normal attachments with their own names. Any details you chose to include are a few readable lines at the end. A `.ufb` file is not attached unless you ask for one.
- **It comes from you.** Your own mail app sends it, so replies come back to you.
- **It starts on Mac and iPhone.** Their mail composers can attach files directly. The web app and browser extension need another way, because a mail link can’t carry attachments and some mail apps can’t edit a downloaded draft.

Today the web app and extension can only prepare an email draft for a site that [lists a mailbox](discovery.html#email), and they attach the report as a `.ufb` file.

## 2. Mention UFB in one small line

UFB leaves the footer off. The plan is to offer a line such as “Sent with UFB” at the end of an email. You’ll see it before sending, and turning it off once will keep it off. Everyone will get the same link, with no tracking of who sent or opened the message.

The proposed link points to [the UFB site](https://ufb.brandonbloom.name/). UFB gets a permanent domain when it is ready to publish and stabilize. Links in emails already sent can’t be edited, so the old address must keep redirecting to the new one.

## 3. Welcome the person who received it

The home page should welcome someone who has just received feedback. It should explain that there is nothing to install, then offer the smallest useful step: publish a [`ufb.json`](sink.html) file containing an email address. After that, UFB tools can find where to send feedback for that site.

From there a team can [take further steps](vision.html#adoption), such as adding a form to its app or running its own receiver.

Most sites won’t have this file for a long time. When a site has none, UFB should offer a contact address found on the page, or let you type one.

## 4. Run your own receiver

Anyone should be able to host a complete receiver without paying a vendor or depending on one staying in business. The [Go receiver](receiver.html) only accepts reports from the same computer today. It needs accounts, safe public access and a simple way to install and back up.

UFB is under the [MIT license](LICENSE.txt), so anyone can use, change and host it. Other people will also need published packages before they can adopt it easily.

## How we’ll know it works

Send ten real pieces of feedback by email to people who have never heard of UFB. Count how many reply, and how many publish an address of their own. We’ll use what we learn to decide what comes next.

## Also in progress

- **Use one report format everywhere.** The Go, web and Python SDKs can use the [new format](sink.html). The apps, the extension and the Swift and Android SDKs still need to move.
- **Show who can read a report.** Show the audience and privacy policy before sending, and let the reporter leave private logs out. See [trust and audience](vision.html#trust-and-audience).
- **Catch sensitive details.** Check attachments as well as the message. If a receiver removes a secret, tell the reporter which file changed without repeating the secret. See the [privacy plan](privacy.html).

## Later

- **Connect a signed-in sender to a tracker.** Show which identity the receiver verified, and let the reporter choose whether an agent may act. A name in a report can’t establish identity or grant permission. See [reporter identity](privacy.html).
- Invite another device to [add evidence](review.html#batch-capture) to an existing report. Keep the original intact and let the other person decline.
- Check that independent apps and receivers can exchange reports before opening the [registry](registry.html) to third parties.

Before UFB is published as stable, move the site and schemas to a permanent domain and redirect the old addresses.

Before public distribution, the documentation site needs a public destination or offline export alone. The [release checklist](review.html#release-checklist) covers removing the local test route and checking delivery from a clean browser.
