#!/bin/sh

umask 077

CONFIG="netshift_happ_adapter"
SECTION="main"
CONFIG_PATH="/etc/config/netshift_happ_adapter"
RUNTIME_DIR="/tmp/run/netshift-happ-adapter"
FEED_DIR="/tmp/run/netshift-happ-feed"
STATE_DIR="/etc/netshift-happ-adapter"
STATUS_PATH="$RUNTIME_DIR/status"
OUTPUT_PATH="$FEED_DIR/main-clean.json"
PERSISTENT_OUTPUT="$STATE_DIR/main-clean.json"
SOURCE_URL_PATH="$STATE_DIR/source.url"
SETTINGS_PATH="$RUNTIME_DIR/settings.json"
PENDING_SETTINGS_PATH="$STATE_DIR/settings.json.pending"
NAME_MAP_PATH="/etc/netshift-happ-name-map.json"
LOCK_PATH="$RUNTIME_DIR/update.lock"
PROVIDER_LOG="$RUNTIME_DIR/provider.log"
NETSHIFT_LOG="$RUNTIME_DIR/netshift.log"
ADAPTER_CRON="7 * * * * /usr/lib/netshift-happ-adapter.sh refresh >/dev/null 2>&1"
FEED_URL="http://127.0.0.1:9080/main-clean.json"
LEGACY_FEED_URL="http://127.0.0.1/netshift-happ/main-clean.json"
LEGACY_OUTPUT="/www/netshift-happ/main-clean.json"
NETSHIFT_URL_MIGRATED=0
RUN_DIR=""
ACTION="${1:-refresh}"

log() {
    logger -t netshift-happ-adapter "$*"
}

get_opt() {
    uci -q get "$CONFIG.$SECTION.$1"
}

ensure_private_dir() {
    directory="$1"
    [ ! -L "$directory" ] || return 1
    mkdir -p "$directory" || return 1
    chown 0:0 "$directory" || return 1
    chmod 0700 "$directory"
}

atomic_copy() {
    source_file="$1"
    destination="$2"
    file_mode="${3:-0600}"
    destination_dir="${destination%/*}"

    temp_file="$(mktemp "$destination_dir/.netshift-happ.XXXXXX")" || return 1
    if cp "$source_file" "$temp_file" &&
       chmod "$file_mode" "$temp_file" &&
       mv -f "$temp_file" "$destination"; then
        return 0
    fi

    rm -f "$temp_file"
    return 1
}

publish_if_changed() {
    source_file="$1"
    destination="$2"
    file_mode="${3:-0600}"

    if [ -f "$destination" ] && [ ! -L "$destination" ] && cmp -s "$source_file" "$destination"; then
        chown 0:0 "$destination" && chmod "$file_mode" "$destination"
        return $?
    fi

    atomic_copy "$source_file" "$destination" "$file_mode"
}

write_status() {
    update_result="$1"
    shift
    status_temp="$(mktemp "$RUNTIME_DIR/.status.XXXXXX")" || return 1

    {
        printf 'last_update=%s\n' "$update_result"
        for status_line in "$@"; do
            printf '%s\n' "$status_line"
        done
        printf 'updated_at=%s\n' "$(date)"
    } > "$status_temp" || {
        rm -f "$status_temp"
        return 1
    }

    chmod 0600 "$status_temp" && mv -f "$status_temp" "$STATUS_PATH"
}

status() {
    if [ -d "$RUNTIME_DIR" ] && [ ! -L "$RUNTIME_DIR" ] &&
       [ -f "$STATUS_PATH" ] && [ ! -L "$STATUS_PATH" ]; then
        chown 0:0 "$RUNTIME_DIR" "$STATUS_PATH" 2>/dev/null || true
        chmod 0700 "$RUNTIME_DIR" 2>/dev/null || true
        chmod 0600 "$STATUS_PATH" 2>/dev/null || true
        cat "$STATUS_PATH"
    else
        printf 'last_update=never\n'
    fi
}

valid_source_url() {
    candidate_url="$1"
    [ "${#candidate_url}" -le 4096 ] || return 1
    case "$candidate_url" in
        https://?*) ;;
        *) return 1 ;;
    esac
    case "$candidate_url" in
        *[[:space:]]*) return 1 ;;
    esac
    case "$candidate_url" in
        *\"*|*\\*) return 1 ;;
    esac
}

remove_legacy_options() {
    legacy_options_removed=0
    for legacy_option in source_url output_path status_path name_map_path; do
        if uci -q get "$CONFIG.$SECTION.$legacy_option" >/dev/null 2>&1; then
            uci -q delete "$CONFIG.$SECTION.$legacy_option" || return 1
            legacy_options_removed=1
        fi
    done
}

store_source_url() {
    candidate_url="$1"
    valid_source_url "$candidate_url" || return 1

    source_temp="$(mktemp "$STATE_DIR/.source.XXXXXX")" || return 1
    if ! printf '%s\n' "$candidate_url" > "$source_temp" ||
       ! chmod 0600 "$source_temp" ||
       ! mv -f "$source_temp" "$SOURCE_URL_PATH"; then
        rm -f "$source_temp"
        return 1
    fi

    return 0
}

load_source_url() {
    source_url=""
    if [ -f "$SOURCE_URL_PATH" ] && [ ! -L "$SOURCE_URL_PATH" ]; then
        chown 0:0 "$SOURCE_URL_PATH" && chmod 0600 "$SOURCE_URL_PATH" || return 1
        IFS= read -r source_url < "$SOURCE_URL_PATH"
        remove_legacy_options || return 1
        [ "$legacy_options_removed" = "0" ] || uci -q commit "$CONFIG" || return 1
    else
        legacy_source_url="$(get_opt source_url)"
        [ -n "$legacy_source_url" ] || return 1
        store_source_url "$legacy_source_url" || return 1
        remove_legacy_options || return 1
        uci -q commit "$CONFIG" || return 1
        source_url="$legacy_source_url"
    fi

    valid_source_url "$source_url"
}

