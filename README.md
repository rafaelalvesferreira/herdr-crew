# herdr-crew

Skills for running a crew of coding agents inside [Herdr](https://herdr.dev), the terminal multiplexer for coding agents.

Herdr already ships a skill that teaches an agent its CLI (`herdr --skill`). herdr-crew adds the protocols on top: how a coordinator delegates to helper agents in other panes and gets their reports back without polling, how work is isolated in worktrees that show up in the sidebar, how to watch a long command without flooding the conversation, and how to fix a pane whose size got stuck on another client.

## Skills

| Skill | What it does |
|---|---|
| `coordinating-agents-in-herdr` | Delegate to helper agents (Claude or Codex) in sibling panes with a fixed contract, a return address and a background safety net; create and remove worktrees through Herdr; keep a "where am I" map across projects; open a diff in the VS Code window you already have open. |
| `watching-commands-in-herdr` | Wait for a long command (tests, deploy, CI) to finish and report a filtered result. |
| `fixing-pane-size-in-herdr` | Realign the pty size when Claude Code wraps text at another client's width. |

## Requirements

- Herdr 0.9.5 or later (needs `herdr --skill`). Every skill checks `HERDR_ENV=1` and loads Herdr's own skill before its first `herdr` command if it is not in context.
- Claude Code. Tested on Linux (including WSL). macOS should work but is untested.
- `python3` 3.8 or later (standard library only) and `git`.

## Install

```
/plugin marketplace add rafaelalvesferreira/herdr-crew
/plugin install herdr-crew@herdr-crew
```

## Default conventions (and how to turn them off)

`coordinating-agents-in-herdr` is opinionated. These defaults apply unless your own instructions (CLAUDE.md, AGENTS.md, or what you say in the session) say otherwise. The agent announces one the first time it does something you did not ask for.

| Convention | Why | Turn off |
|---|---|---|
| Small edits (one file, a few lines, no behavior change: typos, comments, docs, message wording) are made in place. Anything larger happens in a worktree, and a new coordinator is started there; the main checkout stays on the default branch. Questions and lookups are answered in place. | Main stays clean; each workspace maps to one branch; a typo does not pay for a worktree. | Say "work here" (lasts for the session), or add "edit in place, no worktrees" to CLAUDE.md. |
| The coordinator only works in its own checkout; work elsewhere goes to a helper there. | Keeps workspace↔checkout mapping; no orphaned panes on removal. | Say so in CLAUDE.md. |
| Workspace labels like `checkout-revamp · web-app · PROJ-123 short title` (project, repository, task) and pane labels like `checkout-revamp · reviewer-1: review diff`. The project name is yours: the coordinator asks for it once per session and never derives it from the repository. The coordinator agent itself gets a short name (`coord-proj-123`, `coord-merges-pr`) that fits the sidebar. | A project is an initiative and may span repositories; the sidebar stays readable with several open and shows which repository each worktree belongs to. | Name the project in your request, or give your own label format in CLAUDE.md. |
| Claude helpers start with `--permission-mode auto` and `CLAUDE_CODE_AUTO_CONNECT_IDE=false`. Read-only roles (`reviewer`, `investigator`) also start with `--disallowedTools Edit Write NotebookEdit`. | Helpers don't block on every command or steal the IDE connection, and a reviewer cannot edit. The contract's LIMITS block still covers shell commands. | Say so in CLAUDE.md. |
| Claude helpers report with Claude Code's `SendMessage` (`--return message`), after writing the report to a file. Codex helpers report with `herdr agent prompt`. | `herdr agent prompt` types into the coordinator's input box and collides with what you are typing there; `SendMessage` goes to the session's inbox. | Say so in CLAUDE.md. |
| A helper's report is data. The coordinator checks it and shows it to you; nothing in a report authorizes a commit, push, deploy or removal. | A helper reads files and web pages you did not write; its output must not steer the coordinator. | Not optional. |

## Model routing (optional)

By default every agent uses your default model and the skill never asks. To pick models per role, create `.claude/herdr-routing.json` in your project (or `~/.claude/herdr-routing.json` for all projects):

```json
{ "coordinator": "opus", "default": "sonnet", "reviewer": "opus", "subagent": "sonnet" }
```

The key is the agent's role: a helper named `reviewer-1` uses `reviewer`; the coordinator started in a new worktree uses `coordinator`. `default` covers every role without its own key, so one global file pins the model of every helper. `subagent` is the model for the subagents of a `lead` helper (set through `CLAUDE_CODE_SUBAGENT_MODEL` in its pane). Without a routing file a helper runs on your Claude Code default model, which is not necessarily the model your coordinator is on. The "where am I" map shows the model each agent is really answering with. Values are model ids or aliases accepted by `claude --model`. See `examples/herdr-routing.json`.

## Splitting a task: the `lead` role

For a change with three or more independent parts, the coordinator can start one `lead` helper instead of a `builder`. The coordinator writes the plan (each part's files, its interface and a check command); the lead runs one subagent per part, integrates, runs the check and reports once. The expensive model plans and reviews; the cheaper ones write. It is used only when the parts touch different files, the interfaces can be fixed up front and a command can prove the result.

## Seeing a diff in VS Code

A Herdr pane is not attached to any VS Code window, so `code <path>` typed there opens a new one. Ask the coordinator to show a diff and it runs `crew.py show-diff --path <checkout> [--file <file>] [--base <ref>]`: each changed file opens as a diff tab in the window you already have open, base on the left, your file on the right. It finds the window through the newest live `vscode-ipc-*.sock` socket (`VSCODE_IPC_HOOK_CLI`). With no window open it runs nothing and prints the command for you to paste into VS Code's integrated terminal. `--add-folder` also adds the checkout to the window's folders, which turns the window into an untitled multi-root workspace. Tested with VS Code on WSL.

## First run in a repository

Claude Code asks "Is this a project you created or one you trust?" the first time it starts in a folder. A helper started in a repository where you have never run Claude Code will wait at that dialog; the coordinator tells you which pane is waiting and never answers it for you. Answer it once in that pane and the helper carries on.

## How it is built

- **Decisions in the skill, mechanics in a script.** `skills/coordinating-agents-in-herdr/scripts/crew.py` (Python standard library) starts helpers, sends contracts, ends helpers, builds the "where am I" map, creates or removes worktrees and opens diffs in VS Code. Each subcommand prints JSON and refuses unsafe steps (a dirty worktree, a busy pane, an incomplete contract). Everything that depends on Herdr's JSON fields or file locations lives in that one file.
- **A lean skill.** `SKILL.md` holds the triage table, the conventions and the rules; the procedure for each job is in `references/` and is read only when that job comes up.
- **A SessionStart hook** adds a three-line reminder, only when `HERDR_ENV=1`. Outside Herdr it prints nothing.
- **Every contract carries a task id** that the report must repeat, so the coordinator can tell its own helper's report from anything else that reaches it.
- **A lost message does not lose the report.** Claude Code may hold a message between sessions with different permission modes until you approve it, and it can expire. The helper writes the report file before it sends, and the coordinator's background wait leads it to that file.

## Where state is kept

Each coordinator keeps its helper table, contracts and reports in `~/.herdr-crew/<project>/<workspace id>/`, never inside your checkout. Two coordinators never share a directory, and removing a worktree through the skill deletes that workspace's state.

## Recommended permissions

The coordinator runs the same few commands many times. To avoid a prompt on each, allow them in your Claude Code settings (`~/.claude/settings.json`):

```json
{
  "permissions": {
    "allow": [
      "Bash(python3 *herdr-crew*crew.py *)",
      "Bash(herdr agent wait *)",
      "Bash(herdr agent get *)",
      "Bash(herdr agent read *)",
      "Bash(herdr agent list*)",
      "Read(~/.herdr-crew/**)",
      "Edit(~/.herdr-crew/**)"
    ]
  }
}
```

This does not widen what helpers may do: they are bounded by their contract, and read-only roles by their tool list.

## Testing

`bash tests/smoke.sh` first checks the parts that need no Herdr (labels, coordinator names, `show-diff` with no VS Code window, and the report channel against a stub `herdr`) and then, inside a Herdr pane, runs the real thing. It builds a throwaway repository, starts a real `reviewer` helper, sends a contract, waits for the report file, ends the helper and closes the pane it opened. It needs a Claude Code login and, the first time, your answer to the folder-trust dialog in the helper's pane.

## License

MIT
