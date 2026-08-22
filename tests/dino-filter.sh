#!/bin/sh

set -eu

ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
ADAPTER="$ROOT/files/usr/lib/netshift-happ-adapter.sh"
SANDBOX="$(mktemp -d)"

cleanup() {
    rm -rf "$SANDBOX"
}
trap cleanup EXIT HUP INT TERM

fail() {
    printf 'not ok - %s\n' "$1" >&2
    exit 1
}

PROGRAM="$(awk '
    /^# ADAPTER_FILTER_PROGRAM_BEGIN$/ { capture=1; next }
    /^# ADAPTER_FILTER_PROGRAM_END$/ { capture=0 }
    capture { print }
' "$ADAPTER")"
[ -n "$PROGRAM" ] || fail 'embedded filter program was not found'

printf '{}\n' > "$SANDBOX/name-map.json"
cat > "$SANDBOX/source.json" <<'EOF'
[
  {
    "remarks": "Austria | YT без рекламы",
    "outbounds": [
      {"protocol":"vless","tag":"technical-youtube","settings":{"vnext":[{"address":"yt.example","port":443}]},"streamSettings":{"network":"tcp","security":"reality"}}
    ]
  },
  {
    "remarks": "Sweden",
    "outbounds": [
      {"protocol":"vless","tag":"technical-plain","settings":{"vnext":[{"address":"plain.example","port":443}]},"streamSettings":{"network":"tcp","security":"reality"}}
    ]
  },
  {
    "remarks": "LTE | YT без рекламы",
    "outbounds": [
      {"protocol":"vless","tag":"technical-lte","settings":{"vnext":[{"address":"lte.example","port":443}]},"streamSettings":{"network":"tcp","security":"reality"}}
    ]
  },
  {
    "remarks": "XHTTP | YT без рекламы",
    "outbounds": [
      {"protocol":"vless","tag":"technical-xhttp","settings":{"vnext":[{"address":"xhttp.example","port":443}]},"streamSettings":{"network":"xhttp","security":"reality"}}
    ]
  },
  {
    "remarks": "Hysteria",
    "outbounds": [
      {"protocol":"hysteria","tag":"technical-hysteria"}
    ]
  }
]
EOF

run_filter() {
    provider_mode="$1"
    youtube_only="$2"
    destination="$3"
    jq --slurpfile name_map "$SANDBOX/name-map.json" \
        --arg provider_mode "$provider_mode" \
        --arg gemini_only 0 \
        --arg dino_youtube_no_ads_only "$youtube_only" \
        "$PROGRAM" "$SANDBOX/source.json" > "$destination"
}

run_filter dino 0 "$SANDBOX/dino-all.json"
jq -e '
  (.outbounds | length) == 2 and
  .outbounds[0].tag == "Austria | YT без рекламы #1" and
  .outbounds[1].tag == "Sweden #2" and
  ([.outbounds[] | select(has("__provider_remarks"))] | length) == 0
' "$SANDBOX/dino-all.json" >/dev/null || fail 'DINO base filtering or parent remarks naming failed'

run_filter dino 1 "$SANDBOX/dino-youtube.json"
jq -e '
  (.outbounds | length) == 1 and
  .outbounds[0].tag == "Austria | YT без рекламы #1"
' "$SANDBOX/dino-youtube.json" >/dev/null || fail 'DINO YouTube-only filtering failed'

run_filter phantomflow 1 "$SANDBOX/phantomflow.json"
jq -e '
  (.outbounds | length) == 3 and
  ([.outbounds[].tag] | index("technical-lte #3")) != null
' "$SANDBOX/phantomflow.json" >/dev/null || fail 'DINO-only filters affected PhantomFlow'

printf 'DINO filter checks passed\n'
