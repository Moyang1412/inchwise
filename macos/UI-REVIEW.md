# Native UI review

## Primary path

1. Open **总览** to see content, drafts, releases, staging packages, and metric snapshots.
2. Click **新建内容** or press `⌘N`.
3. Press `⌘F` to focus search, then search by title, body, tag, or platform.
4. Edit the title and source content in **内容**. Use the version selector to inspect generated scripts or articles; generated versions remain read-only.
5. Use **排期** to review the release board and edit the selected release date and platform.
6. Use **生成** to inspect provider state and recent runs. Use **生成草稿** or **运行生成** for the selected episode.
7. Use **复盘** to record metrics and read totals plus recent trends.
8. Use **素材** to review attached assets. Use **发布** to inspect account state, staging packages, and publication receipts.
9. Press **保存** or `⌘S` when editing source content.
10. Use **更多…** for model generation, CSV metrics, assets, platform staging, projection exports, proposal approval, backup, and recovery.

## Interaction rules

- The active workspace is always visible in the detail header.
- The selected row shows title, state color, platform, schedule, or tags.
- Search results update immediately and show an explicit no-result state.
- Switching rows, workspaces, or quitting while edits are dirty asks whether to save, discard, or cancel.
- Review and style workspaces disable editing controls.
- Schedule uses a date picker and a separate clear action; users do not need to type ISO timestamps.
- Technical revision/hash information stays available through the status tooltip.
- Empty workspaces explain the next action instead of showing a blank editor.

## Acceptance checks

- `macos/test-native.sh` passes after UI changes.
- `MediaWorkbench --self-test` passes.
- The application launches as an AppKit Universal binary.
- Native state hash still matches the JavaScript canonical hash.
- The current process is the rebuilt `dist/MediaWorkbench.app`.
- UI labels and status colors work in light and dark system appearances through system colors.
- No DSH, WebKit, or local web-server runtime dependency is linked into the native executable.
- `npm test` passes for the handoff and migration core.

## Known product boundary

The current UI is the native local-first workbench. External platform publishing, image generation, and notarized distribution still require platform credentials or an Apple Developer identity. They are kept behind staging/provider boundaries so those credentials do not leak into the local state model.
