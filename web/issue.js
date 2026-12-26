/** @module issue */
import { attached, emailText } from "./mail.js";
import { repositoryPage } from "./destination-names.js";

// GitHub refuses a longer address.
const longest = 8000;

/**
 * Write a report as a GitHub issue. This contacts nobody.
 * @param {object} options
 * @param {string} options.repository Such as example/board.
 * @param {object} options.report From writeReport or readReport.
 * @returns {Promise<object>} href of GitHub's form, text, the files to add by hand, and whether the text has to be pasted.
 */
export async function draftIssue({ repository, report }) {
  const page = repositoryPage(repository);
  if (!page) throw Error("Enter a repository, such as owner/repo.");
  const { subject, text } = await emailText(report, { signature: "" });
  const address = body => page + "/issues/new?" + new URLSearchParams({ title: subject, ...(body && { body }) });
  const whole = address(text), paste = whole.length > longest;
  return { href: paste ? address() : whole, text, files: attached(report), paste };
}

/**
 * Open GitHub's form for a new issue with the report in it. The person still has to submit it there.
 * A link can't carry files, so the browser downloads those for the person to add. Call it from a click.
 * @param {object} options The same as for draftIssue.
 * @param {Function} [options.opening] Called just before the page opens, which may close the window that asked.
 * @returns {Promise<string>} What to tell the person.
 */
export async function openIssue({ opening, ...options }) {
  const { href, text, files, paste } = await draftIssue(options);
  if (paste) await navigator.clipboard.writeText(text).catch(() => {
    throw Error("This is too long for a link, and your browser didn’t allow copying. Save a copy instead.");
  });
  for (const { name, file } of files) {
    const url = URL.createObjectURL(file);
    follow({ href: url, download: name });
    setTimeout(() => URL.revokeObjectURL(url), 30000);
  }
  opening?.();
  follow({ href, target: "_blank", rel: "noopener noreferrer" });
  const steps = [paste && "paste your feedback, which is copied",
    files.length && "add " + files.map(({ name }) => name).join(", ") + " from your downloads"].filter(Boolean);
  return steps.length ? `On GitHub, ${steps.join(" and ")}. Then submit the issue.` : "Submit the issue on GitHub.";
}

function follow(properties) {
  const link = Object.assign(document.createElement("a"), properties);
  link.hidden = true;
  document.body.append(link);
  link.click();
  link.remove();
}
