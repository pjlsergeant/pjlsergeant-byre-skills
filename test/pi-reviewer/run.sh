#!/usr/bin/env bash
# Tests for byre-pi-review, against a stub pi (stub-pi); no network.
# Fixtures named real-* and *-real are captures from pi 1.10.0 (events the
# adapter does not read trimmed); tool401.jsonl is hand-built (a tool result
# saying 401 inside a successful run). Other cases are edits of real-mis2.
set -u
here=$(cd "$(dirname "$0")" && pwd -P)
adapter=$here/../../skills/pi-reviewer/byre-pi-review
fx=$here/fixtures
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fx2=$work/fx; mkdir "$fx2"
pass=0 failed=()
MIS=openrouter/mistralai/mistral-5-flash
GPT=openrouter/openai/gpt-4o-mini
K=test-key-01234567
SECRET=sk-or-v1-THISMUSTNEVERPRINT0123456789
REVIEWERS='{"kimi":{"model":"openrouter/mistralai/mistral-5-flash","key":"KIMI_KEY"},"deep":{"model":"openrouter/openai/gpt-4o-mini","thinking":"high"}}'

# run NAME [VAR=value ...] -- args: run the adapter in $CWD (default: a fresh
# dir) with a clean environment; sets $rc $out $err $log.
run() {
  name=$1; shift
  local envs=(); while [ "$1" != -- ]; do envs+=("$1"); shift; done; shift
  log=$work/$name.log; local cwd=${CWD:-$work/$name}
  mkdir -p "$log" "$cwd"
  (cd "$cwd" && exec env -i PATH="$PATH" PIREVIEW_PI_BIN="$here/stub-pi" STUB_LOG="$log" "${envs[@]}" "$adapter" "$@") \
    >"$log/out" 2>"$log/err"
  rc=$? out=$(cat "$log/out") err=$(cat "$log/err")
}
ok() { pass=$((pass + 1)); }
bad() { failed+=("$name: $*"); }
rc_is() { [ "$rc" = "$1" ] && ok || bad "exit $rc, want $1: $(head -c 300 "$log/err")"; }
err_has() { [[ $err == *"$1"* ]] && ok || bad "stderr lacks '$1'"; }
out_is() { [ "$out" = "$1" ] && ok || bad "stdout '${out:0:120}' want '${1:0:120}'"; }
never() { [[ $out$err != *"$1"* ]] && ok || bad "printed '$1'"; }
not_run() { [ ! -e "$log/argv" ] && ok || bad "pi was run"; }
dead() { local p; for p in "$@"; do [[ $(awk '{print $3}' "/proc/$p/stat" 2>/dev/null) =~ ^(|Z)$ ]] || { bad "pid $p survived"; kill -9 "$p"; return; }; done; ok; }
final() { jq -rs '[.[] | select(.type == "message_end" and .message.role == "assistant")] | last | [.message.content[] | select(.type == "text") | .text] | join("\n")' "$1"; }
edit() { jq -c -s "([to_entries[] | select(.value.type == \"message_end\" and .value.message.role == \"assistant\") | .key] | last) as \$i | .[\$i].message |= ($2) | .[]" "$fx/real-mis2.jsonl" >"$fx2/$1.jsonl"; }
edit 402 '.content = [] | .stopReason = "error" | .errorMessage = "402: {\"error\":{\"message\":\"Insufficient credits\"}}"'
edit 429 '.content = [] | .stopReason = "error" | .errorMessage = "429: {\"error\":{\"message\":\"Rate limit exceeded\"}}"'
edit leakerr ".content = [] | .stopReason = \"error\" | .errorMessage = \"500: bad header Bearer $K\""
edit leakcut ".content = [] | .stopReason = \"error\" | .errorMessage = \"500: $(printf 'x%.0s' $(seq 389)) $K\""
edit leak ".content = [{\"type\":\"text\",\"text\":\"the key is $K\"}]"
edit length '.stopReason = "length"'
edit blank '.content = [{"type":"text","text":"  \n"}]'
edit resp '.responseModel = "mistralai/mistral-5-flash-2612"'
jq -c 'if .type == "agent_settled" then .aborted = true else . end' "$fx/real-mis2.jsonl" >"$fx2/aborted.jsonl"
jq -c 'if .type == "agent_settled" then del(.aborted) else . end' "$fx/real-mis2.jsonl" >"$fx2/noaborted.jsonl"
grep -v agent_settled "$fx/real-mis2.jsonl" >"$fx2/unsettled.jsonl"
sed '3a not json' "$fx/real-mis2.jsonl" >"$fx2/invalid.jsonl"
grep -v 'No project session' "$fx/real-mis.stderr" >"$fx2/mis.stderr"  # the stub prints its own
jq -c -s '([to_entries[] | select(.value.type == "message_end" and .value.message.role == "assistant") | .key] | last) as $i
  | .[$i].message.content = [{"type":"thinking","thinking":"x"}] | .[]' "$fx/tool401.jsonl" >"$fx2/nosubst.jsonl"

