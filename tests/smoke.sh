#!/usr/bin/env bash
# Checks of crew.py. Usage: bash tests/smoke.sh
# First the parts that need no Herdr; then, inside Herdr, a real end-to-end run:
# Starts one reviewer helper in a throwaway repository, sends a contract whose RETURN
# writes the report file, waits for it, ends the helper and closes the pane it opened.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CREW="$ROOT/skills/coordinating-agents-in-herdr/scripts/crew.py"
export PYTHONDONTWRITEBYTECODE=1

printf '\n== offline: labels, coordinator names, show-diff without a VS Code window\n'
python3 - "$CREW" <<'PY'
import json, os, shutil, socket, subprocess, sys, tempfile
from pathlib import Path
crew_py = sys.argv[1]
sys.path.insert(0, os.path.dirname(crew_py))
import crew

def eq(got, want):
    assert got == want, f"got {got!r}, want {want!r}"

eq(crew.workspace_label("proj", "/code/web-app", "DAT-1 short title"), "proj · web-app · DAT-1 short title")
eq(crew.workspace_label("proj", "/code/web-app", "proj · web-app · fix-x"), "proj · web-app · fix-x")
eq(crew.workspace_label("proj", "/code/web-app", "proj · fix-x"), "proj · web-app · fix-x")
eq(crew.coordinator_name("DAT-1234"), "coord-dat-1234")
eq(crew.coordinator_name("PLATFORM-123456"), "coord-platform-123456")   # an issue id is never cut
eq(crew.coordinator_name("corrigir-merges-pr"), "coord-merges-pr")
eq(crew.coordinator_name("corrigir-merges-pr", {"coord-merges-pr"}), "coord-merges-pr-2")
eq(crew.coordinator_name("corrigir-merges-pr", {"coord-merges-pr", "coord-merges-pr-2"}), "coord-merges-pr-3")
for task in ("fix-login-redirect", "internationalization", "workspace-labels-and-vscode-diff"):
    assert len(crew.coordinator_name(task)) <= 18, crew.coordinator_name(task)

tmp = Path(tempfile.mkdtemp(prefix="crew-offline-"))
repo, run = tmp / "repo", tmp / "run"
repo.mkdir(); run.mkdir()
def git(*a):
    subprocess.run(["git", "-C", str(repo), "-c", "user.name=smoke", "-c", "user.email=smoke@example.invalid", *a],
                   check=True, capture_output=True)
git("init", "-q", "-b", "main")
(repo / "a.py").write_text("x = 1\n")
git("add", "."); git("commit", "-qm", "init"); git("branch", "base")
(repo / "a.py").write_text("x = 2\n")
(repo / "new.py").write_text("y = 1\n")
stale = socket.socket(socket.AF_UNIX); stale.bind(str(run / "vscode-ipc-stale.sock")); stale.close()  # a closed window

def show(*args):
    env = {k: v for k, v in os.environ.items() if k != "VSCODE_IPC_HOOK_CLI"}
    env.update(XDG_RUNTIME_DIR=str(run), TMPDIR=str(tmp))
    p = subprocess.run([sys.executable, crew_py, "show-diff", "--path", str(repo), "--base", "base", *args],
                       capture_output=True, text=True, env=env)
    return json.loads(p.stdout)

d = show()
assert d["ok"] and d["opened"] is False, d            # a stale socket is not a window: nothing runs
eq({f["file"]: f["status"] for f in d["files"]}, {"a.py": "modified", "new.py": "added"})
by = {f["file"]: f for f in d["files"]}
eq(Path(by["a.py"]["base_file"]).read_text(), "x = 1\n")
eq(Path(by["new.py"]["base_file"]).read_text(), "")   # new on the branch: empty base
assert not by["a.py"]["base_file"].startswith(str(repo)), "the base copy must stay outside the checkout"
assert by["a.py"]["command"].startswith("code -r -d ") and by["a.py"]["command"].endswith(str(repo / "a.py"))
eq([f["file"] for f in show("--file", "a.py")["files"]], ["a.py"])
eq(show("--file", "/etc/hostname")["error"], "file_outside_checkout")
eq(show("--file", "missing.py")["error"], "no_such_file")
eq(subprocess.run(["git", "-C", str(repo), "status", "--porcelain"], capture_output=True, text=True).stdout,
   " M a.py\n?? new.py\n")                            # show-diff wrote nothing into the checkout
