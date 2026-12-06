---
name: resolve-parent-issue
description: Execute the child issues of a named parent issue or epic by delegating each ready issue to an issue-workflow subagent. Use when asked to implement an existing feature backlog or finish an epic through its child tickets.
---

# Resolve a parent issue

Act as coordinator. Take the parent's issue URL or repository-qualified number. Resolve a bare number against the requested repository. Ask one focused question if the target is ambiguous. Check access to the tracker, subagent launcher, issue-workflow and its pr-workflow dependency before dispatch.

## Identify the work

Read the parent, its acceptance criteria, and all pages of its native child relationships. Also inspect explicit implementation checklists in its body, including checked entries. Deduplicate by tracker, repository and issue ID. Follow nested groups to their implementation leaves. Ordinary references and external prerequisites do not authorize work outside the parent. If there are no identifiable children, report that and ask which issues belong to it.

For each child read its current status, dependencies, assignee, active claim and linked PRs. Build a dependency order and identify cycles. Reconcile closed items with their resolution: a duplicate or cancelled ticket can satisfy the parent only if its outcome is accounted for. Track each issue's worker handle, checkout, PR, and outstanding blockers during the run.

## Dispatch one worker per ready issue

Launch independent issues concurrently up to the available worker and review capacity. Use the runtime's isolated checkout option for each concurrent worker, with a separate branch based on the latest target default branch. Serialize workers if checkout isolation is unavailable or if the changes need an agreed interface first. Recheck ownership, PR state and prerequisites immediately before dispatch. Keep a single active worker per ticket; leave an existing claim or open PR with its owner.

Give each worker a self-contained assignment like this:

> Resolve [full child URL] in [repository] using the issue-workflow skill in named-issue mode. The parent is [URL]. Your deliverable is [outcome and acceptance criteria]. Relevant merged prerequisites are [links]. Work only on this ticket in [checkout/branch]. Follow issue-workflow through readiness, claim, implementation, verification, pr-workflow and closeout. If unavailable or blocked, return the reason without selecting another ticket. Return the child and PR links, verification results, merge state, issue state and any action still required.

Supply accessible skill paths if workers lack the coordinator's skill catalog. Use the launcher's documented completion or resume mechanism. If a run is interrupted, reconcile worker, tracker, branch and PR state before resuming. Recover the existing work where possible.

## Finish the parent

After each result verify the tracker and merge state, then dispatch newly unblocked children from the updated base. Continue independent work when another issue needs review, has a dependency cycle, or fails readiness. Follow actionable checks and reviews under the runtime's monitoring rules. When only external decisions or permissions remain, leave affected issues open and report precisely what would unblock them.

Before closing the parent, refresh its child list, reconcile any additions or removals, and check the parent acceptance criteria against the integrated result on the target branch. Run the relevant feature-level verification there. Reconcile any parent checklist with verified outcomes while preserving concurrent edits. Close the parent as completed only when all in-scope outcomes and acceptance criteria are verified. Return the parent link and state, links to each child and its PR, integrated verification results, and outstanding work.
