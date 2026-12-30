# UI principles

People open Feedback in the middle of doing something else. Help them say what happened, see what they’re sharing and get back to work.

Assume people know their settings and their system. They come back often enough to learn where things are, and not often enough to memorize them. Show state and choices where they matter. Leave out lessons, and leave out jargon.

## No explanatory captions

Don’t put a line of text under a control to say what it does, why it’s there or what happens next. If the control is unclear, fix its name. If it’s clear, the line is noise. Moving the line somewhere else, making it smaller or graying it doesn’t help. Delete it.

| Removed | Because |
| --- | --- |
| “Hear back when it’s fixed.” under **Sign In…** | People know what signing in is for. |
| “Filenames and full contents are included unchanged.” | That’s what attaching a file does. |
| “They’ll see your email address, like any email.” | It says itself that nothing is unusual. |
| “Your draft is unchanged.” after a failed send | The draft is right there. |
| “Retrying never sends it twice.” beside **Retry** | Nobody expects it to. |
| “Can’t send to GitHub Issues from here.” beside **Save** | The button already says what it does. |

The same goes for text that a site or app supplies, such as the `why` of a sign-in request. Show it only in the step where the person has chosen to act on it.

A sentence may stay only if it is one of these:

- A problem, beside the button or field it affects
- A surprise in this very draft that names the thing, such as “IMG_1.jpg includes where it was taken.”
- A question that needs an answer before the draft can go on
- What a system permission or a sign-in is for, at the moment of asking
- The one gray line that says what a suggestion contains

Before showing a screen to anyone, read every sentence on it and delete each one that isn’t on this list.

## Same everywhere, or native

Someone who learned one UFB screen should recognize the next one. Share what they learn: the order of a draft, the words, the marks, what each color means and where a problem appears. Leave the rest to the platform.

**When a shared choice and the platform differ, the platform wins.** Use its own controls and materials, such as Liquid Glass on Mac and iPhone, before drawing a custom one. Keep the words and meanings that still fit, and explain the difference in the pull request.

| Same everywhere | Up to the platform |
| --- | --- |
| Order of the draft, and what is hidden until it matters | Window, sheet, page or popup, and how it closes |
| Names of actions and states | Capitals: **Save a Copy…** on Mac and iPhone, **Save a copy** on the web and Android |
| One prominent button, which names what happens next | Its shape, material and color, and where it sits: lower right on a large screen, top right on iPhone and Android |
| A problem appears beside the button or field it affects | Which side, when there is no room to the left |
| Icons and their meaning | Hover for tips and row actions with a pointer. Tap, swipe or a menu for touch. |
| What red, orange, blue and green mean | Exact shades, system fonts and materials |

Places to write and to read reports use the platform’s neutral surface: white, or gray in dark mode. On the web, the prominent button is ink navy in light mode. A native app uses the system’s prominent button, with ink as its tint only where that looks at home. Warm paper can sit behind them on the web, and the website keeps its [own colors](branding.html). Web surfaces share one set of icons and controls.

## Composer anatomy

A draft reads from top to bottom: **To** in a standalone composer, **From** if it matters, an optional **Subject**, the message, details, media, files and suggestions. On the web and Mac, labels line up in one column. On iPhone, each value follows its label, as in Mail. The buttons for files and capture stay in reach beside **Send** while the rest scrolls. Open menus over the draft so the message stays put.

### Tell the story with pictures

The message is a run of blocks: text, a picture, more text. People can write before, between and after pictures. A picture or video is always a whole block, never part of a line of text.

- Attaching, pasting or capturing one picture puts it in the message at the cursor. Adding several at once puts them in the gallery.
- Every block can move up, move down, or leave the message for the gallery. Offer this in a menu that works by pointer, keyboard and touch. Dragging is a shortcut.
- Removing a picture joins the text around it. Nobody should lose words by removing a picture.
- Save the order inside the message itself. Each placed picture is a Markdown image in its own paragraph, and each placed video is a link.

Pictures and videos outside the message share a **Media** gallery. Everything else goes under **Files** with a generic icon and a quiet size. Long groups collapse.

### Suggestions are easy to ignore

Keep suggestions visible and distinct from attachments. Offer **+**, **×** and **Add all** with accessible names. An undecided suggestion is left out, and **Send** doesn’t stop to mention it.

An app can mark a suggestion as **important**, such as a log that would help but might hold private details. It is never included on its own. If it is still undecided, **Send** asks once, with the choice to include it or send without it. The question slows the person down. It never prevents sending.

**Send** also stops when something looks wrong: the message mentions a screenshot that isn’t there, or the report will be public.

