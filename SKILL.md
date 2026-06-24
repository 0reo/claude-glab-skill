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

**Prefer `glab` over the `gitlab-mcp` MCP server for all GitLab work.** The `gitlab-mcp` SSE server has been unreliable (tools failing to load across sessions; as a stdio server in containers, `npx` cold-start hangs blocking init for up to 30 min — nanoclaw #106). `glab` is simpler and needs no MCP server. In container agents, `glab` ships in the image with `GITLAB_TOKEN` injected via env var.

## Project-specific reference — load it first

This skill is host-global and shared across projects, so it deliberately contains **no**
project-specific IDs, milestone numbers, label names, branch model, or policies.

**Before any GitLab operation, Read `.claude/glab.md` from the project root if it exists.**
That file (when a project provides one) holds the project's numeric/namespace IDs, milestone
`global_id`s, scheduled-pipeline IDs, branch routing, and issue/label policies. The generic
mechanics below apply everywhere; the project file supplies the values to plug into them.
If the file is absent in a repo where you'd expect one (an owned project with established
GitLab workflows), say so explicitly before proceeding — don't silently skip the load.

If you discover a durable project-specific `glab` gotcha or ID while working, record it in that
project's `.claude/glab.md` (create it if absent) — not in this global skill.

## Command hygiene & the Bash guard

Claude Code runs a `bash-lint.py` PreToolUse hook. Unlike the **retired "nah" guard**, it does **not** block command substitution (`$(...)`), backticks, or `bash -c` — those are fine to use freely. It blocks only two narrow classes relevant to glab work:

**1. Piping command output into `python3 -c` / `node -e` to parse JSON.** Use `jq` instead (it's classified as a filesystem read, so it won't trigger a permission prompt):

```bash
# Blocked:  glab api '...' | python3 -c 'import sys,json; ...'
# Use:      glab api '...' | jq '.[] | .title'
```

Note this is specifically about *piping output into an interpreter to parse*. Building a JSON *request body* with `python3` reading from a file (as in the diff-comment recipe below) is fine.

**2. Leaking secrets into the transcript.** The hook blocks `cat`/`head` of `.env`/`.envrc` files, bare `env`/`printenv` dumps, and reads of credential files (`~/.aws/credentials`, `~/.netrc`, SSH private keys, etc.). glab work touches `GITLAB_TOKEN`, so let glab/`curl` read it from the environment itself rather than surfacing it — and as a matter of habit (not hook-enforced) don't `echo "$GITLAB_TOKEN"` into the transcript either.

**Clean pattern — POST to the REST endpoint that takes the ID directly.** Often removes the need to extract one value just to feed it into the next command:

```bash
# Instead of extracting a branch name to pass along, POST straight to the MR pipelines endpoint:
glab api --method POST "projects/<ns>%2F<repo>/merge_requests/<iid>/pipelines"
```

**Foot-gun: `glab api ... | jq ... || echo "X" && glab api ...` runs the second `glab api` REGARDLESS** of the first's success. Bash precedence: `(A || B) && C` evaluates `C` unconditionally after the `||` branch resolves either way. The pattern silently creates duplicate issues/MRs (a "fallback in case parsing fails" idiom that fires the mutation twice). Use a single `glab api` call and process its output in a separate Bash call instead of chaining:

```bash
# WRONG — creates the issue TWICE
glab api --method POST .../issues --field title=X --field description=@f.md | jq -r .iid || echo raw && glab api --method POST .../issues --field title=X --field description=@f.md | head -1

# CORRECT — single call, fail loudly if parsing breaks
glab api --method POST .../issues --field title=X --field description=@f.md
# (then parse the response in a separate, non-mutating Bash call)
```

## Issue / milestone / CI gotchas

Throughout, `<ns>%2F<repo>` is the URL-encoded project path (e.g. `myorg%2Fmyrepo`) and
`<iid>` an MR/issue number. For per-project IDs, milestone numbers, scheduled-pipeline IDs,
branch model, and project-specific policies, see the project reference file (above).

**Milestone `iid` vs `global_id` — they are not interchangeable.** `glab issue create --milestone` takes the **per-project iid**. The REST API path `glab api projects/<ns>%2F<repo>/issues --field "milestone_id=<global_id>"` takes the **global numeric id** — passing the iid here silently no-ops. List both with:

```bash
glab api "projects/<ns>%2F<repo>/milestones?state=active" | jq -r '.[] | "\(.id)\t\(.iid)\t\(.title)"'
```

**`/milestones/<id>/issues` silently IGNORES `state=opened|closed`.** Pull all and filter client-side:

```bash
glab api "projects/<ns>%2F<repo>/milestones/<id>/issues?per_page=100" | jq -r '.[] | select(.state == "opened") | "#\(.iid) \(.title)"'
```

**`glab mr list` can silently fail with exit code 1** — prefer `glab api "projects/<ns>%2F<repo>/merge_requests?..."` for reliable listing.

**`glab ci run` is blocked by `workflow:rules`.** It creates a push/api pipeline; projects that restrict pipelines to `merge_request_event` (common for feature branches) reject it. Trigger via the MR pipelines API instead:

```bash
glab api --method POST "projects/<ns>%2F<repo>/merge_requests/<iid>/pipelines"
# Branch pipeline — endpoint is SINGULAR /pipeline, not /pipelines:
glab api --method POST "projects/<ns>%2F<repo>/pipeline" --field ref=<branch>
```

**Check for an auto-created pipeline BEFORE POSTing one.** A `git push` to an MR source branch usually auto-creates an MR pipeline; POSTing right after creates a duplicate twin on the same SHA. On serialized runners (`resource_group`) the twins then compete with each other, roughly doubling wall-clock. Only POST when the push didn't create one (e.g. after un-drafting, or `workflow:rules` filtered the push):

```bash
glab api "projects/<ns>%2F<repo>/merge_requests/<iid>/pipelines" | jq -r '.[0] | "\(.id) \(.status) \(.sha[0:8])"'
# POST only if empty or the latest pipeline's sha != your new head
```

**`glab issue close` does NOT accept `--comment`.** Two-step it when closing with rationale:

```bash
glab api --method POST "projects/<ns>%2F<repo>/issues/<N>/notes" --field body=@/tmp/close-reason.md
glab api --method PUT  "projects/<ns>%2F<repo>/issues/<N>" --field state_event=close
```

**`||` in CI YAML script lines is a block scalar indicator, not shell OR.** Writing `make foo || echo "warn"` as a script line parses as a YAML block scalar header and silently breaks the job. Use explicit exit-code capture instead:

```yaml
script:
  - make foo; EXIT=$?; if [ "$EXIT" -ne 0 ]; then echo "warn"; fi
```

**`Closes #N` keyword registration can be unreliable.** Identical `Closes #...` syntax has auto-closed on one MR but not another, depending on the target branch at the time. Always verify pre-merge with the `closes_issues` endpoint — if it returns `[]` even with the correct keyword, plan to manually close the issue post-merge regardless of what the description says.

**Bulk-detect auto-close failures across a milestone.** Per-issue `glab api projects/<ns>%2F<repo>/issues/<N>/related_merge_requests` returns every MR that references the issue; any merged MR + still-open issue = auto-close keyword failed for that pair. Use to audit a milestone for shipped-but-unlabelled issues. Combine with the two-step close pattern above.

**`pr-review-toolkit:code-reviewer` aborts on `/uploads/` image refs in MR descriptions.** When the description (or comments) contain `![](/uploads/<hash>/<file>)` markdown for screenshots, the reviewer's image-processing path returns `API Error: 400 Could not process image` and stops mid-review. When dispatching the agent, instruct it to **review the text diff + description only and skip image fetching** (e.g. "do NOT WebFetch the /uploads/ URLs — review the prose and code only"). Read the local screenshots yourself out-of-band before approving.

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

# 2. Create MR — single-line description only
glab mr create --title "Add feature" --description "Implements X"

# With reviewers and labels
glab mr create --title "Fix bug" --reviewer=alice,bob --label="bug,urgent"
```

> ⚠️ **Multi-line / from-file descriptions do NOT belong here.** `glab mr create --description @file.md` ships the literal string `@file.md` as the body (the `@file` expansion is a `glab api --field` feature, not a `glab mr create` feature). For anything multi-line — and any review-grade MR description **is** multi-line — use the documented two-step pattern: `glab mr create … --description "placeholder"`, then `glab api projects/<ns>%2F<repo>/merge_requests/<iid> --method PUT --field description=@/path/to/body.md`. See the **Description PUT gotcha** section below for the full recipe and the two failure modes (literal `@/path` ship + URL-encoded body).

### Reviewing Merge Requests

```bash
# 1. List MRs awaiting your review
glab mr list --reviewer=@me