# ---- configuration ----------------------------------------------------------
run resolve PIREVIEW_REVIEWERS="$REVIEWERS" KIMI_KEY="$SECRET" -- --resolve kimi
out_is '{"version":1,"reviewer":"kimi","model":"openrouter/mistralai/mistral-5-flash","thinking":"","key_var":"KIMI_KEY","key_set":true}'
run resolve-literal -- --resolve openrouter/a/b:xhigh
out_is '{"version":1,"reviewer":"openrouter/a/b:xhigh","model":"openrouter/a/b","thinking":"xhigh","key_var":"PIREVIEW_OPENROUTER_API_KEY","key_set":false}'
run resolve-router-suffix -- --resolve openrouter/a/b:free
out_is '{"version":1,"reviewer":"openrouter/a/b:free","model":"openrouter/a/b:free","thinking":"","key_var":"PIREVIEW_OPENROUTER_API_KEY","key_set":false}'
run resolve-extra -- --resolve --session-id a1 "$GPT"; rc_is 2
run literal-empty-id -- --resolve openrouter/:high; rc_is 2; err_has 'no model id'
run unknown -- --resolve nosuch; rc_is 2; err_has "unknown reviewer 'nosuch'"
for c in "not json|is not a JSON object" '{"a":"x"}|must be a JSON object' '{"a":{"model":"x/y"}}|must be openrouter/<id>' \
  '{"a":{"model":"openrouter/"}}|must be openrouter/<id>' '{"a":{"model":"openrouter/x","modle":1}}|unknown field(s) modle' \
  '{"a":{"model":"openrouter/x","thinking":"huge"}}|thinking must be one of' \
  '{"a":{"model":"openrouter/x","key":"OPENROUTER_API_KEY"}}|may not be OPENROUTER_API_KEY' \
  "{\"a\":{\"model\":\"openrouter/x\",\"key\":\"$SECRET\"}}|key must be the NAME" \
  "{\"a\":{\"model\":\"$SECRET\"}}|model must be openrouter/<id>" "{\"a\":{\"model\":\"openrouter/x $SECRET\"}}|model must be"; do
  run "blob ${c##*|}" PIREVIEW_REVIEWERS="${c%%|*}" -- --resolve a
  rc_is 2; err_has "${c##*|}"; never "$SECRET"
done
run list PIREVIEW_REVIEWERS="$REVIEWERS" KIMI_KEY="$SECRET" -- --list
[[ $out =~ kimi\ +openrouter/mistralai/mistral-5-flash\ +-\ +KIMI_KEY\ +key\ set ]] && ok || bad "kimi row"
[[ $out == *"default key PIREVIEW_OPENROUTER_API_KEY: key MISSING" ]] && ok || bad "default line"; never "$SECRET"
run error-name PIREVIEW_REVIEWERS='{"ERROR":{"model":"openrouter/x/y"}}' -- --resolve ERROR; rc_is 0; [[ $out == *'"model":"openrouter/x/y"'* ]] && ok || bad "$out"
run error-list PIREVIEW_REVIEWERS='{"ERROR":{"model":"openrouter/x/y"}}' -- --list; rc_is 0; [[ $out == ERROR\ * ]] && ok || bad "$out"
run list-none -- --list; rc_is 0; [[ $out == "No reviewers configured"* ]] && ok || bad "$out"

# ---- keys and the child -------------------------------------------------------
run generic-key OPENROUTER_API_KEY="$SECRET" -- "$GPT" -- review
rc_is 2; err_has 'byre credentials set PIREVIEW_OPENROUTER_API_KEY'; not_run; never 'session:'
run key-space PIREVIEW_OPENROUTER_API_KEY="abc def 0123456789" -- "$GPT" -- review
rc_is 2; err_has 'whitespace'; never 'abc def'; not_run
CWD=$work/env run child-env PIREVIEW_REVIEWERS="$REVIEWERS" KIMI_KEY="$SECRET" PIREVIEW_OPENROUTER_API_KEY=other-key-0123 \
  PI_CODING_AGENT_DIR=/x PI_SESSION_ID=p PI_MODEL=m STUB_FIXTURE="$fx/real-mis2.jsonl" -- --session-id e1 kimi -- review it
