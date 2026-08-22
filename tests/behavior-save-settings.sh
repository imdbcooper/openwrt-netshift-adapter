#!/bin/sh

set -eu

ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
ADAPTER="$ROOT/files/usr/lib/netshift-happ-adapter.sh"
SANDBOX="$(mktemp -d)"
TESTS_RUN=0

cleanup() {
    rm -rf "$SANDBOX"
}
trap cleanup EXIT HUP INT TERM

command -v bwrap >/dev/null 2>&1 || {
    printf 'bubblewrap is required for behavioral tests\n' >&2
    exit 1
}

fail() {
    printf 'not ok - %s\n' "$1" >&2
    exit 1
}

assert_same() {
    cmp -s "$1" "$2" || fail "$3"
}

assert_file() {
    [ -f "$1" ] || fail "$2"
}

assert_absent() {
    [ ! -e "$1" ] || fail "$2"
}

create_mock_commands() {
    case_dir="$1"

    mkdir -p "$case_dir/bin"
    cp "$SANDBOX/mock-uci" "$case_dir/bin/uci"
    cp "$SANDBOX/mock-mv" "$case_dir/bin/mv"
    cp "$SANDBOX/mock-logger" "$case_dir/bin/logger"
    cp "$SANDBOX/mock-crontab" "$case_dir/bin/crontab"
    cp "$SANDBOX/mock-flock" "$case_dir/bin/flock"
    chmod 0755 "$case_dir/bin/uci" "$case_dir/bin/mv" "$case_dir/bin/logger" "$case_dir/bin/crontab" "$case_dir/bin/flock"
}

new_case() {
    case_name="$1"
    CASE_DIR="$SANDBOX/$case_name"
    mkdir -p "$CASE_DIR/etc/config" "$CASE_DIR/etc/netshift-happ-adapter" "$CASE_DIR/tmp" "$CASE_DIR/bin"
    create_mock_commands "$CASE_DIR"

    cat > "$CASE_DIR/etc/config/netshift_happ_adapter" <<'EOF'
netshift_happ_adapter.main.enabled=1
netshift_happ_adapter.main.provider_mode=excash
netshift_happ_adapter.main.user_agent=Happ/1.0
netshift_happ_adapter.main.min_nodes=1
netshift_happ_adapter.main.gemini_only=0
netshift_happ_adapter.main.dino_youtube_no_ads_only=0
EOF
    cat > "$CASE_DIR/etc/config/netshift" <<'EOF'
netshift.main.subscription_update_interval=1h
EOF
    printf '%s\n' 'https://old.example.invalid/subscription' > "$CASE_DIR/etc/netshift-happ-adapter/source.url"
    printf '%s\n' '{"settings":{"enabled":"1","provider_mode":"excash","user_agent":"Happ/1.0","min_nodes":"1","gemini_only":"0","dino_youtube_no_ads_only":"0","source_configured":"1"}}' > "$CASE_DIR/tmp/settings.original"
    mkdir -p "$CASE_DIR/tmp/run/netshift-happ-adapter"
    cp "$CASE_DIR/tmp/settings.original" "$CASE_DIR/tmp/run/netshift-happ-adapter/settings.json"
    cp "$CASE_DIR/etc/config/netshift_happ_adapter" "$CASE_DIR/config.original"
    cp "$CASE_DIR/etc/config/netshift" "$CASE_DIR/netshift.original"
    cp "$CASE_DIR/etc/netshift-happ-adapter/source.url" "$CASE_DIR/source.original"
}

write_valid_pending() {
    cat > "$CASE_DIR/etc/netshift-happ-adapter/settings.json.pending" <<'EOF'
{"enabled":"0","provider_mode":"phantomflow","user_agent":"Happ/2.0","min_nodes":"7","gemini_only":"1","dino_youtube_no_ads_only":"0","source_url":"https://new.example.invalid/subscription"}
EOF
}

