# GitHub Issues

Store specs and tickets in [ruslandoga/mua](https://github.com/ruslandoga/mua/issues).
Before publishing, run `gh repo view --json nameWithOwner` from the checkout.
If it points elsewhere, confirm the target with the user.

## Working with issues

- List open issues with `gh issue list --state open --json number,title,labels`. Add `--label needs-triage` to filter by state.
- Read a ticket with `gh issue view "$number" --json number,title,body,labels,comments`.
- Publish a spec or ticket with `gh issue create --title "$title" --body-file "$file"`.
- Change a [triage label](triage-labels.md) with `gh issue edit "$number" --remove-label "$old" --add-label "$new"`. Omit the removal for a first label.
- Post the reason with `gh issue comment "$number" --body "$reason"` before running `gh issue close "$number"`. A separate comment also works if the issue has already closed.

## Parents and blockers

Use GitHub sub-issues for the tickets in a spec. Add `--parent "$parent"` when creating a ticket, or run `gh issue edit "$parent" --add-sub-issue "$child"` afterward.

Record dependencies with `--blocked-by "$blocker"` at creation or `gh issue edit "$child" --add-blocked-by "$blocker"` later. A ticket is ready to start when all its blockers are closed. Count open blockers with `gh api "repos/{owner}/{repo}/issues/$child" --jq '.issue_dependencies_summary.blocked_by'`.

If GitHub lacks either feature, record the missing links at the top of the child’s description. Use `Part of #<parent>` for the parent and `Blocked by: #<n>, #<n>` for dependencies. List each child in the parent’s task list.

## Triage scope

**PRs as a request surface: no.**

Triage issues only. If a number is ambiguous, check it with `gh pr view "$number"` before treating it as an issue.

## Wayfinding operations

Before starting `/wayfinder`, run `gh label list --search "wayfinder:"`. Create any of the five labels below that are missing with `gh label create "$label"`.

Create a map issue with the `wayfinder:map` label and sections for notes, decisions so far, and open questions (fog). Link each ticket as a sub-issue and label it `wayfinder:research`, `wayfinder:prototype`, `wayfinder:grilling`, or `wayfinder:task`.

If several sessions share a map, designate one session to assign tickets and update the map. Before assigning work, restore any missing decisions from the resolution comments on closed tickets.

Take the first open, unassigned ticket in map order with no open blockers.

```sh
gh api --paginate "repos/{owner}/{repo}/issues/$map/sub_issues" \
  --jq '.[] | select(.state == "open" and (.assignees | length) == 0 and .issue_dependencies_summary.blocked_by == 0) | [.number, .title] | @tsv'
```

If links are in the issue descriptions, check the task list and blocker lines instead.
Assign the ticket with `gh issue edit "$number" --add-assignee "$login"` (use `@me` for yourself). Give each ticket to one session and confirm the assignment before work starts.

Post the answer on the ticket. Add a summary and link under `## Decisions so far` in the map, then close the ticket to unblock dependent work.
