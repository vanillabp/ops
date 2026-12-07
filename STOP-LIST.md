# Stop list

Versions listed here are not merged, neither directly nor indirectly. "Indirectly" means
an update to another dependency whose new version needs one of these versions. Example:
a library release built against Spring Boot 4.2 is blocked as long as Spring Boot 4.2 is.

| Dependency  | Packages                              | Blocked from | Why                                   | Review on  |
|-------------|---------------------------------------|--------------|---------------------------------------|------------|
| Spring Boot | `org.springframework.boot:`           | 4.2          | VanillaBP 2.0 targets Spring Boot 4.1 | 2026-12-09 |
| Quarkus     | `io.quarkus:`, `io.quarkus.platform:` | 4.0          | Not planned for VanillaBP 2.0         | 2026-12-09 |

The column "Packages" names the beginnings of the Maven coordinates of a dependency. A script
reads it to find the direct case (task R1 of OPERATIONS.md); the indirect case needs a
worker which reads the release notes.

## How a pull request is checked against this list

1. Does the pull request raise a listed dependency to or beyond the blocked version?
2. Does the new version of the updated dependency declare a listed dependency at a
   blocked version, in its POM, its BOM or its release notes?
3. Does the updated dependency belong to a release train of a blocked version? Example:
   Spring Cloud or Spring Data versions which belong to Spring Boot 4.2.

If any answer is yes, the pull request stays open and unmerged. The daily overview
names it once; it is not reported again until the list changes.

## Changing this list

Only a maintainer adds, lifts or moves an entry. The review date is when we look at the
entry again, for example because of a security fix only available in the blocked line.

An entry whose review date is "open" is asked about in every weekly report (task W of
OPERATIONS.md): should it stay, and until when? That question counts as work for a
human, so the weekly report goes to Slack.