rc_is 0
e=$(grep -E '^(OPENROUTER_API_KEY|KIMI_KEY|PIREVIEW_|PI_)' "$log/env" | sed 's/^PIREVIEW_RUN=.*/PIREVIEW_RUN=*/' | LC_ALL=C sort | tr '\n' ' ')
[ "$e" = "OPENROUTER_API_KEY=$SECRET PIREVIEW_RUN=* PI_CACHE_RETENTION=long PI_OFFLINE=1 PI_SKIP_VERSION_CHECK=1 " ] && ok || bad "child env: $e"
adir=$(cat "$log/agent_dir")
want=$(printf '%s\n' --mode json --model "$MIS" --tools read,grep,find,ls,bash,edit,write,codemode --no-mcp -ne \
  -e builtin:codemode -ns -np --no-themes -na -nc --agent-dir "$adir" \
  --session-dir "$work/env/.byre-devlog/.pi-reviewer/sessions" --session-id e1 -- "review it")
[ "$(cat "$log/argv")" = "$want" ] && ok || bad "argv: $(tr '\n' ' ' <"$log/argv")"
[ ! -e "$adir" ] && ok || bad "agent dir left"
[ "$(cat "$work/env/.byre-devlog/.pi-reviewer/.gitignore")" = '*' ] && ok || bad ".gitignore"
[ "$(stat -c %a "$work/env/.byre-devlog/.pi-reviewer/sessions")" = 700 ] && ok || bad "sessions dir not private"
run thinking PIREVIEW_REVIEWERS="$REVIEWERS" PIREVIEW_OPENROUTER_API_KEY="$K" STUB_FIXTURE="$fx/tool401.jsonl" -- deep -- r
grep -A1 -x -- --thinking "$log/argv" | grep -qx high && ok || bad "no --thinking high"
printf 'line one\n-- line two\n' >"$work/prompt"
run prompt-file PIREVIEW_OPENROUTER_API_KEY="$K" STUB_FIXTURE="$fx/real-mis2.jsonl" -- "$MIS" --prompt-file "$work/prompt"
[ "$(sed '1,/^--$/d' "$log/argv")" = "$(cat "$work/prompt")" ] && ok || bad "prompt not after --"
run no-prompt PIREVIEW_OPENROUTER_API_KEY="$K" -- "$MIS"; rc_is 2

# ---- sessions -----------------------------------------------------------------
run generated PIREVIEW_OPENROUTER_API_KEY="$K" STUB_FIXTURE="$fx/real-mis2.jsonl" -- "$MIS" -- r; rc_is 0; err_has 'session: pr-'
run bad-id PIREVIEW_OPENROUTER_API_KEY="$K" -- --session-id review- "$MIS" -- r; rc_is 2; not_run
run continue-missing PIREVIEW_OPENROUTER_API_KEY="$K" -- --session-id nope --continue "$MIS" -- r; rc_is 7; not_run
export CWD=$work/shared
run fresh PIREVIEW_OPENROUTER_API_KEY="$K" STUB_FIXTURE="$fx/real-mis.jsonl" STUB_STDERR="$fx2/mis.stderr" -- --session-id s1 "$MIS" -- r
rc_is 0; out_is "$(final "$fx/real-mis.jsonl")"; err_has 'openrouter/mistralai/mistral-5-flash answered (requested'
err_has '30 turn(s), pi-reported cost $0.0310'; err_has '  pi: Warning: Model'; [[ $err != *"No project session"* ]] && ok || bad "note shown"
run fresh-again PIREVIEW_OPENROUTER_API_KEY="$K" STUB_FIXTURE="$fx/real-mis2.jsonl" -- --session-id s1 "$MIS" -- r
rc_is 2; err_has 'already exists'; not_run
run resumed-anyway PIREVIEW_OPENROUTER_API_KEY="$K" STUB_FIXTURE="$fx/real-mis2.jsonl" STUB_NO_NOTE=1 -- --session-id s2 "$MIS" -- r
rc_is 2; err_has 'already exists and pi resumed it'; out_is ''
run continue PIREVIEW_OPENROUTER_API_KEY="$K" STUB_FIXTURE="$fx/real-mis2.jsonl" -- --session-id s1 --continue "$MIS" -- r
rc_is 0; out_is "$(final "$fx/real-mis2.jsonl")"
run not-resumed PIREVIEW_OPENROUTER_API_KEY="$K" STUB_FIXTURE="$fx/real-mis2.jsonl" STUB_FORCE_NEW=1 -- --session-id s1 --continue "$MIS" -- r
rc_is 7; out_is ''
# An id that is the tail of an existing one ('team_abc') is a different session.
run tail-seed PIREVIEW_OPENROUTER_API_KEY="$K" STUB_FIXTURE="$fx/real-mis2.jsonl" -- --session-id team_abc "$MIS" -- r; rc_is 0
run tail-continue PIREVIEW_OPENROUTER_API_KEY="$K" STUB_FIXTURE="$fx/real-mis2.jsonl" -- --session-id abc --continue "$MIS" -- r
rc_is 7; err_has "no session 'abc'"; not_run
run tail-fresh PIREVIEW_OPENROUTER_API_KEY="$K" STUB_FIXTURE="$fx/real-mis2.jsonl" -- --session-id abc "$MIS" -- r
rc_is 0; out_is "$(final "$fx/real-mis2.jsonl")"
unset CWD