run_adapter() {
    bwrap \
        --ro-bind / / \
        --dev /dev \
        --proc /proc \
        --unshare-user \
        --uid 0 \
        --gid 0 \
        --bind "$CASE_DIR" /mnt \
        --bind "$CASE_DIR/etc" /etc \
        --bind "$CASE_DIR/tmp" /tmp \
        --setenv PATH /mnt/bin:/usr/sbin:/usr/bin:/sbin:/bin \
        --setenv MOCK_UCI_FAIL_SET "${MOCK_UCI_FAIL_SET:-}" \
        --setenv MOCK_UCI_FAIL_COMMIT "${MOCK_UCI_FAIL_COMMIT:-0}" \
        --setenv MOCK_UCI_FAIL_COMMIT_PACKAGE "${MOCK_UCI_FAIL_COMMIT_PACKAGE:-}" \
        --setenv MOCK_MV_FAIL_MATCH "${MOCK_MV_FAIL_MATCH:-}" \
        --setenv MOCK_CRONTAB_INSTALL_FAIL "${MOCK_CRONTAB_INSTALL_FAIL:-0}" \
        --setenv MOCK_FLOCK_FAIL "${MOCK_FLOCK_FAIL:-0}" \
        /bin/sh "$ADAPTER" save-settings
}

run_init() {
    bwrap \
        --ro-bind / / \
        --dev /dev \
        --proc /proc \
        --unshare-user \
        --uid 0 \
        --gid 0 \
        --bind "$CASE_DIR" /mnt \
        --bind "$CASE_DIR/etc" /etc \
        --bind "$CASE_DIR/tmp" /tmp \
        --setenv PATH /mnt/bin:/usr/sbin:/usr/bin:/sbin:/bin \
        --setenv MOCK_UCI_FAIL_SET "${MOCK_UCI_FAIL_SET:-}" \
        --setenv MOCK_UCI_FAIL_COMMIT "${MOCK_UCI_FAIL_COMMIT:-0}" \
        --setenv MOCK_UCI_FAIL_COMMIT_PACKAGE "${MOCK_UCI_FAIL_COMMIT_PACKAGE:-}" \
        --setenv MOCK_MV_FAIL_MATCH "${MOCK_MV_FAIL_MATCH:-}" \
        --setenv MOCK_CRONTAB_INSTALL_FAIL "${MOCK_CRONTAB_INSTALL_FAIL:-0}" \
        --setenv MOCK_FLOCK_FAIL "${MOCK_FLOCK_FAIL:-0}" \
        /bin/sh "$ADAPTER" init
}

expect_failure_unchanged() {
    test_name="$1"
    if run_adapter; then
        fail "$test_name unexpectedly succeeded"
    fi
    assert_same "$CASE_DIR/config.original" "$CASE_DIR/etc/config/netshift_happ_adapter" "$test_name changed UCI config"
    assert_same "$CASE_DIR/source.original" "$CASE_DIR/etc/netshift-happ-adapter/source.url" "$test_name changed source URL"
    assert_same "$CASE_DIR/tmp/settings.original" "$CASE_DIR/tmp/run/netshift-happ-adapter/settings.json" "$test_name changed settings snapshot"
    assert_absent "$CASE_DIR/etc/netshift-happ-adapter/settings.json.pending" "$test_name left pending settings"
    assert_absent "$CASE_DIR/tmp/mock-uci.adapter.delta" "$test_name left staged UCI changes"
    TESTS_RUN=$((TESTS_RUN + 1))
    printf 'ok - %s\n' "$test_name"
}

cat > "$SANDBOX/mock-uci" <<'EOF'
#!/bin/sh

set -eu
[ "${1:-}" = "-q" ] && shift
command="${1:-}"
[ "$#" -gt 0 ] && shift
adapter_config=/etc/config/netshift_happ_adapter
netshift_config=/etc/config/netshift

config_for_key() {
    case "$1" in
        netshift.*) printf '%s\n' "$netshift_config" ;;
        *) printf '%s\n' "$adapter_config" ;;
    esac
}

delta_for_key() {
    case "$1" in
        netshift.*) printf '%s\n' /tmp/mock-uci.netshift.delta ;;
        *) printf '%s\n' /tmp/mock-uci.adapter.delta ;;
    esac
}

