#!/bin/sh

CONFIG="netshift_happ_adapter"
SECTION="main"
TMPDIR="/tmp/netshift-happ-adapter"

log() {
    logger -t netshift-happ-adapter "$*"
}

get_opt() {
    uci -q get "$CONFIG.$SECTION.$1"
}

status() {
    status_path="$(get_opt status_path)"
    [ -n "$status_path" ] || status_path="/tmp/netshift-happ-adapter.status"
    if [ -f "$status_path" ]; then
        cat "$status_path"
    else
        echo "last_update=never"
    fi
}

case "$1" in
    status)
        status
        exit 0
        ;;
esac

enabled="$(get_opt enabled)"
[ "$enabled" = "1" ] || { log "disabled"; exit 0; }

source_url="$(get_opt source_url)"
user_agent="$(get_opt user_agent)"
output_path="$(get_opt output_path)"
status_path="$(get_opt status_path)"
min_nodes="$(get_opt min_nodes)"
name_map_path="$(get_opt name_map_path)"

[ -n "$source_url" ] || { log "source_url is empty"; exit 1; }
[ -n "$user_agent" ] || user_agent="Happ/1.0"
[ -n "$output_path" ] || output_path="/www/netshift-happ/main-clean.json"
[ -n "$status_path" ] || status_path="/tmp/netshift-happ-adapter.status"
[ -n "$name_map_path" ] || name_map_path="/etc/netshift-happ-name-map.json"
case "$min_nodes" in ''|*[!0-9]*) min_nodes=1 ;; esac

mkdir -p "$TMPDIR" "$(dirname "$output_path")" "$(dirname "$status_path")" || exit 1
src="$TMPDIR/source.json"
downloaded="$TMPDIR/downloaded.json"
source_cache="$TMPDIR/last-valid-source.json"
filtered="$TMPDIR/filtered-xray.json"
clean="$TMPDIR/clean.json"
empty_name_map="$TMPDIR/empty-name-map.json"
printf '{}\n' > "$empty_name_map"
[ -f "$name_map_path" ] || name_map_path="$empty_name_map"

source_is_valid() {
    jq -e '
      def configs: if type == "array" then . else [.] end;
      configs | any(.outbounds | type == "array")
    ' "$1" >/dev/null 2>&1
}

if curl -sS -L --connect-timeout 15 --max-time 120 -A "$user_agent" "$source_url" -o "$downloaded" && source_is_valid "$downloaded"; then
    cp "$downloaded" "$source_cache"
    cp "$downloaded" "$src"
elif [ -f "$source_cache" ] && source_is_valid "$source_cache"; then
    log "download did not contain a valid source; using cached source"
    cp "$source_cache" "$src"
else
    log "source is not expected Xray/sing-box JSON with outbounds; keeping previous output"
    printf 'last_update=invalid_json\nupdated_at=%s\n' "$(date)" > "$status_path"
    exit 1
fi

