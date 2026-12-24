# Terms and relationships

A producer builds a report. It can send the report directly to a **destination**, save a **bundle** for later, or do both. A **tracker** is optional.

<h2 id="feedback-entry">Embedded and standalone feedback</h2>

Who provides the form where you write and send the report? UFB calls that form the **composer**.

- **Embedded feedback** starts in a composer the product provides. For example, this site uses the [Web SDK](web.html#embedding) to open a draft when you choose **Feedback**.
- **Standalone feedback** starts in a separate tool. For example, open the [browser extension](extension.html) or [Mac app](macos.html) to report a problem on the same page, even if the site has no feedback form.

An extension can supply a screenshot to an embedded composer. Its own standalone composer can discover the site’s [destination](sink.html). Both can send to the same team using the same report format. Neither term tells you [who can read a report](sink.html#32-who-can-read-a-report).

## Relationships

![Entity relationships with multiplicities](model.svg)

The numbers count targets for each source. A submission belongs to one receiver. Removing it deletes everything it holds and leaves only its ID, so that a retry can't bring it back.

## People and software

| Term | Responsibility |
|---|---|
| Reporter | Person or software contributing feedback. Identity is optional in the format. |
| Producer | Creates a report. Can be an app, extension, command or background service. |
| Composer | Lets a reporter draft, review and send. |
| Collector | Provides evidence on request, such as a snapshot or log. |
| Sender | Delivers a reviewed report and handles retries. |
| Builder | SDK interface for assembling and sending a report from fields and evidence. |
| Destination | Where to send feedback. An address alone implies no storage, read access or follow-up. |
| Tracker | Optional service for checking a submission later. It can be separate from the destination. |
| Receiver | Accepts submissions. May offer storage, history, routing and follow-up. |
| Operator | Runs a receiver and chooses its policies. |
| Adapter | Connects a platform or backend to an interface. |
| SDK | A versioned set of reusable components for one ecosystem. |
| Registry | A static catalog of implementations and their capabilities. |

## Data and state

| Term | Meaning |
|---|---|
| Draft | Editable local work before acceptance. |
| Report | The message, context and evidence, independent of encoding. |
| Visibility | Who can read a report once it is sent: private, public or not stated. |
| Bundle | A report and its files in one ZIP archive. |
| Fields | Named details about a report, such as the app and its version. |
| Attachment | A file the reporter chose, under its own name. |
| Data | A file that answers a request, such as details of the system. |
| Submission | A report accepted at a particular destination. |
| Late file | A file that the report names and that arrives after the message. |
| Reply | A message or another report added to a submission. |
| Removal | Deleting a submission from its receiver. Copies elsewhere remain. |

## Proposed extensions

A **link** could relate independent reports by trace ID. A **diagnostic request** could ask a paired device for evidence within a defined time window. An **addendum** could attach a new bundle to an existing submission. Each source keeps its own access rules. These extensions are for review and have no wire contract yet.
