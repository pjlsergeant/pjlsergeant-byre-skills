# cloudflared (byre skill)

The `cloudflared` CLI is installed and on `PATH`, from Cloudflare's own apt
repo. It runs Cloudflare Tunnels (publishing a local service on a hostname in
a Cloudflare zone, with no inbound ports) and Cloudflare Access client
commands (`cloudflared access ...`).

## State

`~/.cloudflared` is a per-project state volume, so it survives rebuilds. It
holds `cert.pem` from `cloudflared tunnel login` (an account-level
credential: treat it as a secret), each named tunnel's `<UUID>.json`
credentials, and any `config.yml`.

`cloudflared tunnel login` prints a URL for the user to open in their own
browser; the box has none. A remotely managed tunnel needs no login at all:
`cloudflared tunnel run --token <token>`, with the token from the Cloudflare
dashboard (supply it as an env var via `byre credentials set` or
`env_from_host`, never baked into config).

## Exposure

A tunnel makes a box-local service reachable from the internet. Confirm with
the user what is being exposed, and on which hostname, before starting one.
Quick tunnels (`cloudflared tunnel --url http://localhost:<port>`) mint an
anonymous public `trycloudflare.com` URL with no access control: use them
only for throwaway services, and only when the user has asked for one.

## Network

If a firewall skill is enabled, this skill's egress opens the Tunnel edge
(`region1.v2.argotunnel.com` and `region2.v2.argotunnel.com`, port 7844),
`api.cloudflare.com`, and `login.cloudflareaccess.org` (which `tunnel login`
polls for `cert.pem`). Quick tunnels also need `api.trycloudflare.com`,
which ships closed: the user opens it on the config UI's Egress screen.
`--region us` tunnels use `us-region1`/`us-region2.v2.argotunnel.com:7844`
instead, which the user must add. cloudflared's self-update is pointless
here (apt installed it; a rebuild updates it): run tunnels with
`--no-autoupdate`.
