#!/usr/bin/env bash
# Smoke test: the --replace pins (x/net, klauspost/compress) must not break Caddy at runtime.
# Usage: test/smoke.sh <image>
set -euo pipefail
img=${1:?usage: smoke.sh <image>}
name=caddy-smoke-$$
dir=$(mktemp -d)
trap 'docker rm -f "$name" >/dev/null 2>&1 || true; rm -rf "$dir"' EXIT

body=$(printf 'smoke-%.0s' {1..300}) # > 512 bytes, the default minimum for `encode`
cat > "$dir/Caddyfile" <<CADDY
{
	admin off
	auto_https off
	servers {
		protocols h1 h2 h2c
	}
}
:8080 {
	encode gzip zstd
	respond "$body"
}
CADDY
cat > "$dir/dns.Caddyfile" <<'CADDY'
{
	admin off
}
example.com {
	tls {
		dns cloudflare 0123456789abcdefghijklmnopqrstuvwxyzABCD
	}
	respond "ok"
}
CADDY

docker run --rm --entrypoint caddy "$img" list-modules | grep -qx 'dns.providers.cloudflare'
echo "ok: cloudflare module present"

docker run --rm -v "$dir/dns.Caddyfile:/etc/caddy/Caddyfile:ro" "$img" \
  caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1
echo "ok: Caddyfile with dns cloudflare validates"

docker run -d --name "$name" -p 127.0.0.1:18080:8080 -v "$dir/Caddyfile:/etc/caddy/Caddyfile:ro" "$img" >/dev/null
for _ in $(seq 30); do curl -sf -o /dev/null http://127.0.0.1:18080/ && break; sleep 1; done

# klauspost/compress: gzip and zstd responses
for enc in gzip zstd; do
  curl -sf -D - -o /dev/null -H "Accept-Encoding: $enc" http://127.0.0.1:18080/ | grep -qi "^content-encoding: $enc"
  echo "ok: $enc compression"
done
# x/net: HTTP/2 (cleartext)
curl -sf -o /dev/null --http2-prior-knowledge -w '%{http_version}\n' http://127.0.0.1:18080/ | grep -qx 2
echo "ok: HTTP/2"
