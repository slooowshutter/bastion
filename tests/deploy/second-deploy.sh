#!/bin/bash
# The proof of card E13 that the checker found missing: a second deploy onto
# an engine that RUNS replaces it, and `doctor` passes right after each
# deploy. The lead runs it by hand. It is not in the gate: it needs Tailscale
# connected (the role `host` listens on the tailnet only), and it loads a
# LaunchAgent, under the test label `com.marclamy.bastion.engine.test`, on the root
# `~/.bastion-test`. Both are removed at the end.
#
#   tests/deploy/second-deploy.sh [<deploy script>]
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
deploy="${1:-$repo/deploy/deploy-host.sh}"
root="$HOME/.bastion-test"
label="com.marclamy.bastion.engine.test"
uid="$(id -u)"

tailscale status --json 2> /dev/null | grep -q '"BackendState": "Running"' || { echo "second-deploy.sh: CANNOT RUN, Tailscale is not connected" >&2; exit 3; }
[ -e "$root" ] && { echo "second-deploy.sh: $root exists already. Remove it first" >&2; exit 2; }

cleanup() {
    "$repo/deploy/deploy-host.sh" --test --remove --local > /dev/null 2>&1 || true
    rm -rf "$root"
}
trap cleanup EXIT

pid_of_job() { launchctl print "gui/$uid/$label" 2> /dev/null | awk '$1 == "pid" { print $3 }'; }

echo "--- first deploy"
"$deploy" --test --local > /tmp/pw-second-deploy.1.log 2>&1 || { tail -5 /tmp/pw-second-deploy.1.log; echo "SECOND DEPLOY TEST FAILED: the first deploy"; exit 1; }
first="$(pid_of_job)"
[ -n "$first" ] || { echo "SECOND DEPLOY TEST FAILED: no engine runs after the first deploy"; exit 1; }
# A terminal with a process that does not end at once, as on a host in use.
terminal="$("$root/bin/bastion" --root "$root" term open)"
"$root/bin/bastion" --root "$root" term input "$terminal" "sleep 1000"

echo "--- second deploy, onto the engine $first that runs"
"$deploy" --test --local > /tmp/pw-second-deploy.2.log 2>&1 || { tail -5 /tmp/pw-second-deploy.2.log; echo "SECOND DEPLOY TEST FAILED: the second deploy"; exit 1; }
second="$(pid_of_job)"
[ -n "$second" ] && [ "$second" != "$first" ] || { echo "SECOND DEPLOY TEST FAILED: the job did not come back as a new process (was $first, is ${second:-none})"; exit 1; }
"$root/bin/bastion" --root "$root" doctor | grep -q '^ok *engine' || { echo "SECOND DEPLOY TEST FAILED: doctor after the second deploy"; exit 1; }
rm -f /tmp/pw-second-deploy.1.log /tmp/pw-second-deploy.2.log
echo "SECOND DEPLOY TEST PASSED: engine $first, then engine $second"
