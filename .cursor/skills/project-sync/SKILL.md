---
name: project-sync
description: >-
  Puts the issues of every GitHub repo from the issue-tracking rule into the
  SODa org project #1 as live references (no copies): title, state, labels and
  assignees follow the issue itself. Lists what is missing, then adds it after
  the user's go. Use when the user says project-sync, or asks to bring issues
  into the project board.
argument-hint: "[--closed | repo-name …]"
disable-model-invocation: true
---

# Project sync

Project: `https://github.com/orgs/soda-collections-objects-data-literacy/projects/1`
(number `1`, owner `soda-collections-objects-data-literacy`). A project item
for a real issue is a **reference**, not a copy. Adding one issue twice is
harmless: `gh project item-add` returns the existing item. No auto-add
workflow: the user adds issues by hand, this skill does it in bulk.

Needs the token scope `project` (`gh auth status`). Missing → the user runs
`! gh auth refresh -h github.com -s read:project -s project` and confirms the
code while it is still running; an earlier code does nothing.

## Steps

1. **Read only.** Repos: every GitHub repo in the `issue-tracking` table plus
   `soda_scs_manager` (module mirror: its issues are on the board, too).
   Skip repos of another organization. Default: open issues; `--closed`
   adds closed ones (the board shows them as Done).
   ```bash
   gh project item-list 1 --owner "$O" --limit 1000 --format json   # on the board
   gh issue list -R "$O/$repo" --state open --limit 500 --json url,title
   ```
   Pagination: `item-list --limit` must exceed the board size; check
   `totalCount`.
2. **Report** per repo: on the board / missing. Pairs that look like the same
   problem (same title, or a body that references the other issue) → show
   them, never close or edit on your own.
3. **PAUSE:** "N Issues in M Repos ins Projekt aufnehmen?" One question.
4. On "ja": add the missing URLs. `item-add` takes about 3 s per issue, so
   run the loop in the background (`run_in_background`) for more than ~30.
   ```bash
   gh project item-add 1 --owner "$O" --url "$issue_url"
   ```
5. Re-read `item-list`, report the count and any failure. New items land in
   Backlog; the closing workflow sets closed issues to Done. Changing a
   status is the user's step in the web UI.

## Rules

- Never create draft items for issues that exist in a repo (that is the
  redundancy this skill avoids). Drupal.org issues have no GitHub issue: the
  user adds them as draft items by hand (title, URL in the body).
- Private repos (`jupyterhub`, `keycloak`, `scs-project-website-stack`) show
  their title only to people who may see the repo.
- No `gh project item-delete`/`item-archive` without the user's explicit go.
