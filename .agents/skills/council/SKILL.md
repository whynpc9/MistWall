---
name: council
description: Run independent, scored reviews of MistWall (岚映) native macOS designs or implementation screenshots. Use for UI Council, 界面盲评, or comparing design rounds against a scoring threshold.
---

# MistWall UI Council

Keep the user's scope, designer, reviewers, threshold, round limit and delivery boundaries. For a review-only request, return findings after one round. Start revisions only when requested. Without a threshold, report scores and ranking without declaring a pass.

## Prepare the native evidence

Use the [product guide](../../../README.zh-CN.md) and the requested design brief. Pick states relevant to the change and keep the same data and frame order across comparable rounds.

| Surface | What to follow across frames |
|---|---|
| [Control panel](../../../Sources/MistWall/ControlPanel.swift) | At the actual single-display size, check the empty state, picking a clip, playing and pausing. Check long Chinese labels and filenames, preview contrast, and distinctions between original, economy copy, offline fallback and missing media. |
| [Multiple displays](../../../Sources/MistWall/ArrangementView.swift) | At the multi-display size, trace the same display number, primary marker, selection, video and pause state through sidebar, arrangement and details. For swaps, the video moves while scaling and manual pause stay with the display. |
| Settings popover and [menu bar](../../../Sources/MistWall/main.swift) | Check global versus per-display actions, checked and disabled items, popover clipping, and whether the status and next action agree with the panel. |

Check light and dark appearance for palette or material changes. Inspect icon legibility and focus or hover feedback where captured. List any required states that could not be observed.

- **Design** — Save the proposal, original frames, fixture source and pinned dependencies where applicable. Label simulated displays and offscreen renders.
- **Implementation** — Capture the running AppKit/SwiftUI app and pair frames with the corresponding design when available. [Build](../../../script/build_and_run.sh) with `./script/build_and_run.sh --build` if needed. Verify the running bundle path and executable hash. Another `local.MistWall` instance can receive the launch. A build, launch check or README image alone cannot establish the reviewed UI.
- For live capture, follow the user's Terra High preference and GUI handoff rules. Give one operator exclusive control. Use isolated test data such as the bundled Dusk clip. A separate checkout still shares Application Support/MistWall. Preserve personal media, settings and system wallpaper. Keep private details out of reviewer images.

## Freeze and review

1. Number the round. Record the revision and any uncommitted changes, macOS version, appearance, display layout, scale, window size and data state. Give each frame a stable ID. Archive the evidence with a SHA-256 manifest and verify the files before distribution. Keep reviewer notes and scores outside the snapshot.
2. Resolve models and settings against the current host before delegation. The usual seats are Astra (high), Gemini (high) and Kimi (max). Honor exact user choices, report unavailable settings and avoid silent substitutions. Record task IDs and requested and confirmed execution settings separately.
3. Give each seat a fresh read-only task with the same frozen frames, manifest, functional brief and rubric. Omit thresholds, past scores and other opinions. If image limits require contact sheets, preserve reading order and access to originals. Reviewers need no live GUI control.
4. Require inspection of every frame. Request seven scores from 0 to 10 in tenths, in order **Typography, Hierarchy, Spacing & density, Color & contrast, Iconography, Consistency & polish, Clarity**. Choose one ballot for the whole set or one row per frame in manifest order for all seats. Ask for up to three material findings with frame ID, control, user impact and suggested fix. Ask which frames were unreadable.
5. Leave incomplete reviews pending. Recover unreadable evidence or retry a transient failure with the same seat and snapshot. Changed frames require a new round. Stop on provider or quota blockers and report the missing evidence.

## Score and select

Run [score.py](scripts/score.py) from the repository root with a JSON file and the user's optional threshold. For example, with a threshold of 9.0 and a pending third seat, use

```sh
python3 .agents/skills/council/scripts/score.py scores.json 9.0
```

```json
{"rounds":[{"Astra":[9,9.1,9,9,9.2,9,9],"Gemini":[9,9,9,9,9,9,9],"Kimi":null}]}
```

For other seats, set a top-level `judges` list and use exactly those keys each round. Confirm matrix lengths and order against the manifest. Report each seat's seven dimensions and Overall. Average frames and dimensions equally. Every seat must meet the threshold before rounding. Pending rounds cannot pass or rank.

Follow the user's stopping rule. For authorized revisions, give the designer actionable findings tied to the affected frames and freeze the next revision before review. If no round passes, explain why. Rank fully scored rounds by highest minimum seat mean, then highest average, then latest round. Retain the selected frames, reproducible inputs, ballots and unresolved issues. Report visual scores separately from verified interactions, hardware coverage and performance measurements.
