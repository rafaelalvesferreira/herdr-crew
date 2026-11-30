# Names and orientation

## "Where am I"

```bash
python3 "$CREW" map
```

Read-only. Start the answer with one line from `you_are_here`: pane, workspace, checkout path, branch. Then show `rows` as a table grouped by `project`, with columns workspace, branch, pane, agent, status, model, session id, and mark the row with `"here": true`. A main-checkout workspace is already grouped with the project of its worktrees; the rest is under "no project". Nothing is renamed or closed while answering.

## Labels

Every worktree workspace and helper pane carries the project name first; a worktree workspace also carries the repository. The script writes these; the format matters when you fix one by hand.

| What | Label |
|---|---|
| Main checkout workspace | repository name (what Herdr sets); do not rename |
| Worktree workspace | `<project> · <repo> · <ID> <short title>` |
| Worktree workspace without an issue | `<project> · <repo> · <branch name without its type prefix>` |
| Coordinator pane (worktree root pane) | `<project> · coordinator` |
| Helper pane | `<project> · <role>-<n>: <task in a few words>` |

The short title is the issue's title cut to about four words, read with whatever issue tool the session has (`gh issue view`, an issue-tracker MCP tool). ID known but title unavailable: `<project> · <repo> · <ID>`. Do not block on it.

`<repo>` is the directory name of the repository's main checkout, never the worktree's directory. It is always there, also when the project has one repository. Panes do not repeat it: they sit under their workspace in the sidebar. The separator is ` · ` everywhere; project and branch names are kebab-case, so ` - ` would not separate anything.

The agent name stays `<role>-<n>` and is unique across the whole Herdr server. A coordinator is `coord-<id>`, at most about 18 characters, which is what the sidebar shows: an issue ID stays whole (`coord-dat-1234`), a longer task name is cut by the script to its last one or two words (`corrigir-merges-pr` becomes `coord-merges-pr`), and a name already taken by a live agent gets a number (`coord-merges-pr-2`). Neither the project nor the repository goes into an agent name; use the `coordinator` value the script returns. The pane label shows in the sidebar instead of the generic agent name and survives the agent's exit. A workspace you created whose label is off-format: `herdr workspace rename <id> "<label>"`. Do not rename a workspace from another project or one the user opened unless asked.

## Showing a diff to the user

To show the user a change in their editor ("show me the diff", "open it in VS Code", or when you offer to show what a helper changed):

```bash
python3 "$CREW" show-diff --path <checkout> [--file <file>]... [--base <ref>]
```

Each file opens as a diff tab in the VS Code window the user already has open: the base on the left (a read-only copy in a temp directory), the checkout's file on the right, editable. It only reads the checkout, so it also works on another worktree. Without `--file` it opens every file that differs from the base, uncommitted and untracked ones included, and refuses more than 12 (`too_many_files`: ask which ones). The base is `origin/<default branch>` unless `--base` names another, and the left side is the merge base with it, so the diff shows what the branch changed. A file new on the branch has an empty left side.

Never suggest or run plain `code <path>`: a Herdr pane is not attached to any VS Code window, so it opens a new one.

- `"opened": false`: no open window was found, or `code` is not on PATH. Nothing ran. Give the user the `command` of each file to paste into the integrated terminal of their window.
- `open_windows` above 1: the newest window was used. Say so; the same commands serve if it was the wrong one.
- `--add-folder` also adds the checkout to the window's folders. It turns the window into an untitled multi-root workspace, which may ask to be saved on close: use it only when the user asks to see the folder in the explorer.
