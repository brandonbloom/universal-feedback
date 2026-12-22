# Decision log

When goals conflict, the higher one wins. Brandon approved this order on 2026-12-22.

1. **The reporter comes first.** Less effort, and control over what leaves their device.
2. **The simplest receiver must work.** Anything that needs a smarter one is optional.
3. **A person can read it without our software.**
4. **Borrow before inventing.**
5. **Leave it out.** Adding later is easy. Removing isn't.

If none applies, try the options on four reports: a screenshot from a phone, one sentence from the old TV on a bad connection, a bundle emailed to a friend with no UFB software, and a stranger writing a sender from the spec alone. If every option passes, leave it out or copy the nearest standard.

## Decided by Brandon

| Question | Decision | Reopen if |
| --- | --- | --- |
| Can a receiver accept the bundle itself? | Yes. It is the main way to send. | |
| Must the SDK builder match the network API? | No. Standalone drafts stay local. Late files and saved drafts are supported on the network. | |
| How are attachments stored? | `attachments/ORIGINAL-NAME`, apart from structured files. | |
| Is there one kind of receiver? | No. A sink only takes reports. A tracker also lets people follow them. | |
| Where do rules live? | In one place, with other files generated from it. | |
| What happens to unknown fields? | Kept and shown, never refused. | They are used to hide data |
| Can people write between pictures? | Yes, with files as blocks between paragraphs. No complex inline images. | |
| Does an undecided suggestion stop Send? | Normally no. Suggestions are optional and forgettable. A few, such as a sensitive log that matters, ask for a clear choice first. That slows Send and never blocks it. | |
| Who controls the destination? | Embedded: the form's owner. Standalone: the reporter's own software. | |
| Who decides which details are asked for? | The SDK or the site description. Fields can depend on other answers, and implied ones start collapsed. | |
| Does the recipient have to take part? | No. This is the key feature. Someone can type any email address and send feedback, and UFB shows only in small ways, such as one optional line with a link. | |
| What is all this for? | A no-brainer choice for businesses and hobbyists, fully self-hosted, that makes feedback channels discoverable and standard instead of always bespoke. | |
| How does the format change? | Editions are named by date. Once stable, they only add and never break compatibility. | |
| Can an email be read as a report? | Yes. Any inbox can then be a receiver. The exact mapping is still a proposal. | Real emails read badly |

## Proposed