normalize_settings() {
    enabled="$(get_opt enabled)"
    provider_mode="$(get_opt provider_mode)"
    user_agent="$(get_opt user_agent)"
    min_nodes="$(get_opt min_nodes)"
    gemini_only="$(get_opt gemini_only)"
    dino_youtube_no_ads_only="$(get_opt dino_youtube_no_ads_only)"

    [ "$enabled" = "0" ] || enabled="1"
    case "$provider_mode" in
        dino|phantomflow) ;;
        *) provider_mode="excash" ;;
    esac
    [ -n "$user_agent" ] || user_agent="Happ/1.0"
    case "$min_nodes" in ''|*[!0-9]*) min_nodes=1 ;; esac
    [ "$min_nodes" -ge 1 ] 2>/dev/null || min_nodes=1
    [ "$min_nodes" -le 10000 ] 2>/dev/null || min_nodes=10000
    [ "$gemini_only" = "1" ] || gemini_only="0"
    [ "$dino_youtube_no_ads_only" = "1" ] || dino_youtube_no_ads_only="0"
}

write_settings_snapshot() {
    normalize_settings
    source_configured="0"
    if [ -f "$SOURCE_URL_PATH" ] && [ ! -L "$SOURCE_URL_PATH" ]; then
        source_configured="1"
    elif [ -n "$(get_opt source_url)" ]; then
        source_configured="1"
    fi

    settings_temp="$(mktemp "$RUNTIME_DIR/.settings.XXXXXX")" || return 1
    if jq -n \
        --arg enabled "$enabled" \
        --arg provider_mode "$provider_mode" \
        --arg user_agent "$user_agent" \
        --arg min_nodes "$min_nodes" \
        --arg gemini_only "$gemini_only" \
        --arg dino_youtube_no_ads_only "$dino_youtube_no_ads_only" \
        --arg source_configured "$source_configured" \
        '{settings: {enabled: $enabled, provider_mode: $provider_mode, user_agent: $user_agent, min_nodes: $min_nodes, gemini_only: $gemini_only, dino_youtube_no_ads_only: $dino_youtube_no_ads_only, source_configured: $source_configured}}' \
        > "$settings_temp" &&
       chmod 0600 "$settings_temp" &&
       mv -f "$settings_temp" "$SETTINGS_PATH"; then
        return 0
    fi

    rm -f "$settings_temp"
    return 1
}

save_settings() {
    [ ! -L "$CONFIG_PATH" ] || return 1
    [ -f "$PENDING_SETTINGS_PATH" ] && [ ! -L "$PENDING_SETTINGS_PATH" ] || return 1
    chown 0:0 "$PENDING_SETTINGS_PATH" && chmod 0600 "$PENDING_SETTINGS_PATH" || return 1

    pending_work="$(mktemp "$STATE_DIR/.settings-pending.XXXXXX")" || return 1
    if ! cp "$PENDING_SETTINGS_PATH" "$pending_work" ||
       ! chmod 0600 "$pending_work"; then
        rm -f "$pending_work"
        return 1
    fi
    rm -f "$PENDING_SETTINGS_PATH"

    if ! jq -e '
        type == "object" and
        (.enabled | type == "string") and
        (.provider_mode | type == "string") and
        (.user_agent | type == "string") and
        (.min_nodes | type == "string") and
        (.gemini_only | type == "string") and
        (.dino_youtube_no_ads_only | type == "string") and
        ((has("source_url") | not) or (.source_url | type == "string"))
    ' "$pending_work" >/dev/null 2>&1; then
        rm -f "$pending_work"
        return 1
    fi

    pending_enabled="$(jq -r '.enabled' "$pending_work")" || { rm -f "$pending_work"; return 1; }
    pending_provider_mode="$(jq -r '.provider_mode' "$pending_work")" || { rm -f "$pending_work"; return 1; }
    pending_user_agent="$(jq -r '.user_agent' "$pending_work")" || { rm -f "$pending_work"; return 1; }
    pending_min_nodes="$(jq -r '.min_nodes' "$pending_work")" || { rm -f "$pending_work"; return 1; }
    pending_gemini_only="$(jq -r '.gemini_only' "$pending_work")" || { rm -f "$pending_work"; return 1; }
    pending_dino_youtube_no_ads_only="$(jq -r '.dino_youtube_no_ads_only' "$pending_work")" || { rm -f "$pending_work"; return 1; }
    pending_source_url="$(jq -r 'if has("source_url") then .source_url else "" end' "$pending_work")" || { rm -f "$pending_work"; return 1; }
    rm -f "$pending_work"

    case "$pending_enabled" in 0|1) ;; *) return 1 ;; esac
    case "$pending_provider_mode" in excash|phantomflow|dino) ;; *) return 1 ;; esac
    case "$pending_gemini_only" in 0|1) ;; *) return 1 ;; esac
    case "$pending_dino_youtube_no_ads_only" in 0|1) ;; *) return 1 ;; esac
    case "$pending_min_nodes" in ''|*[!0-9]*) return 1 ;; esac
    [ "$pending_min_nodes" -ge 1 ] && [ "$pending_min_nodes" -le 10000 ] || return 1
    [ -n "$pending_user_agent" ] && [ "${#pending_user_agent}" -le 128 ] || return 1
    case "$pending_user_agent" in *[!A-Za-z0-9._/\ \(\)\;:+-]*) return 1 ;; esac
    [ -z "$pending_source_url" ] || valid_source_url "$pending_source_url" || return 1

    config_backup="$(mktemp "$STATE_DIR/.config-backup.XXXXXX")" || return 1
    source_backup="$(mktemp "$STATE_DIR/.source-backup.XXXXXX")" || {
        rm -f "$config_backup"
        return 1
    }
    settings_backup="$(mktemp "$RUNTIME_DIR/.settings-backup.XXXXXX")" || {
        rm -f "$config_backup" "$source_backup"
        return 1
    }
    config_existed=0
    source_existed=0
    settings_existed=0
    if [ -f "$CONFIG_PATH" ] && [ ! -L "$CONFIG_PATH" ]; then
        cp "$CONFIG_PATH" "$config_backup" || {
            rm -f "$config_backup" "$source_backup" "$settings_backup"
            return 1
        }
        config_existed=1
    fi
    if [ -f "$SOURCE_URL_PATH" ] && [ ! -L "$SOURCE_URL_PATH" ]; then
        cp "$SOURCE_URL_PATH" "$source_backup" || {
            rm -f "$config_backup" "$source_backup" "$settings_backup"
            return 1
        }
        source_existed=1
    fi
    if [ -f "$SETTINGS_PATH" ] && [ ! -L "$SETTINGS_PATH" ]; then
        cp "$SETTINGS_PATH" "$settings_backup" || {
            rm -f "$config_backup" "$source_backup" "$settings_backup"
            return 1
        }
        settings_existed=1
    fi

    settings_applied=0
    if uci -q set "$CONFIG.$SECTION.enabled=$pending_enabled" &&
       uci -q set "$CONFIG.$SECTION.provider_mode=$pending_provider_mode" &&
       uci -q set "$CONFIG.$SECTION.user_agent=$pending_user_agent" &&
       uci -q set "$CONFIG.$SECTION.min_nodes=$pending_min_nodes" &&
       uci -q set "$CONFIG.$SECTION.gemini_only=$pending_gemini_only" &&
       uci -q set "$CONFIG.$SECTION.dino_youtube_no_ads_only=$pending_dino_youtube_no_ads_only" &&
       remove_legacy_options &&
       uci -q commit "$CONFIG" &&
       { [ -z "$pending_source_url" ] || store_source_url "$pending_source_url"; } &&
       write_settings_snapshot; then
        settings_applied=1
    fi

    if [ "$settings_applied" = "0" ]; then
        uci -q revert "$CONFIG" || true
        if [ "$config_existed" = "1" ]; then
            atomic_copy "$config_backup" "$CONFIG_PATH" 0600 || log "failed to restore adapter UCI config after settings error"
        else
            rm -f "$CONFIG_PATH"
        fi
        uci -q revert "$CONFIG" || true
        if [ "$source_existed" = "1" ]; then
            atomic_copy "$source_backup" "$SOURCE_URL_PATH" 0600 || log "failed to restore source URL after settings error"
        else
            rm -f "$SOURCE_URL_PATH"
        fi
        if [ "$settings_existed" = "1" ]; then
            atomic_copy "$settings_backup" "$SETTINGS_PATH" 0600 || log "failed to restore settings snapshot after settings error"
        else
            rm -f "$SETTINGS_PATH"
        fi
        rm -f "$config_backup" "$source_backup" "$settings_backup"
        return 1
    fi

    rm -f "$config_backup" "$source_backup" "$settings_backup"
    return 0
}

