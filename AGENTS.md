# Working on UFB

Use optimistic CI/CD. Start from origin/main, run focused checks, push a scoped branch and open a PR to main promptly. Land through GitHub after the basic PR checks pass. Integrate concurrent changes without force and follow up on failures. Never include reports, private machine data, signing material or build output.

Scope basic checks to changed projects and their consumers. Update ci/projects.py and its tests for dependency changes. Full CI runs daily at 08:23 UTC. Before a release, dispatch CI on the exact candidate and verify all jobs pass. Landing code does not authorize publishing packages, deploying a service or submitting apps.

Use the [dogfood loop](.agents/skills/dogfood-loop/SKILL.md) for the private feedback queue. Parallelize independent work in temporary threads. Notify active downstream workers when a shared contract, SDK or behavior changes. Include the PR, commit, affected surface, migration and requested action. Record handoffs for future workers in the repo.