if ! jq --slurpfile name_map "$name_map_path" '
  def configs: if type == "array" then . else [.] end;
  def protocol:
    ((.protocol // .type // "") | ascii_downcase);
  def transport:
    ((.streamSettings.network // .transport.type // .network // "tcp") | ascii_downcase);
  def security:
    ((.streamSettings.security // .security // "none") | ascii_downcase);
  def port:
    (.settings.vnext[0].port // .settings.servers[0].port // .server_port // .port // "0");
  def server:
    (.settings.vnext[0].address // .settings.servers[0].address // .settings.servers[0].server // .server // .address // "");
  def node_name:
    (.tag // .ps // .name // .remarks // "proxy");
  def mapped_name:
    ($name_map[0][(server + ":" + (port | tostring))] // empty);
  def clean_display_name($name):
    ($name | split(" #") | join(" ") | split("#") | join(""));
  def mapped_display_name:
    (mapped_name | clean_display_name(.));
  def country_from_server:
    (server | tostring | ascii_downcase) as $s
    | if ($s | startswith("ca")) then "🇨🇦 Canada"
      elif ($s | startswith("de")) then "🇩🇪 Germany"
      elif ($s | startswith("ee")) then "🇪🇪 Estonia"
      elif ($s | startswith("fi")) then "🇫🇮 Finland"
      elif ($s | startswith("kz") or $s == "213.155.29.145") then "🇰🇿 Kazakhstan"
      elif ($s | startswith("pl")) then "🇵🇱 Poland"
      elif ($s | startswith("se")) then "🇸🇪 Sweden"
      elif ($s | startswith("sw") or ($s | startswith("mysw"))) then "🇨🇭 Switzerland"
      elif ($s | startswith("ne")) then "🇳🇱 Netherlands"
      elif ($s | startswith("usa") or ($s | startswith("us"))) then "🇺🇸 USA"
      else empty end;
  def protocol_suffix:
    (protocol) as $p | (transport) as $t | (security) as $s
    | if $p == "trojan" then " [Trojan]"
      elif $p == "shadowsocks" then " [SS]"
      elif $t == "grpc" and $s == "reality" then " [gRPC-R]"
      elif $t == "grpc" then " [gRPC]"
      elif $p == "vless" and $s == "tls" then " [VLESS-TLS]"
      elif $p == "vless" then " [VLESS]"
      else "" end;
  def auto_display_name:
    ((country_from_server // empty) + protocol_suffix);
  def fallback_display_name:
    (protocol + "-" + transport + "-" + security + "-" + (port | tostring));
  def display_name:
    (mapped_display_name // auto_display_name // fallback_display_name);
  def is_bad_name:
    (node_name | tostring | ascii_downcase) as $name
    | ($name | contains("app not supported") or contains("excash.org") or contains("0.0.0.0"));
  def is_double_route:
    ((mapped_display_name // node_name) | tostring | contains("/"));
  def is_supported:
    (protocol) as $protocol
    | (transport) as $transport
    | (($protocol | IN("vless", "trojan", "shadowsocks"))
       and ($transport | IN("xhttp", "splithttp") | not)
       and (is_bad_name | not)
       and (is_double_route | not));
  def readable_tag($index):
    (display_name + " #" + (($index + 1) | tostring));
  {
    outbounds: [configs[] | (.outbounds // [])[] | select(is_supported)]
      | to_entries
      | map(.key as $index | .value as $outbound | $outbound + {tag: ($outbound | readable_tag($index))})
  }
' "$src" > "$filtered"; then
    log "filter failed; keeping previous output"
    printf 'last_update=filter_failed\nupdated_at=%s\n' "$(date)" > "$status_path"
    exit 1
fi

NETSHIFT_LIB="/usr/lib/netshift"
. /lib/functions.sh
. /lib/config/uci.sh
. /lib/functions/network.sh
. "$NETSHIFT_LIB/constants.sh"
. "$NETSHIFT_LIB/nft.sh"
. "$NETSHIFT_LIB/helpers.sh"
. "$NETSHIFT_LIB/sing_box_config_manager.sh"
. "$NETSHIFT_LIB/sing_box_config_facade.sh"
. "$NETSHIFT_LIB/logging.sh"

if ! normalize_subscription_to_singbox "$filtered" "$clean" "$SECTION"; then
    log "normalize failed; keeping previous output"
    printf 'last_update=normalize_failed\nupdated_at=%s\n' "$(date)" > "$status_path"
    exit 1
fi

renamed="$TMPDIR/renamed.json"
if ! jq --slurpfile filtered "$filtered" '
  .outbounds |= (
    to_entries
    | map(.value + {tag: ($filtered[0].outbounds[.key].tag // .value.tag)})
  )
' "$clean" > "$renamed"; then
    log "rename failed; keeping previous output"
    printf 'last_update=rename_failed\nupdated_at=%s\n' "$(date)" > "$status_path"
    exit 1
fi
mv "$renamed" "$clean"

source_nodes="$(jq -r 'def configs: if type == "array" then . else [.] end; [configs[] | (.outbounds // [])[]] | length' "$src" 2>/dev/null)"
kept_nodes="$(jq -r '.outbounds | length' "$clean" 2>/dev/null)"
case "$source_nodes" in ''|*[!0-9]*) source_nodes=0 ;; esac
case "$kept_nodes" in ''|*[!0-9]*) kept_nodes=0 ;; esac
dropped_nodes=$((source_nodes - kept_nodes))
xhttp_nodes="$(jq -r 'def configs: if type == "array" then . else [.] end; [configs[] | (.outbounds // [])[] | select(((.streamSettings.network // .transport.type // .network // "") | ascii_downcase) | IN("xhttp", "splithttp"))] | length' "$src" 2>/dev/null)"
case "$xhttp_nodes" in ''|*[!0-9]*) xhttp_nodes=0 ;; esac
double_route_nodes="$(jq -r --slurpfile name_map "$name_map_path" 'def configs: if type == "array" then . else [.] end; def port: (.settings.vnext[0].port // .settings.servers[0].port // .server_port // .port // "0"); def server: (.settings.vnext[0].address // .settings.servers[0].address // .settings.servers[0].server // .server // .address // ""); def node_name: (.tag // .ps // .name // .remarks // "proxy"); def mapped_name: ($name_map[0][(server + ":" + (port | tostring))] // empty); [configs[] | (.outbounds // [])[] | select(((mapped_name // node_name) | tostring | contains("/")))] | length' "$src" 2>/dev/null)"
case "$double_route_nodes" in ''|*[!0-9]*) double_route_nodes=0 ;; esac

if [ "$kept_nodes" -lt "$min_nodes" ]; then
    log "only $kept_nodes node(s) left, below min_nodes=$min_nodes; keeping previous output"
    printf 'last_update=too_few_nodes\nsource_nodes=%s\nkept_nodes=%s\nupdated_at=%s\n' "$source_nodes" "$kept_nodes" "$(date)" > "$status_path"
    exit 1
fi

tmp_output="$output_path.tmp.$$"
cp "$clean" "$tmp_output" && mv "$tmp_output" "$output_path" || exit 1
chmod 0644 "$output_path"

{
    printf 'last_update=ok\n'
    printf 'source_nodes=%s\n' "$source_nodes"
    printf 'kept_nodes=%s\n' "$kept_nodes"
    printf 'dropped_nodes=%s\n' "$dropped_nodes"
    printf 'dropped_xhttp=%s\n' "$xhttp_nodes"
    printf 'dropped_double_route=%s\n' "$double_route_nodes"
    printf 'output_path=%s\n' "$output_path"
    printf 'updated_at=%s\n' "$(date)"
} > "$status_path"

log "updated clean subscription: source=$source_nodes kept=$kept_nodes dropped=$dropped_nodes xhttp=$xhttp_nodes double_route=$double_route_nodes"
