# MediaWorkbench product UI direction

> 界面判断标准以 `docs/design/principles.md`（CutLoom 设计原则，Mac 版）为准；本文件与之冲突时按原则文件执行。

## Product role

MediaWorkbench is a local-first editorial desk. The primary user journey is:

1. decide what to make;
2. shape it into a draft;
3. schedule one or more platform releases;
4. prepare platform packages;
5. review observed results;
6. reuse the learning in the next piece.

The interface must make that loop visible. Core protocol details belong in secondary surfaces and tooltips.

## Information architecture

- **总览**: what needs attention today, recent drafts, upcoming releases, latest results;
- **内容**: episode list, editor, draft versions, review state;
- **排期**: calendar and release board grouped by platform/status;
- **复盘**: metric trends, release comparison, source and confidence;
- **素材**: assets, provenance, preview, attached episodes;
- **生成**: generation runs, provider state, output versions, and provenance;
- **发布**: platform staging packages, account status, receipts, approval gates;
- **规则**: style cards and reusable writing context.

## Layout

Use a native three-part desktop layout:

- sidebar: brand, primary create action, navigation, search;
- workspace header: page title, scope/filter, primary contextual action;
- content canvas: cards, tables, editor or calendar appropriate to the selected workspace.

The editor should open as a focused workspace with a list-to-detail split and a clear version/approval rail. Generated article and script versions are visible in a version selector and remain read-only until a deliberate new version action is taken. The schedule workspace uses a release overview panel instead of the article editor. The home dashboard should not expose raw JSON, hashes, or every operation button.

## Visual system

- system semantic colors only, with one accent color for primary actions;
- 8pt spacing scale; 12px corner radius for cards; 1px separators;
- title 24/28 semibold, section title 17/22 semibold, body 15/22;
- status shown by both text and color;
- technical metadata appears in secondary text, tooltip, or an inspector;
- one primary action per screen; all destructive or external actions require an explicit confirmation;
- empty states explain the next useful action;
- dark mode must use semantic AppKit colors.

## Interaction principles

- `⌘N` creates an episode; `⌘F` focuses search; `⌘S` saves;
- switching a dirty editor asks save, discard, or cancel;
- platform release is a separate object from the episode;
- generated output is a version with provenance, never an overwrite without a visible new version;
- staging and remote publishing are visibly different states;
- every external or irreversible action has a reviewable receipt.

## Acceptance standard

A screen is ready when a new user can identify its purpose within three seconds, complete its primary task without reading implementation terms, recover from an empty state, and understand what changed after an action. Existing native replay tests must continue to pass after UI changes.
