#!/bin/sh
# Asserts the security headers from deploy/Caddyfile on served frontends, and
# that every inline <script> in the served index.html is allowed by the CSP
# (sha256 hash), so an app changing its inline script is caught here.
# Usage: check-headers.sh [base-url ...]   (default: the three compose ports)
set -eu

[ "$#" -gt 0 ] || set -- http://localhost:8080 http://localhost:8081 http://localhost:8082
fail=0

for url in "$@"; do
  headers=$(curl -fsS -D - -o /dev/null "$url/")
  for name in Content-Security-Policy Permissions-Policy Strict-Transport-Security \
              X-Content-Type-Options X-Frame-Options Referrer-Policy; do
    if ! printf '%s\n' "$headers" | grep -qi "^$name:"; then
      echo "FAIL $url: missing $name" >&2; fail=1
    fi
  done
  if printf '%s\n' "$headers" | grep -qi '^Server:'; then
    echo "FAIL $url: Server header not stripped" >&2; fail=1
  fi
  csp=$(printf '%s\n' "$headers" | grep -i '^Content-Security-Policy:' | tr -d '\r')
  case "$csp" in
    *"frame-ancestors 'none'"*"object-src 'none'"*|*"object-src 'none'"*"frame-ancestors 'none'"*) ;;
    *) echo "FAIL $url: CSP lacks frame-ancestors/object-src 'none'" >&2; fail=1 ;;
  esac
  case "$csp" in
    *"script-src 'self'"*"'unsafe-inline'"*"style-src"*) echo "FAIL $url: script-src allows unsafe-inline" >&2; fail=1 ;;
  esac

  # Each inline script body must hash to a value listed in the CSP.
  html=$(curl -fsS "$url/")
  count=$(printf '%s' "$html" | python3 -c '
import re, sys, hashlib, base64
for m in re.finditer(r"<script(?![^>]*\ssrc=)[^>]*>(.*?)</script>", sys.stdin.read(), re.S):
    print("sha256-" + base64.b64encode(hashlib.sha256(m.group(1).encode()).digest()).decode())
')
  for h in $count; do
    case "$csp" in
      *"'$h'"*) ;;
      *) echo "FAIL $url: inline script $h not allowed by CSP" >&2; fail=1 ;;
    esac
  done
  [ "$fail" -eq 0 ] && echo "ok $url"
done
exit "$fail"
