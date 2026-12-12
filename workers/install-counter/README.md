# Install counter

A small Cloudflare Worker that counts DeCloud installer runs. It is not deployed. This repository does not call `wrangler deploy` and does not set a live endpoint URL.

The installer sends a count only when both of these are true:

- `DECLOUD_INSTALL_PING=1` (or the person answered `y` to the install prompt)
- `DECLOUD_INSTALL_PING_URL` is a non-empty `http://` or `https://` URL

When the URL is unset, the installer makes no request. See the Privacy section in the repository README.

## What it accepts

One `POST` with a JSON object and no other fields:

| Field | Allowed values |
|---|---|
| `os` | `linux`, `macos`, `wsl`, `windows` |
| `arch` | `x86_64`, `aarch64`, `arm64` (stored as `aarch64`), `armv7l`, `armv6l`, `i686`, `i386`, `riscv64`, `ppc64le`, `s390x` |
| `version` | `major.minor.patch`, each part 1 to 6 digits |
| `status` | `success` or `fail` |

Anything else is rejected, including extra fields, a body over 256 bytes, and any method other than `POST`. The response text does not echo the request.

## What it stores

Four aggregate KV counters per accepted ping:

- `status:<status>`
- `os:<os>:<status>`
- `arch:<arch>:<status>`
- `version:<version>:<status>`

Values are decimal totals. The Worker does not write a row per install.

## What it does not record

The script does not read request headers, the request URL, `request.cf`, or the client IP. It does not log them. Workers Logs and traces are disabled in `wrangler.toml` because those products keep request metadata. Leave them off.

Cloudflare still terminates the HTTP connection. This Worker does not copy that metadata into KV.

The endpoint is not authenticated. Anyone who can reach it can increment the counters. Add a rate limit before you publish the URL if you want to limit forged counts.

KV increments are read-modify-write. Two pings at the same moment can under-count. That is acceptable for this total.

## Deploy later

From this directory, after you have a Cloudflare account:

```bash
npx wrangler kv namespace create INSTALL_COUNTS
npx wrangler kv namespace create INSTALL_COUNTS --preview
```

Paste the printed ids into `id` and `preview_id` in `wrangler.toml`, then:

```bash
npx wrangler deploy
```

Set `DECLOUD_INSTALL_PING_URL` to the Worker URL when you want installs to send counts. Until that variable is set, installs send nothing.

Read a total:

```bash
npx wrangler kv key get --binding INSTALL_COUNTS "status:success"
```

Do not enable Workers Logs or traces for this Worker.
