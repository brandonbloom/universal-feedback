# Terms and relationships

A producer builds a report. It can send the report directly to a **destination**, save a **bundle** for later, or do both. A **tracker** is optional.

![Entity relationships with multiplicities](model.svg)

The numbers count targets for each source. A submission belongs to one receiver. A transfer belongs to one submission and one artifact. An excision removes the payload relationships and leaves a tombstone. This diagram covers the reference implementation.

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
| Bundle | A report at rest in a directory or portable ZIP archive. |
| Manifest | Inventory containing optional text and declared artifacts. |
| Artifact | Named evidence with an ID, media type, byte count and digest. |
| Content | Actual artifact bytes, possibly still in transit. |
| Profile | Convention for interpreting a kind of evidence. |
| Submission | A report accepted at a particular destination. |
| Receipt | Acknowledgment of acceptance. A receipt alone gives no tracking access. |
| Transfer | Live progress for one declared artifact. |
| Note | Immutable text appended to a submission. |
| Excision | Destructive privacy removal with minimal evidence that removal occurred. |
| Capability | Behavior a receiver advertises in addition to acceptance. |

## Proposed extensions

A **link** could relate independent reports by trace ID. A **diagnostic request** could ask a paired device for evidence within a defined time window. An **addendum** could attach a new bundle to an existing submission. Each source keeps its own access rules. These extensions are for review and have no wire contract yet.
