#!/bin/sh

set -eu

ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
ADAPTER="$ROOT/files/usr/lib/netshift-happ-adapter.sh"
SERVICE="$ROOT/files/etc/init.d/netshift-happ-feed"
LUCI="$ROOT/files/www/luci-static/resources/view/netshift/happ-adapter.js"
ACL="$ROOT/files/usr/share/rpcd/acl.d/luci-app-netshift-happ-adapter.json"
MENU="$ROOT/files/usr/share/luci/menu.d/luci-app-netshift-happ-adapter.json"

sh -n "$ADAPTER"
sh -n "$SERVICE"
jq -e . "$ACL" >/dev/null
jq -e . "$MENU" >/dev/null

grep -F 'umask 077' "$ADAPTER" >/dev/null
grep -F 'RUNTIME_DIR="/tmp/run/netshift-happ-adapter"' "$ADAPTER" >/dev/null
grep -F 'OUTPUT_PATH="$FEED_DIR/main-clean.json"' "$ADAPTER" >/dev/null
grep -F 'PERSISTENT_OUTPUT="$STATE_DIR/main-clean.json"' "$ADAPTER" >/dev/null
grep -F 'publish_if_changed "$clean" "$PERSISTENT_OUTPUT"' "$ADAPTER" >/dev/null
grep -F 'restore_netshift_feed_url' "$ADAPTER" >/dev/null
grep -F 'flock -n 9' "$ADAPTER" >/dev/null
grep -F 'mktemp -d "$RUNTIME_DIR/run.XXXXXX"' "$ADAPTER" >/dev/null
grep -F 'source_cache="$STATE_DIR/last-valid-source.$provider_mode"' "$ADAPTER" >/dev/null
grep -F 'provider_mode == "dino"' "$ADAPTER" >/dev/null
grep -F '($protocol == "vless")' "$ADAPTER" >/dev/null
grep -F 'contains("lte")' "$ADAPTER" >/dev/null
grep -F '__provider_remarks: ($config.remarks // "")' "$ADAPTER" >/dev/null
grep -F 'del(.__provider_remarks)' "$ADAPTER" >/dev/null
grep -F 'dino_youtube_no_ads_only' "$ADAPTER" >/dev/null
grep -F 'contains("без рекламы")' "$ADAPTER" >/dev/null
grep -F '($provider_mode == "dino") or ($gemini_only != "1")' "$ADAPTER" >/dev/null
grep -F 'dino_hwid="$(generate_hwid 2>/dev/null)"' "$ADAPTER" >/dev/null
grep -F 'type generate_hwid >/dev/null 2>&1 || return 1' "$ADAPTER" >/dev/null
grep -F 'header = "X-HWID: %s"' "$ADAPTER" >/dev/null
grep -F 'provider.value("dino", _("DINO"))' "$LUCI" >/dev/null
grep -F 'youtube.depends("provider_mode", "dino")' "$LUCI" >/dev/null
grep -F 'chmod "$file_mode" "$temp_file"' "$ADAPTER" >/dev/null
grep -F 'publish_if_changed "$clean" "$OUTPUT_PATH" 0644' "$ADAPTER" >/dev/null
grep -F 'chmod 0644 "$RUNTIME_FEED"' "$SERVICE" >/dev/null
grep -F -- '-p 127.0.0.1:9080' "$SERVICE" >/dev/null
grep -F 'START=98' "$SERVICE" >/dev/null
grep -F 'STOP=99' "$SERVICE" >/dev/null
grep -F -- '-S' "$SERVICE" >/dev/null
grep -F -- '-D' "$SERVICE" >/dev/null
grep -F -- '-x /__cgi_disabled__' "$SERVICE" >/dev/null
grep -F 'http://127.0.0.1:9080/main-clean.json' "$LUCI" >/dev/null
grep -F 'new form.JSONMap' "$LUCI" >/dev/null
grep -F 'fs.write("/etc/netshift-happ-adapter/settings.json.pending"' "$LUCI" >/dev/null
grep -F 'curl -sS -L' "$ADAPTER" >/dev/null
grep -F -- '--config "$curl_config"' "$ADAPTER" >/dev/null
grep -F -- "--proto '=https' --proto-redir '=https'" "$ADAPTER" >/dev/null
grep -F 'rm -f "$LEGACY_OUTPUT"' "$ADAPTER" >/dev/null
grep -F 'elif [ -f "$LEGACY_OUTPUT" ]' "$ADAPTER" >/dev/null
grep -F 'LEGACY_FEED="/www/netshift-happ/main-clean.json"' "$SERVICE" >/dev/null
grep -F 'if [ -d /tmp/netshift-happ-adapter ] && [ ! -L /tmp/netshift-happ-adapter ]; then' "$ADAPTER" >/dev/null
grep -F 'migrate_private_feed()' "$ADAPTER" >/dev/null
grep -F 'init|migrate|refresh|save-settings)' "$ADAPTER" >/dev/null
grep -F 'cmp -s "$migration_feed" "$served_feed"' "$ADAPTER" >/dev/null
grep -F 'write_status migrated' "$ADAPTER" >/dev/null
grep -F '((.outbounds | length) > 0)' "$ADAPTER" >/dev/null
grep -F 'uci -q revert netshift' "$ADAPTER" >/dev/null
grep -F '(exec 9>&-; /usr/bin/netshift subscription_update)' "$ADAPTER" >/dev/null
grep -F 'subscription_update_interval=adapter' "$ADAPTER" >/dev/null
grep -F "grep -Fv '/usr/bin/netshift subscription_update'" "$ADAPTER" >/dev/null
grep -F "grep -Fv '/usr/lib/netshift-happ-adapter.sh'" "$ADAPTER" >/dev/null
grep -F 'printf '\''%s\n'\'' "$ADAPTER_CRON"' "$ADAPTER" >/dev/null
grep -F 'crontab "$cron_previous" || true' "$ADAPTER" >/dev/null
grep -F 'netshift.main.subscription_update_interval=1h' "$ADAPTER" >/dev/null
grep -F 'publish_if_changed "$migration_feed" "$PERSISTENT_OUTPUT"' "$ADAPTER" >/dev/null
grep -F 'atomic_copy "$config_backup" "$CONFIG_PATH" 0600' "$ADAPTER" >/dev/null
grep -F 'atomic_copy "$source_backup" "$SOURCE_URL_PATH" 0600' "$ADAPTER" >/dev/null
grep -F 'atomic_copy "$settings_backup" "$SETTINGS_PATH" 0600' "$ADAPTER" >/dev/null
grep -F '[ ! -L "$CONFIG_PATH" ] || return 1' "$ADAPTER" >/dev/null