# 2. Checkout MR locally to test
glab mr checkout <mr-number>

# 3. After testing, approve
glab mr approve <mr-number>          # add --sha <sha> to pin to current HEAD
glab mr revoke <mr-number>           # alias: unapprove

# 4. Top-level review verdict — USE DISCUSSIONS, NOT NOTES
#    `glab mr note` posts a non-resolvable comment. For *code review*
#    (verdict, requested changes, FYI on a specific concern), POST to
#    /discussions instead so the author gets a resolvable thread.
#    See "Beyond approve/note" below for the full flow.
#
#    Use `glab mr note` only for non-review chatter (FYI pings, status
#    updates, bot output) — not for review verdicts.
glab mr note <mr-number> -m "FYI: pipeline restarted"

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

**Draft title gotcha:** when using `--draft` on `glab mr create`, do NOT also prefix `Draft:` in `--title` — the flag already prepends it automatically, giving `Draft: Draft: your title`.

**Description stdin gotcha:** `--description -` (reading from stdin) silently drops the body. The MR is created with an empty description. Verify with `glab mr view <iid>` after create, or use the two-step PUT pattern instead.

**Newline handling — `\n` escape vs real newline:** the `\n` *escape sequence* (as in `$'Summary.\n\nBody'`) only renders reliably for a single-line summary; multi-line `\n` frequently shows up as the literal characters `\n` in the GitLab UI. A *real* newline inside a single-quoted `'...'` string IS preserved as-is, so short multi-line bodies can be written inline with actual line breaks. **For anything large, or containing code fences/backticks, prefer `--field description=@/path/to/body.md` via `glab api`** — it submits raw bytes and is the robust default, avoiding both the `\n`-literal *and* the URL-encoding failure mode below (`@file` expansion only works on `glab api`, not `glab mr create/update` — see Description PUT gotcha below). Also avoid `\!N` history-expansion escapes in bodies — they survive as the literal two chars `\!` (see the `!N` note under Pipeline and Merge Gotchas).

#### Beyond approve/note — review primitives that need `glab api`

`glab mr` does not expose the line-level review surface. For real code review (inline diff comments, suggestions, threads, resolution), drop to `glab api`. All endpoints below take a project ID like `<ns>%2F<repo>` (the `/` is URL-encoded).

**Policy — a PASS is an approval; findings are discussions; never `/notes` for either:**

- **Clean / PASS verdict → `glab mr approve <iid>`** (optionally with a one-line `glab mr note` summary). Do **NOT** open a resolvable `/discussions` thread for a pass — a pass has nothing to resolve, and filing it as a thread you then immediately resolve is noise that misrepresents review state.
- **Findings (FLAG / BLOCK / requested changes / per-line nit) → resolvable `/discussions`**, one thread per distinct finding. Plain `/notes` are non-resolvable and don't participate in the MR's "Resolve thread" workflow, so a reviewer who posts findings via `/notes` looks like idle commentary, not a reviewer — authors can't mark feedback resolved, can't track what's left, and merge-blocking "unresolved threads" rules don't fire.

**Each reviewer is its own review — submit them separately.** When you run more than one reviewer (e.g. the `feature-dev:code-reviewer` + `pr-review-toolkit:silent-failure-hunter` pair), each is an *independent* review: per reviewer, per MR, either **approve** (clean) or open **its own** finding threads, attributed to the reviewer that raised them. Never collapse multiple reviewers into one combined thread or summary — that throws away the independent-perspective signal that is the whole point of running non-overlapping reviewers. Two reviewers → two reviews: both clean → two approvals; mixed → the clean one approves, the other opens its finding threads. (Codified 2026-06-14 after both reviewers were merged into shared threads and a PASS was filed as a resolve-me thread instead of an approval.)