shutil.rmtree(tmp, ignore_errors=True)
print("offline checks passed")
PY

printf '\n== offline: report by SendMessage, against a stub herdr\n'
python3 - "$CREW" <<'PY'
import json, os, shutil, subprocess, sys, tempfile
from pathlib import Path
crew_py = sys.argv[1]
tmp = Path(tempfile.mkdtemp(prefix="crew-return-"))
home, repo, bin_ = tmp / "home", tmp / "repo", tmp / "bin"
for p in (home, repo, bin_):
    p.mkdir()
subprocess.run(["git", "init", "-q", str(repo)], check=True)
# The stub keeps panes and agents in a JSON file and logs every call that changes something.
(bin_ / "herdr").write_text(f"#!{sys.executable}\n" + r'''
import json, os, sys
a, root = sys.argv[1:], os.environ["STUB_DIR"]
f = os.path.join(root, "state.json")
s = json.load(open(f)) if os.path.exists(f) else {"panes": [{"pane_id": "w1:p1", "agent": "claude"}], "agents": []}
def opt(name): return a[a.index(name) + 1]
res = {}
if a == ["--version"]:
    print("herdr 0.9.5"); sys.exit()
if a[:2] in (["pane", "split"], ["pane", "rename"], ["pane", "run"], ["agent", "start"], ["agent", "prompt"]):
    open(os.path.join(root, "log"), "a").write(json.dumps(a) + "\n")
if a[:2] == ["agent", "list"]: res = {"agents": s["agents"]}
elif a[:2] == ["pane", "list"]: res = {"panes": s["panes"]}
elif a[:2] == ["pane", "process-info"]: res = {"process_info": {"shell_pid": 1, "foreground_process_group_id": 1}}
elif a[:2] == ["pane", "split"]:
    p = {"pane_id": f"w1:p{len(s['panes']) + 1}"}; s["panes"].append(p); res = {"pane": p}
elif a[:2] == ["agent", "start"]: s["agents"].append({"name": a[2], "pane_id": opt("--pane"), "agent_status": "idle"})
elif a[:2] == ["agent", "get"]: res = {"agent": next(x for x in s["agents"] if x["name"] == a[2])}
elif a[:2] == ["agent", "prompt"] and a[3] == "/exit": s["agents"] = [x for x in s["agents"] if x["name"] != a[2]]
json.dump(s, open(f, "w"))
print(json.dumps({"result": res}))
''')
(bin_ / "herdr").chmod(0o755)
env = {k: v for k, v in os.environ.items() if not k.startswith("HERDR_")}
env.update(HOME=str(home), PATH=f"{bin_}:{os.environ['PATH']}", STUB_DIR=str(tmp), HERDR_ENV="1",
           HERDR_PANE_ID="w1:p1", HERDR_WORKSPACE_ID="w1")
state = home / ".herdr-crew" / "proj" / "w1"

# crew.py's sleeps give a real Herdr time to react; the stub needs none
NO_SLEEP = ("import runpy, sys, time; time.sleep = lambda s: None; sys.argv = sys.argv[1:]; "
            "runpy.run_path(sys.argv[0], run_name='__main__')")
def run(cmd, *args):
    p = subprocess.run([sys.executable, "-c", NO_SLEEP, crew_py, cmd, "--project", "proj", *args],
                       capture_output=True, text=True, env=env, cwd=repo)
    assert p.stdout, p.stderr
    return json.loads(p.stdout)
