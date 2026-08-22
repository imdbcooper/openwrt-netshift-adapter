# OpenWrt NetShift Adapter Roadmap

This roadmap evolves the adapter from a proven single-installation integration into a reproducible, maintainable OpenWrt component without weakening its fail-closed behavior.

## Product Direction

The project should remain a focused compatibility and safety layer:

```text
provider subscription -> validation and filtering -> private local feed -> NetShift
```

It should not become a second VPN manager or duplicate NetShift. Its primary promises are:

- unsupported or unwanted nodes never break the active router configuration;
- rejected candidates never replace the last-known-good feed;
- generated credentials never become LAN-accessible;
- settings, upgrades, and provider changes fail closed;
- installation, upgrades, and diagnostics are reproducible.

## Completed Foundation

The following capabilities are implemented. Existing static and settings-focused tests protect part of this foundation; the first roadmap stages add missing boot and refresh behavioral coverage.

- [x] exCash and DINO JSON plus PhantomFlow URI/base64 input modes
- [x] provider-specific protocol and transport filtering
- [x] DINO HWID requests, country labels, LTE exclusion, and optional YouTube ad-free subset
- [x] minimum-node guard and last-valid provider cache
- [x] last-known-good accepted feed
- [x] loopback-only private feed outside `/www`
- [x] persistent feed restoration logic in a dedicated procd service
- [x] atomic publication and shared update lock
- [x] fail-closed NetShift import and rollback
- [x] adapter-owned hourly scheduling
- [x] secret-blind LuCI and restricted rpcd ACL
- [x] transactional LuCI settings with rollback
- [x] static security checks and settings fault-injection tests
- [x] sanitized DINO regression fixture for names, LTE removal, and the optional YouTube subset

## Guiding Priorities

1. Preserve router availability and secret isolation.
2. Make behavior testable before adding new formats or providers.
3. Prefer stable interfaces over provider-specific branches in the main script.
4. Make installation and upgrades reversible.
5. Add observability without exposing node or provider credentials.

## 0.2.1: Boot Continuity Hardening

**Goal:** ensure a valid accepted feed remains available after reboot even when unrelated initialization work fails.

### Work

- [ ] Decouple runtime feed restoration and loopback listener startup from cron/UCI schedule reconciliation.
- [ ] Start the private listener from a valid persistent feed before performing non-essential adapter initialization.
- [ ] Define which initialization failures are fatal to serving the accepted feed and which are reported for later repair.
- [ ] Add boot-oriented fault-injection tests for:
  - missing or invalid persistent feed;
  - valid persistent feed with failed schedule reconciliation;
  - runtime feed publication failure;
  - listener startup failure;
  - stale runtime files after an unclean shutdown.
- [ ] Verify service ordering relative to NetShift and confirm the listener remains loopback-only after recovery.

### Exit Criteria

- A valid persistent feed is restored and served after reboot even if cron or UCI schedule reconciliation fails.
- NetShift never starts against a partially published runtime feed.
- Boot failure tests prove fail-closed behavior for missing or invalid accepted state.
- Schedule repair failure is visible in secret-safe status without taking down an already valid feed.

## 0.3: Provider Pipeline Confidence

**Goal:** make filtering and normalization changes safe to review and release.

### Work

- [ ] Add sanitized fixtures for all three provider modes.
- [ ] Cover valid, malformed, empty, mixed-protocol, XHTTP-only, duplicate-tag, and below-`min_nodes` inputs.
- [ ] Add behavioral tests for download failure, valid cache fallback, invalid cache rejection, listener mismatch, NetShift rejection, persistent publication failure, schedule reconciliation failure, and legacy cleanup failure.
- [ ] Assert provider-specific behavior:
  - PhantomFlow excludes Shadowsocks, Hysteria2, XHTTP, and splitHTTP;
  - PhantomFlow preserves source display names and ignores the exCash name map;
  - exCash retains its existing supported protocol policy;
  - DINO keeps supported VLESS, derives display names from parent remarks, excludes LTE groups, and applies the optional YouTube ad-free subset only when enabled;
  - dropped-node counters are calculated from the raw source.
- [ ] Add semantic candidate validation:
  - non-empty and unique tags;
  - valid server and port fields;
  - valid UUID shape where required;
  - no loopback, unspecified, or multicast destinations;
  - only supported protocol, transport, and security combinations.
