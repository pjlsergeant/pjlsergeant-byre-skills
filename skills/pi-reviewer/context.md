# pi reviewer (pi-reviewer skill)

`byre-pi-review` runs the pi coding agent (pinned 1.10.0, installed
privately; there is no `pi` on PATH) once, headless, as a code reviewer on an
OpenRouter model, and prints the reviewer's final answer on stdout. It holds
no review prompt: you supply the whole prompt.

```sh
byre-pi-review kimi -- "Review the uncommitted changes (git diff) for bugs."
byre-pi-review --prompt-file /tmp/prompt.md openrouter/deepseek/deepseek-v4.1-flash-1214:high
byre-pi-review --session-id r1 kimi -- "..."             # name the session
byre-pi-review --continue --session-id r1 kimi -- "..."  # follow up in it
byre-pi-review --list                                    # configured reviewers; no network
byre-pi-review --resolve kimi                            # one reviewer, as JSON; no network
```

A reviewer is a name from `PIREVIEW_REVIEWERS` or a literal
`openrouter/<id>[:<thinking>]`. `PIREVIEW_REVIEWERS` is JSON:

```json
{"kimi": {"model": "openrouter/moonshotai/kimi-k3.1-pro", "key": "KIMI_OPENROUTER_KEY"},
 "deep": {"model": "openrouter/deepseek/deepseek-v4.1-flash-1214", "thinking": "high"}}
```

- `model` (required) is `openrouter/` plus a model id. `thinking`
  (optional) is one of off, minimal, low, medium, high, xhigh, max. pi
  lowers it to what the model supports. A `:<level>` suffix sets it on a
  literal reviewer only. In the JSON, use the field.
- `key` (optional) is the NAME of the env var that holds this reviewer's
  OpenRouter key. The JSON holds names, never keys. Without `key`, the key
  comes from `PIREVIEW_OPENROUTER_API_KEY`. The generic `OPENROUTER_API_KEY`
  is never read.
- A mistake anywhere in the value is refused with one message (exit 2).
  Nothing falls back to another reviewer.

Exit status:
- 0: ok.
- 1: the run failed. The message says why. A 401, 402, 429 or bad model id
  gets a one-line hint.
- 2: usage or configuration.
- 7: `--continue` with no such session.

There is no timeout of its own. Wrap the command for a deadline:
`timeout 10m byre-pi-review ...`.

stdout is the final answer only, with the key in use printed as `[redacted]`.
stderr can have several lines:
- pi's warnings;
- `session: ID`, when the id was generated;
- a summary naming the model that answered, the turn count and pi's reported
  cost.

Sessions live in `<repo>/.byre-devlog/.pi-reviewer/sessions` and are created
private. A fresh run refuses an id that already exists, before starting pi.

The reviewer CAN change files. pi runs with its read, grep, find, ls, bash,
edit, write and codemode tools, which is deliberate so it can build a proof of
concept. Checking the working tree after a review is the caller's job.

The run is isolated:
- no MCP, no extensions but codemode, no skills;
- the repo's AGENTS.md/CLAUDE.md are not used as instructions;
- a fresh config dir per run;
- other reviewers' keys are removed from its environment.

Commands it leaves running are stopped when the run ends. Its bash can read
the key it runs on.

## Setting up reviewers

You cannot set either value yourself: `PIREVIEW_REVIEWERS` and the keys both
come from the box config on the host, and take effect when the box is
relaunched. Your job is to hand the user exact text to enter, then verify
after the relaunch. Never ask the user to paste a key into the chat.

**1. Pick models.** The model list needs no key, and this skill opens
openrouter.ai, so you can query it from here. A reviewer needs tool calling:

```sh
curl -fsS https://openrouter.ai/api/v1/models \
  | jq -r '.data[] | select(.supported_parameters | index("tools"))
           | "openrouter/\(.id)\t$\(.pricing.prompt)/in-token\t$\(.pricing.completion)/out-token"'
```

The reviewer's model is `openrouter/` plus the id, exactly as listed.

**2. Build the JSON.** Reviewer names: letters, digits, `.`, `_`, `-`,
starting with a letter or digit. Key variable names: letters, digits and
`_`, not starting with a digit, and not `OPENROUTER_API_KEY`. For one shared key, leave out `key` everywhere and use
`PIREVIEW_OPENROUTER_API_KEY`. Check a candidate before handing it over:

```sh
PIREVIEW_REVIEWERS='{"kimi": {...}}' byre-pi-review --list
```

**3. Tell the user to add it** as an env var named `PIREVIEW_REVIEWERS`:
in `byre config`, the "Env vars" row; or in the config file under `[env]`,
single-quoted so the JSON needs no escaping:

```toml
[env]
PIREVIEW_REVIEWERS = '{"kimi": {"model": "openrouter/moonshotai/kimi-k3.1-pro", "key": "KIMI_OPENROUTER_KEY"}}'
```

This value is not secret; it is baked into the image like any `[env]` value.

**4. Keys.** On the host, once per key variable: `byre credentials set
<NAME>` (it prompts for the value; the first time, also for a passphrase), or
`env_from_host`. Never put a key in the JSON or under `[env]`, which bakes it
into the image.

**5. After the relaunch,** check with `byre-pi-review --list` (every row
should say `key set`), then one cheap real call per reviewer:
`byre-pi-review <name> -- "Reply OK"`. On failure the last stderr line
says what to do. A rejected key (401) means running `byre credentials set
<NAME>` again. No credit (402) means funding the account on openrouter.ai. A
bad model id (400/404) means re-checking the list from step 1.

### Worked example: Kimi and DeepSeek as reviewers on two keys

Model ids as listed on 2026-12-19; check step 1 for current ones.

The value for the "Env vars" row, name `PIREVIEW_REVIEWERS`:

```json
{"kimi": {"model": "openrouter/moonshotai/kimi-k3.1-pro", "key": "KIMI_OPENROUTER_KEY"}, "deep": {"model": "openrouter/deepseek/deepseek-v4.1-flash-1214", "thinking": "high", "key": "DEEPSEEK_OPENROUTER_KEY"}}
```

or in the config file:

```toml
[env]
PIREVIEW_REVIEWERS = '{"kimi": {"model": "openrouter/moonshotai/kimi-k3.1-pro", "key": "KIMI_OPENROUTER_KEY"}, "deep": {"model": "openrouter/deepseek/deepseek-v4.1-flash-1214", "thinking": "high", "key": "DEEPSEEK_OPENROUTER_KEY"}}'
```

On the host:

```sh
byre credentials set KIMI_OPENROUTER_KEY
byre credentials set DEEPSEEK_OPENROUTER_KEY
```

Then relaunch the box, and in it:

```sh
byre-pi-review --list
byre-pi-review kimi -- "Reply OK"
byre-pi-review deep -- "Reply OK"
```
