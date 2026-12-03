# 0.003 – Machine check-in hook

Add the repo-local MACHINE CHECK-IN HOOK step to `start.ai`, and copy `scripts/check-checkin-hook.sh` and `scripts/check-checkin-hook.ps1` from `fishdan/fishdan-terraform` main.

The hook is installed per machine by those scripts (idempotent; never `--force` over a different `core.hooksPath`; do not install on shared or agent boxes). The machine a commit was made on lives on the commit as a `Machine:` trailer. This repo does not add a check-in workflow or secrets.

No sync, mailbox, or deploy change.
