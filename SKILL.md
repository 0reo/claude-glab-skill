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
glab mr approve <mr-number>

# 4. Add review comments
glab mr note <mr-number> -m "Please update tests"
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
- `glab mr merge <number>` - Merge approved MR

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
