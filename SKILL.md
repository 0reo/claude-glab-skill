---
name: glab
description: Expert guidance for using the GitLab CLI (glab) to manage GitLab issues, merge requests, CI/CD pipelines, repositories, and other GitLab operations from the command line. Use this skill when the user needs to interact with GitLab resources or perform GitLab workflows.
allowed-tools: Bash, Read, Grep, Glob
---

# GitLab CLI (glab) Skill

Provides guidance for using `glab`, the official GitLab CLI, to perform GitLab operations from the terminal.

## When to Use This Skill

Invoke when the user needs to:
- Create, review, or manage merge requests
- Work with GitLab issues
- Monitor or trigger CI/CD pipelines
- Clone or manage repositories
- Perform any GitLab operation from the command line

## Nah Guard Safety

Claude Code runs a security hook that blocks certain shell patterns. Follow these rules for every glab command you construct directly in the Bash tool.

**Blocked — never use in direct Bash calls:**

| Pattern | Why blocked |
|---------|-------------|
| `VAR=$(glab ...)` | Command substitution |
| `` VAR=`glab ...` `` | Backtick substitution |
| `bash -c "glab ... \| python3 ..."` | bash -c wrapper |
| `curl ... \| python3 -c "..."` | Network input to interpreter |

**Safe — preferred patterns:**

```bash
# Read output directly — no parsing needed for most checks
glab api "projects/0reo%2Farenaams/merge_requests/104/pipelines?per_page=1"

# Sequential commands with && — no substitution
glab mr update 104 --ready && glab api --method POST "projects/0reo%2Farenaams/merge_requests/104/pipelines"

# Multi-line MR description — ANSI-C quoting ($'...' not $(...))
glab mr create --description $'Summary line.\n\nCloses #253'

# Bulk/repeating operations — call a reusable script (stable path = one-time approval)
bash .claude/scripts/gl-merge-ready-mrs.sh
bash .claude/scripts/gl-merge-ready-mrs.sh --dry-run
```

**Core rule — use the REST API endpoint that takes the ID directly:**

Instead of extracting a value from one command to pass to another (which requires `$()`), find the API endpoint that accepts the resource ID you already know:

```bash
# WRONG — needs $() to extract branch name
glab ci run --branch $(glab mr view 104 --output json | python3 -c "...'source_branch'")

# CORRECT — POST directly to the MR pipelines endpoint, no branch name needed
glab api --method POST "projects/0reo%2Farenaams/merge_requests/104/pipelines"
```

## Arena AMS Project Reference

Project: `0reo/arenaams` | Project ID: `313674` | URL-encoded: `0reo%2Farenaams`

```bash
# --- MRs ---
glab api "projects/0reo%2Farenaams/merge_requests?state=opened&per_page=50"
glab api "projects/0reo%2Farenaams/merge_requests/104"
glab api "projects/0reo%2Farenaams/merge_requests/104/pipelines?per_page=1"
glab api --method POST "projects/0reo%2Farenaams/merge_requests/104/pipelines"
glab mr update 104 --repo 0reo/arenaams --ready
glab mr merge 104 --repo 0reo/arenaams --squash=false --remove-source-branch

# --- Issues ---
glab api "projects/0reo%2Farenaams/issues?state=opened&per_page=100"
glab api "projects/0reo%2Farenaams/issues?state=opened&milestone=None&per_page=100"
glab api --method PUT "projects/0reo%2Farenaams/issues/253" --field milestone_id=15
glab api --method PUT "projects/0reo%2Farenaams/issues/253" --field state_event=close

# --- Issue links (RELATED only — BLOCKS/BLOCKED_BY requires paid tier) ---
glab api --method POST projects/313674/issues/253/links --field target_project_id=313674 --field target_issue_iid=254 --field link_type=relates_to

# --- Milestones & Labels ---
glab api "projects/0reo%2Farenaams/milestones?state=active"
glab api "projects/0reo%2Farenaams/labels?per_page=50"
```

**Note:** `glab mr list` can silently fail with exit code 1 — prefer `glab api "projects/0reo%2Farenaams/merge_requests?..."` for reliable listing.

**Note:** `glab ci run` creates a push/api pipeline that `workflow:rules` blocks for feature branches. Always use `glab api --method POST .../merge_requests/N/pipelines` to trigger MR pipelines.

## Prerequisites

Verify glab installation before executing commands:
```bash
glab --version
```

If not installed, inform the user and provide platform-specific installation guidance.

## Authentication Quick Start

Most glab operations require authentication:

```bash
# Interactive authentication
glab auth login

# Check authentication status
glab auth status

# For self-hosted GitLab
glab auth login --hostname gitlab.example.org

# Using environment variables
export GITLAB_TOKEN=your-token
export GITLAB_HOST=gitlab.example.org  # for self-hosted
```

