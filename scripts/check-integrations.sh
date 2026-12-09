#!/usr/bin/env bash
# Guards the integration assets.
#
#   1. Every generated agent file matches the shared body.
#   2. Every URL shipped here is on the verified list, with the date it was
#      fetched. A URL nobody has opened does not ship.
#   3. URLs known to be broken never reappear.
#   4. The configs parse.
#
# This programme has already shipped a 404 support URL and nearly shipped a
# healthy MCP endpoint documented as unreachable. Both were one fetch away
# from being caught.
#
#   ./scripts/check-integrations.sh             offline: allowlist + sync
#   ./scripts/check-integrations.sh --live      also refetches every URL
#   ./scripts/check-integrations.sh --self-test proves this script can fail
set -uo pipefail
cd "$(dirname "$0")/.."

# URL -> the date it was last actually fetched and its status.
# Adding a line here without fetching the URL defeats the whole guard.
VERIFIED="
https://mcp.eventium.ai/mcp|2026-11-12|POST|401|fail-closed; the endpoint is live
https://mcp.eventium.ai/health|2026-11-12|GET|200|intermittent 502 under load; 4/4 on re-read
https://mcp.eventium.ai/.well-known/oauth-protected-resource|2026-11-12|GET|200|RFC 9728 metadata
https://mcp.eventium.ai/playground|2026-11-12|GET|200|
https://api.eventium.ai|2026-11-12|GET|302|
https://api.eventium.ai/keys|2026-11-12|GET|200|
https://developer.eventium.ai/docs/integrations/rest-or-mcp.html|2026-11-12|GET|200|authoritative REST-vs-MCP doc
https://developer.eventium.ai/docs/guides/plans-and-usage.html|2026-11-12|GET|200|
https://developer.eventium.ai/docs/keys/|2026-12-09|GET|200|the external-access grant lives here; 200 on 2/2
"

# Known broken. Reappearance is a regression, not a typo.
KNOWN_BAD="
https://app.eventium.ai/docs/index.html|403 (MCP-01)
https://github.com/eventium/support|never existed; shipped once as a 404
"

# A URL extraction that stops matching requires nothing, and a requirement of
# nothing is satisfied by anything. Below this floor the guard is broken, not
# the content.
MIN_URLS=4

# Same reasoning for the credential scan: a scan over zero files finds zero
# credentials and reads exactly like a clean tree.
MIN_FILES=5

