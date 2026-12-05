![](./readme/vanillabp-headline.png)

[![Apache License V.2](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](./LICENSE)

# VanillaBP operations

This repository describes the routine work around the VanillaBP repositories and,
step by step, automates it.

- [OPERATIONS.md](OPERATIONS.md) lists every recurring task: what triggers it, what is
  done, who does it and when a human has to decide.
- [STOP-LIST.md](STOP-LIST.md) lists the dependency versions we do not take yet.

## What runs

The workflow "Ticker" starts all the others on their timetable, see task T in OPERATIONS.md.

| Workflow                      | When                                                                        | Task    |
|-------------------------------|-----------------------------------------------------------------------------|---------|
| Ticker                        | always; starts the next ticker every 5 hours 45 minutes                     | T       |
| Rerun infrastructure failures | every 15 minutes                                                            | B1      |
| Daily overview                | every morning, 5:30 Vienna                                                  | O       |
| Weekly report                 | the hour before the weekly limit of the Claude subscription starts again    | W       |
| Find work for a worker        | every 30 minutes on working days, 6:20 to 20:50 Vienna                      | Workers |
| Worker                        | started by "Find work for a worker" or by hand                              | Workers |
| Token reminder                | every morning at 8:00; posts only from 14 days before the Claude token ends | T2      |
| Keep the schedules alive      | every night                                                                 | K       |

The workflows act as the GitHub App `vanillabp-ops`. Settings of this repository:

| Name                       | Kind     | Holds                                                                                        |
|----------------------------|----------|----------------------------------------------------------------------------------------------|
| `OPS_APP_ID`               | variable | The id of the GitHub App                                                                     |
| `OPS_APP_PRIVATE_KEY`      | secret   | The private key of the GitHub App                                                            |
| `CLAUDE_CODE_OAUTH_TOKEN`  | secret   | The token of the VanillaBP Claude subscription, made with `claude setup-token` on 2026-12-03 |
| `CLAUDE_TOKEN_VALID_UNTIL` | variable | The day that token ends, one year after it was made                                          |
| `SLACK_BOT_TOKEN`          | secret   | The token of the Slack bot                                                                   |
| `SLACK_CHANNEL_ID`         | variable | The id of the VanillaBP Slack channel                                                        |

`bin/rerun-infra-failures.sh` and `bin/find-work.sh` with `DRY_RUN=1` only print what they would do.

## Noteworthy & Contributors

VanillaBP was developed by [Phactum](https://www.phactum.at) with the intention of giving back to the community as it has benefited the community in the past.

![Phactum](./readme/phactum.png)

Special thanks go to Martin Schimak, [plexiti GmbH](https://plexiti.com/about/), who inspired us to apply DDD to workflow.

## License

Copyright 2026 Phactum Softwareentwicklung GmbH

Licensed under the Apache License, Version 2.0