## Core Workflows

### Creating a Merge Request

```bash
# 1. Ensure branch is pushed
git push -u origin feature-branch

# 2. Create MR
glab mr create --title "Add feature" --description "Implements X"

# With reviewers and labels
glab mr create --title "Fix bug" --reviewer=alice,bob --label="bug,urgent"
```

### Reviewing Merge Requests

```bash
# 1. List MRs awaiting your review
glab mr list --reviewer=@me

# 2. Checkout MR locally to test
glab mr checkout <mr-number>

# 3. After testing, approve
glab mr approve <mr-number>          # add --sha <sha> to pin to current HEAD
glab mr revoke <mr-number>           # alias: unapprove

# 4. Top-level review comment
glab mr note <mr-number> -m "Please update tests"

# 5. Inspect MR + thread state
glab mr view <mr-number> -c          # comments + activities; --system-logs for events
glab mr view <mr-number> -F json     # machine-readable; pipe through jq
glab mr diff <mr-number> --raw       # raw diff for piping

# 6. Reviewers and assignees (incremental: + adds, - or ! removes)
glab mr update <mr-number> --reviewer=+alice,-bob
glab mr update <mr-number> --assignee=alice          # bare list replaces

# 7. Approvers
glab mr approvers <mr-number>        # who *can* approve
```

**Draft toggle gotcha:** `glab mr update <id> --ready` flips the draft flag but does NOT strip the literal `Draft:` prefix from the title. Subsequent `glab mr merge` will fail unless you also `glab mr update <id> --title "<no-prefix>"` (or use `glab api ... PUT --field title=...`).

**Auto-merge gotcha:** the `--when-pipeline-succeeds` flag is deprecated; use `--auto-merge` on `glab mr merge`. The deprecation prints a warning but the action still works.

#### Beyond approve/note — review primitives that need `glab api`

`glab mr` does not expose the line-level review surface. For real code review (inline diff comments, suggestions, threads, resolution), drop to `glab api`. All endpoints below take a project ID like `0reo%2Fopen-mic-manager` (the `/` is URL-encoded).

```bash
# List discussion threads (each thread holds 1+ notes; lines/files attached via "position")
glab api projects/<id>/merge_requests/<iid>/discussions

# Add a top-level (non-positional) thread
glab api projects/<id>/merge_requests/<iid>/discussions \
  --method POST --field body="please reword this paragraph"

# Add a line-level diff comment (anchored to a specific line of the MR diff).
# Requires the three SHAs that frame the diff — read them from the MR object first.
SHAS=$(glab api projects/<id>/merge_requests/<iid> | jq -r '.diff_refs | "\(.base_sha) \(.head_sha) \(.start_sha)"')
read BASE HEAD START <<<"$SHAS"
glab api projects/<id>/merge_requests/<iid>/discussions \
  --method POST \
  --field body="this branch can drop here" \
  --field position[base_sha]="$BASE" \
  --field position[head_sha]="$HEAD" \
  --field position[start_sha]="$START" \
  --field position[position_type]=text \
  --field position[new_path]="src/foo.ts" \
  --field position[new_line]=42

# Suggested-change block (renders the apply-button in the GitLab UI). The
# code fence MUST be the first line of the body; multi-line suggestions use
# ```suggestion:-0+3 to span the next 3 lines.
glab api projects/<id>/merge_requests/<iid>/discussions \
  --method POST \
  --field body=@suggestion.md \
  --field "position[base_sha]=$BASE" \
  --field "position[head_sha]=$HEAD" \
  --field "position[start_sha]=$START" \
  --field position[position_type]=text \
  --field position[new_path]=src/foo.ts \
  --field position[new_line]=42
# where suggestion.md starts with:
#   ```suggestion:-0+0
#   const fixed = value.trim()
#   ```

# Reply to an existing thread
glab api projects/<id>/merge_requests/<iid>/discussions/<discussion_id>/notes \
  --method POST --field body="follow-up note"

# Resolve a thread
glab api "projects/<id>/merge_requests/<iid>/discussions/<discussion_id>?resolved=true" \
  --method PUT

# What issues will close on merge — authoritative check (matches `Closes #N`,
# `Refs #N` does not match)
glab api projects/<id>/merge_requests/<iid>/closes_issues
```

**Description PUT gotcha:** `glab mr create --description @file` does NOT read the file — it ships the literal `@/path` string as the body. Same for `glab mr update --description @file`. The working pattern is two-step:

```bash
glab mr create --title "..." --description "placeholder"   # creates MR
glab api projects/<id>/merge_requests/<iid> \
  --method PUT --field description=@/path/to/desc.md       # ships file content