def start(*args): return run("helper-start", "--role", "builder", "--task", "t", *args)
def calls(): return [json.loads(l) for l in (tmp / "log").read_text().splitlines()] if (tmp / "log").exists() else []
def table(): return json.loads((state / "helpers.json").read_text())
def refused(d, error):
    assert d["ok"] is False and d["error"] == error and d["hint"], (error, d)
def fill(d):
    f = Path(d["contract_file"]); s = f.read_text()
    while "<FILL" in s:
        i = s.index("<FILL"); s = s[:i] + "filled" + s[s.index(">", i) + 1:]
    f.write_text(s)

# refusals, before any pane is touched
ADDR = "my session {x} [ab12]"
refused(start("--return", "message"), "missing_return_to")
refused(start("--return", "message", "--return-to", "  "), "missing_return_to")
for bad in ("a\nb", "a\rb", "a\u2028b"):
    refused(start("--return", "message", "--return-to", bad), "bad_return_to")
refused(start("--return", "message", "--return-to", ADDR, "--kind", "codex"), "message_needs_claude")
for mode in ([], ["--return", "prompt"], ["--return", "file"]):
    refused(start(*mode, "--return-to", ADDR), "return_to_without_message")
assert calls() == [] and not state.exists(), "a refusal touched something"

# the generated block
d = start("--return", "message", "--return-to", ADDR)
assert d["ok"] and d["return"] == "message" and d["return_to"] == ADDR, d
name, tag = d["name"], f"<from: {d['name']} task: {d['task_id']}>"
text = Path(d["contract_file"]).read_text()
block = text[text.index("\nRETURN:"):]
order = [d["report_file"], tag, "select:SendMessage,ListAgents", f'"{ADDR}"', "Call SendMessage once",
         "do not retry", f"print the line END-{name}"]
at = [block.find(x) for x in order]
assert -1 not in at and at == sorted(at), (at, block)
assert "herdr agent prompt" not in block.replace("Do not run herdr agent prompt", ""), block

# send: accepts the generated block, refuses an edited address, appends the block to a follow-up
fill(d)
contract = Path(d["contract_file"]); good = contract.read_text()
contract.write_text(good.replace(ADDR, "someone else"))
refused(run("send", "--name", name), "contract_altered")
contract.write_text(good)
s = run("send", "--name", name)
assert s["ok"] and "cross-session-message" in s["next"] and d["report_file"] in s["next"], s
assert run("send", "--name", name, "--message", "and now?")["ok"]
sent = calls()[-1]
assert sent[:3] == ["agent", "prompt", name] and sent[3].startswith("and now?\nRETURN:") and ADDR in sent[3], sent

# resume: same address by default; --return-to rewrites it in the table and in the RETURN block only
sid = d["session_id"]
assert run("end", "--name", name)["ok"]
r = run("helper-start", "--resume", sid)
assert r["ok"] and r["return_to"] == ADDR and contract.read_text() == good, r
assert run("end", "--name", name)["ok"]
quoting = good.replace("TASK: filled", f'TASK: the address was "{ADDR}"')
contract.write_text(quoting)
NEW = r"new \1 name [cd34]"
n = len(calls())
refused(run("helper-start", "--resume", sid, "--return-to", "a\nb"), "bad_return_to")
contract.write_text(good.replace(ADDR, "someone else"))
refused(run("helper-start", "--resume", sid, "--return-to", NEW), "contract_altered")
assert len(calls()) == n, "a refused resume touched a pane"
contract.write_text(quoting)
r = run("helper-start", "--resume", sid, "--return-to", NEW)
assert r["ok"] and r["return_to"] == NEW and r["task_id"] == d["task_id"], r
assert table()[name]["return_to"] == NEW
i = quoting.index("\nRETURN:")
assert contract.read_text() == quoting[:i] + quoting[i:].replace(ADDR, NEW)
assert run("send", "--name", name, "--message", "again")["ok"]
assert NEW in calls()[-1][3] and ADDR not in calls()[-1][3]

