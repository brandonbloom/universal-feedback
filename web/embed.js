/** @module embed */
// Importing the embed registers no listeners and collects no page content.
import { selectedPageText } from "./selection.js";

export { selectedPageText };

/**
 * Load a feedback dialog on demand. No collection runs at import time.
 * The product provides an embedded composer. A separate tool provides a
 * standalone composer. Both can send to the same destination.
 * @param {object} [options] Initial draft and optional integrations.
 * @param {string} [options.app] Product the feedback concerns.
 * @param {string} [options.component] Reviewable component name.
 * @param {string} [options.reportingApp] Name of the tool creating the report.
 * @param {string} [options.reportingAppVersion] Version of that tool.
 * @param {boolean} [options.standalone] Show a To line in a standalone tool. Defaults to separateReportingApp.
 * @param {boolean} [options.separateReportingApp] Offer separate product and reporting tool controls for standalone feedback.
 * @param {object} [options.delivery] Custom delivery for an explicit Send action.
 * @param {string} options.delivery.url Destination used for send checks.
 * @param {string} [options.delivery.organization] Display-only organization label alongside the endpoint.
 * @param {string} [options.delivery.name] Display-only destination name alongside the endpoint.
 * @param {"public"|"private"} [options.delivery.audience] Who can read reports. A public one is announced and confirmed.
 * @param {string} [options.delivery.notice] Public visibility or privacy warning shown in the draft in either mode.
 * @param {Function} options.delivery.send Receives the prepared report and returns a promise.
 * @param {Function} [options.extensionBridge] Optional async lookup for an extension that shares screenshots with the embedded composer.
 * @param {boolean|object} [options.visualFeedback] Enable optional page annotations. Use {design: true} to allow design suggestions.
 * @param {boolean} [options.exportOnly] Offer local export without submission.
 * @param {string} [options.subject] Editable subject, up to 120 characters.
 * @param {"generated"} [options.subjectSource] Only for unedited generated subjects.
 * @param {string|Array} [options.message] Editable note. Pass text and {file} blocks to open with files in place,
 * such as the screenshot from a "New Feedback with Screenshot" button.
 * @param {object[]} [options.suggestions] Files the person can add or ignore. An undecided one is left out.
 * @param {string} options.suggestions[].label What the person sees.
 * @param {string} [options.suggestions[].why] One line on why it helps, or what is private in it.
 * @param {File} [options.suggestions[].file] The suggested file.
 * @param {Function} [options.suggestions[].collect] Returns one file descriptor or promise when needed.
 * @param {boolean} [options.suggestions[].important] Ask once at Send if undecided. Never blocks sending.
 * @param {string} [options.suggestions[].name] Name of a file field in the form that this answers.
 * @param {object[]} [options.form] Groups of detail fields the app wants. Every answer is optional.
 * @param {string} [options.selectedText] Optional local suggestion captured before focus changed. Pass an empty string to disable selection suggestions.
 * @param {object[]} [options.sendChecks] Local advisory rules evaluated before sending or exporting.
 * @param {object} [options.client] Receiver with base, submit and resume.
 * @param {object[]} [options.collectors] Explicit opt-in actions.
 * @param {string} options.collectors[].label Button label.
 * @param {Function} options.collectors[].collect Return one file descriptor or promise.
 * @param {Function} [options.onSent] Called with the receipt after delivery.
 * @returns {Promise<HTMLDialogElement>} Open dialog.
 */
export async function present(options = {}) {
  const selectedText = options.selectedText ?? selectedPageText();
  const { openComposer } = await import("./composer.js");
  return openComposer({ ...options, selectedText });
}