**Thread structure — MANDATORY (finding-only body; resolution is a SEPARATE reply):** a discussion's first note is the *finding* and MUST contain only the finding text + sign-off. Your resolution/response goes in a **separate reply note**, and only then do you mark the thread resolved. **Never bake the resolution into the finding note, and never edit the finding note to record that you addressed it** — that corrupts the review record (the finding must read as the reviewer left it). This holds *even when the fix commit already exists* — do NOT "save an API call" by combining finding + resolution into one body. (This exact shortcut caused rework on 2026-06-14: 8 threads were posted with the resolution inside the finding body and had to be torn apart and re-done as finding-note + reply.) The 3 steps are always distinct calls:

```bash
NS=<ns>%2F<repo>; IID=<iid>
# 1) FINDING ONLY (+ sign-off) — this is the review note
DISC=$(glab api --method POST "projects/$NS/merge_requests/$IID/discussions" \
  --field body=@finding.md | jq -r '.id')
# 2) RESOLUTION/RESPONSE as a reply (separate note on the same thread)
glab api --method POST "projects/$NS/merge_requests/$IID/discussions/$DISC/notes" \
  --field body=@resolution.md
# 3) Mark resolved — ONLY for addressed findings; leave deferred/wontfix threads OPEN
glab api --method PUT "projects/$NS/merge_requests/$IID/discussions/$DISC?resolved=true"
```

- ❌ WRONG: `POST .../discussions --field body="…finding… **Resolution:** fixed in <sha>"` then resolve. The resolution lives in the finding note.
- ✅ RIGHT: finding note = finding only → reply note = resolution → resolve.
- To correct a thread that already has the resolution baked in: `PUT .../discussions/<disc>/notes/<note0_id>` to restore the finding-only text (`note0_id` = `.notes[0].id`), then `POST .../notes` the resolution as a reply.

```bash
# List discussion threads (each thread holds 1+ notes; lines/files attached via "position")
glab api projects/<id>/merge_requests/<iid>/discussions

# Add a top-level (non-positional) thread
glab api projects/<id>/merge_requests/<iid>/discussions \
  --method POST --field body="please reword this paragraph"

# Add a line-level diff comment (anchored to a specific line of the MR diff).
# IMPORTANT: glab's --field "position[k]=v" syntax silently drops position fields
# and posts a plain DiscussionNote (verified 2026-05-09). Use --input with a JSON
# body and an explicit Content-Type header. Both pieces are required:
#   - -H "Content-Type: application/json"  (without it, HTTP 415)
#   - --input <json-file>                  (sends body as JSON, position survives)
#
# Read the three SHAs that frame the diff from the MR object first.
SHAS=$(glab api projects/<id>/merge_requests/<iid> | jq -r '.diff_refs | "\(.base_sha) \(.head_sha) \(.start_sha)"')
read BASE HEAD START <<<"$SHAS"
cat > /tmp/diff-note.json <<EOF
{
  "body": "this branch can drop here",
  "position": {
    "base_sha": "$BASE",
    "head_sha": "$HEAD",
    "start_sha": "$START",
    "position_type": "text",
    "new_path": "src/foo.ts",
    "new_line": 42
  }
}
EOF
glab api --method POST projects/<id>/merge_requests/<iid>/discussions \
  -H "Content-Type: application/json" \
  --input /tmp/diff-note.json
# Verify success: notes[0].type == "DiffNote" (not "DiscussionNote") and notes[0].position
# is the full object (not null). If you see DiscussionNote/null, the position got stripped.

# For multi-line markdown bodies, JSON-encode via python (handles newline escapes):
python3 -c '
import json, sys
body = open("/tmp/comment-body.md").read()
json.dump({
    "body": body,
    "position": {
        "base_sha": "BASE", "head_sha": "HEAD", "start_sha": "START",
        "position_type": "text", "new_path": "src/foo.ts", "new_line": 42
    }
}, sys.stdout)
' > /tmp/diff-note.json

# Suggested-change block (renders the apply-button in the GitLab UI). The
# code fence MUST be the first line of the body; multi-line suggestions use
# ```suggestion:-0+3 to span the next 3 lines.
# Same JSON-body pattern as above; put the suggestion in the "body" field:
cat > /tmp/suggestion.json <<EOF
{
  "body": "\`\`\`suggestion:-0+0\nconst fixed = value.trim()\n\`\`\`",
  "position": {
    "base_sha": "$BASE", "head_sha": "$HEAD", "start_sha": "$START",
    "position_type": "text", "new_path": "src/foo.ts", "new_line": 42
  }
}
EOF
glab api --method POST projects/<id>/merge_requests/<iid>/discussions \
  -H "Content-Type: application/json" --input /tmp/suggestion.json