ensure_adapter_schedule() {
    schedule="$(uci -q get netshift.main.subscription_update_interval)"
    cron_previous="$(mktemp "$RUNTIME_DIR/.crontab-previous.XXXXXX")" || return 1
    cron_temp="$(mktemp "$RUNTIME_DIR/.crontab.XXXXXX")" || {
        rm -f "$cron_previous"
        return 1
    }
    crontab -l > "$cron_previous" 2>/dev/null || : > "$cron_previous"
    chmod 0600 "$cron_previous"
    cat "$cron_previous" |
        grep -Fv '/usr/bin/netshift subscription_update' |
        grep -Fv '/usr/lib/netshift-happ-adapter.sh' > "$cron_temp" || true
    printf '%s\n' "$ADAPTER_CRON" >> "$cron_temp" || {
        rm -f "$cron_previous" "$cron_temp"
        return 1
    }

    chmod 0600 "$cron_temp"
    if ! crontab "$cron_temp"; then
        if [ "$schedule" = "adapter" ]; then
            if ! uci -q set netshift.main.subscription_update_interval=1h ||
               ! uci -q commit netshift; then
                uci -q revert netshift
            fi
        fi
        rm -f "$cron_previous" "$cron_temp"
        return 1
    fi

    if [ "$schedule" != "adapter" ] &&
       { ! uci -q set netshift.main.subscription_update_interval=adapter ||
         ! uci -q commit netshift; }; then
        uci -q revert netshift
        crontab "$cron_previous" || true
        rm -f "$cron_previous" "$cron_temp"
        return 1
    fi

    rm -f "$cron_previous" "$cron_temp"
    return 0
}

initialize_private_state() {
    if [ -f "$SOURCE_URL_PATH" ] && [ ! -L "$SOURCE_URL_PATH" ]; then
        chown 0:0 "$SOURCE_URL_PATH" && chmod 0600 "$SOURCE_URL_PATH" || return 1
        remove_legacy_options || return 1
        [ "$legacy_options_removed" = "0" ] || uci -q commit "$CONFIG" || return 1
    else
        legacy_source_url="$(get_opt source_url)"
        if [ -n "$legacy_source_url" ]; then
            store_source_url "$legacy_source_url" || return 1
            remove_legacy_options || return 1
            uci -q commit "$CONFIG" || return 1
        fi
    fi

    ensure_adapter_schedule || return 1
    write_settings_snapshot
}

cleanup() {
    [ -n "$RUN_DIR" ] && rm -rf "$RUN_DIR"
}

prepare_run_dir() {
    RUN_DIR="$(mktemp -d "$RUNTIME_DIR/run.XXXXXX")" || return 1
    chmod 0700 "$RUN_DIR" || return 1
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM
}

feed_is_valid() {
    [ -f "$1" ] && [ ! -L "$1" ] &&
        jq -e '.outbounds and (.outbounds | type == "array") and ((.outbounds | length) > 0)' "$1" >/dev/null 2>&1
}