# the other modes are unchanged, and an entry written before return_to existed still works
p = start()
assert p["return"] == "w1:p1" and 'herdr agent prompt w1:p1 "<from: ' in Path(p["contract_file"]).read_text(), p
f = start("--return", "file")
assert f["return"] == "file", f
fill(p); fill(f)
t = table()
for x in (p, f):
    t[x["name"]].pop("return_to", None)
(state / "helpers.json").write_text(json.dumps(t))
s = run("send", "--name", p["name"])
assert s["ok"] and "arrives as a message starting with" in s["next"], s
s = run("send", "--name", f["name"])
assert s["ok"] and "arrives as a message" not in s["next"] and f["report_file"] in s["next"], s
assert run("end", "--name", p["name"])["ok"]
n = len(calls())
refused(run("helper-start", "--resume", p["session_id"], "--return-to", ADDR), "return_to_without_message")
assert len(calls()) == n
assert run("helper-start", "--resume", p["session_id"])["ok"]
shutil.rmtree(tmp, ignore_errors=True)
print("report channel checks passed")
PY

[ "${HERDR_ENV:-}" = 1 ] || { echo "SKIP: not inside Herdr (HERDR_ENV != 1)"; exit 0; }
PROJECT="crew-smoke-$$"
REPO="${CREW_SMOKE_REPO:-$HOME/.herdr-crew-smoke-repo}"
j() { python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get(sys.argv[1], ""))' "$1"; }
step() { printf '\n== %s\n' "$*"; }

step "throwaway repository at $REPO"
if [ ! -d "$REPO/.git" ]; then
  mkdir -p "$REPO" && git -C "$REPO" init -q -b main
  printf 'def add(a, b):\n    return a + b\n' > "$REPO/calc.py"
  git -C "$REPO" add . && git -C "$REPO" -c user.name=smoke -c user.email=smoke@example.invalid commit -qm init
fi
rm -rf "$REPO/.claude" "$REPO"/shapes.py "$REPO"/temps.py "$REPO"/test_all.py
printf 'def add(a, b):\n    return a - b\n' > "$REPO/calc.py"
cd "$REPO"

step "map"
python3 "$CREW" map | j ok | grep -qx True

step "helper-start"
OUT="$(python3 "$CREW" helper-start --project "$PROJECT" --role reviewer --task "smoke test" --return file || true)"
NAME="$(echo "$OUT" | j name)"; PANE="$(echo "$OUT" | j pane_id)"
CONTRACT="$(echo "$OUT" | j contract_file)"; REPORT="$(echo "$OUT" | j report_file)"; TASK="$(echo "$OUT" | j task_id)"
[ -n "$NAME" ] || { echo "$OUT"; echo "FAIL: helper-start"; exit 1; }
cleanup() {
  python3 "$CREW" end --project "$PROJECT" --name "$NAME" >/dev/null 2>&1 || true
  herdr pane close "$PANE" >/dev/null 2>&1 || true
  rm -rf "$HOME/.herdr-crew/$PROJECT"; git -C "$REPO" checkout -q -- calc.py
}
trap cleanup EXIT
if [ "$(echo "$OUT" | j error)" = blocked_at_startup ]; then
  echo "Helper $NAME in pane $PANE waits at a dialog (folder trust?). Answer it in that pane."
  herdr agent wait "$NAME" --until idle --timeout 300000 >/dev/null
fi

step "send refuses an unfilled contract"
{ python3 "$CREW" send --project "$PROJECT" --name "$NAME" || true; } | j error | grep -qx contract_incomplete

step "fill and send"
python3 - "$CONTRACT" "$REPO" <<'PY'
import re, sys
p, repo = sys.argv[1], sys.argv[2]
s = open(p).read()
fills = ["read-only reviewer", f"repository {repo}, branch main, nobody else is editing",
         "review the uncommitted change in calc.py; report bugs only", "HEAD",
         "anything that deploys, migrates a database, publishes a package or image, or writes to a remote service",
         "one line per finding as file:line: problem"]
for f in fills:
    s = re.sub(r"<FILL[^>]*>", f, s, count=1)