# Reply to an existing thread
glab api projects/<id>/merge_requests/<iid>/discussions/<discussion_id>/notes \
  --method POST --field body="follow-up note"

# Resolve a thread
glab api "projects/<id>/merge_requests/<iid>/discussions/<discussion_id>?resolved=true" \
  --method PUT

# List unresolved threads (resolvable, not yet resolved). The full 40-char SHA
# `id` printed here is what the resolve PUT above needs — the numeric note id
# silently no-ops. `:id` resolves the project from the cwd git remote.
glab api --paginate "projects/:id/merge_requests/<iid>/discussions" \
  | jq -r '.[] | select(.notes[0].resolvable) | select(.notes[-1].resolved|not)
           | "\(.id)  \(.notes[0].author.username): \(.notes[0].body)"'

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

**URL-encoded description variant.** A second failure mode of the description-write path: content posted via some glab paths is stored **URL-encoded** server-side, so the GitLab page renders literal `%60%60%60` instead of code fences, `%0A` instead of newlines, `%24` for `$`, etc. (verified 2026-05-12). Fix: read it back with `glab api .../issues/<iid> | jq -r .description`, URL-decode (`python3 -c 'import sys,urllib.parse; print(urllib.parse.unquote(sys.stdin.read()))'`), write the decoded markdown to a temp file with the Write tool (not a bash heredoc, which can re-encode), then PUT it via `--field description=@file`. Prevention is the same as above: create/update through `--field description=@file`, which submits raw bytes.

**Closing-keyword regex gotcha:** GitLab's auto-closer matches `(close[sd]?|closing|fix(es|ed|ing)?|resolv(es|ed|ing)?|implement(s|ed|ing)?) +#\d+` at word boundaries — surrounding negation does not save you. "does not close #N" still triggers. Safe non-closing references: `Refs #N`, `Related to #N`, `See also #N`. Always verify the actual list before merge with the `closes_issues` endpoint above.

**For automated multi-comment review** (a whole MR worth of inline findings + replies + resolutions), prefer the `pr-review-toolkit:review-pr` skill, which wires `glab api discussions` for you. Use raw `glab api` only for ad-hoc one-off comments.

### Pipeline and Merge Gotchas

**Watching a CI run: key the watcher on the JOB, not the umbrella pipeline.** A GitLab *pipeline* stays `status: running` while **any** job is still pending — including jobs unrelated to what you care about (e.g. a slow `test-calendar-smoke` queued after `deploy-staging` already failed). A background watcher that polls *pipeline* status therefore never fires (or fires far too late) even though the job you were waiting on finished minutes ago. Poll the specific **job's** status instead:
```bash
# get the job id once, then watch IT to a terminal state
JID=$(glab api "projects/<id>/pipelines/<pid>/jobs?per_page=100" | jq -r '.[]|select(.name=="deploy-staging")|.id')
# watcher loop (run in background): case "$(glab api projects/<id>/jobs/$JID | jq -r .status)" in success|failed|canceled) ... ;; esac
```
And do **not** then say "I'll hold until the watcher reports" — after firing a watcher, either keep doing other work (the completion notification brings you back) or set a guaranteed wake-up fallback, and **act on the notification the moment it arrives**. A watcher you don't return to is the same as no watcher. (Codified 2026-06-14 after a pipeline-keyed watcher silently never fired while `deploy-staging` had already failed.)

**Draft → ready does not auto-trigger a pipeline.** Flipping an MR from draft to ready (`glab mr update <iid> --ready`) does not create a new pipeline. Trigger one explicitly:
```bash
glab api --method POST "projects/<id>/merge_requests/<iid>/pipelines"
```

**`glab mr merge` while a pipeline is pending queues auto-merge silently.** The command prints `✓ Merged!` but the MR stays `state=opened, merged_at=null` until the pipeline passes (`merge_when_pipeline_succeeds=true`). Verify the actual merge state:
```bash
glab api "projects/<id>/merge_requests/<iid>" | jq -r .merged_at
# null → still queued; a timestamp → actually merged
```

