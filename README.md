# lwojcik.github_workflow_dispatch

[![CircleCI](https://dl.circleci.com/status-badge/img/circleci/V1dwBRtheV4cbV1fcyMadH/2kmp8EaMtfeDbmMYyoQmmJ/tree/main.svg?style=shield)](https://dl.circleci.com/status-badge/redirect/circleci/V1dwBRtheV4cbV1fcyMadH/2kmp8EaMtfeDbmMYyoQmmJ/tree/main)

Starts the workflows of one repo from the server's cron, through GitHub's `workflow_dispatch` API. The workflows need `on: workflow_dispatch`. It does not need a self-hosted runner.

## Why

GitHub Actions scheduling is unreliable: GitHub [documents](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#schedule) that `schedule` runs can be delayed under high load and sometimes dropped. Cron on your own server starts the workflow at the time you set.

What it does not solve: the run still waits for a free runner, and times that pass while your server is down are not made up later. Remove the `schedule` trigger from workflows you move here, or they run twice.

Supported and tested: Debian 13 (trixie), ansible-core 2.21 or newer.

## Install

In `requirements.yml`:

```yaml
roles:
  - name: lwojcik.github_workflow_dispatch
    version: v0.1.0
```

Then `ansible-galaxy install -r requirements.yml`.

## Use

```yaml
- name: Start workflows on time
  hosts: scheduler
  become: true
  roles:
    - role: lwojcik.github_workflow_dispatch
      vars:
        workflow_dispatch_repo: my-org/my-app
        workflow_dispatch_token: "{{ vault_dispatch_token }}"
        workflow_dispatch_schedule:
          - workflow: nightly.yml
            cron: ["13 4 * * 1-5"]
            timezone: Europe/Warsaw
```

The token is a fine-grained token for the repo with only "Actions: Read and write".

## The schedule

Set exactly one of:

- `workflow_dispatch_schedule`, the list shown above.
- `workflow_dispatch_schedule_url`, an HTTPS address of a JSON document with the same list:

  ```json
  {"calendars": [{"workflow": "nightly.yml", "cron": ["13 4 * * 1-5"], "timezone": "Europe/Warsaw"}]}
  ```

Rules:

- `workflow` is a file name ending in `.yml` or `.yaml`.
- `cron` is a list of five-field expressions. An empty list leaves the workflow unscheduled.
- `timezone` is a time zone name such as `UTC`. Jobs are grouped by it with `CRON_TZ`.
- A schedule that cannot be fetched, is invalid or schedules nothing never replaces the last good crontab, and is reported.

The crontab is rebuilt on `workflow_dispatch_sync_calendar` (daily at 03:00 by default).

## Retries

A failed dispatch is retried up to `workflow_dispatch_attempts` times (4), after 10 s, 30 s, 90 s. HTTP 401, 403, 404 and 422 fail at once.

Results go to the journal under the tag `dispatch`. If `/usr/local/sbin/alert` exists, failures are also sent to it (`alert --key <key> <subject>`, details on stdin; `alert --clear <key>` on success).

## File integrity tools

The role does not configure file integrity tools. Exclude `/etc/cron.d/workflow-dispatch`, which is rebuilt from the schedule, and take a new baseline after running the role.

## License

MIT
