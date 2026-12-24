# Little List

[Try the hosted example](https://ufb.brandonbloom.name/demo.html) to create and save a report. To test delivery, follow the [repository setup](../../../README.md), run `make serve` at the repository root and open [Little List locally](http://127.0.0.1:8787/demo.html). Use sample data. Everyone with access to that receiver shares the same reports.

The docs build wraps [demo.html](demo.html) in the site layout and serves [demo.js](demo.js) alongside the Web SDK. Add a task and open the embedded composer. The script calls `present` only when you click the feedback button.

- On a phone, shaking it opens the composer too. An iPhone asks first, after **Allow shake to give feedback**.
- **Activity log** records actions such as adding or toggling a task.
- **Page outline** collects the marked heading and count. The task list is private.
- **Sent** uses the local receiver to show reports, add notes and remove a report.
