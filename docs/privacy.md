# Sharing and privacy

Permission to send to a household receiver does not grant permission to forward to a model or third party. Make both destinations explicit.

## Implemented safeguards

- The demo has no background recording. Open Review to opt into context collectors and remove files before sending. The outline collector reads explicitly marked leaf text. Never mark sensitive elements.
- Screen capture uses a browser permission prompt. Review captured pixels, including any other windows. The composer stops the stream after taking a single frame.
- Binary downloads use attachment disposition and a generic media type. Display labels as text. Do not execute content.
- The local receiver scans manifest text deterministically for a few credential patterns and email addresses. Its restricted projection includes only a message-presence flag, artifact count and fixed categories. Inspect it locally with the screen command.
- Raw content remains in the local store. Scanning cannot detect every secret. No external AI service is contacted. The MCP read tool returns raw submission data, so only grant access to a trusted local host.

## Excision

The reference DELETE operation removes an entire submission, including comments, transfer fragments and its projection. It retains the ID, original receipt time and deletion time so a retry cannot restore the content. SQLite secure_delete is enabled. This is logical deletion in the active database. It provides no assurance for storage snapshots, previously exported files, caches or copies held by others.

An operator restoring backups would need an independent excision log to reapply deletions before reopening access. Targeted artifact removal, replacement after masking, downstream acknowledgments and restore handling remain design work.

## Policy proposals

A standard integration should show a short inventory with expandable previews and highlight sensitive items. Remember **this time**, **always** and **never** per trusted user, device, data category and destination. A guest starts with fresh choices. A managed integration can preapprove narrowly defined diagnostic profiles. System-level capture on an unfamiliar site starts from explicit selection.

Before production deployment add authenticated principals, separate reporter and operator scopes, origin validation for the target deployment, upload quotas, retention rules, protected storage, preview isolation and audit controls. Keep raw evidence away from external automation by default. The local receiver is unsuitable for a public endpoint.