**`--auto-merge` may not fire even when the pipeline goes green.** The MR can remain `state=opened` minutes after `pipeline.status=success`. Workaround — once the pipeline is confirmed green, re-run merge without the flag:
```bash
glab mr merge <iid>    # no --auto-merge; merges immediately when pipeline already passed
```

**Auto-mode classifier blocks `glab mr update --ready` when the description has an unchecked `[ ]` item.** The classifier reads the literal `[ ]` as bypassed verification — framing it as deferred ("deferred — requires X", "tracked separately at #N") does not help. Workaround: move deferred steps to a separate "Out of scope" / "Tracked separately" paragraph without checkbox syntax; keep the `[x]`/`[ ]` checklist only for items that actually ran.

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

**FF-only repos: merging MR A silently invalidates MR B.** When the repo's `merge_method` is `ff` (check via `glab api projects/<ns>%2F<repo> | jq -r '.merge_method'`), merging MR A advances `main` and makes MR B's branch a non-fast-forward. `glab mr merge B` then returns `422 Branch cannot be merged` with `detailed_merge_status: "need_rebase"`. Fix path that avoids local force-push:

```bash
# 1. Server-side rebase — no local push, no force-push approval prompts
glab mr rebase <B>

# 2. The CLI prints "✓ Rebase successful!" immediately, but detailed_merge_status
#    takes ~10–15s to flip from need_rebase → mergeable. Poll, don't trust the
#    first response:
sleep 15
glab mr view <B> --output json | jq -r '.detailed_merge_status'   # expect: mergeable

# 3. Once mergeable, merge as usual
glab mr merge <B> --remove-source-branch --yes
```

Avoid local `git push --force-with-lease` to the feature branch — the auto-mode classifier blocks it as destructive without an explicit user request, and `glab mr rebase` does the same job without that gate.

### Managing Issues

```bash
# Create issue with labels
glab issue create --title "Bug in login" --label=bug

# Link MR to issue
glab mr create --title "Fix login" --description "Closes #<issue-number>"

# List your assigned issues
glab issue list --assignee=@me
```

**Issue-create description gotcha:** `glab issue create` has **no** `--description-file` flag, and `--description @file` ships the literal `@/path` string (same trap as `glab mr`). For a multi-line issue body, create via the API with `@file` expansion:

```bash
glab api projects/<id>/issues --method POST \
  --field title="..." --field "labels=Bug,UI" --field description=@/path/to/body.md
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

**Use `curl` directly** — single endpoint, single command. Looks up project numeric id once, then uploads each file:

```bash
export GITLAB_TOKEN=<personal-access-token>  # api scope
PROJECT_ID=12345   # numeric id, NOT the namespace path; find via `glab api "projects/<url-encoded-namespace>" | jq .id`

curl --silent --header "PRIVATE-TOKEN: $GITLAB_TOKEN" \
  --form "file=@/path/to/screenshot.png" \
  "https://gitlab.com/api/v4/projects/${PROJECT_ID}/uploads" \
  | jq -r '.markdown'
# → ![screenshot](/uploads/<hash>/screenshot.png)
```

The returned `.markdown` string is paste-ready for issue/MR descriptions.

**Multi-file upload:** loop over filenames; each invocation is independent.

```bash
for f in before.png after.png; do
  curl --silent --header "PRIVATE-TOKEN: $GITLAB_TOKEN" --form "file=@${f}" \
    "https://gitlab.com/api/v4/projects/${PROJECT_ID}/uploads" | jq -r '.markdown'
done
```

**Wiring into MR descriptions:** capture the markdown lines, compose them into a body file, then push:

```bash
# After collecting embed markdown into /tmp/body.md:
glab api "projects/${PROJECT_ENC}/merge_requests/${IID}" \
  --method PUT --field description=@/tmp/body.md
```

Returned paths are project-relative (`/uploads/<hash>/<name>`) — they render inside the same project's MRs and issues. For cross-project embeds, prefix with the host + project web path.

**Note:** an earlier revision of this skill referenced `scripts/glab-upload-file.sh` as a project-bundled wrapper. That script is not actually present in this project's repo (or others observed). Use the raw `curl` form above. If a project needs a wrapper, create it locally — the contract is just: read `GITLAB_TOKEN` + project id, `curl --form file=@<path>` per file, emit `.markdown` to stdout.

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