- [ ] Run `sing-box check` against the generated candidate before NetShift import when the candidate format permits it.

### Exit Criteria

- Every filter policy has a sanitized regression fixture.
- Every external stage in refresh has at least one injected failure test.
- Invalid candidates cannot reach NetShift or overwrite accepted state.
- Tests run without network access or access to host OpenWrt configuration.

## 0.4: Health and Observability

**Goal:** make support and incident diagnosis possible without reading sensitive state.

### Work

- [ ] Replace or supplement the line-oriented status with a structured JSON status document.
- [ ] Keep separate timestamps for the last attempt and last successful refresh.
- [ ] Add stable stage and error codes.
- [ ] Report safe fields such as:
  - provider mode;
  - source, kept, and dropped counts;
  - cache usage and age;
  - listener verification;
  - NetShift acceptance;
  - persistent commit and schedule reconciliation;
  - stage durations.
- [ ] Add `/usr/lib/netshift-happ-adapter.sh health` with secret-safe checks for:
  - private listener availability;
  - absence of wildcard/private-port LAN listeners;
  - absence of the legacy public feed and LAN endpoint;
  - persistent/runtime feed equality;
  - NetShift feed URL;
  - schedule ownership;
  - lock state;
  - active protocol counts;
  - sing-box, NetShift, nftables, DNS, and HTTPS health.
- [ ] Update LuCI to show stages, last success, cache state, and actionable error descriptions.
- [ ] Ensure status and logs never include URLs, node addresses, UUIDs, passwords, public keys, or short IDs.

### Exit Criteria

- A bug report can include `health` and status output without credential redaction.
- LuCI distinguishes a failed latest attempt from a still-valid last success.
- Stable error codes are documented and covered by tests.

## 0.5: Cache and Credential Lifecycle

**Goal:** prevent indefinite reuse of stale source data and make source replacement fully safe.

### Work

- [ ] Track provider cache creation and last-validation timestamps.
- [ ] Add a configurable maximum provider-cache age with a conservative default.
- [ ] Distinguish provider cache from the accepted persistent feed:
  - an old accepted feed may continue serving;
  - an excessively stale provider cache must not be reprocessed as fresh input.
- [ ] Add `cache_used`, `cache_age_seconds`, and `stale_cache` status fields.
- [ ] Make source URL replacement validate the new provider response before permanently replacing the previous URL.
- [ ] Treat source rotation as an end-to-end transaction across download, filtering, runtime publication, listener verification, NetShift acceptance, persistent commit, schedule reconciliation, and legacy cleanup.
- [ ] Roll back the URL, settings, runtime feed, persistent feed, and NetShift state when any required source-rotation stage fails.
- [ ] Add a secret-safe source fingerprint so operators can confirm rotation without displaying the URL.
- [ ] Document credential rotation and incident response.

### Exit Criteria

- Failed source rotation leaves the previous URL and active feed unchanged.
- Stale provider cache cannot silently masquerade as a successful fresh download.
- Operators can confirm which source revision is active without viewing credentials.

## 0.6: OpenWrt Packaging and Upgrades

**Goal:** replace manual file copying with reproducible installation and rollback.

### Work

- [ ] Add OpenWrt package metadata and build recipes for supported package managers.
- [ ] Declare runtime dependencies explicitly, including `curl`, `jq`, `uhttpd`, CA certificates, and required BusyBox applets.
- [ ] Package the adapter, procd service, UCI example, LuCI assets, rpcd ACL, and menu entry with correct modes.
- [ ] Add a state schema version under `/etc/netshift-happ-adapter/`.
- [ ] Implement explicit, idempotent migrations between state versions.
- [ ] Preserve source URL, accepted feed, provider cache, and user settings during package upgrades.
- [ ] Ensure uninstall does not silently destroy accepted state or credentials; require an explicit purge path.
- [ ] Add compatibility checks for the supported OpenWrt, NetShift, and sing-box versions.
- [ ] Produce checksummed release artifacts and release notes with rollback instructions.

### Exit Criteria

- A clean installation requires no manual file placement.
- Upgrading from the current private-feed architecture preserves working state.
- Failed migration leaves the previous package and feed recoverable.
- Package install, upgrade, remove, and purge paths are tested.