# ---- results ------------------------------------------------------------------
r() { local f=$1 m=$2; shift 2; run "${f##*/}" PIREVIEW_OPENROUTER_API_KEY="$K" STUB_FIXTURE="$f" "$@" -- "$m" -- review; }
r "$fx/real-codemode.jsonl" openrouter/deepseek/deepseek-v4.1-flash; rc_is 0; out_is "$(final "$fx/real-codemode.jsonl")"
r "$fx/tool401.jsonl" "$GPT"; rc_is 0; out_is 'Finding: the client does not retry after a 401.'
r "$fx2/resp.jsonl" "$MIS"; rc_is 0; err_has 'answered, response model mistralai/mistral-5-flash-2612'
r "$fx/badkey-real.jsonl" "$GPT"; rc_is 1; err_has 'User not found'; err_has 'byre credentials set PIREVIEW_OPENROUTER_API_KEY'; err_has ' ran (requested'
r "$fx2/402.jsonl" "$MIS"; rc_is 1; err_has 'no credit'
r "$fx2/429.jsonl" "$MIS"; rc_is 1; err_has 'rate limited'
r "$fx/real-bad.jsonl" openrouter/nonexistent/model-zzz STUB_STDERR="$fx/real-bad.stderr"; rc_is 1; err_has 'not a valid model ID'; err_has 'check the model id'
r "$fx2/length.jsonl" "$MIS"; rc_is 1; err_has 'truncated'; out_is ''
for f in aborted noaborted unsettled; do r "$fx2/$f.jsonl" "$MIS"; rc_is 1; err_has 'agent_settled aborted:false'; out_is ''; done
r "$fx2/invalid.jsonl" "$MIS"; rc_is 1; err_has 'not JSON'
r "$fx2/blank.jsonl" "$MIS"; rc_is 1; err_has 'no text'
r "$fx2/nosubst.jsonl" "$GPT"; rc_is 1; out_is ''
r "$fx/real-mis2.jsonl" "$MIS" STUB_EXIT=1; rc_is 1; err_has 'pi exited 1'; out_is ''
r "$fx2/leak.jsonl" "$MIS"; rc_is 0; out_is 'the key is [redacted]'
r "$fx2/leakerr.jsonl" "$MIS"; rc_is 1; err_has 'Bearer [redacted]'; never "$K"
r "$fx2/leakcut.jsonl" "$MIS"; rc_is 1; never "${K:0:5}"

# ---- the end-of-run sweep -----------------------------------------------------
r "$fx/real-mis2.jsonl" "$MIS" STUB_BG=1; rc_is 0; dead "$(cat "$log/pids")"
name=term log=$work/term.log; mkdir -p "$log" "$work/term"
(cd "$work/term" && exec env -i PATH="$PATH" PIREVIEW_PI_BIN="$here/stub-pi" STUB_LOG="$log" STUB_HANG=1 \
  PIREVIEW_OPENROUTER_API_KEY="$K" "$adapter" "$MIS" -- r) >/dev/null 2>&1 &
a=$!
for _ in $(seq 50); do [ -s "$log/pids" ] && break; sleep 0.1; done
kill -TERM "$a"; wait "$a"; rc=$?
rc_is 143; read -r -a pids <"$log/pids"; dead "${pids[@]}"; [ ! -e "$(cat "$log/agent_dir")" ] && ok || bad "agent dir left"

if command -v shellcheck >/dev/null; then name=shellcheck; shellcheck "$adapter" "$here/stub-pi" "$0" && ok || bad findings
else echo "note: shellcheck not installed; skipped" >&2; fi
echo "pass: $pass  fail: ${#failed[@]}"
[ ${#failed[@]} -eq 0 ] || { printf '  FAIL %s\n' "${failed[@]}"; exit 1; }
