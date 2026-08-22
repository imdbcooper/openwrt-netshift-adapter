---
name: netshift-adapter-operations
description: Safely develop, test, deploy, troubleshoot, or review the OpenWrt NetShift Happ Adapter in this repository. Use this skill whenever work touches the adapter shell script, private feed service, LuCI settings, provider filtering, NetShift subscription refreshes, router deployment, DNS behavior, rollback, or gateway health, even when the user only asks for a small router-side change.
compatibility: Requires standard repository tools for local work and authorized SSH access for router operations. Behavioral tests require bubblewrap.
---

# NetShift Adapter Operations

Use this workflow for changes to the OpenWrt NetShift Happ Adapter. The router may be the user's active internet gateway, so prioritize preserving connectivity and the last-known-good configuration over completing a deployment.

## Current Architecture

Treat these as required invariants unless the user explicitly requests an architectural change:

- The provider subscription is fetched and filtered by `files/usr/lib/netshift-happ-adapter.sh`.
- Supported provider modes are `excash`, `phantomflow`, and `dino`; keep the public UI provider-neutral as **Happ Adapter**.
- The accepted persistent feed is `/etc/netshift-happ-adapter/main-clean.json` with mode `0600`.
- The served runtime feed is `/tmp/run/netshift-happ-feed/main-clean.json` inside a root-owned `0700` directory.
- A dedicated `uhttpd` instance serves the feed only at `http://127.0.0.1:9080/main-clean.json`.
- Never place generated subscription data under `/www` or expose the feed on LAN interfaces.
- NetShift reads the loopback feed and owns the active `/etc/sing-box/config.json`.
- Provider source URL and cache remain in `/etc/netshift-happ-adapter/` and must not be printed.
- LuCI receives only the non-secret runtime settings snapshot. Settings changes use the root-only pending file and transactional `save-settings` flow.
- The adapter owns one hourly refresh cron entry. Do not add a separate direct `netshift subscription_update` cron entry.

## Secret Handling

Never print, commit, log, or place in command arguments returned to the user:

- provider or subscription URLs;
- UUIDs, passwords, tokens, cookies, or proxy credentials;
- Reality public keys or short IDs;
- SSH private keys or their contents;
- complete generated feeds or active proxy outbounds;
- router configuration dumps containing sensitive fields.

Use aggregate counts, protocol names, HTTP status codes, file modes, hashes, and redacted summaries. Do not read local SSH key files. When inspecting UCI or JSON, select only known non-secret fields instead of dumping complete files.

## Local Development Workflow

1. Inspect `git status` and preserve unrelated or user-authored changes.
2. Read the relevant source and tests before editing.
3. Keep root-owned paths fixed in the adapter; do not introduce environment or UCI overrides that can redirect privileged writes.
4. Preserve fail-closed ordering:
   - validate candidate input;
   - publish the runtime candidate atomically;
   - byte-check the loopback response;
   - let NetShift validate and accept it;
   - persist the accepted feed;
   - reconcile scheduling;
   - remove legacy public artifacts.
5. On failure, retain or restore the last-known-good runtime feed and configuration.
6. Keep the adapter lock descriptor closed in detached NetShift children.
7. Use `apply_patch` for manual source edits.

Run all local checks after non-trivial changes:

```sh
sh tests/security-check.sh
sh tests/behavior-save-settings.sh
sh tests/dino-filter.sh
git diff --check
```

Also run `sh -n` on changed shell scripts. Use `busybox sh -n` when BusyBox compatibility could be affected.

## Filtering Rules

- Drop XHTTP and splitHTTP transports because the tested OpenWrt/NetShift/sing-box stack does not support them reliably.
- For PhantomFlow, keep only supported VLESS/Trojan nodes and exclude Shadowsocks and Hysteria2.
- For exCash, preserve the existing supported protocol behavior unless the user requests a policy change.
- Ignore the exCash name map for PhantomFlow; preserve provider node names there.
- Count raw PhantomFlow URI nodes before filtering so dropped-protocol counters remain accurate.
- For DINO, send NetShift's deterministic `generate_hwid` value in `X-HWID`, keep only supported VLESS, use each parent configuration's `remarks` as its display name, and always exclude LTE-labelled groups.
- Apply `dino_youtube_no_ads_only` only in DINO mode. It keeps parent configurations labelled `YT без рекламы`; LTE exclusion remains mandatory, and the effective minimum is one node for this deliberately small subset.
- Never expose DINO HWID, source URLs, or generated outbound credentials in LuCI, status, logs, tests, or reports.
- Enforce `min_nodes` before replacing a working feed.
- Do not weaken filtering merely to make a refresh pass.

