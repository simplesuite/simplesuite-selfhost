#!/bin/sh
# write-config.sh
# Generates runtime config.js from environment variables for the frontend container.
# Runs inside the Caddy container at startup before Caddy begins serving.
# Output: /usr/share/caddy/config.js

set -eu

# --- Validation ---

if [ -z "${SUPABASE_PUBLIC_URL:-}" ]; then
  echo "Error: SUPABASE_PUBLIC_URL is required" >&2
  exit 1
fi

if [ -z "${ANON_KEY:-}" ]; then
  echo "Error: ANON_KEY is required" >&2
  exit 1
fi

# Values are written into a JavaScript string literal, so reject characters
# that would break out of it.
nl='
'
cr=$(printf '\r')
for name in SUPABASE_PUBLIC_URL ANON_KEY VAPID_PUBLIC_KEY; do
  eval "value=\${$name:-}"
  case "$value" in
    *\"*|*\\*|*"$nl"*|*"$cr"*)
      echo "Error: $name contains a quote, backslash or newline" >&2
      exit 1
      ;;
  esac
done

# --- Generate config.js ---

cat > /usr/share/caddy/config.js <<EOF
window.__SUPABASE_CONFIG__ = {
  url: "${SUPABASE_PUBLIC_URL}",
  key: "${ANON_KEY}"
};
EOF

# Optionally inject VAPID public key for push notifications
if [ -n "${VAPID_PUBLIC_KEY:-}" ]; then
  cat >> /usr/share/caddy/config.js <<EOF
window.__VAPID_PUBLIC_KEY__ = "${VAPID_PUBLIC_KEY}";
EOF
  echo "VAPID public key injected into config.js"
fi

echo "config.js written to /usr/share/caddy/config.js"
