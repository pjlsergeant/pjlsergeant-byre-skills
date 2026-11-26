## Shared zai API keys (zai-shared-auth)

This box can authenticate the `zai` command from a machine-wide key in
`~/.byre-identity/zai/`, one file per route:

- `api-key` -- the Z.AI key, exported as `ZAI_API_KEY` at launch and in login
  shells, unless the box already has an explicit per-project `ZAI_API_KEY`.
- `openrouter-api-key` -- the OpenRouter key, exported as
  `ZAI_OPENROUTER_API_KEY` only when the box sets `ZAI_PROVIDER=openrouter`,
  and only when the box has no explicit per-project `ZAI_OPENROUTER_API_KEY`.
  Boxes on the Z.AI route never see it. The generic `OPENROUTER_API_KEY` is
  never read or set: other tools in the box may use it for another key.

The first-run prompt asks only for the key of the box's own route (selected by
`ZAI_PROVIDER`, as in `zai` itself), and only when neither that key's file nor
an explicit per-project key for it exists (an `OPENROUTER_API_KEY` does not
count). It refuses an OpenRouter key that does not
start `sk-or-`, and asks for nothing when `ZAI_PROVIDER` is neither `zai` nor
`openrouter`.

On the Z.AI route, an expired or incorrect key can misleadingly appear as five Codex reconnects
followed by `stream closed before response.completed`: the Z.AI Responses
endpoint may return a JSON `{"code":401,...}` body where Codex expects an SSE
stream. On the OpenRouter route a bad key shows as `unexpected status 401
Unauthorized`. To rotate a shared key, run `rm ~/.byre-identity/zai/api-key`
(or `.../openrouter-api-key`) from `byre shell`, then exit that shell
immediately: its environment still contains the old exported value. Relaunch
byre and enter the replacement at the first-run prompt. The later environment
hook loads that new file for the agent launched in the same run.

Each shared file must remain a non-symlink regular file with mode `0600`, and
neither `~/.byre-identity` nor its `zai/` directory may be (or pass through)
a symlink: a key reached that way is neither exported nor overwritten. This
procedure changes the machine-scoped key used by every opted-in project on that
route. If the project explicitly supplies the route's key (`ZAI_API_KEY` or
`ZAI_OPENROUTER_API_KEY`), the prompt is skipped and that value takes precedence;
rotate it at its project or host source instead.
