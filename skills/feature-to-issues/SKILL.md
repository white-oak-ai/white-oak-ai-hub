---
name: feature-to-issues
description: Turn a feature idea into a product and technical design, then create grouped implementation issues in the project's tracker. Use when asked to break a feature into tickets, plan an epic, or design a feature and file the work.
---

# Feature to issues

Start with the feature description. Identify the intended user, the task they want to complete, and what success looks like. Resolve the repository and tracker from the request, then from project configuration or the repository remote. Read relevant project instructions, existing behavior, implementation paths, issue templates, and related open and closed tickets before deciding where the work belongs.

## Make the design decisions

Trace the main user journey and the failure or recovery paths that affect it. Decide how the feature fits the existing product and architecture. Identify the affected interfaces, data lifecycle, permissions, compatibility and rollout needs where relevant. Anchor choices in specific existing components and explain consequential tradeoffs briefly.

Choose routine design and implementation details yourself. If missing information would materially change the outcome and the repository cannot answer it, ask the single highest-impact question and wait. Give a concrete example or a suggested default when helpful. Incorporate the answer before deciding whether another question is necessary. Proceed directly when the evidence is sufficient.

## Group the work

Use the feature as the parent issue or epic. Split its work into independently verifiable outcomes, preferably end-to-end slices of the user journey. For a small feature with one deliverable, use a single issue. Follow established tracker grouping conventions when available. Identify genuine prerequisites and which slices can proceed independently.

Give the parent the user goal, scope, chosen design, significant assumptions, and feature-level acceptance criteria. Give each child an outcome-oriented title, enough context to work on it independently, relevant implementation touchpoints, observable acceptance criteria and a verification method. Fit these details into the project's issue templates.

## File and verify

When the request includes filing issues, create them in the resolved tracker. For a draft request, return the proposed issues in chat. Ask one question before filing if the destination is ambiguous.

Check for existing equivalents before each creation, including after an ambiguous write failure. Reuse matching issues, respecting their existing scope. Create the parent first, then its children. Use native parent and dependency relationships when available. Otherwise add a linked checklist to the parent and reference it from each child. Preserve existing issue content during updates.

Read back the resulting issues and verify their grouping and dependency links. Return the parent link, linked implementation issues in dependency order, and any material assumptions. If access or a partial failure prevents completion, identify what was filed and provide the remaining issue drafts.