fail=0
note() { printf '  %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*"; fail=1; }
ok()   { printf 'ok    %s\n' "$*"; }

files() { find . -type f \( -name '*.md' -o -name '*.json' -o -name '*.toml' -o -name '*.mdc' \) -not -path './scripts/*'; }

# --- 1. generated files are in sync -----------------------------------------
# REWRITTEN 2026-12-08 -- two defects, and the first made this unusable on a
# Windows checkout.
#
#   1. IT COMPARED LINE ENDINGS. git here is configured with autocrlf, so the
#      committed files arrive in the working tree as CRLF while the generator
#      writes its headers with `echo` (LF). A plain `diff -q` then reports
#      drift on files whose CONTENT is byte-identical -- a confident FAIL whose
#      message ("edit the shared body and regenerate") names the wrong cause.
#      Measured: body and all three generated files were committed in ONE
#      commit, 74609d6, never touched since, and `git diff` after a
#      regeneration showed no content change. It passes on an LF CI runner, so
#      this was a Windows-checkout-only false failure.
#
#   2. IT MUTATED THE TREE IT WAS CHECKING -- the generator ran over the real
#      working tree, so merely running the check left three modified files
#      behind, and anyone measuring those files afterwards measured the
#      CHECKER'S output rather than the repository's content. A check that
#      writes is a check you cannot run twice and read the same way.
check_sync() {
  local tmp; tmp=$(mktemp -d)
  # Generate into a COPY: the generator writes relative to its own parent, so
  # hand it a throwaway tree and leave the real one alone.
  cp -r . "$tmp/src" 2>/dev/null
  ( cd "$tmp/src" && ./scripts/build-agent-files.sh >/dev/null 2>&1 )
  local drift=0
  for f in claude-code/CLAUDE.md cursor/eventium.mdc codex/AGENTS.md; do
    # --strip-trailing-cr: the question is whether CONTENT matches the shared
    # body, not which platform checked it out.
    if ! diff --strip-trailing-cr -q "$tmp/src/$f" "$f" >/dev/null 2>&1; then
      bad "$f is stale -- edit _shared-agent-instructions.md and regenerate"
      drift=1
    fi
  done
  # A silent generator failure would leave the scratch copies byte-identical to
  # the originals and report sync. Assert it actually produced them, so this
  # check cannot pass by doing nothing.
  for f in claude-code/CLAUDE.md cursor/eventium.mdc codex/AGENTS.md; do
    [ -s "$tmp/src/$f" ] || { bad "generator produced no $f -- sync UNVERIFIED, not ok"; drift=1; }
  done
  rm -rf "$tmp"
  [ "$drift" = 0 ] && ok "generated agent files match the shared body (content, not line endings)"
}

# --- 2/3. URLs ---------------------------------------------------------------
check_urls() {
  local urls n
  urls=$(files | xargs grep -ohE 'https://[a-zA-Z0-9._~:/?#@!$&*+,;=%-]+' 2>/dev/null \
           | sed 's/[.,)"'"'"'>]*$//' | sort -u)
  n=$(printf '%s\n' "$urls" | grep -c . || true)

  if [ "$n" -lt "$MIN_URLS" ]; then
    bad "extracted only $n URLs (floor $MIN_URLS): the extraction has stopped matching, so every check below would pass vacuously"
    return
  fi
  ok "extracted $n distinct URLs"

  while IFS= read -r u; do
    [ -z "$u" ] && continue
    local badline
    badline=$(printf '%s\n' "$KNOWN_BAD" | grep -F "$u|" || true)
    if [ -n "$badline" ]; then
      bad "$u is known broken: ${badline#*|}"
      continue
    fi
    if ! printf '%s\n' "$VERIFIED" | grep -qF "$u|"; then
      bad "$u is not on the verified list -- fetch it, then add it with the date"
    fi
  done <<< "$urls"
}

check_live() {
  # Asserts the EXPECTED status per URL, with the method that actually
  # exercises it. Merely "it answered" is a false green here: a plain GET on
  # /mcp returns 200 with zero bytes while the real JSON-RPC POST returns 401,
  # so a GET-only check would certify an auth-gated endpoint as open.
  #
  # The host is CPU-saturated and emits occasional 502s, so a mismatch is
  # retried once before it counts. One bad reading is not a verdict; two
  # consecutive ones are.
  probe() { # method url -> status
    if [ "$1" = POST ]; then
      curl -sS --max-time 60 -o /dev/null -w '%{http_code}' -X POST "$2"         -H 'Content-Type: application/json'         -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' 2>/dev/null || echo 000
    else
      curl -sS --max-time 60 -o /dev/null -w '%{http_code}' "$2" 2>/dev/null || echo 000
    fi
  }
  while IFS='|' read -r u date method expect note; do
    [ -z "$u" ] && continue
    local code
    code=$(probe "$method" "$u")
    if [ "$code" != "$expect" ]; then
      code=$(probe "$method" "$u")           # one retry
    fi
    if [ "$code" = "$expect" ]; then
      note "live: $method $u -> $code as recorded $date"
    else
      bad "live: $method $u -> $code, expected $expect (recorded $date${note:+; $note}). Twice in a row -- re-verify before shipping."
    fi
  done <<< "$VERIFIED"
}

# --- 4. configs parse --------------------------------------------------------
check_parse() {
  if command -v python3 >/dev/null 2>&1 || command -v python >/dev/null 2>&1; then
    local py; py=$(command -v python3 || command -v python)
    if "$py" -c "import json,sys; json.load(open('mcp/eventium.mcp.json'))" 2>/dev/null; then
      ok "mcp/eventium.mcp.json parses"
    else
      bad "mcp/eventium.mcp.json does not parse"
    fi
  else
    note "python unavailable; skipped JSON parse"
  fi
  grep -q '^\[mcp_servers.eventium\]' codex/config.toml \
    && ok "codex/config.toml has the server table" \
    || bad "codex/config.toml lost [mcp_servers.eventium]"
}

# --- no credentials ----------------------------------------------------------
check_no_secrets() {
  # This used to be one line ending in `2>/dev/null | grep -q .`, which fails
  # OPEN: if the file list or the grep errored, stderr went nowhere, the
  # output was empty, the `if` was false, and a scan that never ran reported
  # "no credential literals". A security check that cannot fail is decoration.
  #
  # grep's exit codes are 0 match, 1 no match, >1 ERROR. Collapsing 1 and >1
  # is what made it silent, so they are separated here.
  local list count hits status
  list=$(files)
  count=$(printf '%s\n' "$list" | grep -c . || true)

  if [ "${count:-0}" -lt "$MIN_FILES" ]; then
    bad "the credential scan found only ${count:-0} files (floor $MIN_FILES); it did not run over the tree"
    return
  fi

  # Per file, not through xargs. xargs exits 123 when ANY invocation exits
  # 1-125, and `grep -l` exits 1 for every file without a match -- so a
  # perfectly clean tree produced 123 and the status check read it as a
  # broken scan. Caught because this guard fails CLOSED: it refused to call
  # a status it could not interpret "clean".
  hits=""
  status=0
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    grep -qE 'evk_[A-Za-z0-9]{8,}|sk-[A-Za-z0-9]{16,}' "$file"
    local s=$?
    if [ "$s" -eq 0 ]; then
      hits="$hits$file "
    elif [ "$s" -gt 1 ]; then
      status=2
    fi
  done <<< "$list"

  if [ "$status" -gt 1 ]; then
    bad "the credential scan itself failed; treat as unverified, not clean"
    return
  fi
  if [ -n "$hits" ]; then
    bad "a credential-shaped literal is present in: $(printf '%s' "$hits" | tr '\n' ' ')"
  else
    ok "no credential literals (scanned $count files)"
  fi
}

self_test() {
  # Captures output to a variable rather than piping into grep: `set -o
  # pipefail` is active, so `script | grep -q` yields the SCRIPT's exit 1 even
  # when grep matches, which silently inverted all five results and reported a
  # working guard as totally broken.
  #
  # Injections also go into files the checker does NOT regenerate. check_sync
  # rebuilds the generated agent files before check_urls runs, so a URL
  # appended to AGENTS.md is erased before anything looks at it.
  echo "=== self-test: each case must be CAUGHT ==="
  local work out rc=0
  work=$(mktemp -d)

  run_case() { # name, expected-substring
    local out
    out=$(./scripts/check-integrations.sh 2>&1)
    if printf '%s' "$out" | grep -q "$2"; then
      echo "  caught"
    else
      echo "  NOT CAUGHT -- expected /$2/ in:"
      printf '%s
' "$out" | sed 's/^/      /'
      rc=1
    fi
  }

  fresh() { rm -rf "$work/t"; cp -r . "$work/t"; cd "$work/t"; }
  local origin; origin=$(pwd)

  echo "--- 1. an unverified URL ---"
  fresh
  echo "See https://mcp.eventium.ai/totally-made-up" >> README.md
  run_case unverified 'not on the verified list'

  echo "--- 2. a known-broken URL returning ---"
  cd "$origin"; fresh
  echo "See https://app.eventium.ai/docs/index.html" >> README.md
  run_case knownbad 'known broken'

  echo "--- 3. a stale generated file ---"
  cd "$origin"; fresh
  echo "drifted" >> cursor/eventium.mdc
  run_case stale 'is stale'

  echo "--- 4. extraction that matches nothing (the vacuity case) ---"
  cd "$origin"; fresh
  find . -type f \( -name '*.md' -o -name '*.json' -o -name '*.toml' -o -name '*.mdc' \)     -not -path './scripts/*' -exec sed -i 's#https://#hxxps://#g' {} +
  run_case vacuity 'vacuously'

  echo "--- 5. a credential literal ---"
  cd "$origin"; fresh
  echo 'EVENTIUM_API_KEY=evk_livesecret12345678' >> README.md
  run_case secret 'credential-shaped'

  echo "--- 6. a credential scan that cannot see the tree ---"
  # The case the old one-liner could not fail. It ended in
  # `2>/dev/null | grep -q .`, so a scan over nothing reported "no credential
  # literals" -- clean-looking, and never once having looked.
  cd "$origin"; fresh
  find . -type f \( -name '*.md' -o -name '*.json' -o -name '*.toml' -o -name '*.mdc' \) \
    -not -path './scripts/*' -delete
  run_case 'blind scan' 'did not run over the tree'

  cd "$origin"; rm -rf "$work"
  if [ "$rc" = 0 ]; then
    echo "=== self-test PASSED: all 6 caught ==="
  else
    echo "=== self-test FAILED ==="
  fi
  exit "$rc"
}

case "${1:-}" in
  --self-test) self_test ;;
  --live)      check_sync; check_urls; check_parse; check_no_secrets; check_live ;;
  *)           check_sync; check_urls; check_parse; check_no_secrets ;;
esac

if [ "$fail" = 0 ]; then echo "PASS"; else echo "FAILED"; fi
exit "$fail"
