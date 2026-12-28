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
    uses: kurtbuilds/review/.github/workflows/review.yml@v3
```

The workflow accepts same-repository pull requests, including drafts. It reads
trusted rules from the workflow revision. The agent works in a full
checkout of the PR with its normal tools, in the CLI's sandbox. Later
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
action: commit
---

Keep README files focused on setup and usage. Remove descriptions of internal
control flow. Preserve operational constraints.
```

- `paths` selects files with added lines. Patterns are repository-relative,
  case-sensitive Ruby file globs. A leading `**/` also matches the root.
- `agent` accepts `codex` (default), `claude`, or `agy`. Optional `model` is
  passed to the selected CLI as `--model`. Omit it to use that CLI's default.
  agy has no read-only mode. For comment rules its edits are discarded. agy
  lists each effort as its own model, so the action joins them:
  `model: gemini-4-neon` with `effort: medium` runs `gemini-4-neon-medium`.
- `effort` accepts `low`, `medium`, `high`, `xhigh`, or `max`. Codex defaults
  to `low`; the other CLIs default to their own setting.
- `skip: {agent: [...]}` lists agents (`claude`, `codex`, `agy`) whose pull
  requests the rule skips. One agent can be given without a list. For
  example, `skip: {agent: codex}` keeps a Codex rule off Codex pull requests. The workflow finds agents from the
  branch prefix (`claude/`, `codex/`, `agy/`), each commit's author name
  (`Claude`, `Codex`, `Gemini`), `Co-Authored-By` trailers with those names,
  and Claude Code's PR footer. agy signs as `Gemini`. A pull request can come from
  several agents. If no clue names an agent, no rule skips it.
- `action` accepts `commit` (default) or `comment` for advisory PR reviews.
  Write the review criteria in the prompt. The workflow supplies response
  instructions. Clean checks stay silent.

## Applying corrections

The agent edits the matching files in its checkout, and the action commits the
result. Edits to other files are ignored. Matching files must be regular,
non-executable, and outside Git configuration paths, on a writable PR branch
other than the default branch. Review generated commits before merging.

Checks run in parallel. Independent fixes can land on the same branch.
If a rule conflicts with another change, its check fails without committing
any part of that rule. Inspect the current diff and rerun that check.
For stacked PRs, sync local branches and restack once after reviews finish.

The agent receives a limited environment without the workflow token, but it can
read files that the runner account can read.
Use dedicated runners and restrict write access to trusted contributors.
