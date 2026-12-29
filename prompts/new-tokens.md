Your GitHub tokens are new. This is the same machine and the same session: your checkouts,
commits, builds and files are all still there. Carry on where you stopped.

You were probably about to push. The wait may have been long, so before that:

1. `git fetch` and look whether the default branch moved on, and whether somebody else solved the
   task meanwhile. If the default branch changed what you touch, bring your branch up to date and
   run the affected tests again. Otherwise do not repeat a build which was green.
2. Run `bin/wait-idle.sh` again. The slot you waited for is not kept.

Then finish the task and write `result.md` as your task says.
