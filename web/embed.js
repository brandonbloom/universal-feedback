/** @module embed */
// Importing the embed registers no listeners and collects no page content.
import { selectedPageText } from "./selection.js";

export { selectedPageText };

/**
 * Load a feedback dialog on demand. No collection runs at import time.
 * The product provides an embedded composer. A separate tool provides a
 * standalone composer. Both can send to the same destination.
 * @param {object} [options] Initial draft and optional integrations.
 * @param {object} [options.fields] Details by name, such as app, version, component and url.
 * Pass from only to suggest a name. The person can see and change it.
 * Set via to the name and version of a separate tool that makes the report.
 * @param {string} [options.subject] Editable subject, up to 120 characters.
 * @param {"generated"} [options.subjectSource] Marks a suggested subject until the person edits it.
 * @param {string|Array} [options.message] Editable note. Pass text and {file} blocks to open with files in place,
 * such as the screenshot from a "New Feedback with Screenshot" button.
 * @param {object} [options.delivery] Where Send goes. Defaults to /feedback on the page's own site.
 * @param {string} [options.delivery.url] Address that takes the report.
 * @param {string} [options.delivery.email] An email address to use instead. The person's mail app sends it.
 * @param {string} [options.delivery.github] A GitHub repository to use instead, such as owner/repo. The person
 * submits the issue on GitHub.
 * @param {string} [options.delivery.name] Who receives it, for display.
 * @param {"public"|"private"} [options.delivery.visibility] Who can read reports. A public one is announced and confirmed.
 * @param {string} [options.delivery.security] Where security problems go instead: an email address or an https page.
 * With it, the person can say that a report is about one.
 * @param {string} [options.delivery.from] The account that the receiver will know, for a person who is signed in to
 * your site. The composer shows it in From. It isn't added to the report.
 * @param {string} [options.delivery.notice] Your own warning to show in the draft.
 * @param {number} [options.delivery.maxBytes] Largest request the address accepts.
 * @param {boolean} [options.delivery.later] Whether files can follow the message.
 * @param {Function} [options.delivery.transport] Fetch-compatible function, such as one that adds your site's session.
 * @param {Function} [options.delivery.send] Replaces delivery entirely. Receives the report and returns a promise.
 * @param {boolean} [options.standalone] Show who the report goes to, for a tool that isn't part of the app.
 * @param {boolean} [options.exportOnly] Offer to save a copy without sending.
 * @param {object[]} [options.suggestions] Files the person can add or ignore. An undecided one is left out.
 * @param {string} options.suggestions[].label What the person sees.
 * @param {string} [options.suggestions[].why] One line on why it helps, or what is private in it.
 * @param {File} [options.suggestions[].file] The suggested file.
 * @param {Function} [options.suggestions[].collect] Returns {file} or a promise when needed. Add a data name,
 * such as log.json, to put it with the report's data.
 * @param {boolean} [options.suggestions[].important] Ask once at Send if undecided. Never blocks sending.
 * @param {string} [options.suggestions[].name] Name of a file field in the form that this answers.
 * @param {object[]} [options.form] Groups of detail fields the app wants. Every answer is optional.
 * @param {string} [options.selectedText] Text selected before focus changed. Pass an empty string to turn this off.
 * @param {object[]} [options.collectors] Buttons that add a file on request.
 * @param {string} options.collectors[].label Button label.
 * @param {Function} options.collectors[].collect Returns {file} or a promise.
 * @param {boolean|object} [options.visualFeedback] Offer comments on the page. Use {design: true} to allow design suggestions.
 * @param {Function} [options.extensionBridge] Optional async lookup for an extension that shares screenshots.
 * @param {Function} [options.onSent] Called with the answer after delivery.
 * @returns {Promise<HTMLDialogElement>} Open dialog.
 */
export async function present(options = {}) {
  const selectedText = options.selectedText ?? selectedPageText();
  const { openComposer } = await import("./composer.js");
  return openComposer({ ...options, selectedText });
}