restore_runtime_feed() {
    previous_feed="$1"

    if [ -n "$previous_feed" ] && [ -f "$previous_feed" ]; then
        atomic_copy "$previous_feed" "$OUTPUT_PATH" 0644
    else
        rm -f "$OUTPUT_PATH"
    fi
}

ensure_netshift_feed_url() {
    current_feed_url="$(uci -q get netshift.main.subscription_url)"
    case "$current_feed_url" in
        "$FEED_URL") return 0 ;;
        "$LEGACY_FEED_URL")
            if uci -q set "netshift.main.subscription_url=$FEED_URL" && uci -q commit netshift; then
                NETSHIFT_URL_MIGRATED=1
                return 0
            fi
            uci -q revert netshift
            return 1
            ;;
        *) return 1 ;;
    esac
}

restore_netshift_feed_url() {
    [ "$NETSHIFT_URL_MIGRATED" = "1" ] || return 0
    uci -q set "netshift.main.subscription_url=$LEGACY_FEED_URL" && uci -q commit netshift
}

run_netshift_subscription_update() {
    (exec 9>&-; /usr/bin/netshift subscription_update)
}

cleanup_legacy_artifacts() {
    rm -f "$LEGACY_OUTPUT" || return 1
    rmdir /www/netshift-happ 2>/dev/null || true

    if [ -d /tmp/netshift-happ-adapter ] && [ ! -L /tmp/netshift-happ-adapter ]; then
        rm -rf /tmp/netshift-happ-adapter || return 1
    fi

    rm -f /tmp/netshift-happ-adapter.status /tmp/netshift-happ-adapter.cron.log
}

migrate_private_feed() {
    prepare_run_dir || return 1

    current_feed_url="$(uci -q get netshift.main.subscription_url)"
    case "$current_feed_url" in
        "$LEGACY_FEED_URL"|"$FEED_URL") ;;
        *)
            log "NetShift subscription URL is neither the private feed nor the known legacy URL"
            write_status migration_url_mismatch
            return 1
            ;;
    esac

    migration_feed="$RUN_DIR/migration-feed.json"
    if feed_is_valid "$LEGACY_OUTPUT"; then
        cp "$LEGACY_OUTPUT" "$migration_feed" || return 1
    elif feed_is_valid "$PERSISTENT_OUTPUT"; then
        cp "$PERSISTENT_OUTPUT" "$migration_feed" || return 1
    elif feed_is_valid "$OUTPUT_PATH"; then
        cp "$OUTPUT_PATH" "$migration_feed" || return 1
    else
        log "no valid existing feed is available for private migration"
        write_status migration_feed_missing
        return 1
    fi

    previous_feed=""
    if feed_is_valid "$OUTPUT_PATH"; then
        previous_feed="$RUN_DIR/previous-feed.json"
        cp "$OUTPUT_PATH" "$previous_feed" || return 1
    fi

    if ! publish_if_changed "$migration_feed" "$OUTPUT_PATH" 0644; then
        log "failed to publish the feed selected for private migration"
        write_status migration_publish_failed
        return 1
    fi

    served_feed="$RUN_DIR/served-feed.json"
    if ! curl -fsS --noproxy '*' --connect-timeout 2 --max-time 5 "$FEED_URL" -o "$served_feed" 2> "$PROVIDER_LOG" ||
       ! cmp -s "$migration_feed" "$served_feed"; then
        restore_runtime_feed "$previous_feed" || true
        log "private feed listener did not serve the migration feed"
        write_status migration_listener_failed "runtime_restored=yes"
        return 1
    fi

    if ! ensure_netshift_feed_url; then
        restore_runtime_feed "$previous_feed" || true
        log "failed to switch NetShift to the private feed"
        write_status migration_url_failed "runtime_restored=yes"
        return 1
    fi

    : > "$NETSHIFT_LOG"
    chmod 0600 "$NETSHIFT_LOG"
    if ! run_netshift_subscription_update > "$NETSHIFT_LOG" 2>&1; then
        restore_runtime_feed "$previous_feed" || true
        restore_netshift_feed_url || true
        run_netshift_subscription_update >> "$NETSHIFT_LOG" 2>&1 || true
        log "NetShift rejected the private migration feed; restored the previous feed URL"
        write_status migration_netshift_failed "runtime_restored=yes" "netshift_update=failed"
        return 1
    fi

    if ! publish_if_changed "$migration_feed" "$PERSISTENT_OUTPUT"; then
        log "NetShift accepted the migration feed, but it could not be persisted"
        write_status migration_persist_failed "feed_url=$FEED_URL" "netshift_update=ok"
        return 1
    fi

    if ! ensure_adapter_schedule; then
        log "private migration succeeded, but the adapter schedule could not be enforced"
        write_status migration_schedule_failed "feed_url=$FEED_URL" "netshift_update=ok"
        return 1
    fi

    if ! cleanup_legacy_artifacts; then
        log "private migration succeeded, but the legacy public feed could not be removed"
        write_status migration_cleanup_failed "feed_url=$FEED_URL" "netshift_update=ok"
        return 1
    fi

    write_status migrated \
        "output_path=$OUTPUT_PATH" \
        "persistent_output=$PERSISTENT_OUTPUT" \
        "feed_url=$FEED_URL" \
        "netshift_update=ok"
}

case "$ACTION" in
    status)
        [ "$#" -eq 1 ] || { printf 'usage: %s status\n' "$0" >&2; exit 2; }
        status
        exit 0
        ;;
    init|migrate|refresh|save-settings)
        [ "$#" -le 1 ] || { printf 'usage: %s [status|init|migrate|refresh|save-settings]\n' "$0" >&2; exit 2; }
        ;;
    *)
        printf 'usage: %s [status|init|migrate|refresh|save-settings]\n' "$0" >&2
        exit 2
        ;;
esac

