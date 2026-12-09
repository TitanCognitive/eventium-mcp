# Eventium coding-agent integrations

Drop-in configuration and agent instructions for Claude Code, Cursor, Codex,
and any MCP-capable client.

Verified against the live platform on **2026-12-09** (the 2026-11-12 baseline is
superseded; both statuses below changed). Where something does not work today,
this file says so rather than shipping a snippet that returns 401. Two statuses
matter before you copy anything.

## Status 1 — five packages ARE published; six SDKs are not

**Changed 2026-12-09.** This section previously said every install command was
fiction. That was true when written and is now wrong in the *understating*
direction, which is its own kind of inaccurate.

| installable today | |
|---|---|
| TypeScript | `npm install @eventium/sdk` — 0.1.0 |
| Python | `pip install eventium` — 0.1.0 |
| Rust | `cargo add eventium` — 0.1.0 |
| .NET | `dotnet add package Eventium.Sdk` — 0.1.0 |
| CLI | `npm install -g @eventium/cli` — 0.1.1, binary `eventium` |
| Go | `go get github.com/TitanCognitive/eventium-sdk-go` — v0.1.0, resolved from the module proxy; **not** clean-room installed — see below |

**Not published to a package index:** Java, Kotlin, PHP. Maven Central
additionally needs a verified namespace and a published signing key, which are
not engineering steps.

**No package index by design:** Swift, C, C++. Swift Package Manager resolves
from a git tag, and the two C-family libraries are source releases, so for these
the public repository *is* the distribution channel. Listing them beside the
unpublished three conflated two different states — which is the distinction the
rule below exists to protect.

Build any of the six from source in its own public repository under
`github.com/TitanCognitive`.

**Why the Go row carries a caveat and the other five do not.** This file's rule is
that a package is listed only once its artifact has been *installed and verified*,
never because a lookup returned a status code. Go satisfies the weaker half: the
module proxy serves `v0.1.0` at `refs/tags/v0.1.0`, commit `7c82fb0`, confirmed
live. It does **not** yet satisfy the stronger half — no `go get` into an empty
module has been run from the public coordinate by the author of this line, because
no Go toolchain was available to do it. The row stays, with the gap named, rather
than being promoted on a 200 or dropped despite a real publication. Weakening the
rule silently would have been the worse of the three options.

The rule this file set for itself still holds and is why the table is short: a
package is listed only once its public registry artifact has been installed and
verified, **never because a name lookup returned 404**. Each of the five above
was probed live on its own registry and clean-room installed.

Provenance, since "published" invites an assumption: all five were published
from the maintainer workstation, **not through CI**. The bytes are the qualified
bytes — published with no rebuild, and the registry artifacts were downloaded
and compared against the qualified packs.

## Status 2 — use OAuth. The API-key lane still needs one action you can perform.

**Changed 2026-12-09.** Two things are different from the 2026-11-12 baseline:
OAuth discovery now works end to end, and the grant this section called missing
turns out to be **self-service** — it was live the whole time with nothing in the
product pointing at it.

| | State on 2026-12-09 |
|---|---|
| `https://mcp.eventium.ai/mcp` | **Live.** `/health` 200, `atlas_only: true` |
| Unauthenticated request | **401** with `WWW-Authenticate: Bearer realm="Eventium MCP", resource_metadata=…` — fail-closed AND spec-discoverable |
| OAuth discovery chain | **Verified.** The challenge resolves to the protected-resource metadata, which names `api.eventium.ai`, which serves authorize + token with PKCE `S256` |
| OAuth flow end to end | **NOT verified.** Nobody has completed consent, exchanged a code and listed tools from a third-party client. Discovery working is a smaller claim and only the smaller one is made here |
| Console API key (`evk_…`) | Still refused — **until you enable external access once, below** |

### The one action, and why nobody could find it

Sign in to the Developer Portal and **enable external access**:
<https://developer.eventium.ai/docs/keys/>

**One action grants both** the MCP developer authority and the Atlas entitlement
— the server writes them together, which is why their shared absence shows up as
two unrelated failures (`401` from MCP *and* `403 Atlas access required` from the
API) and sends people looking for two fixes.

It is **per-ACCOUNT, not per-key**: making another API key will not help, and
neither will reinstalling anything.

**An API key cannot perform it, deliberately** — it requires a signed-in browser,
because a credential must not be able to provision its own entitlement. Be
suspicious of any tool that offers to do it for you.

> This section previously said the fix was "a role grant" and left it there, as
> though it were something only an operator could do. The mechanism was right and
> the consequence was wrong: the grant is self-service and had simply never been
> surfaced anywhere — not in the portal, not in any published document. That gap
> is what made a working platform look like a closed door.

