# Working on UFB

Use optimistic CI/CD. Start from origin/main, run focused checks, push a scoped branch and open a PR to main promptly. Push to an explicit feature branch with `git push -u origin HEAD:refs/heads/codex/<topic>`. Merge tested changes promptly through GitHub. During alpha, check for known failures and follow pending checks through completion after merge. Integrate concurrent changes without force and follow up on failures. Never include reports, private machine data, signing material or build output.

Scope basic checks to changed projects and their consumers. Update ci/projects.py and its tests for dependency changes. Full CI runs daily at 08:23 UTC. Before a release, dispatch CI on the exact candidate and verify all jobs pass. Landing code does not authorize publishing packages or submitting apps to the App Store. iPhone builds of main may always [go to TestFlight](docs/contribute-apple.md#xcode-cloud). Merging a new version in web/package.json [releases the web SDK on GitHub](docs/contribute-web.md#release-the-web-sdk). Merging to main also publishes the website and [deploys the hosted tracker](relay/README.md#deploying).

Use the [dogfood loop](.agents/skills/dogfood-loop/SKILL.md) for the private feedback queue. Keep the coordinator focused on triage, integration and verification. Delegate implementation to component workers in parallel. Notify active downstream workers when a shared contract, SDK or behavior changes. Include the PR, commit, affected surface, migration and requested action. Record handoffs for future workers in the repo.

## Client parity

Follow the [UI principles](docs/ui.md) for wording, interactions and previews. When a screen feels wrong, identify what the person is trying to do before adding an explanation. Ask if the intended outcome is unclear. [Never add explanatory captions](docs/ui.md#no-explanatory-captions): before showing or merging a UI change, read every sentence on each changed screen and delete those the guide doesn’t allow.

For every UI change, check the Mac and iOS apps, web app, web composer, Chromium extension and Safari hosts. Carry the same user outcome to applicable clients using their native controls. Check keyboard, touch, accessibility, privacy and recovery from failure. Keep platform permissions and capture limits intact. In the PR, name the surfaces checked, explain deliberate differences and link any follow-up work. Coordinate independent client changes in parallel.

On the Mac dogfood host, the managed composer and receiver update themselves from main when idle. After landing changes to them, check `~/Library/Application Support/UFB/Dogfood/update.log` there if the new version does not appear. A direct push to main stops updates, so land through a PR. Never replace an open draft or launch an extra copy. See [Mac dogfooding](docs/contribute-apple.md#mac-dogfooding).
