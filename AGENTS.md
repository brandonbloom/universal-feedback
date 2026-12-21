# Working on UFB

Use optimistic CI/CD in every coordinator and worker thread. Start from the latest origin/main. Commit scoped changes, push them to GitHub and land on main as soon as practical. Run focused checks for the change and let shared CI handle broad verification. Follow up on failing runs. Scope CI to changed projects and their consumers. Update ci/projects.py and its tests when adding a dependency.

Fetch before landing. Integrate concurrent work and retry a rejected non-fast-forward push without force. Respect branch protections and use a pull request when required. Never include reports, private machine data, signing material or build output. Landing code does not authorize publishing packages, deploying a service or submitting apps.

Notify affected Codex workers when a shared contract, SDK or behavior changes. Include the commit, affected surface, migration and any requested action. See HANDOFF.md for coordination details.