## Transactional Settings

Treat UCI options, the private source URL, and the runtime settings snapshot as one logical transaction:

- validate the complete pending JSON before changing state;
- reject symlinked pending/config files and invalid scalar types;
- back up all three states using root-only temporary files;
- clear UCI staged changes and restore every previous state after any application failure;
- consume pending settings only after copying them into private working storage;
- leave no transaction temporary files after success or rollback;
- never expose the stored URL to LuCI.

When changing this path, extend `tests/behavior-save-settings.sh` with a failure injection that proves state remains unchanged.

## Router Deployment

Only deploy when authorized SSH access is already configured. Discover the router target from the user's environment without printing SSH configuration or identity paths.

Before mutation:

1. Perform read-only status and health checks.
2. Create a root-only backup outside `/tmp` for every file being replaced and any state the operation may mutate.
3. Record and verify SHA-256 checksums for the backup.
4. Validate the local script and calculate its expected hash.

Deploy scripts through a private temporary directory, then:

- copy to a temporary file beside the destination;
- set `root:root` and the intended mode;
- run syntax validation;
- atomically rename into place;
- confirm the deployed hash equals the local hash;
- remove staging files.

For changes that can disrupt routing, use a bounded rollback guard or watchdog. Disarm and remove it only after all checks pass. Do not leave rollback markers or temporary init scripts enabled.

## Post-Deployment Verification

Verify all applicable invariants without displaying secrets:

- adapter status reports success;
- persistent and runtime feeds match byte-for-byte;
- candidate and active node counts match the intended policy;
- disallowed protocols and transports count as zero in the active config;
- loopback feed returns HTTP `200`;
- the legacy LAN feed returns `404`;
- no wildcard listener exists on the private feed port;
- exactly one adapter refresh cron entry exists;
- no direct NetShift subscription cron entry exists;
- no process retains the adapter update lock;
- no transaction backup or pending files remain;
- local and deployed script hashes match.

Run router health checks after refresh or NetShift changes:

```text
sing-box configuration validation
NetShift proxy check
NetShift sing-box service check
NetShift nftables rules check
router DNS lookup through the local resolver
outbound HTTPS request
```

Report only pass/fail results and safe counts.

## DNS Safety

DNS changes can create a startup dependency loop: DNS detoured through `main-out` may fail before URLTest selects a healthy outbound, preventing health checks from recovering.

- Treat direct DNS as a stability workaround, not automatically as the preferred privacy state.
- Do not change `dns_via_outbound`, bootstrap DNS, DoH, or DoT without backing up NetShift UCI and planning rollback.
- After DNS changes, verify router DNS, proxy health, URLTest/outbound health, nftables, and HTTPS.
- Explain the privacy/stability tradeoff explicitly without claiming that direct DNS is leak-free.

## Troubleshooting Order

Use the least disruptive sequence:

1. Read adapter status and safe node counters.
2. Validate the persistent and runtime feed structure without printing node details.
3. Validate active sing-box configuration and protocol counts.
4. Check loopback/LAN HTTP behavior and listener bindings.
5. Check NetShift proxy, service, nftables, DNS, and HTTPS health.
6. Inspect filtered logs for error classes, redacting addresses and credentials.
7. Refresh the adapter only if read-only checks justify it.
8. Restart NetShift only when refresh or configuration validation cannot recover state.

Avoid rebooting solely to test script changes unless boot ordering, runtime feed restoration, or init behavior changed.

## Completion Report

Summarize:

- what changed and why;
- local tests executed;
- backup and rollback readiness;
- deployed hash match;
- private-feed isolation;
- accepted and rejected protocol counts;
- lock and schedule state;
- sing-box, NetShift, nftables, DNS, and HTTPS health;
- any remaining operational risk, especially credential rotation or DNS privacy tradeoffs.

Do not include complete URLs, credentials, node addresses, or sensitive file contents.