open(p, "w").write(s)
PY
python3 "$CREW" send --project "$PROJECT" --name "$NAME" | j ok | grep -qx True

step "wait for the report ($TASK)"
for _ in $(seq 1 90); do
  [ -s "$REPORT" ] && break
  sleep 2
done
[ -s "$REPORT" ] || { echo "FAIL: no report file"; herdr agent read "$NAME" --source visible --lines 30; exit 1; }
head -20 "$REPORT"; grep -q "<from: $NAME task: $TASK>" "$REPORT"

step "read-only role was started without edit tools"
git -C "$REPO" diff --stat -- calc.py | grep -q calc.py   # the bug is still there: the helper did not fix it

step "end"
herdr agent wait "$NAME" --until idle --timeout 120000 >/dev/null 2>&1 || true
python3 "$CREW" end --project "$PROJECT" --name "$NAME" | j ended | grep -qx True

step "resume and follow-up keep the same task id"
SID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]]["session_id"])' "$HOME/.herdr-crew/$PROJECT/$(echo "$HERDR_WORKSPACE_ID" | tr 'A-Z' 'a-z')/helpers.json" "$NAME")"
OUT="$(python3 "$CREW" helper-start --project "$PROJECT" --resume "$SID")"
[ "$(echo "$OUT" | j task_id)" = "$TASK" ] && [ "$(echo "$OUT" | j pane_id)" = "$PANE" ] || { echo "$OUT"; echo "FAIL: resume"; exit 1; }
herdr agent wait "$NAME" --until idle --timeout 120000 >/dev/null 2>&1 || true
rm -f "$REPORT"
python3 "$CREW" send --project "$PROJECT" --name "$NAME" --message "Follow-up: in one line, which operator should line 2 use? Include the word FOLLOWUP-$$ in the result." | j ok | grep -qx True
for _ in $(seq 1 90); do [ -s "$REPORT" ] && break; sleep 2; done
grep -q "<from: $NAME task: $TASK>" "$REPORT" && grep -q "FOLLOWUP-$$" "$REPORT" || { echo "FAIL: follow-up report"; cat "$REPORT" 2>/dev/null; exit 1; }
head -5 "$REPORT"
herdr agent wait "$NAME" --until idle --timeout 120000 >/dev/null 2>&1 || true
python3 "$CREW" end --project "$PROJECT" --name "$NAME" | j ended | grep -qx True

step "lead: three parts, subagents on the routing file's model"
mkdir -p "$REPO/.claude" && printf '{"default": "sonnet", "subagent": "haiku"}\n' > "$REPO/.claude/herdr-routing.json"
OUT="$(python3 "$CREW" helper-start --project "$PROJECT" --role lead --task "three modules" --return file)"
LEAD="$(echo "$OUT" | j name)"; LCONTRACT="$(echo "$OUT" | j contract_file)"; LREPORT="$(echo "$OUT" | j report_file)"
[ "$(echo "$OUT" | j model)" = sonnet ] && [ "$(echo "$OUT" | j subagent_model)" = haiku ] || { echo "$OUT"; echo "FAIL: lead models"; exit 1; }
NAME="$LEAD"   # cleanup now ends the lead
{ python3 "$CREW" send --project "$PROJECT" --name "$LEAD" || true; } | j error | grep -qx contract_incomplete
python3 - "$LCONTRACT" "$REPO" <<'PY'
import re, sys
p, repo = sys.argv[1], sys.argv[2]
s = open(p).read()
fills = ["lead that splits the work among subagents", f"repository {repo}, branch main, nobody else is editing",
         "add three small pure-Python modules and one test file, as planned; calc.py stays untouched",
         "create shapes.py | files: shapes.py | interface: area(w: float, h: float) -> float returns w*h | done when: importable",
         "create temps.py | files: temps.py | interface: c_to_f(c: float) -> float returns c*9/5+32 | done when: importable",
         "create test_all.py | files: test_all.py | interface: imports area from shapes and c_to_f from temps; asserts area(2,3)==6 and c_to_f(100)==212; prints OK | done when: file exists",
         "python3 test_all.py", "HEAD", f"edit only inside {repo}",
         "anything that deploys, migrates a database, publishes a package or image, or writes to a remote service",
         "one line per part with its outcome, then the CHECK output"]