## 0.7: Provider Module Boundary

**Goal:** allow additional providers without turning the main script into provider-specific conditionals.

### Work

- [ ] Define a small provider adapter contract for download, decode, normalize, filtering policy, and raw counters.
- [ ] Move exCash, PhantomFlow, and DINO logic into separate provider modules.
- [ ] Keep locking, private storage, validation, NetShift import, rollback, scheduling, and status in the common core.
- [ ] Validate provider names against a fixed module allowlist; never source arbitrary UCI paths.
- [ ] Add contract tests shared by every provider module.
- [ ] Document the process and security requirements for adding a provider.

### Exit Criteria

- The common pipeline contains no provider-specific parsing logic.
- All three existing providers pass the same contract suite.
- Adding a provider does not require changing transaction, deployment, or private-feed code.

## 0.8: Continuous Integration and Compatibility Matrix

**Goal:** make every release reproducible and detect upstream compatibility breaks early.

### Work

- [ ] Add CI for shell syntax, BusyBox syntax, JSON validation, JavaScript syntax, security assertions, behavioral tests, and whitespace checks.
- [ ] Build package artifacts in CI.
- [ ] Test against sanitized fixtures for every provider module.
- [ ] Test at least two supported NetShift versions or snapshots of their integration surface.
- [ ] Add an upstream compatibility test for every NetShift helper sourced or command invoked by the adapter.
- [ ] Run secret scanning on commits and release artifacts.
- [ ] Generate a release manifest containing versions and artifact checksums.

### Exit Criteria

- Pull requests cannot merge when security, behavior, package, or compatibility tests fail.
- Upstream NetShift API changes fail with a clear compatibility error rather than at refresh time.
- Release artifacts are generated from tagged commits and are independently verifiable.

## 1.0: Supported Stable Release

**Goal:** provide a documented, safely upgradeable release suitable for users beyond the original installation.

### Required Capabilities

- [ ] Reproducible OpenWrt package installation and upgrade.
- [ ] State schema and tested migrations.
- [ ] Provider module contract with exCash, PhantomFlow, and DINO implementations.
- [ ] Sanitized provider fixtures and full refresh fault-injection coverage.
- [ ] Semantic candidate validation.
- [ ] Structured secret-safe status and `health` command.
- [ ] Cache age policy and transactional source rotation.
- [ ] Documented compatibility matrix.
- [ ] CI-built checksummed releases.
- [ ] Recovery, rollback, credential rotation, and DNS privacy documentation.

### Stability Promise

For supported versions, an invalid provider response, unsupported node, failed refresh, failed settings change, failed package migration, or reboot must not expose credentials or replace a working accepted feed.

## Post-1.0 Candidates

Consider these only after the 1.0 reliability work is complete and real user demand exists:

- [ ] Clash YAML input through a well-tested parser.
- [ ] Additional providers implemented through the provider contract.
- [ ] Optional configurable refresh intervals with safe schedule ownership.
- [ ] Exportable redacted diagnostic bundles.
- [ ] Notifications after repeated failures without including sensitive details.
- [ ] A stable integration API coordinated with NetShift upstream.

## Explicit Non-Goals

- Becoming a general VPN client or replacing NetShift.
- Exposing generated feeds to the LAN for convenience.
- Allowing arbitrary root-owned output or module paths through UCI.
- Supporting every subscription format without fixtures and failure tests.
- Automatically rebooting the router as a normal recovery strategy.
- Logging complete provider responses or active proxy configurations.
- Weakening protocol filters to make a provider refresh appear successful.

## Recommended Execution Order

Work in this order unless a production incident changes priorities:

1. Provider fixtures and refresh fault-injection tests.
2. Boot continuity hardening can proceed in parallel, but must finish before packaging.
3. Semantic candidate validation.
4. Structured status and `health` command.
5. Cache age policy and transactional source rotation.
6. State schema and OpenWrt package.
7. Provider module extraction.
8. CI and compatibility matrix.
9. Stable 1.0 release.

Packaging is intentionally scheduled after stronger pipeline tests and a state schema design. This reduces the risk of distributing an installer before upgrade and rollback behavior are well specified.