**Three of the seven memory tools remain unauthorizable** on this lane:
`rule_add`, `rules_list` and `memory_persist`. They need `rule.read`/`rule.write`,
which the API cannot currently grant. `memory_persist` is the surprising one — a
memory tool blocked by a *rule* scope, because the capability guard is all-of.

> The hosted landing page publishes a `claude mcp add … Bearer $EVENTIUM_API_KEY`
> command. Following it with a console key returns 401 — verified.
>
> The platform's own
> [rest-or-mcp](https://developer.eventium.ai/docs/integrations/rest-or-mcp.html)
> page states the third-party API-key lane is not currently authorized. The
> mechanism is narrower than "refused": the server intersects developer-lane
> scopes with `{memory.read, memory.write, rule.read, rule.write}`, so a
> console key reaches the lane with the right scope family for all seven
> tools. What it lacks is the MCP role grant. **The fix is a role grant, not a
> different kind of credential** — so this configuration is the right one to
> hold on to. Tracked as MCP-03 in `MCP-SURFACE-VERIFICATION-20261112.md`.

So: the configurations in this directory are the **correct shape**, ready for
the moment the lane is authorized or you hold a credential it accepts. They
are not a promise that a console key will work today.

**What does work today is REST**, with an `X-Api-Key` from the console. That is
what the agent instruction files below teach, and it is fully exercised by the
SDK test suites.

## The two things called "MCP"

Conflating them wastes an afternoon.

| | Hosted Eventium MCP | REST MCP tool routes |
|---|---|---|
| Where | `https://mcp.eventium.ai/mcp` | `/api/mcp/tools*` on the API |
| What | Governed Atlas memory tools over the Model Context Protocol | An HTTP lane over the tool-template platform — **not** protocol discovery |
| Catalogue | Authoritative | Reads the installable tool table, which is **empty in production**. An empty list is an accurate answer, not an error |

If you are configuring a client you want the hosted endpoint. The three
`/api/mcp/*` paths in the REST contract are not an MCP integration, and no SDK
presents them as one.

## The tools, and what REST cannot do

**Twenty-three governed Atlas tools.** Seven are memory and rule tools;
sixteen are structure tools. Derived from `APEX_ATLAS_TOOL_ALLOWLIST` in
`atlas_mcp/registry.py`, which is the hosted surface. Do not derive this list
from `_TOOL_CAPABILITIES` -- that is the authorization table and a superset, and
`is_hosted_titan_tool_name()` excludes entries from it that the endpoint does
not serve.

Memory and rules (7): `memory_recall`, `memory_store`, `memory_recent`,
`memory_consolidate`, `memory_persist`, `rule_add`, `rules_list`.

Structure (16), eight domain and eight zone, each with the same verb set
`create` / `read` / `update` / `destroy` / `invite` / `kick` / `ban` / `unban`:
`structure_domain_*` and `structure_zone_*`.

Scopes: `memory.read`, `memory.write`, `rule.read`, `rule.write`,
**`structure.read`, `structure.write`**. The last two are required by every
structure tool and are easy to miss: a key provisioned without them is refused
at the tool call rather than at issuance, and there is no published endpoint
that reports a key's scopes back to you, so the omission is not discoverable
from the API.

**There is no REST equivalent for six of the seven memory and rule tools.** Recall happens inside governed
chat (`POST /api/chat/stream`), which returns a grounded answer rather than
evidence rows; `POST /api/documents/ingest` records document evidence. The
former `/api/rules` placeholders were removed on 2026-11-10. MCP is the richer
Atlas surface today — build on that table, not on an assumption of symmetry.

## Files

| Path | For |
|---|---|
| `mcp/eventium.mcp.json` | Portable `mcpServers` config, any MCP client |
| `codex/config.toml` | Codex CLI `~/.codex/config.toml` |
| `claude-code/CLAUDE.md` | Project instructions teaching an agent the REST SDKs |
| `cursor/eventium.mdc` | Cursor project rule, same content |
| `codex/AGENTS.md` | Codex project instructions, same content |
| `scripts/check-integrations.sh` | Guard: every URL shipped here must be verified |

No file in this directory contains a credential. `${EVENTIUM_MCP_TOKEN}` is a
placeholder your client expands from the environment.

## Verifying the endpoint yourself

```sh
curl -sS --max-time 60 https://mcp.eventium.ai/mcp \
  -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'
```

Allow a generous timeout. The host currently needs ~16 s to serve its landing
page, and a short client timeout reads as a dead host when the service is
healthy — that misreading is how this directory nearly shipped the endpoint
documented as unreachable.