```

**Closing-keyword regex gotcha:** GitLab's auto-closer matches `(close[sd]?|closing|fix(es|ed|ing)?|resolv(es|ed|ing)?|implement(s|ed|ing)?) +#\d+` at word boundaries — surrounding negation does not save you. "does not close #N" still triggers. Safe non-closing references: `Refs #N`, `Related to #N`, `See also #N`. Always verify the actual list before merge with the `closes_issues` endpoint above.

**For automated multi-comment review** (a whole MR worth of inline findings + replies + resolutions), prefer the `pr-review-toolkit:review-pr` skill, which wires `glab api discussions` for you. Use raw `glab api` only for ad-hoc one-off comments.

### Pipeline and Merge Gotchas

**`merge_status: "checking"` settles transiently.** For ~3–5s after a push, `glab api .../merge_requests/<iid>` may report `merge_status: "checking"`. Sleep briefly and re-check before invoking `glab mr merge`.

**`glab mr merge` returns 405.** Fall back to the API:
```bash
glab api "projects/<ns>%2F<repo>/merge_requests/<iid>/merge" --method PUT \
  --field squash=true --field should_remove_source_branch=true
```

**Flag is `--remove-source-branch`, not `--delete-source-branch`** for `glab mr merge`. The "delete" wording is muscle memory from other tools.

**`glab mr list` has no `--state` flag.** Use `--draft`, `--closed`, `--merged`, or `--all` directly.

**Don't escape `!N` MR / issue references in markdown body content.** `\!135` renders literally in GitLab UI, not as a link. The escape only belongs at the shell-input layer; once the body is in a file or single-quoted string, write `!N` literally. Detect with `grep -c '\\!' /path/to/desc.md`. Strip with `sed -i 's/\\!/!/g'` — run twice when the body came back through `glab api ... | jq -r '.description'` (JSON double-escaping).

**`glab mr create` from a different CWD than the worktree.** glab auto-detects source branch from CWD's git state. If the branch lives in a worktree but you invoke from a directory where HEAD is master, glab errors `You must be on a different branch other than "master"`. Pass `--source-branch <branch-name>` to override auto-detection. Common in orchestrator flows where the commit was prepared in a worktree but `glab` runs from the main session CWD.

**Unpublished review comments (draft notes) are invisible to `/notes` and `/discussions`.** Use the dedicated endpoint to find them:
```bash
glab api "projects/<ns>%2F<repo>/merge_requests/<iid>/draft_notes"
```

### Managing Issues

```bash
# Create issue with labels
glab issue create --title "Bug in login" --label=bug

# Link MR to issue
glab mr create --title "Fix login" --description "Closes #<issue-number>"

# List your assigned issues
glab issue list --assignee=@me
```

### Monitoring CI/CD

```bash
# Watch pipeline in progress
glab pipeline ci view

# Check pipeline status
glab ci status

# View logs if failed
glab ci trace

# Retry failed pipeline
glab ci retry

# Lint CI config before pushing
glab ci lint
```

## Common Patterns

### Working Outside Repository Context

When not in a Git repository, specify the repository:
```bash
glab mr list -R owner/repo
glab issue list -R owner/repo
```

### Self-Hosted GitLab

Set hostname for all commands:
```bash
export GITLAB_HOST=gitlab.example.org
# or per-command
glab repo clone gitlab.example.org/owner/repo
```

### Automation and Scripting

Use JSON output for parsing:
```bash
glab mr list --output=json | jq '.[] | .title'
```

### Using the API Command

The `glab api` command provides direct GitLab API access:

```bash
# Basic API call
glab api projects/:id/merge_requests

# IMPORTANT: Pagination uses query parameters in URL, NOT flags
# ❌ WRONG: glab api --per-page=100 projects/:id/jobs
# ✓ CORRECT: glab api "projects/:id/jobs?per_page=100"

# Auto-fetch all pages
glab api --paginate "projects/:id/pipelines/123/jobs?per_page=100"

# POST with data
glab api --method POST projects/:id/issues --field title="Bug" --field description="Details"
```


### Attaching Files (screenshots, images) — `glab api` Gap

`glab api` has no multipart encoder, so `POST /projects/:id/uploads` (the endpoint that returns `/uploads/<hash>/<name>` URLs renderable in GitLab markdown) rejects every `glab api` shape:

| Attempt | Result |
|---------|--------|
| `glab api ".../uploads" -F "file=@img.png"` | `400` — `-F/--field` sends JSON-string values, not multipart parts |
| `glab api ".../uploads" --input img.png` | `400` — `--input` posts raw bytes, no multipart boundary |
| `glab api ".../uploads" --method POST -F "file=@img.png"` | `400` — same |