get_value() {
    key="$1"
    config="$(config_for_key "$key")"
    delta="$(delta_for_key "$key")"
    value=""
    found=0
    if [ -f "$delta" ]; then
        while IFS='=' read -r item_key item_value; do
            [ "$item_key" = "$key" ] || continue
            value="$item_value"
            found=1
        done < "$delta"
    fi
    if [ "$found" = "0" ] && [ -f "$config" ]; then
        while IFS='=' read -r item_key item_value; do
            [ "$item_key" = "$key" ] || continue
            value="$item_value"
            found=1
        done < "$config"
    fi
    [ "$found" = "1" ] && [ "$value" != "__DELETE__" ] || return 1
    printf '%s\n' "$value"
}

stage_value() {
    key="$1"
    value="$2"
    delta="$(delta_for_key "$key")"
    temporary="${delta}.new"
    : > "$temporary"
    if [ -f "$delta" ]; then
        while IFS= read -r line; do
            [ "${line%%=*}" = "$key" ] || printf '%s\n' "$line" >> "$temporary"
        done < "$delta"
    fi
    printf '%s=%s\n' "$key" "$value" >> "$temporary"
    /bin/mv -f "$temporary" "$delta"
}

case "$command" in
    get)
        get_value "$1"
        ;;
    set)
        key="${1%%=*}"
        value="${1#*=}"
        [ "${MOCK_UCI_FAIL_SET:-}" != "$key" ] || exit 1
        stage_value "$key" "$value"
        ;;
    delete)
        stage_value "$1" __DELETE__
        ;;
    commit)
        package="$1"
        [ "${MOCK_UCI_FAIL_COMMIT:-0}" != "1" ] || exit 1
        [ "${MOCK_UCI_FAIL_COMMIT_PACKAGE:-}" != "$package" ] || exit 1
        case "$package" in
            netshift)
                config="$netshift_config"
                delta=/tmp/mock-uci.netshift.delta
                ;;
            *)
                config="$adapter_config"
                delta=/tmp/mock-uci.adapter.delta
                ;;
        esac
        committed="${config}.new"
        cp "$config" "$committed"
        if [ -f "$delta" ]; then
            while IFS='=' read -r key value; do
                filtered="${committed}.filtered"
                : > "$filtered"
                while IFS= read -r line; do
                    [ "${line%%=*}" = "$key" ] || printf '%s\n' "$line" >> "$filtered"
                done < "$committed"
                /bin/mv -f "$filtered" "$committed"
                [ "$value" = "__DELETE__" ] || printf '%s=%s\n' "$key" "$value" >> "$committed"
            done < "$delta"
        fi
        cp "$committed" "$config"
        rm -f "$committed" "$delta"
        ;;
    revert)
        case "$1" in
            netshift) rm -f /tmp/mock-uci.netshift.delta ;;
            *) rm -f /tmp/mock-uci.adapter.delta ;;
        esac
        ;;
    *)
        exit 2
        ;;
esac
EOF

cat > "$SANDBOX/mock-mv" <<'EOF'
#!/bin/sh

set -eu
destination=""
for argument in "$@"; do
    destination="$argument"
done
if [ -n "${MOCK_MV_FAIL_MATCH:-}" ] &&
   [ ! -e /tmp/mock-mv.failed ] &&
   case "$destination" in *"$MOCK_MV_FAIL_MATCH"*) true ;; *) false ;; esac; then
    : > /tmp/mock-mv.failed
    exit 1
fi
exec /bin/mv "$@"
EOF

cat > "$SANDBOX/mock-logger" <<'EOF'
#!/bin/sh
exit 0
EOF

cat > "$SANDBOX/mock-crontab" <<'EOF'
#!/bin/sh

set -eu
current=/tmp/mock-crontab.current
case "${1:-}" in
    -l)
        [ -f "$current" ] && cat "$current"
        ;;
    *)
        [ "${MOCK_CRONTAB_INSTALL_FAIL:-0}" != "1" ] || exit 1
        cp "$1" "$current"
        ;;
esac
EOF

cat > "$SANDBOX/mock-flock" <<'EOF'
#!/bin/sh
[ "${MOCK_FLOCK_FAIL:-0}" != "1" ]
EOF

