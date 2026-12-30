## When your tokens get old

Your GitHub tokens live one hour. `wait-idle.sh` ends with exit code 75 when they are too old for a
push. It then took no slot, so do not push. The same holds when `gh` or `git` says "Bad
credentials" or "Authentication failed" although it worked before. In both cases:

1. Commit what you have, locally.
2. Write `STATUS: new-tokens` as the only line of `result.md` in the output directory and end your turn.

You get new tokens and are asked to go on in this same session, with everything on this machine
still in place. That is not a failure and no reason to ask anybody. This status may be used
whatever list of statuses your task names.

## Who has to act on your result

`STATUS: needs-human` sends a message to a maintainer's phone. Use it only when a person has
to do or decide something which you may not. The second line of `result.md` is then
`TODO: ` and one sentence in plain English which says exactly what: "Decide on <link> whether
...", "Change the setting ... of <repository>". If there are options, name the one you recommend.
The maintainer reads this line in the message, so it must make sense on its own. What your task
says about privacy holds for it too.

A pull request which only has to be reviewed and merged needs nobody on the phone, no matter
whether you opened it or found it: the maintainers do that in their sessions. Then the status is
`STATUS: pull-request` for your own and `STATUS: nothing-to-do` for one which was there already.

If only something technical stopped you (no free build slot, GitHub or Maven Central did not
answer, no time left) and trying again later can work, no person has to act. Then use
`STATUS: retry` and say what stopped you. A later worker takes the target on again, once.
