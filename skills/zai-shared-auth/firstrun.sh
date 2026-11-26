#!/bin/bash
# One API key per zai route, shared by every byre box that enables
# zai-shared-auth: the Z.AI key, or -- when the box selects
# ZAI_PROVIDER=openrouter -- the OpenRouter key. Only the box's own route is
# prompted for. Never block a non-interactive launch; an explicit per-box key
# (ZAI_API_KEY / ZAI_OPENROUTER_API_KEY) needs no shared key and takes precedence
# in env.sh.
identity_dir=${BYRE_IDENTITY_BASE:-/home/dev/.byre-identity}/zai

# The same route switch as zai itself: ZAI_PROVIDER, never a sniffed key.
case ${ZAI_PROVIDER:-zai} in
    zai)
        key_var=ZAI_API_KEY
        key_file=$identity_dir/api-key
        label=Z.AI
        ;;
    openrouter)
        # zai-specific on purpose: the generic OPENROUTER_API_KEY belongs to
        # whatever else in the box uses OpenRouter, and must neither skip
        # this prompt nor reach zai.
        key_var=ZAI_OPENROUTER_API_KEY
        key_file=$identity_dir/openrouter-api-key
        label=OpenRouter
        ;;
    *)
        # zai itself refuses this value; prompting for either key would save
        # a credential for a route the box does not run.
        echo "byre zai-shared-auth: unknown ZAI_PROVIDER '${ZAI_PROVIDER}' (expected 'zai' or 'openrouter') -- no shared key read or saved this launch." >&2
        exit 0
        ;;
esac
key_base=${key_file##*/}

[ -n "${!key_var:-}" ] && exit 0

# Never follow a shared-volume symlink into this box's workspace or another
# writable path. The -L tests below see only the LEAF: a symlinked ANCESTOR
# (~/.byre-identity itself, or its zai/ dir, pointing into the repo) would
# carry the machine-wide key off the same way, so compare the physical path
# of the nearest existing ancestor-or-self of the identity dir with its
# spelling (no lexical prefix check; pjlsergeant/mimo-shared-auth's
# firstrun.sh check) and refuse on any difference -- a dangling link or a
# non-directory there fails the cd and is refused too. byre rejects BYRE_*
# names in a project [env] (and env_from_host), so BYRE_IDENTITY_BASE is a
# test seam, not a user footgun; a seam value must itself be a physical path.
# Before the prompt: a key typed into a hook that then refuses is wasted.
# Exit 0 here, never blocking the launch (the box can still receive
# the key directly).
probe=$identity_dir
while [ ! -e "$probe" ] && [ ! -L "$probe" ]; do
    probe=${probe%/*}
    [ -n "$probe" ] || probe=/
done
if [ "$(cd "$probe" 2>/dev/null && pwd -P)" != "$probe" ]; then
    echo "byre zai-shared-auth: refusing: $probe resolves through a symlink (or is not a directory) -- the shared $label key is not read or saved this launch. Inspect it in byre shell." >&2
    exit 0
fi

# A valid stored credential is a non-symlink regular file in that physical
# dir.
if [ -f "$key_file" ] && [ ! -L "$key_file" ] && [ -s "$key_file" ]; then
    exit 0
fi
[ -t 0 ] || exit 0

echo ""
echo "=== byre: zai-shared-auth — one $label key for all your projects ==="
echo "Paste a $label API key to save it in byre's machine-scoped identity volume."
echo "Press Enter to skip; this box can still receive $key_var directly."
printf "API key: "
IFS= read -rs key || key=
echo ""

# Trim whitespace without echoing the credential.
key=$(printf '%s' "$key" | tr -d '[:space:]')
[ -n "$key" ] || {
    echo "byre: skipped — no shared $label key saved."
    exit 0
}
# Z.AI publishes no stable key prefix, so its key is taken as typed.
# OpenRouter keys all start sk-or- (sk-or-v1-...): refusing anything else
# keeps a Z.AI key pasted into the wrong prompt (or a stray paste) out of the
# machine-wide file, where every OpenRouter box would 401 on it.
if [ "$key_var" = ZAI_OPENROUTER_API_KEY ]; then
    case $key in
        sk-or-*) ;;
        *)
            echo "byre: refusing: that is not an OpenRouter API key (they start 'sk-or-') -- no shared OpenRouter key saved." >&2
            exit 0
            ;;
    esac
fi

[ ! -L "$identity_dir" ] || {
    echo "byre: refusing shared $label key directory symlink: $identity_dir" >&2
    exit 1
}
mkdir -p "$identity_dir"
[ -d "$identity_dir" ] && [ ! -L "$identity_dir" ] || {
    echo "byre: shared $label key path is not a directory: $identity_dir" >&2
    exit 1
}
# Again, now that the dir exists, right before the key is staged in it: the
# pre-prompt check may have seen only an ancestor, and the prompt is a
# window in which a link can be planted.
[ "$(cd "$identity_dir" 2>/dev/null && pwd -P)" = "$identity_dir" ] || {
    echo "byre: refusing: shared $label key directory resolves through a symlink: $identity_dir" >&2
    exit 1
}
umask 077
tmp_key=$(mktemp "$identity_dir/.$key_base.XXXXXX") || {
    echo "byre: could not stage shared $label key" >&2
    exit 1
}
trap 'if [ -n "$tmp_key" ]; then rm -f -- "$tmp_key"; fi' EXIT HUP INT TERM
printf '%s\n' "$key" > "$tmp_key"
chmod 0600 "$tmp_key"
# rename(2) replaces a hostile key-file symlink itself; unlike shell
# redirection, it never follows that symlink to its target. A planted
# DIRECTORY would swallow the mv instead -- POSIX mv moves the file INTO
# it, and reports SUCCESS -- so probe with -d first (BSD mv has no -T;
# -d follows symlinks, covering the symlink-to-directory arm), and re-check
# AFTER the mv that the key file is a regular non-symlink file. A directory
# landing between probe and mv still wins that race: one copy of the key is
# left inside the planted directory (as .<key file>.XXXXXX; through a link,
# that may be outside the identity volume), protected only by its own 0600
# mode, and this hook reports it NOT saved rather than "saved".
# A failed mv exits before tmp_key is cleared, so the EXIT trap removes
# the staged file.
[ ! -d "$key_file" ] || {
    echo "byre: refusing: shared $label key path is a directory (or a link to one): $key_file -- key not saved. Inspect it in byre shell." >&2
    exit 1
}
mv -f -- "$tmp_key" "$key_file" || {
    echo "byre: shared $label key was NOT saved: could not move it into place" >&2
    exit 1
}
tmp_key=
[ -f "$key_file" ] && [ ! -L "$key_file" ] || {
    echo "byre: shared $label key was NOT saved: $key_file is not a regular file after the move. Inspect it in byre shell." >&2
    exit 1
}
trap - EXIT HUP INT TERM
echo "byre: saved. This launch will use it; other running boxes pick it up when relaunched."