new_case success
write_valid_pending
run_adapter || fail 'valid settings failed'
assert_absent "$CASE_DIR/etc/netshift-happ-adapter/settings.json.pending" 'valid settings left pending file'
grep -F 'netshift_happ_adapter.main.enabled=0' "$CASE_DIR/etc/config/netshift_happ_adapter" >/dev/null || fail 'valid settings did not commit UCI'
grep -F 'phantomflow' "$CASE_DIR/tmp/run/netshift-happ-adapter/settings.json" >/dev/null || fail 'valid settings did not publish snapshot'
cmp -s "$CASE_DIR/source.original" "$CASE_DIR/etc/netshift-happ-adapter/source.url" && fail 'valid settings did not replace source URL'
TESTS_RUN=$((TESTS_RUN + 1))
printf 'ok - valid settings commit\n'

new_case dino-provider-mode
cat > "$CASE_DIR/etc/netshift-happ-adapter/settings.json.pending" <<'EOF'
{"enabled":"1","provider_mode":"dino","user_agent":"Happ/3.3.6","min_nodes":"10","gemini_only":"0","dino_youtube_no_ads_only":"1","source_url":"https://dino.example.invalid/subscription"}
EOF
run_adapter || fail 'DINO provider settings failed'
grep -F 'dino' "$CASE_DIR/etc/config/netshift_happ_adapter" >/dev/null || fail 'DINO provider mode did not commit UCI'
grep -F 'dino' "$CASE_DIR/tmp/run/netshift-happ-adapter/settings.json" >/dev/null || fail 'DINO provider mode did not publish snapshot'
grep -F 'netshift_happ_adapter.main.dino_youtube_no_ads_only=1' "$CASE_DIR/etc/config/netshift_happ_adapter" >/dev/null || fail 'DINO YouTube filter did not commit UCI'
jq -e '.settings.dino_youtube_no_ads_only == "1"' "$CASE_DIR/tmp/run/netshift-happ-adapter/settings.json" >/dev/null || fail 'DINO YouTube filter did not publish snapshot'
TESTS_RUN=$((TESTS_RUN + 1))
printf 'ok - DINO provider mode accepted\n'

new_case invalid-dino-youtube-filter
cat > "$CASE_DIR/etc/netshift-happ-adapter/settings.json.pending" <<'EOF'
{"enabled":"1","provider_mode":"dino","user_agent":"Happ/3.3.6","min_nodes":"1","gemini_only":"0","dino_youtube_no_ads_only":"2","source_url":"https://dino.example.invalid/subscription"}
EOF
expect_failure_unchanged 'invalid DINO YouTube filter rollback'

new_case invalid-json
printf '%s\n' '{invalid' > "$CASE_DIR/etc/netshift-happ-adapter/settings.json.pending"
expect_failure_unchanged 'invalid JSON rollback'

new_case invalid-source-type
cat > "$CASE_DIR/etc/netshift-happ-adapter/settings.json.pending" <<'EOF'
{"enabled":"1","provider_mode":"excash","user_agent":"Happ/1.0","min_nodes":"1","gemini_only":"0","dino_youtube_no_ads_only":"0","source_url":false}
EOF
expect_failure_unchanged 'invalid source type rollback'

new_case set-failure
write_valid_pending
MOCK_UCI_FAIL_SET=netshift_happ_adapter.main.min_nodes
export MOCK_UCI_FAIL_SET
expect_failure_unchanged 'UCI set rollback'
unset MOCK_UCI_FAIL_SET

new_case commit-failure
write_valid_pending
MOCK_UCI_FAIL_COMMIT=1
export MOCK_UCI_FAIL_COMMIT
expect_failure_unchanged 'UCI commit rollback'
unset MOCK_UCI_FAIL_COMMIT

new_case source-failure
write_valid_pending
MOCK_MV_FAIL_MATCH=source.url
export MOCK_MV_FAIL_MATCH
expect_failure_unchanged 'source publication rollback'
unset MOCK_MV_FAIL_MATCH

new_case snapshot-failure
write_valid_pending
MOCK_MV_FAIL_MATCH=settings.json
export MOCK_MV_FAIL_MATCH
expect_failure_unchanged 'snapshot publication rollback'
unset MOCK_MV_FAIL_MATCH

new_case symlink-pending
printf '%s\n' 'protected' > "$CASE_DIR/symlink-target"
ln -s /mnt/symlink-target "$CASE_DIR/etc/netshift-happ-adapter/settings.json.pending"
if run_adapter; then
    fail 'symlink pending settings unexpectedly succeeded'