for private_dir in "$RUNTIME_DIR" "$FEED_DIR" "$STATE_DIR"; do
    ensure_private_dir "$private_dir" || {
        log "refusing unsafe private directory: $private_dir"
        exit 1
    }
done
[ ! -L "$CONFIG_PATH" ] && chmod 0600 "$CONFIG_PATH" 2>/dev/null || true

[ ! -L "$LOCK_PATH" ] || rm -f "$LOCK_PATH"
exec 9> "$LOCK_PATH" || exit 1
chmod 0600 "$LOCK_PATH"
if ! flock -n 9; then
    log "another adapter update is already running"
    exit 75
fi

case "$ACTION" in
    init)
        initialize_private_state
        exit $?
        ;;
    migrate)
        migrate_private_feed
        exit $?
        ;;
    save-settings)
        save_settings
        exit $?
        ;;
esac

normalize_settings
[ "$enabled" = "0" ] && { write_status disabled || true; log "disabled"; exit 0; }

if ! load_source_url; then
    log "source URL is missing or invalid; HTTPS is required"
    write_status invalid_source_url || true
    exit 1
fi

write_settings_snapshot || true
required_min_nodes="$min_nodes"
[ "$gemini_only" = "1" ] && [ "$provider_mode" != "dino" ] && required_min_nodes=1
[ "$provider_mode" = "dino" ] && [ "$dino_youtube_no_ads_only" = "1" ] && required_min_nodes=1

rm -f "$RUNTIME_DIR/source.json" "$RUNTIME_DIR/downloaded.source" \
    "$RUNTIME_DIR/decoded.source" "$RUNTIME_DIR/filtered-xray.json" \
    "$RUNTIME_DIR/clean.json" "$RUNTIME_DIR/renamed.json" \
    /tmp/netshift-happ-adapter.status

prepare_run_dir || exit 1

src="$RUN_DIR/source.json"
downloaded="$RUN_DIR/downloaded.source"
decoded="$RUN_DIR/decoded.source"
source_cache="$STATE_DIR/last-valid-source.$provider_mode"
candidate_cache="$RUN_DIR/last-valid-source.$provider_mode"
filtered="$RUN_DIR/filtered-xray.json"
clean="$RUN_DIR/clean.json"
curl_config="$RUN_DIR/curl.conf"
empty_name_map="$RUN_DIR/empty-name-map.json"
name_map_path="$NAME_MAP_PATH"
output_path="$OUTPUT_PATH"
raw_source_nodes=0
dropped_uri_xhttp=0
dropped_uri_hysteria2=0
dropped_uri_shadowsocks=0
printf '{}\n' > "$empty_name_map"
[ -f "$name_map_path" ] && [ ! -L "$name_map_path" ] || name_map_path="$empty_name_map"
[ ! -L "$source_cache" ] || rm -f "$source_cache"
[ ! -f "$source_cache" ] || chmod 0600 "$source_cache"
chmod 0600 "$STATE_DIR"/last-valid-source.* 2>/dev/null || true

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

source_is_valid() {
    jq -e '
      def configs: if type == "array" then . else [.] end;
      configs | any((.outbounds | type == "array") and ((.outbounds | length) > 0))
    ' "$1" >/dev/null 2>&1
}

source_has_uri_nodes() {
    grep -Eq '^(vless|vmess|trojan|ss|ssr|hy2|hysteria2)://' "$1"
}

filter_uri_source() {
    grep -Eiv '^vless://.*[?&]type=(xhttp|splithttp)(&|#|$)' "$decoded" > "$decoded.filtered" || true
    mv "$decoded.filtered" "$decoded"
    source_has_uri_nodes "$decoded"
}

download_source() {
    printf 'url = "%s"\n' "$source_url" > "$curl_config" || return 1
    if [ "$provider_mode" = "dino" ]; then
        type generate_hwid >/dev/null 2>&1 || return 1
        dino_hwid="$(generate_hwid 2>/dev/null)" || return 1
        [ "${#dino_hwid}" -ge 10 ] && [ "${#dino_hwid}" -le 64 ] || return 1
        case "$dino_hwid" in *[!A-Za-z0-9=-]*) return 1 ;; esac
        printf 'header = "X-HWID: %s"\n' "$dino_hwid" >> "$curl_config" || return 1
    fi
    chmod 0600 "$curl_config"
    : > "$PROVIDER_LOG"
    chmod 0600 "$PROVIDER_LOG"
    curl -sS -L --connect-timeout 15 --max-time 120 -A "$user_agent" \
        --proto '=https' --proto-redir '=https' \
        --config "$curl_config" -o "$downloaded" 2> "$PROVIDER_LOG"
}

prepare_excash_source() {
    if source_is_valid "$downloaded"; then
        cp "$downloaded" "$candidate_cache" || return 1
        cp "$downloaded" "$src"
        return 0
    fi

    if [ -f "$source_cache" ] && source_is_valid "$source_cache"; then
        log "download did not contain a valid exCash source; using cached source"
        cp "$source_cache" "$src"
        return 0
    fi

    log "source is not expected Xray/sing-box JSON with outbounds; keeping previous output"
    write_status invalid_json "provider_mode=$provider_mode"
    return 1
}