No `glab` subcommand (`repo`, `mr`, `issue`, `snippet`) exposes `/uploads` either. Verified on glab 1.53.0.

**Use the bundled `scripts/glab-upload-file.sh` helper** (wraps `curl -F` with project auto-detection):

```bash
export GITLAB_TOKEN=<personal-access-token>  # api scope

# From inside any GitLab-origin git repo — project is auto-detected.
bash scripts/glab-upload-file.sh shot-mobile.png shot-desktop.png
# ![shot-mobile](/uploads/abc.../shot-mobile.png)
# ![shot-desktop](/uploads/def.../shot-desktop.png)

# Override project explicitly (no git context or cross-project upload):
GITLAB_PROJECT=group/sub/repo bash scripts/glab-upload-file.sh diagram.png
```

Environment:

| Variable | Required | Default |
|----------|----------|---------|
| `GITLAB_TOKEN` | yes | — |
| `GITLAB_PROJECT` | no | auto-detected from `git remote get-url origin` (ssh and https URLs supported) |
| `GITLAB_HOST` | no | `https://gitlab.com` |

Exit codes: `0` all uploads succeeded; `1` one or more failed (errors to stderr, successful markdown lines still on stdout); `2` usage/missing token; `3` project resolution failed.

**Wiring into MR descriptions:** capture screenshots, upload, pipe into a body file, then push via `glab api`:

```bash
bash scripts/glab-upload-file.sh before.png after.png > /tmp/embeds.md
# Compose body.md referencing the embeds, then:
glab api "projects/$PROJECT_ENC/merge_requests/$IID" --method PUT --field description=@body.md
```

Returned paths are project-relative (`/uploads/<hash>/<name>`) — they render inside the same project's MRs and issues. For cross-project embeds, prefix the host + project web path.

## Best Practices

1. **Verify authentication** before executing commands: `glab auth status`
2. **Use `--help`** to explore command options: `glab <command> --help`
3. **Link MRs to issues** using "Closes #123" in MR description
4. **Lint CI config** before pushing: `glab ci lint`
5. **Check repository context** when commands fail: `git remote -v`

## Common Commands Quick Reference

**Merge Requests:**
- `glab mr list --assignee=@me` - Your assigned MRs
- `glab mr list --reviewer=@me` - MRs for you to review
- `glab mr create` - Create new MR
- `glab mr checkout <number>` - Test MR locally
- `glab mr approve <number>` - Approve MR
- `glab mr revoke <number>` - Revoke approval (alias `unapprove`)
- `glab mr approvers <number>` - List eligible approvers
- `glab mr note <number> -m "..."` - Top-level review comment
- `glab mr view <number> -c` - View MR + threads (`-F json` for jq)
- `glab mr diff <number> --raw` - Raw diff for piping
- `glab mr update <number> --reviewer=+alice,-bob` - Edit reviewers (incremental)
- `glab mr merge <number> --auto-merge` - Merge when pipeline succeeds
- `glab api projects/<id>/merge_requests/<iid>/discussions` - List/create threads (line-level review)
- `glab api projects/<id>/merge_requests/<iid>/closes_issues` - Auto-close verifier

**Issues:**
- `glab issue list` - List all issues
- `glab issue create` - Create new issue
- `glab issue close <number>` - Close issue

**CI/CD:**
- `glab pipeline ci view` - Watch pipeline
- `glab ci status` - Check status
- `glab ci lint` - Validate .gitlab-ci.yml
- `glab ci retry` - Retry failed pipeline

**Repository:**
- `glab repo clone owner/repo` - Clone repository
- `glab repo view` - View repo details
- `glab repo fork` - Fork repository

## Progressive Disclosure

For detailed command documentation, refer to:
- **references/commands-detailed.md** - Comprehensive command reference with all flags and options
- **references/quick-reference.md** - Condensed command cheat sheet
- **references/troubleshooting.md** - Detailed error scenarios and solutions

Load these references when:
- User needs specific flag or option details
- Troubleshooting authentication or connection issues
- Working with advanced features (API, schedules, variables, etc.)

## Common Issues Quick Fixes

**"command not found: glab"** - Install glab or verify PATH

**"401 Unauthorized"** - Run `glab auth login`

**"404 Project Not Found"** - Verify repository name and access permissions

**"not a git repository"** - Navigate to repo or use `-R owner/repo` flag

**"source branch already has a merge request"** - Use `glab mr list` to find existing MR

For detailed troubleshooting, load **references/troubleshooting.md**.

## Notes

- glab auto-detects repository context from Git remote
- Most commands have `--web` flag to open in browser
- Use `--output=json` for scripting and automation
- Multiple GitLab accounts can be authenticated simultaneously
- Commands respect Git configuration and current repository context