fi
grep -Fx 'protected' "$CASE_DIR/symlink-target" >/dev/null || fail 'symlink target was modified'
assert_same "$CASE_DIR/config.original" "$CASE_DIR/etc/config/netshift_happ_adapter" 'symlink pending changed UCI config'
TESTS_RUN=$((TESTS_RUN + 1))
printf 'ok - symlink pending refused\n'

new_case symlink-config
write_valid_pending
mv "$CASE_DIR/etc/config/netshift_happ_adapter" "$CASE_DIR/config-target"
ln -s /mnt/config-target "$CASE_DIR/etc/config/netshift_happ_adapter"
if run_adapter; then
    fail 'symlink UCI config unexpectedly succeeded'
fi
assert_same "$CASE_DIR/config.original" "$CASE_DIR/config-target" 'symlink UCI target was modified'
assert_file "$CASE_DIR/etc/netshift-happ-adapter/settings.json.pending" 'symlink UCI config consumed pending settings'
TESTS_RUN=$((TESTS_RUN + 1))
printf 'ok - symlink UCI config refused\n'

new_case crontab-failure
printf '%s\n' 'netshift.main.subscription_update_interval=adapter' > "$CASE_DIR/etc/config/netshift"
printf '%s\n' '13 * * * * /usr/bin/example-job' > "$CASE_DIR/tmp/mock-crontab.current"
MOCK_CRONTAB_INSTALL_FAIL=1
export MOCK_CRONTAB_INSTALL_FAIL
if run_init; then
    fail 'crontab installation failure unexpectedly succeeded'
fi
unset MOCK_CRONTAB_INSTALL_FAIL
grep -Fx 'netshift.main.subscription_update_interval=1h' "$CASE_DIR/etc/config/netshift" >/dev/null || fail 'crontab failure left adapter schedule marker'
grep -Fx '13 * * * * /usr/bin/example-job' "$CASE_DIR/tmp/mock-crontab.current" >/dev/null || fail 'crontab failure changed previous crontab'
TESTS_RUN=$((TESTS_RUN + 1))
printf 'ok - crontab failure restores native schedule\n'

new_case schedule-commit-failure
printf '%s\n' '13 * * * * /usr/bin/example-job' > "$CASE_DIR/tmp/mock-crontab.current"
cp "$CASE_DIR/tmp/mock-crontab.current" "$CASE_DIR/crontab.original"
MOCK_UCI_FAIL_COMMIT_PACKAGE=netshift
export MOCK_UCI_FAIL_COMMIT_PACKAGE
if run_init; then
    fail 'schedule UCI commit failure unexpectedly succeeded'
fi
unset MOCK_UCI_FAIL_COMMIT_PACKAGE
assert_same "$CASE_DIR/netshift.original" "$CASE_DIR/etc/config/netshift" 'schedule commit failure changed NetShift config'
assert_same "$CASE_DIR/crontab.original" "$CASE_DIR/tmp/mock-crontab.current" 'schedule commit failure did not restore crontab'
TESTS_RUN=$((TESTS_RUN + 1))
printf 'ok - schedule commit failure restores crontab\n'

new_case lock-contention
write_valid_pending
MOCK_FLOCK_FAIL=1
export MOCK_FLOCK_FAIL
set +e
run_adapter
lock_rc=$?
set -e
unset MOCK_FLOCK_FAIL
[ "$lock_rc" -eq 75 ] || fail 'lock contention did not return 75'
assert_file "$CASE_DIR/etc/netshift-happ-adapter/settings.json.pending" 'lock contention consumed pending settings'
assert_same "$CASE_DIR/config.original" "$CASE_DIR/etc/config/netshift_happ_adapter" 'lock contention changed UCI config'
assert_same "$CASE_DIR/source.original" "$CASE_DIR/etc/netshift-happ-adapter/source.url" 'lock contention changed source URL'
TESTS_RUN=$((TESTS_RUN + 1))
printf 'ok - lock contention preserves pending settings\n'

printf 'behavioral P1 checks passed (%s cases)\n' "$TESTS_RUN"