prepare_phantomflow_source() {
    if source_has_uri_nodes "$downloaded"; then
        cp "$downloaded" "$decoded"
    elif command -v base64 >/dev/null 2>&1 &&
         base64 -d "$downloaded" > "$decoded" 2>/dev/null && source_has_uri_nodes "$decoded"; then
        :
    else
        if [ -f "$source_cache" ] && source_is_valid "$source_cache"; then
            log "download did not contain a valid PhantomFlow source; using cached source"
            cp "$source_cache" "$src"
            return 0
        fi
        log "source is not expected URI-list subscription; keeping previous output"
        write_status invalid_subscription "provider_mode=$provider_mode"
        return 1
    fi

    raw_source_nodes="$(grep -Eic '^(vless|vmess|trojan|ss|ssr|hy2|hysteria2)://' "$decoded" 2>/dev/null)"
    dropped_uri_xhttp="$(grep -Eic '^vless://.*[?&]type=(xhttp|splithttp)(&|#|$)' "$decoded" 2>/dev/null)"
    dropped_uri_hysteria2="$(grep -Eic '^(hy2|hysteria2)://' "$decoded" 2>/dev/null)"
    dropped_uri_shadowsocks="$(grep -Eic '^ss://' "$decoded" 2>/dev/null)"

    if filter_uri_source && normalize_subscription_to_singbox "$decoded" "$src" "$SECTION" && source_is_valid "$src"; then
        cp "$src" "$candidate_cache" || return 1
        return 0
    fi

    if [ -f "$source_cache" ] && source_is_valid "$source_cache"; then
        log "PhantomFlow normalize failed; using cached source"
        cp "$source_cache" "$src"
        return 0
    fi

    log "PhantomFlow normalize failed; keeping previous output"
    write_status normalize_source_failed "provider_mode=$provider_mode"
    return 1
}

if download_source; then
    case "$provider_mode" in
        phantomflow) prepare_phantomflow_source || exit 1 ;;
        dino|excash) prepare_excash_source || exit 1 ;;
        *) prepare_excash_source || exit 1 ;;
    esac
elif [ -f "$source_cache" ] && source_is_valid "$source_cache"; then
    log "download failed; using cached source"
    cp "$source_cache" "$src"
else
    log "download failed and no valid cached source is available; keeping previous output"
    write_status download_failed "provider_mode=$provider_mode"
    exit 1
fi