migration_update_line="$(grep -n 'if ! run_netshift_subscription_update > "$NETSHIFT_LOG"' "$ADAPTER" | sed -n '1s/:.*//p')"
migration_persist_line="$(grep -n 'publish_if_changed "$migration_feed" "$PERSISTENT_OUTPUT"' "$ADAPTER" | sed -n '1s/:.*//p')"
[ -n "$migration_update_line" ] && [ -n "$migration_persist_line" ] &&
    [ "$migration_persist_line" -gt "$migration_update_line" ] || {
        printf 'migration feed is persisted before NetShift accepts it\n' >&2
        exit 1
    }

refresh_persist_line="$(grep -n 'publish_if_changed "$clean" "$PERSISTENT_OUTPUT"' "$ADAPTER" | sed -n '1s/:.*//p')"
refresh_schedule_line="$(grep -n 'if ! ensure_adapter_schedule; then' "$ADAPTER" | sed -n '2s/:.*//p')"
[ -n "$refresh_persist_line" ] && [ -n "$refresh_schedule_line" ] &&
    [ "$refresh_persist_line" -lt "$refresh_schedule_line" ] || {
        printf 'accepted refresh feed is not persisted before schedule reconciliation\n' >&2
        exit 1
    }

if grep -E '^[[:space:]]*(if ! )?/usr/bin/netshift subscription_update' "$ADAPTER" >/dev/null; then
    printf 'NetShift update can inherit the adapter lock descriptor\n' >&2
    exit 1
fi

if grep -F '/www/netshift-happ/main-clean.json' "$ROOT/files/etc/config/netshift_happ_adapter.example" \
    "$ROOT/files/www/luci-static/resources/view/netshift/happ-adapter.js" \
    "$ROOT/examples/netshift-main-subscription.example" >/dev/null; then
    printf 'legacy public feed path is still active\n' >&2
    exit 1
fi

if grep -F '"/usr/bin/netshift"' "$ACL" >/dev/null; then
    printf 'LuCI ACL still grants direct NetShift execution\n' >&2
    exit 1
fi

if jq -e '."luci-app-netshift-happ-adapter".read.file["/usr/lib/netshift-happ-adapter.sh"]' "$ACL" >/dev/null; then
    printf 'read ACL can still execute the mutating adapter\n' >&2
    exit 1
fi

if jq -e '."luci-app-netshift-happ-adapter" | .. | objects | .uci? // empty' "$ACL" >/dev/null; then
    printf 'LuCI ACL still grants UCI access\n' >&2
    exit 1
fi

if grep -E 'get_opt (output_path|status_path|name_map_path)' "$ADAPTER" >/dev/null; then
    printf 'root-owned paths are still configurable\n' >&2
    exit 1
fi

if grep -F 'legacy_source_cache=' "$ADAPTER" >/dev/null; then
    printf 'untrusted legacy runtime cache is still imported\n' >&2
    exit 1
fi

if command -v node >/dev/null 2>&1; then
    node --check "$LUCI"
fi

printf 'security checks passed\n'
