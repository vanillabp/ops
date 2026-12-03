# VanillaBP operations

This repository describes the routine work around the VanillaBP repositories and,
step by step, automates it.

- [OPERATIONS.md](OPERATIONS.md) lists every recurring task: what triggers it, what is
  done, who does it and when a human has to decide.
- [STOP-LIST.md](STOP-LIST.md) lists the dependency versions we do not take yet.

## What runs

| Workflow                      | When                                                                     | Task |
|-------------------------------|--------------------------------------------------------------------------|------|
| Rerun infrastructure failures | every 15 minutes                                                         | B1   |
| Daily overview                | every morning, 5:30 Vienna                                               | O    |
| Weekly report                 | the hour before the weekly limit of the Claude subscription starts again | W    |
| Keep the schedules alive      | every night                                                              | K    |

The workflows act as the GitHub App `vanillabp-ops`. Settings of this repository:

| Name                      | Kind     | Holds                                          |
|---------------------------|----------|------------------------------------------------|
| `OPS_APP_ID`              | variable | The id of the GitHub App                       |
| `OPS_APP_PRIVATE_KEY`     | secret   | The private key of the GitHub App              |
| `CLAUDE_CODE_OAUTH_TOKEN` | secret   | The token of the VanillaBP Claude subscription |
| `SLACK_BOT_TOKEN`         | secret   | The token of the Slack bot                     |
| `SLACK_CHANNEL_ID`        | variable | The id of the VanillaBP Slack channel          |

`bin/rerun-infra-failures.sh` with `DRY_RUN=1` only prints what it would rerun.