if ! jq --slurpfile name_map "$name_map_path" --arg provider_mode "$provider_mode" --arg gemini_only "$gemini_only" --arg dino_youtube_no_ads_only "$dino_youtube_no_ads_only" '
# ADAPTER_FILTER_PROGRAM_BEGIN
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
  def provider_label:
    ([.__provider_remarks?, .tag?, .name?, .remarks?, .ps?] | map(select(type == "string")) | join(" ") | ascii_downcase);
  def provider_remarks:
    ((.__provider_remarks // "") | tostring | ascii_downcase);
  def mapped_name:
    (if ($provider_mode == "phantomflow" or $provider_mode == "dino") then empty else ($name_map[0][(server + ":" + (port | tostring))] // empty) end);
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
    (if $provider_mode == "dino" then
       ((.__provider_remarks // "") as $remarks
        | if ($remarks | type == "string" and length > 0) then clean_display_name($remarks) else (node_name | clean_display_name(.)) end)
     elif $provider_mode == "phantomflow" then (node_name | clean_display_name(.))
     else (mapped_display_name // auto_display_name // fallback_display_name) end);
  def is_bad_name:
    (node_name | tostring | ascii_downcase) as $name
    | ($name | contains("app not supported") or contains("excash.org") or contains("0.0.0.0"));
  def is_double_route:
    ((mapped_display_name // node_name) | tostring | contains("/"));
  def is_dino_lte:
    ($provider_mode == "dino" and (provider_label | contains("lte")));
  def is_dino_youtube_no_ads:
    (provider_remarks) as $remarks
    | (($remarks | contains("yt")) and ($remarks | contains("без рекламы")));
  def reality_sni:
    (.streamSettings.realitySettings.serverName // .streamSettings.tlsSettings.serverName // .tls.server_name // .server_name // "");
  def utls_fingerprint:
    (.streamSettings.realitySettings.fingerprint // .tls.utls.fingerprint // "");
  def is_gemini_blacklisted:
    (server | tostring) as $server
    | ($server | IN(
        "45.148.103.152",
        "78.153.155.89",
        "89.185.80.22",
        "94.183.170.67"
      ));
  def is_gemini_candidate:
    ((protocol) == "vless"
     and (transport) == "tcp"
     and (security) == "reality"
     and (reality_sni) == "images.apple.com"
     and (utls_fingerprint) == "qq"
     and (is_gemini_blacklisted | not));
  def is_supported:
    (protocol) as $protocol
    | (transport) as $transport
    | ((if $provider_mode == "dino" then ($protocol == "vless") elif $provider_mode == "phantomflow" then ($protocol | IN("vless", "trojan")) else ($protocol | IN("vless", "trojan", "shadowsocks")) end)
        and ($transport | IN("xhttp", "splithttp") | not)
        and (is_bad_name | not)
        and (is_double_route | not)
        and (is_dino_lte | not)
        and (($provider_mode != "dino") or ($dino_youtube_no_ads_only != "1") or is_dino_youtube_no_ads)
        and (($provider_mode == "dino") or ($gemini_only != "1") or is_gemini_candidate));
  def readable_tag($index):
    (display_name + " #" + (($index + 1) | tostring));
  {
    outbounds: ([configs[] as $config
      | ($config.outbounds // [])[]
      | . + {__provider_remarks: ($config.remarks // "")}
      | select(is_supported)]
      | if ($gemini_only == "1" and $provider_mode != "dino") then unique_by((server | tostring) + ":" + (port | tostring)) else . end
      | to_entries
      | map(.key as $index | .value as $outbound | ($outbound | del(.__provider_remarks)) + {tag: ($outbound | readable_tag($index))}))
  }
# ADAPTER_FILTER_PROGRAM_END
' "$src" > "$filtered"; then
    log "filter failed; keeping previous output"
    write_status filter_failed "provider_mode=$provider_mode"
    exit 1
fi

if [ "$provider_mode" = "phantomflow" ]; then
    cp "$filtered" "$clean"
else
    if ! normalize_subscription_to_singbox "$filtered" "$clean" "$SECTION"; then
        log "normalize failed; keeping previous output"
        write_status normalize_failed "provider_mode=$provider_mode"
        exit 1
    fi

    renamed="$RUN_DIR/renamed.json"
    if ! jq --slurpfile filtered "$filtered" '
      .outbounds |= (
        to_entries
        | map(.value + {tag: ($filtered[0].outbounds[.key].tag // .value.tag)})
      )
    ' "$clean" > "$renamed"; then
        log "rename failed; keeping previous output"
        write_status rename_failed "provider_mode=$provider_mode"
        exit 1
    fi
    mv "$renamed" "$clean"
fi

source_nodes="$(jq -r 'def configs: if type == "array" then . else [.] end; [configs[] | (.outbounds // [])[]] | length' "$src" 2>/dev/null)"
kept_nodes="$(jq -r '.outbounds | length' "$clean" 2>/dev/null)"
case "$source_nodes" in ''|*[!0-9]*) source_nodes=0 ;; esac
case "$kept_nodes" in ''|*[!0-9]*) kept_nodes=0 ;; esac
xhttp_nodes="$(jq -r 'def configs: if type == "array" then . else [.] end; [configs[] | (.outbounds // [])[] | select(((.streamSettings.network // .transport.type // .network // "") | ascii_downcase) | IN("xhttp", "splithttp"))] | length' "$src" 2>/dev/null)"
case "$xhttp_nodes" in ''|*[!0-9]*) xhttp_nodes=0 ;; esac
hysteria2_nodes="$(jq -r 'def configs: if type == "array" then . else [.] end; [configs[] | (.outbounds // [])[] | select(((.type // .protocol // "") | ascii_downcase) | IN("hysteria2", "hy2"))] | length' "$src" 2>/dev/null)"
case "$hysteria2_nodes" in ''|*[!0-9]*) hysteria2_nodes=0 ;; esac
double_route_nodes="$(jq -r --slurpfile name_map "$name_map_path" --arg provider_mode "$provider_mode" 'def configs: if type == "array" then . else [.] end; def port: (.settings.vnext[0].port // .settings.servers[0].port // .server_port // .port // "0"); def server: (.settings.vnext[0].address // .settings.servers[0].address // .settings.servers[0].server // .server // .address // ""); def node_name: (.tag // .ps // .name // .remarks // "proxy"); def mapped_name: (if ($provider_mode == "phantomflow" or $provider_mode == "dino") then empty else ($name_map[0][(server + ":" + (port | tostring))] // empty) end); [configs[] | (.outbounds // [])[] | select(((mapped_name // node_name) | tostring | contains("/")))] | length' "$src" 2>/dev/null)"
case "$double_route_nodes" in ''|*[!0-9]*) double_route_nodes=0 ;; esac
dino_lte_nodes="$(jq -r --arg provider_mode "$provider_mode" '
  def configs: if type == "array" then . else [.] end;
  def protocol: ((.protocol // .type // "") | ascii_downcase);
  def provider_label($config_remarks): ([$config_remarks, .tag?, .name?, .remarks?, .ps?] | map(select(type == "string")) | join(" ") | ascii_downcase);
  [configs[] as $config
    | ($config.outbounds // [])[]
    | select($provider_mode == "dino"
        and protocol == "vless"
        and (provider_label($config.remarks // "") | contains("lte")))]
  | length
' "$src" 2>/dev/null)"
case "$dino_lte_nodes" in ''|*[!0-9]*) dino_lte_nodes=0 ;; esac
dino_youtube_filtered_nodes="$(jq -r --arg provider_mode "$provider_mode" --arg enabled "$dino_youtube_no_ads_only" '
  def configs: if type == "array" then . else [.] end;
  def protocol: ((.protocol // .type // "") | ascii_downcase);
  def transport: ((.streamSettings.network // .transport.type // .network // "tcp") | ascii_downcase);
  def node_name: (.tag // .ps // .name // .remarks // "proxy");
  def provider_label($config_remarks): ([$config_remarks, .tag?, .name?, .remarks?, .ps?] | map(select(type == "string")) | join(" ") | ascii_downcase);
  def is_bad_name:
    (node_name | tostring | ascii_downcase) as $name
    | ($name | contains("app not supported") or contains("excash.org") or contains("0.0.0.0"));
  def is_double_route: (node_name | tostring | contains("/"));
  [configs[] as $config
    | ($config.outbounds // [])[]
    | (provider_label($config.remarks // "")) as $label
    | select($provider_mode == "dino"
        and $enabled == "1"
        and protocol == "vless"
        and (transport | IN("xhttp", "splithttp") | not)
        and ($label | contains("lte") | not)
        and (is_bad_name | not)
        and (is_double_route | not)
        and ((($label | contains("yt")) and ($label | contains("без рекламы"))) | not))]
  | length
' "$src" 2>/dev/null)"
case "$dino_youtube_filtered_nodes" in ''|*[!0-9]*) dino_youtube_filtered_nodes=0 ;; esac
case "$raw_source_nodes" in ''|*[!0-9]*) raw_source_nodes=0 ;; esac
case "$dropped_uri_xhttp" in ''|*[!0-9]*) dropped_uri_xhttp=0 ;; esac
case "$dropped_uri_hysteria2" in ''|*[!0-9]*) dropped_uri_hysteria2=0 ;; esac
case "$dropped_uri_shadowsocks" in ''|*[!0-9]*) dropped_uri_shadowsocks=0 ;; esac
if [ "$provider_mode" = "phantomflow" ] && [ "$raw_source_nodes" -gt 0 ]; then
    source_nodes="$raw_source_nodes"
    xhttp_nodes="$dropped_uri_xhttp"
    hysteria2_nodes="$dropped_uri_hysteria2"
    shadowsocks_nodes="$dropped_uri_shadowsocks"
else
    shadowsocks_nodes=0
fi
dropped_nodes=$((source_nodes - kept_nodes))

if [ "$kept_nodes" -lt "$required_min_nodes" ]; then
    log "only $kept_nodes node(s) left, below required_min_nodes=$required_min_nodes; keeping previous output"
    write_status too_few_nodes \
        "provider_mode=$provider_mode" \
        "source_nodes=$source_nodes" \
        "kept_nodes=$kept_nodes" \
        "dropped_nodes=$dropped_nodes" \
        "dropped_xhttp=$xhttp_nodes" \
        "dropped_hysteria2=$hysteria2_nodes" \
        "dropped_shadowsocks=$shadowsocks_nodes" \
        "dropped_double_route=$double_route_nodes" \
        "dropped_lte=$dino_lte_nodes" \
        "dropped_dino_youtube_filter=$dino_youtube_filtered_nodes" \
        "gemini_only=$gemini_only" \
        "dino_youtube_no_ads_only=$dino_youtube_no_ads_only" \
        "required_min_nodes=$required_min_nodes"
    exit 1
fi

previous_feed=""
if [ -f "$OUTPUT_PATH" ] && [ ! -L "$OUTPUT_PATH" ] && source_is_valid "$OUTPUT_PATH"; then
    previous_feed="$RUN_DIR/previous-feed.json"
    cp "$OUTPUT_PATH" "$previous_feed" || exit 1
elif [ -f "$PERSISTENT_OUTPUT" ] && [ ! -L "$PERSISTENT_OUTPUT" ] && source_is_valid "$PERSISTENT_OUTPUT"; then
    previous_feed="$RUN_DIR/previous-feed.json"
    cp "$PERSISTENT_OUTPUT" "$previous_feed" || exit 1
elif [ -f "$LEGACY_OUTPUT" ] && [ ! -L "$LEGACY_OUTPUT" ] && source_is_valid "$LEGACY_OUTPUT"; then
    previous_feed="$RUN_DIR/previous-feed.json"
    cp "$LEGACY_OUTPUT" "$previous_feed" || exit 1
fi

if ! publish_if_changed "$clean" "$OUTPUT_PATH" 0644; then
    log "failed to publish private runtime subscription; keeping previous output"
    write_status publish_failed "provider_mode=$provider_mode" "runtime_restored=yes"
    exit 1
fi

served_feed="$RUN_DIR/served-feed.json"
if ! curl -fsS --noproxy '*' --connect-timeout 2 --max-time 5 "$FEED_URL" -o "$served_feed" 2> "$PROVIDER_LOG" ||
   ! cmp -s "$clean" "$served_feed"; then
    restore_runtime_feed "$previous_feed" || true
    log "private feed listener did not serve the candidate subscription"
    write_status feed_listener_failed "provider_mode=$provider_mode" "runtime_restored=yes"
    exit 1
fi

if ! ensure_netshift_feed_url; then
    restore_runtime_feed "$previous_feed" || true
    log "NetShift subscription URL is neither the private feed nor the known legacy URL"
    write_status netshift_url_mismatch "provider_mode=$provider_mode" "runtime_restored=yes"
    exit 1
fi

: > "$NETSHIFT_LOG"
chmod 0600 "$NETSHIFT_LOG"
if ! run_netshift_subscription_update > "$NETSHIFT_LOG" 2>&1; then
    runtime_restored="no"
    if restore_runtime_feed "$previous_feed"; then
        runtime_restored="yes"
        restore_netshift_feed_url || runtime_restored="feed_only"
        if [ -n "$previous_feed" ]; then
            run_netshift_subscription_update >> "$NETSHIFT_LOG" 2>&1 || runtime_restored="feed_only"
        fi
    fi
    log "NetShift rejected the candidate subscription; restored last known-good runtime feed"
    write_status netshift_update_failed "provider_mode=$provider_mode" "runtime_restored=$runtime_restored" "netshift_update=failed"
    exit 1
fi

if ! publish_if_changed "$clean" "$PERSISTENT_OUTPUT"; then
    log "NetShift accepted the candidate, but it could not be persisted; keeping the accepted runtime feed"
    write_status persistent_publish_failed \
        "provider_mode=$provider_mode" \
        "runtime_restored=no" \
        "netshift_update=ok"
    exit 1
fi

if ! ensure_adapter_schedule; then
    log "NetShift accepted and persisted the candidate, but the adapter schedule could not be enforced"
    write_status schedule_failed "provider_mode=$provider_mode" "netshift_update=ok" "persistent_output=ok"
    exit 1
fi

if [ -f "$candidate_cache" ]; then
    publish_if_changed "$candidate_cache" "$source_cache" || log "failed to update the non-critical source cache"
fi

cleanup_legacy_artifacts || {
    log "private update succeeded, but the legacy public feed could not be removed"
    write_status cleanup_failed "provider_mode=$provider_mode" "feed_url=$FEED_URL" "netshift_update=ok"
    exit 1
}

write_status ok \
    "provider_mode=$provider_mode" \
    "source_nodes=$source_nodes" \
    "kept_nodes=$kept_nodes" \
    "dropped_nodes=$dropped_nodes" \
    "dropped_xhttp=$xhttp_nodes" \
    "dropped_hysteria2=$hysteria2_nodes" \
    "dropped_shadowsocks=$shadowsocks_nodes" \
    "dropped_double_route=$double_route_nodes" \
    "dropped_lte=$dino_lte_nodes" \
    "dropped_dino_youtube_filter=$dino_youtube_filtered_nodes" \
    "gemini_only=$gemini_only" \
    "dino_youtube_no_ads_only=$dino_youtube_no_ads_only" \
    "required_min_nodes=$required_min_nodes" \
    "output_path=$OUTPUT_PATH" \
    "persistent_output=$PERSISTENT_OUTPUT" \
    "feed_url=$FEED_URL" \
    "netshift_update=ok" || exit 1

log "updated clean subscription: provider=$provider_mode source=$source_nodes kept=$kept_nodes dropped=$dropped_nodes xhttp=$xhttp_nodes hysteria2=$hysteria2_nodes shadowsocks=$shadowsocks_nodes double_route=$double_route_nodes lte=$dino_lte_nodes youtube_filter=$dino_youtube_filtered_nodes gemini_only=$gemini_only dino_youtube_no_ads_only=$dino_youtube_no_ads_only"
