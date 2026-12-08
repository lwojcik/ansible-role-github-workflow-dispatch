#!/bin/sh
# Tests the generated workflow_dispatch scripts with stubbed curl, install, logger and alert.
# Needs ansible-playbook and jq.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
failed=0

check() { # check <description> <command>...
    what=$1
    shift
    if "$@"; then echo "ok - $what"; else echo "not ok - $what"; failed=1; fi
}

render() { # render <suffix> [extra ansible-playbook options]
    suffix=$1
    shift
    ansible-playbook -i localhost, "$here/render.yml" -e "out_dir=$work" -e "suffix=$suffix" \
        -e workflow_dispatch_repo=example/repo -e workflow_dispatch_attempts=2 "$@" >"$work/render.log" ||
        { cat "$work/render.log"; exit 1; }
}

# The alert command records what it was told.
cat >"$work/alert" <<STUB
#!/bin/sh
[ "\$1" = --key ] && cat >/dev/null
echo "\$1 \$2" >>"$work/reports"
STUB
chmod +x "$work/alert"
export ALERT_COMMAND="$work/alert"
printf '#!/bin/sh\n[ $# -gt 4 ] || cat >/dev/null\n' >"$work/bin/logger"
# install without -o and -g, which need root.
cat >"$work/bin/install" <<'STUB'
#!/bin/sh
while [ $# -gt 2 ]; do shift; done
cp "$1" "$2"
STUB
cat >"$work/bin/curl" <<STUB
#!/bin/sh
echo "\$*" >>"$work/curl-calls"
case \$* in
    *--request*) printf '%s' "\$(cat "$work/http-code")" ;;
    *) while [ \$# -gt 0 ]; do [ "\$1" = --output ] && cp "$work/published.json" "\$2"; shift; done ;;
esac
STUB
printf '#!/bin/sh\n:\n' >"$work/bin/sleep"
chmod +x "$work"/bin/*
PATH="$work/bin:$PATH"

render ""
cat >"$work/schedule.json" <<'JSON'
{"calendars": [
  {"workflow": "a.yml", "cron": ["13 4 * * 1-5", "0 12 * * *"], "timezone": "Europe/Warsaw"},
  {"workflow": "b.yaml", "cron": ["5 * * * *"], "timezone": "UTC"},
  {"workflow": "off.yml", "cron": [], "timezone": "UTC"}
]}
JSON
check "a schedule from the inventory builds the crontab" test "$("$work/workflow-dispatch-sync")" = updated
check "each cron expression becomes a job" test "$(grep -c ' root ' "$work/crontab")" = 3
check "jobs are grouped by time zone" test "$(grep -c '^CRON_TZ=' "$work/crontab")" = 2
check "an unscheduled workflow is left out" sh -c "! grep -q off.yml '$work/crontab'"
check "a second run changes nothing" test "$("$work/workflow-dispatch-sync")" = unchanged
check "a good schedule clears the alert" grep -qx -- '--clear dispatch-sync' "$work/reports"

cp "$work/crontab" "$work/good"
echo '{"calendars": [{"workflow": "a.yml", "cron": ["* * * * *; reboot"], "timezone": "UTC"}]}' >"$work/schedule.json"
check "an invalid cron expression is rejected" sh -c "! '$work/workflow-dispatch-sync' >/dev/null"
check "the last good crontab is kept" cmp -s "$work/crontab" "$work/good"
check "a bad schedule is sent to the alert command" grep -qx -- '--key dispatch-sync' "$work/reports"

render -url -e workflow_dispatch_schedule_url=https://example.com/schedule.json
echo '{"calendars": [{"workflow": "c.yml", "cron": ["1 1 * * *"], "timezone": "UTC"}]}' >"$work/published.json"
check "a schedule from a URL builds the crontab" test "$("$work/workflow-dispatch-sync-url")" = updated
check "the URL's workflow is scheduled" grep -q c.yml "$work/crontab"

echo 204 >"$work/http-code"
: >"$work/curl-calls"
check "an accepted dispatch succeeds" "$work/workflow-dispatch" a.yml
echo 404 >"$work/http-code"
: >"$work/curl-calls"
check "a refused dispatch fails" sh -c "! '$work/workflow-dispatch' a.yml"
check "a 404 is not retried" test "$(grep -c . "$work/curl-calls")" = 1
echo 500 >"$work/http-code"
: >"$work/curl-calls"
check "a server error fails after the last attempt" sh -c "! '$work/workflow-dispatch' a.yml"
check "a server error is retried" test "$(grep -c . "$work/curl-calls")" = 2
export ALERT_COMMAND="$work/missing"
echo 204 >"$work/http-code"
check "it works without an alert command" "$work/workflow-dispatch" a.yml
check "a path as workflow name is refused" sh -c "'$work/workflow-dispatch' ../x >/dev/null 2>&1; test \$? = 2"

exit "$failed"