Include a screenshot from the start only when the person began by asking for one, as in clicking a window in [Quick Feedback](#quick-feedback). Otherwise suggest it. A [TV](#on-a-tv) is the exception.

### A shake is a shortcut

An app can open its embedded form when someone [shakes their phone](web.html#shake). The app adds it, and nothing listens otherwise.

- Keep a visible button that does the same. Some people can't shake a phone.
- Let people turn it off where the app keeps its settings.
- Ignore a shake while a draft is open. On iPhone, a shake while typing means Undo.
- Open an ordinary draft. Suggest a screenshot, and never include one because of a shake.

### On a TV

People hold a remote, sit far away and would rather talk than type. Feedback there is one short screen.

- Picture the app before the screen covers it, and include the picture from the start. A TV is less likely to show something private. Keep the picture and the button that removes it beside the message.
- Open the keyboard straight away, because it has the microphone. On Android TV, keep the whole draft above it, and let its **Send** key send. On Apple TV the keyboard fills the screen, so come back to the draft with **Send** in focus.
- Make every control reachable with the arrows, and make focus obvious from across a room.
- Offer only **Send**. A TV has nowhere to save a copy.
- Confirm over the app, and go back to what the person was watching.

### Who chooses the destination

| | Embedded form | Standalone composer |
| --- | --- | --- |
| Who decides where it goes | The app or site that owns the form | The person, through their own tool |
| How to change it | The app or site changes its settings | Type in **To** or pick a suggestion. Written answers come along. |
| What the draft shows | No **To** line. A notice when the owner supplies one, such as “This creates a public issue.” | **To**, with the destination and who can read reports |

In a standalone composer, **To** is a text field, as in a mail app. Selecting it selects what’s there, so typing replaces it.

- Suggest the destinations this person already has: the open site, the preset and recent addresses kept on the device. Narrow the list as they type, with the best matches first. Picking one works by pointer, keyboard and touch.
- Use an email address as soon as it’s complete. Never fill in a guess that the person didn’t pick. Show the rest of a match in gray, and add it only on Tab, Right Arrow or Return. Return keeps an address that is already complete.
- Show the matched destination type beside **To** with a small icon and an accessible name. Clear it when the address is incomplete or ambiguous. It identifies the integration, even when sending is unavailable. Use a service’s own mark where it has one, such as GitHub’s, because a generic symbol doesn’t say which service it is.
- While the text is unfinished there is no destination, and **Send** is gray. Never keep the last one behind it.
- When the chosen place can’t take the draft, **Save** takes over from **Send**. Don’t add a line about it. The mark on the address has the reason in its tip.
- Show who can read reports at the end of the line. A padlock alone is enough for private. Say **Public** or **Readers not stated** in words. Either one opens the name, exact address and privacy policy.
- Show recipient errors in **To**. Use red text and an error icon with details on hover, keyboard focus or tap. Say the same beside **Send**. Let people finish typing before flagging an incomplete address.
- A new draft starts in the message, not in **To**. Picking a destination returns there.

### From appears when it matters

Most feedback comes from nobody in particular, so keep **From** hidden. Show it under **To** when the receiver will learn an account or device, when it asks who is writing and this composer can sign in, or when the person wants to say. An email doesn’t bring it up, because everyone knows that it shows their address.

- Offer the choices in one menu: no name, a typed name, **Anonymous**, and any account signed in for this destination.
- Make a verified account look different from a typed name.
- Leave **Anonymous** out where the receiver would know anyway, such as in email.

The [identity spec](identity.html#51-the-from-line) has the rules. Every composer has this line, and the iPhone app can sign in. The web composers can’t. They stay quiet when a site only asks, say so if the person opens **From**, and offer a saved copy when the site insists.

### A private way for security problems

Offer **Security problem?** in the details of the destination, and again in the question before a public report. Marking a draft changes where it goes, never what it says, and sends nothing.

- Look for the site’s [security contact](sink.html) only after the person marks the draft. Show what was found and where it came from before anything is sent.
- Never send a marked report to a public destination. If there is no private contact, say so and offer a typed address or a saved copy.
- **Not a security problem** brings the usual destination back.
- An embedded form offers this only if its owner gives a security contact.
- Never guess from someone’s words that a report is about security.

### Ask only for wanted details

Show detail fields such as steps, build or browser only when the app or site asks for them. An app asks through its SDK, and a site through its [description](sink.html).

- Every field is optional for the person writing.
- A field or group can depend on another answer. If **Platform** is Web, **Browser** can appear. Leave out the answers to fields that are no longer shown.
- Collapse the answers that software already filled in, and show their values on the collapsed line. The person can open, correct or remove it.

## Quick Feedback

**Quick Feedback** is a small form over whatever the person is looking at. It takes words, pictures or both, then gets out of the way. The full form holds everything else, such as subjects, detail fields, suggestions and files. Only the [Mac app](macos.html#quick) has it.

- Start with the cursor in the message. Someone can type, click a window or drag over an area, in any order and more than once. Holding Option records instead.
- Freeze the screen when the form opens, so an open menu or a passing message can still be captured. Recording shows the live screen.
- **Send** works from here, with the same checks as the full form. When a check needs a closer look, open the full form with everything in place.
- Moving to the full form and back keeps the words and pictures. Closing either one keeps the draft.
- Pictures wait beside the message as thumbnails. Writing between pictures is for the full form.
- If someone switches to another app, close the form and keep the draft. A picture must never cover the real screen.
- Answer a team’s question in the same form, with the question above the message.

Clicking the menu bar icon opens Quick Feedback. If there’s an active draft, an unanswered question or an unread reply, it opens the menu with those first and **New Feedback…** below. Right-click always opens the menu. The keyboard shortcut always starts new feedback.

### One active draft

The **active draft** is the unsent feedback someone is most likely to come back to. There is at most one. Only the active draft marks the menu bar icon, appears in the menu and changes what a click does. All other drafts wait in the feedback window.

| A draft becomes active when | It stops being active when |
| --- | --- |
| Someone adds words, a picture or a file to new feedback | It is sent or deleted |
| Someone reopens it from the feedback window | Another draft becomes active |
| | A day passes without a change |

- An empty form is not a draft. Opening new feedback and closing it untouched leaves the active draft as it was.
- A draft that stops being active is kept, unless it was sent or deleted. Say nothing about the change.
- A report whose delivery is unconfirmed stays active past a day, because it still needs **Retry**.
- An unfinished answer belongs to its question. It is never the active draft.

## Write for the next action

Before adding an explanation, try removing the decision that needs explaining. Use words people recognize.

### One word for each thing

| Word | Means |
| --- | --- |
| **New Feedback** | Starting a draft, and its title until it’s sent |
| **Send** | The report goes out. **Open Email**, **Open Issue** or **Next** when another app or page takes over. |
| **Retry** | Sends the identical report again |
| **Save** | The main button where the app can’t send. It saves the report as a bundle file. |
| **Save a Copy…** | The same, from the menu beside a **Send** that works. Say “bundle” in guides and in tools for developers, not on a button. |
| **Delete Draft** | Removes a draft for good. **Close** keeps it. |
| **Edit as New Draft** | Starts a new report from one that is sent or unconfirmed. If delivery is unconfirmed, a tip says that the first copy may have arrived. |
| **Drafts**, **Sent** | Sections of a list of feedback, in that order. **Needs Your Reply** comes first when there is one. |
| **Unconfirmed** | Sent, with no answer from the receiver |
| **Clear Unsent** | Deletes what was captured for a sent report and never sent |
| **Question**, **Reply**, **You** | Who wrote what in a conversation: a question that waits for an answer, any other message from the receiver, and the person’s own |
| **Feedback** | The button on a site or in an app that opens the form, and that form’s title |

In a **+** menu, name an item after what it adds: **From**, **Signature**. Label a question’s buttons with verbs, as in **Keep Writing** and **Delete Draft**. A label in a list names a state, never an action.

| Moment | Example |
| --- | --- |
| Handing an email to a mail app | **Open Email**, or **Next** on iPhone. Once the mail app has it, assume it was sent: close the draft and keep the report with the sent ones. Say anything the person must still do, such as attaching a file, before that. Keep the draft if the mail app can’t open, says it wasn’t sent, or can’t be seen from the browser. |
| Opening a GitHub issue in the browser | **Open Issue**, or **Next** on iPhone. The person submits it on GitHub, so never say that it was created. Name the files to add before GitHub opens. |
| Sharing a page name and web app version | **Include page details** |
| A system permission would help | Say what it’s for, beside **Allow**. Stay with the person through System Settings and bring them back to the draft. |
| A screenshot seems to be missing | “You mention a screenshot, but no image is attached.” · **Add Screenshot** |
| Delivery succeeds | **Feedback #45 sent** |
| Retrying could fix a failure | **Couldn’t send** · **Retry** |

If retrying won’t help, say what will. Keep the draft.

<h2 id="tools">Feedback tools</h2>

A tool helps someone express a thought. Keep everyday actions beside the message. Show more specific tools after the person chooses a target. For example, **Annotate page** leads to **Track changes** for a sentence or a comment for a region.

| Intent | Offer when | Inside the tool |
| --- | --- | --- |
| Attach evidence | A file can travel with the draft | Choose a file, drop it or paste an image. Inspect and remove it. |
| Show a screen | A browser or device can capture it | Pick a surface. Offer masking where available. |
| Show a sequence | Recording is available | Stop and keep the clip, or cancel and discard it. |
| Point something out | The person can select a page element or region | Add, edit or remove a comment. |
| [Suggest copy](annotations.html#copy-edits) | A short passage can be shared | Opt in to quoting it, edit the text and review the difference. |

Start with what the host supports, then check the target and the destination. Check capabilities without requesting permissions. If capture is unavailable, keep **Attach** handy. If delivery cannot preserve a tool’s output, offer a bundle or an explicit fallback before sending.

Keep the result in the draft. Opening a tool should never send anything. In embedded feedback the host owns the destination. In a standalone composer, use a compact **To** line. Keep warnings about public sharing or recipient changes visible.

## The draft is the review

Show the message, generated subject and included evidence together, with the destination in a standalone composer. Let people inspect attachments and change their minds. Draw attention to a public destination or a change of recipient.

Keep **Send** and **Save a Copy…** distinct. Confirm delivery only when the destination accepts the report and its files.

### Drafts always save themselves

Save every draft on the device as the person writes, with its files. Don’t offer a **Save Draft** item or a switch for saving, and don’t ask about unsaved changes. Closing keeps the draft, and opening the app again offers it. Remove it once it’s sent or the person chooses **Delete Draft**. Ask before deleting, unless the deletion can be undone.

Say nothing when saving works. When it fails, say so in the draft and keep the draft open.

Use the ordinary storage of the app or the browser, which already belongs to one person’s account or profile. Don’t warn about shared computers, ask permission to save or treat a draft as a privacy risk. The form embedded in other people’s sites saves the same way, in that site’s storage, for 30 days.

A suggestion the person hasn’t included isn’t part of the saved draft. Saving never sends anything or uploads it.

A share sheet that hands its draft to the app keeps **Save Draft** as its main button, because that is its whole job. A page without scripts, such as the tracker’s reply form, can’t save.

### Problems sit beside the button that fixes them

Put a failed send in the button’s own row, just left of it. Where the row is too narrow, put it right above. On iPhone and Android, where the button is at the top, put it right under the bar. Wrap a long reason. Never let its arrival move the button, because the click that caused it would miss.

Say what is wrong in our own words, never a browser’s or system’s, and leave out what the button already says. “Couldn’t connect.” sits beside **Retry** and needs no advice. Put codes such as 503 in the details. Clear the line once it no longer applies.

Don’t announce what people can already see, such as a file they just attached. Tell screen readers instead.

### One button, and a menu for the rest

There is one prominent button, and it names what happens next: **Send**, **Open Email**, **Open Issue**, **Retry** or **Save**. The menu beside it holds only other things about sending, without repeating the button: **Save a Copy…** and marking a security problem, which changes where the report goes. Leave the menu out when it would be empty.

**Send** is gray until there is something to send. Command-Return, or Control-Enter elsewhere, sends from anywhere in the draft.

### Show what the reporter doesn’t already expect

An app’s own feedback form reports to the app’s owner, who can be assumed to know the app’s version, page and similar facts already. Keep those out of the draft. List them by name in the fine print, such as under **Privacy controls**, where people can leave them out. On a TV, a quiet **Details** button above the message opens the list.

A standalone composer belongs to the reporter, not to the site, so it shows in the draft what it adds about the app.

### Everything is added from one row

One row of buttons adds everything to the draft: files, a capture, **From**, a signature, the app’s details and any field the receiver asks for. Show the most likely ones as buttons, starting with files and capture. Put the rest in a **+** menu at the end of the row, by name. A suggestion the person dismissed moves there too.

Leave out what is already in the draft and what this destination can’t use. A field the receiver requires is in the draft from the start. Adding a field puts the cursor in it, and removing it puts it back in the row.

On iPhone, iPad, Mac and Android, use the system’s own toolbar and menus for this. Deleting a draft and starting another belong to the draft as a whole, so they are neither in this row nor in the menu beside **Send**. Put them at the top of the draft or where the platform has them.

### An email ends with a signature

The line about UFB is a signature. Show it in gray where it will be sent, with an **×** that leaves it out of this draft. The **+** menu brings it back. Where an app has settings, they hold the text and the usual choice, in an editor with room for several lines. Changing one draft never changes the usual choice.

<h3 id="rules">Remember choices, and ask once</h3>

Pick the quietest of these that works:

1. If the person can’t do anything about it, say nothing.
2. If it’s worth a glance, show an icon with a tip.
3. If it’s new, risky or only the person can say, ask when they choose **Send**. Put every question in one panel, with **Back to Draft** beside **Send**.

Logs, app details and photo locations each follow a rule: **Always**, **Ask** or **Never**. A destination can have its own, and one more covers everywhere else. The draft shows what a rule added, with an **×** that leaves it out this once. A box in the panel turns an answer into the rule for that destination. A missing screenshot or an oversized email has no such box, because the answer depends on the draft.

Settings list the places a person has sent feedback under **Destinations**, and **To** suggests from the same list. Remember an answer for the place, its address and who can read it. If any of those change, treat it as a new place: ask as usual, and make it plain that a public place is public. Don’t explain the change. Keep all of this on the device. A security report leaves no trace in it. A form embedded in a site remembers nothing.

Underline a likely password or key while the person writes, after a pause. Offer **Remove** and **Keep**, and show the real text, since it’s theirs. Ask at **Send** only if they chose neither.

### Marks and colors mean one thing

| Mark or color | Means |
| --- | --- |
| Padlock | Only people the receiver has chosen can read it. Don’t use it for a report that can’t be edited. |
| Globe | Public. Don’t use it for a website or address. |
| Icon before the recipient’s name | What kind of place it is: an envelope for email, the UFB plug for a site that takes UFB reports, a service’s own logo |
| Sparkles | Written on this device by software. **×** clears it. |
| Black bar | Removed before sending. The tip says what, with **Put Back** where possible. In text, the reader sees `[removed]`. |
| Red underline | Looks like a password or key |
| Paperclip, camera | Add files, capture the screen |
| Red | It failed or can’t go there |
| Orange | Unconfirmed, or waiting for the person |
| Blue, green | In progress, resolved |
| Gray | Everything else, including closed and just sent |

Give every icon an accessible name and a tip that works by hover, focus or tap. Never rely on color alone.

## Lists and sent feedback

A row shows the subject, then a gray line with the destination, if they differ, and a short date: the time today, **Yesterday**, then **Dec 19**. Without a subject, use the first words of the message. Use the person’s own time zone. Add a colored label only for something that needs them or has changed. Sent and received are the normal case and get no label.

Show an opened report the way it was written, with pictures in place. The conversation reads like an email thread, because people write long messages:

- Each message takes the full width, with a thin line between messages. Don’t use bubbles or put the two sides on different edges.
- The original report is the first message. The newest is last.
- **You**, **Reply** or **Question** heads each message, with its time at the other end of the line. **Question** is orange, the color of something that waits for the person.
- The reply box comes after the last message and takes the full width. Its add buttons and **Send** are in a row below it, unless the platform puts them elsewhere.

On a wide screen, keep the list beside the open report, and write drafts in that same place.

### Add to a report after sending

A sent report never changes. What the person adds later becomes a new message at the end of the conversation, with its pictures and files in place. It can have files and no words. Once sent, it can’t be edited either.

Give the reply box the same file, capture and **+** controls as a draft. Dropping or pasting a file anywhere on the open report adds it to the reply. Nothing leaves the device before **Send**.

The reply’s **+** menu also lists, by name, what the draft’s menu still offered when the report was sent, such as a suggested screenshot or the app’s details. Use what was captured then, not a new capture. A file the person added and then removed is gone. Keep unsent items on the device for 30 days, or until the report leaves the local list if that is sooner. End that group with **Clear Unsent**. Never store unsent items from a report marked as a security problem.

Leave out the reply box where the receiver gives no address for replies, and keep nothing unsent there. If sending fails, keep the reply and its files in the box, with the problem beside **Send**.

## Let success be quiet

Let the confirmation disappear after three seconds. Selecting **#45** keeps details open. The number counts successful sends locally and can repeat in another tab. Put the full reference in details for support.

A native app can return directly to **Sent**. Never let a timer erase an error or interrupt a new draft.

## Check the same task across clients

Try the embedded form, Studio, browser extension, tracker, Apple apps and Android sample. Keep the outcome and vocabulary consistent. Use native controls where they fit. Explain intentional differences in the pull request.

Check keyboard access, touch, screen readers, reduced motion and both system appearances. Use synthetic drafts in [SwiftBook](contribute-apple.html) and [Storybook](storybook.html). Show matching light and dark screenshots in the guides.

For a visible change, bring before and after pictures and something to try with made-up data. Mark the newest round and replace old pictures. Click through the running app too, because a picture can’t show a control that ignores clicks.