| Question | Proposal | Settled by | Reopen if |
| --- | --- | --- | --- |
| Where do structured files go? | `data/` | Brandon's split. The name is ours. | A clearer name turns up |
| What does a reader do with the edition? | Nothing. It never refuses a report over it. New features are announced in the site description. | Brandon's compatibility rule | |
| Is front matter required? | No. A plain sentence is a report. | 1 | Files can't be told apart from other Markdown |
| Is an ID required? | No, but there are no automatic retries without one. | 1 | Duplicates become a problem |
| How are YAML values typed? | All text, with YAML's failsafe schema. | 4 | A common YAML library can't do it |
| Is `"subject": null` valid? | The question goes away, because there is no JSON manifest. An empty value means missing. | 3 | |
| Does a bad detail, such as `time: yesterday`, reject a report? | No. It is kept and shown as text. Only the ID and file list must be right. | 1 | |
| Can a bundle be zipped again by hand? | Yes, including with a wrapping folder, as Finder does. | 3 | |
| Who rejects bad file names? | Senders fix them. Readers reject only dangerous or repeated paths. | 1, 2 | |
| What did building the Go sink add? | Readers refuse names over 255 bytes, a file used as a folder, and a path listed twice. They ignore a byte order mark and treat all ZIP names as UTF-8. | 1, 2 | |
| How is a late file shown? | `later: true` with a size and SHA-256, so what arrives is what was approved. | 1 | Live recording needs an unknown size |
| How does a sender resume late files? | Repeat the POST. It returns addresses for what is missing. | 2 | |
| How do interrupted uploads resume? | The IETF draft, optional. | 4 | It stalls or browsers can't use it |
| Is the multipart form in the spec? | No. A Markdown POST is as simple. | 5 | A site needs feedback without JavaScript |
| What does `reply` hold? | A plain email address, always shown. **Needs Brandon's yes**, because it shares more about the reporter. | The phone report, 1 | Someone needs another channel |
| What does an emailed report look like? | An ordinary email: the message, readable details, and files under their own names. No `.ufb` file. | Brandon's key feature, 3 | |
| What gives an emailed report its ID? | A UUID made from `Message-ID`, so importing twice is safe. | 4 | Mail services rewrite it |
| Are quotes and signatures cut from an email? | No. They are kept, and may be folded. | 1 | |
| How are details found in an email? | Only a last paragraph that is all `Label: value` lines, with at least one known field. | 3 | It takes ordinary sentences for details |
| Who sees the line about UFB first? | The reporter. It is on by default, shown in the review, and can be removed. | Brandon's "small (optional) line", 1 | |
| Does typing an email address look up its domain for a sink? | No. It would tell the site that someone is writing, and might send the report elsewhere than asked. | 1, 5 | |
| Can a site name a sink on another domain? | Yes, over HTTPS, with the domain shown. | 2 | It is abused |
| Can a site add its own message checks? | No. An `important` field covers a missing screenshot or log. | 5 | Two sites ask for it |
| How is the order of text and files kept? | In the Markdown itself: an image or link alone on its line. There is no second list to disagree with it. | 3, 4 | |
| Where does an answer go? | Text goes in front matter, and files in `data/`, named after the field. | Brandon's split, 3 | A field needs several files |
| Is the form JSON Schema? | No. A short list borrowing HTML's ideas is enough for a simple sender. | 2, 5 | Sites need real validation |
| Can a field be required? | No. `important` is the strongest a receiver can ask for. | 1 | |
| How do conditions work? | Exact answers to earlier fields only. No "not", "or" across fields, or patterns. | 5 | Two sites need more |
| Do the app's form and the site's form merge? | No. The app's replaces the site's. | 5 | |
| Must an embedded composer say who gets the report? | It should, above all when reports are public. It isn't required. | Brandon's embedded rule, 1 | Reporters are surprised |
| Does a report say what was declined? | No. | 1 | |
| Why name `platform`, `os`, `browser` and `device`? | So a composer can fill them in for any site that asks. | 1 | |
| Are `component`, `traceId` and `subjectSource` fields? | No. Unknown fields are kept, so an app can still add them. | 5 | Two receivers need one |
| How does a receiver ask for sign-in? | 401, pointing to OAuth metadata where software needs it. | 4 | |
| What must a tracker have? | A reference and a web page. The API is optional. | 2 | |
| Is there a fixed list of statuses? | No. `status` is a few words, plus `needsReply`. Brandon's notes rule out a required workflow. | 5 | Clients need to sort by status |
| What is a reply? | Another report, sent to the first one's address. | 4, 5 | |
| Does each question get its own ID? | No. The hosted tracker has them today. | 5 | People answer the wrong question |
| Can a guest follow a report? | Yes, by a private link given once. A repeat never reveals it. | 1 | Guests often lose the link |
| Are drafts sent by whichever device is last? | No. Send must match the version the reporter saw. | 1 | |
| What makes a report a security report? | The reporter says so, and it carries `security: yes`. Severity, CVE numbers and deadlines stay out. | Brandon approved the plan, 5 | |
| Where does a security report go? | `security.txt` first, then `security` in `ufb.json`, then a private destination. Never a public one without a warning. | Brandon asked for both files, 4 | Sites keep the two files different |
| Which ways of finding and reaching someone must a client support? | A typed email address and saving. The rest, such as `security.txt` or GitHub, are optional. | Brandon called these optional modules, 2 | |
| Does the composer guess that a report is about security? | No. It never reads the words to decide. | 1, 5 | |
