# Review

Run one GitHub Actions check per matching Markdown rule on a
self-hosted runner. Each job needs Bash, Git, Ruby 2.6 or newer, GitHub CLI with
`gh api --slurp`, and the selected CLI signed in under the runner account.
Give the runner the `review` label.

## Caller

Save this as `.github/workflows/review.yml` on the default branch.

```yaml
name: Code review

on:
  pull_request_target:
    types: [opened]

permissions:
  contents: write
  pull-requests: write

jobs:
  review:
    uses: kurtbuilds/review/.github/workflows/review.yml@v2
```

The workflow accepts same-repository pull requests, including drafts. It reads
trusted rules from the workflow revision and never checks out the PR. Later
pushes do not trigger reviews. Rerun discovery and all jobs to pick up new
rules that match a changed diff. Rerunning one check reviews the current
diff for that rule.

## Rules

Place one Markdown file per rule in `.github/reviews/`. Use letters, digits,
underscores and hyphens in rule names, starting with a letter or digit.

```markdown
---
paths: ["**/README.md"]
agent: codex
include_context: [matching_diff]
action: commit
---

Keep README files focused on setup and usage. Remove descriptions of internal
control flow. Preserve operational constraints.
```

- `paths` selects files with added lines. Patterns are repository-relative,
  case-sensitive Ruby file globs. A leading `**/` also matches the root.
- `agent` accepts `codex` (default) or `claude`. Optional `model` is passed to
  the selected CLI as `--model`. Omit it to use that CLI's default.
  Codex runs with low reasoning effort.
- `include_context` accepts a list. Choose `matching_diff` (default),
  `matching_files` for full matching files, or `pr_diff` for all changed
  files. Combine them as needed. Add `pr_description` for the PR body.
  Each review includes the repository, PR number, title and branch names.
- `action` accepts `commit` (default) or `comment` for advisory PR reviews.
  Write the review criteria in the prompt. The workflow supplies response
  instructions. Clean checks stay silent.

## Applying corrections

Commit rules can replace unique blocks of added lines in matching regular,
non-executable files outside Git configuration paths. They require a
complete patch and a writable PR branch other than the default branch.
Review generated commits before merging.

Checks run in parallel. Independent fixes can land on the same branch.
If a rule conflicts with another change, its check fails without committing
any part of that rule. Inspect the current diff and rerun that check.
For stacked PRs, sync local branches and restack once after reviews finish.

The agent receives a limited environment without the workflow token.
Use dedicated runners and restrict write access to trusted contributors.