for f in fills:
    s = re.sub(r"<FILL[^>]*>", lambda m: f, s, count=1)
open(p, "w").write(s)
PY
! grep -q "<FILL" "$LCONTRACT" || { cat "$LCONTRACT"; echo "FAIL: lead contract fill"; exit 1; }
python3 "$CREW" send --project "$PROJECT" --name "$LEAD" | j ok | grep -qx True
for _ in $(seq 1 240); do [ -s "$LREPORT" ] && break; sleep 2; done
[ -s "$LREPORT" ] || { echo "FAIL: no lead report"; herdr agent read "$LEAD" --source visible --lines 30; exit 1; }
head -12 "$LREPORT"
( cd "$REPO" && python3 test_all.py )
LSID="$(echo "$OUT" | j session_id)"
echo "models in the lead's session files:"; grep -rhoE '"model":"claude-[a-z0-9-]+"' "$HOME"/.claude/projects/*/"$LSID"* 2>/dev/null | sort | uniq -c || true
herdr agent wait "$LEAD" --until idle --timeout 120000 >/dev/null 2>&1 || true
python3 "$CREW" end --project "$PROJECT" --name "$LEAD" | j ended | grep -qx True
rm -rf "$REPO/.claude" "$REPO"/shapes.py "$REPO"/temps.py "$REPO"/test_all.py "$REPO"/__pycache__

step "worktree create, refuse dirty, remove"
git -C "$REPO" checkout -q -- calc.py
WS_BEFORE="$(herdr workspace list | python3 -c 'import json,sys; print(" ".join(w["workspace_id"] for w in json.load(sys.stdin)["result"]["workspaces"]))')"
BR="chore/smoke-$$"
OUT="$(python3 "$CREW" worktree-create --project "$PROJECT" --branch "$BR" --label "smoke $$")"
WT="$(echo "$OUT" | j checkout)"; WTWS="$(echo "$OUT" | j workspace_id)"
[ -d "$WT" ] && [ -n "$WTWS" ] || { echo "$OUT"; echo "FAIL: worktree-create"; exit 1; }
WANT="$PROJECT · $(basename "$REPO") · smoke $$"
[ "$(echo "$OUT" | j label)" = "$WANT" ] || { echo "$OUT"; echo "FAIL: workspace label"; exit 1; }
herdr workspace list | python3 -c 'import json,sys; sys.exit(0 if sys.argv[1] in [w.get("label") for w in json.load(sys.stdin)["result"]["workspaces"]] else 1)' "$WANT" || { echo "FAIL: label not on the workspace"; exit 1; }
{ python3 "$CREW" worktree-create --project "$PROJECT" --branch "$BR" --label x || true; } | j error | grep -qx branch_exists
touch "$WT/untracked.txt"
{ python3 "$CREW" worktree-remove --path "$WT" --execute || true; } | j error | grep -qx dirty_worktree
rm "$WT/untracked.txt"
python3 "$CREW" worktree-remove --path "$WT" | j executed | grep -qx False
OUT="$(python3 "$CREW" worktree-remove --path "$WT" --execute)"
[ ! -d "$WT" ] && [ "$(echo "$OUT" | j orphaned_panes)" = 0 ] || { echo "$OUT"; echo "FAIL: worktree-remove"; exit 1; }
git -C "$REPO" branch -q -D "$BR"
for w in $(herdr workspace list | python3 -c 'import json,sys; print(" ".join(w["workspace_id"] for w in json.load(sys.stdin)["result"]["workspaces"]))'); do
  case " $WS_BEFORE " in *" $w "*) ;; *) herdr workspace close "$w" >/dev/null 2>&1 || true ;; esac   # the main-checkout workspace Herdr opened
done

echo; echo "PASS"
