# OpenWrt NetShift Adapter

**English** | [Русский](#русский)

A small OpenWrt helper for using provider subscriptions with [NetShift](https://github.com/yandexru45/netshift) when the original subscription contains nodes that NetShift or the standard OpenWrt `sing-box` package cannot use directly.

The project contains:

- a shell adapter that downloads a private provider subscription;
- filters unsupported, placeholder, or double-route nodes;
- adds readable country-based node names where possible;
- converts the remaining nodes through NetShift's own `normalize_subscription_to_singbox` helper;
- writes a private clean subscription for NetShift outside the main web root;
- exposes a LuCI page under **Services → Happ Adapter**;
- shows update status such as `last_update=ok`, node counts, and dropped XHTTP nodes;
- hides the saved subscription URL in LuCI and only provides a blank replacement field.

No real subscription URLs, tokens, UUIDs, passwords, or provider credentials are included in this repository. A small static denylist may contain server addresses that are intentionally documented as non-secret filtering data.

## Why this exists

Some mobile VPN providers expose real nodes only to their own app or to a specific User-Agent. Their raw subscription may also contain transports unsupported by the standard OpenWrt `sing-box` package, for example XHTTP / split HTTP. NetShift can work well with supported nodes, but a direct subscription import may fail, produce red LuCI errors, or leave no valid nodes after validation.

This adapter sits between the provider and NetShift:

```text
Provider subscription → adapter → private storage → loopback-only uhttpd → NetShift
```

NetShift then uses the local URL:

```text
http://127.0.0.1:9080/main-clean.json
```

## Current capabilities

- Input: exCash and DINO JSON subscriptions with `outbounds`, plus PhantomFlow URI-list and base64 URI-list subscriptions.
- DINO mode keeps only `vless` outbounds and uses each parent configuration's provider-supplied `remarks` as the node name, matching the country labels shown by Happ.
- DINO mode drops nodes whose parent configuration remarks or outbound tag/name/remarks contains `LTE` (case-insensitive), including the provider's LTE bypass groups.
- Optional DINO-only **YouTube ad-free nodes only** mode keeps configurations whose original Happ name contains `YT без рекламы`; LTE bypass nodes remain excluded.
- The DINO YouTube-only subset intentionally uses an effective minimum of one node, so a configured general `min_nodes` value does not reject the currently small provider-defined group.
- DINO mode ignores `gemini_only`; the Gemini restriction is not applied to DINO sources.
- DINO requests use NetShift's deterministic router HWID in the required `X-HWID` header; the value is never exposed through LuCI or status output.
- Supported protocols after filtering:
  - `vless`
  - `trojan`
  - `shadowsocks`
- Unsupported transports dropped by default:
  - `xhttp`
  - `splithttp`
- Optional country/name mapping from `/etc/netshift-happ-name-map.json`.
- Double-route nodes with names like `Russia / Germany` are dropped.
- New or unmapped nodes get country-based names when the country can be inferred from hostname/IP prefixes.
- Readable names are re-applied after NetShift normalization, so they remain visible in the generated sing-box subscription.
- Last-valid-source cache: if a later provider download returns a placeholder or invalid response, the adapter can reuse the last valid downloaded source instead of breaking the existing NetShift output.
- Last-known-good clean feed in `/etc/netshift-happ-adapter/main-clean.json`, committed only after NetShift accepts it and restored to private runtime storage after reboot.
- A dedicated `uhttpd` instance bound only to `127.0.0.1:9080`; generated credentials are never placed under `/www`.
- Restrictive permissions, per-run temporary directories, atomic publication, and a shared lock for cron and LuCI refreshes. The served runtime copy is `0644` because this OpenWrt `uhttpd` rejects stricter static-file modes, but its root-owned document directory is `0700`; persistent feeds, provider caches, URLs, and temporary files remain `0600`.
- One adapter-managed hourly cron job. The adapter marks NetShift's native subscription schedule as adapter-managed and removes only the redundant direct `netshift subscription_update` entry, so a provider refresh and NetShift import always run as one locked fail-closed pipeline.
- LuCI status page and manual refresh button.
- Transactional LuCI settings updates: UCI options, the private source URL, and the non-secret runtime snapshot are restored together if any save step fails.

## Not supported yet

- Clash YAML subscriptions.
- Automatic installation as an `.ipk` / `.apk` package.

Those formats can be added later, but the current version intentionally mirrors the tested OpenWrt/NetShift setup.

## Tests

Run the static security assertions and the isolated behavioral fault-injection suite:

```sh
sh tests/security-check.sh
sh tests/behavior-save-settings.sh
sh tests/dino-filter.sh
```

The settings behavioral suite requires `bubblewrap`. It executes the real adapter entrypoint in a temporary mount namespace and verifies transactional rollback for malformed settings, UCI failures, secret and snapshot publication failures, unsafe symlinks, schedule reconciliation failures, and lock contention. The sanitized DINO fixture executes the exact embedded jq filter and verifies parent `remarks` naming, mandatory LTE/XHTTP removal, the optional YouTube subset, and isolation from PhantomFlow. Tests do not access the provider or the host's OpenWrt configuration.

## Requirements

Tested on OpenWrt 25.x with NetShift 0.9.6 and standard `sing-box` 1.12.17. NetShift 0.9.6 was still the latest official NetShift release when this compatibility matrix was verified on August 22, 2026.

Required packages:

```sh
apk add curl jq uhttpd
```

You also need NetShift and LuCI installed and working. The adapter requires `flock`; it is provided by BusyBox on the tested image. PhantomFlow base64 subscriptions require a `base64` command; it is also provided by BusyBox on the tested image. Install equivalent packages if your build omits either applet.

## Installation

Copy files from `files/` to the same paths on the router:

```sh
cp files/usr/lib/netshift-happ-adapter.sh /usr/lib/netshift-happ-adapter.sh
chmod 0755 /usr/lib/netshift-happ-adapter.sh

cp files/etc/init.d/netshift-happ-feed /etc/init.d/netshift-happ-feed
chmod 0755 /etc/init.d/netshift-happ-feed

cp files/usr/share/luci/menu.d/luci-app-netshift-happ-adapter.json /usr/share/luci/menu.d/
cp files/usr/share/rpcd/acl.d/luci-app-netshift-happ-adapter.json /usr/share/rpcd/acl.d/
mkdir -p /www/luci-static/resources/view/netshift
cp files/www/luci-static/resources/view/netshift/happ-adapter.js /www/luci-static/resources/view/netshift/happ-adapter.js
```

Create the UCI config from the example:

```sh
cp files/etc/config/netshift_happ_adapter.example /etc/config/netshift_happ_adapter
vi /etc/config/netshift_happ_adapter
```

Enable the private feed service:

```sh
/etc/init.d/netshift-happ-feed enable
/etc/init.d/netshift-happ-feed start
```

On an existing installation that still serves `/www/netshift-happ/main-clean.json`, migrate the already working feed without contacting the provider:

```sh
/usr/lib/netshift-happ-adapter.sh migrate
```

The migration validates the existing feed, serves and byte-checks it over loopback, switches NetShift, runs `subscription_update`, and removes the public copy only after NetShift accepts the private feed.

Set the provider URL through the blank password-style **New source URL** field in LuCI. The adapter stores it as `/etc/netshift-happ-adapter/source.url` with mode `0600`, outside UCI/rpcd. Existing installations with `option source_url` are migrated automatically on the first update. Do not commit real subscription URLs to Git.

### DINO settings

- Select **DINO** as the provider to enable its provider-specific policy.
- DINO always keeps only supported VLESS nodes, removes XHTTP/splitHTTP, and excludes all configurations whose provider label contains `LTE`.
- Enable **YouTube ad-free nodes only** to retain only DINO configurations whose original Happ label contains `YT без рекламы`.
- The YouTube option is displayed only for DINO and has no effect on exCash or PhantomFlow.
- `gemini_only` is ignored for DINO.
- DINO requests use NetShift's deterministic router HWID through a root-only curl configuration; the HWID and source URL are not exposed in LuCI or status output.

Reload LuCI services and clear LuCI caches:

```sh
rm -f /tmp/luci-indexcache /tmp/luci-modulecache/* /tmp/luci-sessions/*
/etc/init.d/rpcd reload
/etc/init.d/uhttpd reload
```

Open LuCI:

```text
Services → Happ Adapter
```

## Configure NetShift

Point NetShift to the local generated subscription:

```text
http://127.0.0.1:9080/main-clean.json
```

Example UCI snippet:

```text
config section 'main'
    option connection_type 'proxy'
    option proxy_config_type 'subscription'
    option subscription_url 'http://127.0.0.1:9080/main-clean.json'
    option subscription_user_agent 'Happ/1.0'
    option subscription_format_preference 'xray'
```

## Automatic updates

The adapter installs and maintains one hourly cron job automatically. It removes only the redundant direct `netshift subscription_update` job, preserving unrelated cron entries, so provider download, validation, publication, and NetShift import remain one locked pipeline.

Run `/usr/lib/netshift-happ-adapter.sh init` to reconcile the schedule without refreshing the provider feed.

## Status values

The adapter writes an atomic private status file at `/tmp/run/netshift-happ-adapter/status`.

Common values:

```text
last_update=ok
provider_mode=dino
source_nodes=291
kept_nodes=35
dropped_nodes=256
dropped_xhttp=25
dropped_double_route=3
dropped_lte=31
dropped_dino_youtube_filter=10
gemini_only=0
dino_youtube_no_ads_only=1
required_min_nodes=1
output_path=/tmp/run/netshift-happ-feed/main-clean.json
persistent_output=/etc/netshift-happ-adapter/main-clean.json
feed_url=http://127.0.0.1:9080/main-clean.json
netshift_update=ok
updated_at=...
```

Meaning:

- `last_update=ok` — clean subscription was generated successfully.
- `source_nodes` — nodes found in the source subscription.
- `kept_nodes` — nodes kept after filtering and normalization.
- `dropped_nodes` — nodes removed by filtering or unsupported by NetShift/sing-box.
- `dropped_xhttp` — nodes using XHTTP/split HTTP, unsupported by the standard OpenWrt `sing-box` package.
- `dropped_double_route` — nodes removed because their mapped name contains a double-route chain.
- `dropped_lte` — DINO VLESS nodes removed because the provider configuration or outbound label contains `LTE`.
- `dropped_dino_youtube_filter` — otherwise eligible DINO VLESS nodes removed by the optional YouTube ad-free filter.
- `gemini_only` — `1` when the adapter keeps only VLESS Reality TCP nodes that match the Gemini-working pattern, excluding known bad exit IPs.
- `dino_youtube_no_ads_only` — `1` when the DINO-only `YT без рекламы` subset is enabled.
- `required_min_nodes` — effective safety threshold used for the current refresh; restrictive Gemini and DINO YouTube-only modes use `1`.

Failure values include:

- `invalid_json`
- `filter_failed`
- `normalize_failed`
- `too_few_nodes`
- `migration_feed_missing`
- `migration_listener_failed`
- `migration_netshift_failed`
- `migration_schedule_failed`
- `schedule_failed`

## Security notes

- The saved subscription URL is intentionally hidden in LuCI.
- The LuCI page has a blank password-style `New source URL` field. It only replaces the saved URL when a new value is entered.
- Settings submitted by LuCI are validated before application and committed transactionally. A failed UCI commit, secret publication, or runtime snapshot update restores the previous settings and source URL.
- Secret-bearing directories are root-owned `0700`. The served runtime feed is `0644` inside its non-traversable `0700` document directory; persistent feeds, provider caches, URLs, and temporary files are `0600`. The feed server binds only to IPv4 loopback.
- `output_path`, `status_path`, and `name_map_path` are fixed by the root script and are not editable through LuCI.
- After NetShift accepts the new loopback feed, the adapter removes the legacy `/www/netshift-happ/main-clean.json` and old secret-bearing `/tmp` artifacts.
- Do not publish real subscription URLs, tokens, node UUIDs, passwords, private keys, public keys, short IDs, server hostnames, or generated subscription files.
- Treat `/etc/netshift-happ-adapter/` as sensitive and keep it readable only by root.

---

# Русский

Небольшой помощник для OpenWrt, который позволяет использовать подписки провайдеров с [NetShift](https://github.com/yandexru45/netshift), когда исходная подписка напрямую не подходит NetShift или стандартному OpenWrt-пакету `sing-box`.

В проекте есть:

- shell-адаптер, который скачивает приватную подписку провайдера;
- фильтрует неподдерживаемые, заглушечные или двойные узлы;
- добавляет понятные названия стран там, где это можно определить;
- прогоняет оставшиеся узлы через штатный NetShift-хелпер `normalize_subscription_to_singbox`;
- записывает приватную очищенную подписку для NetShift вне основного webroot;
- добавляет LuCI-страницу **Services → Happ Adapter**;
- показывает статус обновления: `last_update=ok`, количество узлов, сколько отброшено XHTTP и т.д.;
- скрывает сохранённую ссылку подписки в LuCI и даёт только пустое поле для замены ссылки.

В репозитории нет реальных ссылок подписок, токенов, UUID, паролей или credentials провайдера. Небольшой статический denylist может содержать адреса серверов, которые намеренно считаются несекретными данными фильтрации.

## Зачем это нужно

Некоторые VPN-провайдеры отдают реальные узлы только своему приложению или только при определённом User-Agent. Также в подписке могут быть транспорты, которые стандартный `sing-box` из OpenWrt не поддерживает, например XHTTP / split HTTP. NetShift может нормально работать с совместимыми узлами, но прямой импорт такой подписки может падать, показывать красные ошибки в LuCI или оставлять ноль валидных узлов.

Адаптер стоит между провайдером и NetShift:

```text
Подписка провайдера → адаптер → приватное хранилище → loopback-only uhttpd → NetShift
```

А NetShift использует локальную ссылку:

```text
http://127.0.0.1:9080/main-clean.json
```

## Что сейчас умеет

- Входные форматы: JSON-подписки exCash и DINO с `outbounds`, а также URI-list и base64 URI-list подписки PhantomFlow.
- Режим DINO оставляет только outbounds `vless` и использует провайдерское поле `remarks` родительской конфигурации как имя узла, сохраняя названия стран из Happ.
- Режим DINO отбрасывает узлы, где в `remarks` родительской конфигурации или tag/name/remarks outbound встречается `LTE` без учёта регистра, включая группы обхода LTE.
- Дополнительная галочка DINO **Только ноды YouTube без рекламы** оставляет конфигурации, в исходном названии Happ которых есть `YT без рекламы`; LTE-обходы при этом по-прежнему исключаются.
- Для намеренно небольшой DINO-группы YouTube применяется эффективный минимум в одну ноду, поэтому общий `min_nodes` не блокирует корректный небольшой результат.
- Режим DINO игнорирует `gemini_only`; ограничение Gemini к DINO-источникам не применяется.
- Для запросов DINO используется детерминированный HWID роутера из NetShift в обязательном заголовке `X-HWID`; значение не выводится в LuCI или статус.
- Поддерживаемые протоколы после фильтрации:
  - `vless`
  - `trojan`
  - `shadowsocks`
- По умолчанию отбрасываются неподдерживаемые транспорты:
  - `xhttp`
  - `splithttp`
- Опциональная карта названий/стран из `/etc/netshift-happ-name-map.json`.
- Двойные узлы с названиями вроде `Russia / Germany` отбрасываются.
- Новые или неизвестные узлы получают названия со страной, если страну можно определить по hostname/IP-префиксу.
- Понятные названия повторно применяются после нормализации NetShift, поэтому остаются видны в сгенерированной sing-box-подписке.
- Кэш последнего валидного источника: если провайдер позже вернул заглушку или невалидный ответ, адаптер может использовать последний валидный скачанный источник и не ломать уже рабочий вывод NetShift.
- Последний рабочий очищенный feed хранится в `/etc/netshift-happ-adapter/main-clean.json`, фиксируется только после успешного импорта NetShift и восстанавливается в приватный runtime-каталог после перезагрузки.
- Отдельный `uhttpd` слушает только `127.0.0.1:9080`; сгенерированные credentials больше не попадают в `/www`.
- Строгие права, отдельный временный каталог на каждый запуск, атомарная публикация и общий lock для cron/LuCI. Runtime-копия feed имеет `0644`, потому что `uhttpd` этой сборки отказывает статическим файлам с более строгими правами, но её root-owned docroot имеет `0700`; persistent feed, provider cache, URL и временные файлы остаются `0600`.
- Одно часовое cron-задание под управлением адаптера. Адаптер помечает native-расписание подписки NetShift как управляемое адаптером и удаляет только лишнюю прямую строку `netshift subscription_update`, поэтому обновление провайдера и импорт NetShift всегда выполняются одним locked fail-closed pipeline.
- LuCI-страница со статусом и кнопкой ручного обновления.

## Что пока не поддерживается

- Clash YAML подписки.
- Автоматическая установка как `.ipk` / `.apk` пакет.

Эти форматы можно добавить позже, но текущая версия специально отражает уже проверенный OpenWrt/NetShift-сценарий.

## Требования

Проверялось на OpenWrt 25.x с NetShift 0.9.6 и стандартным `sing-box` 1.12.17. На момент повторной проверки 22 августа 2026 года NetShift 0.9.6 оставался последним официальным релизом NetShift.

Нужные пакеты:

```sh
apk add curl jq uhttpd
```

Также нужны уже установленные и рабочие NetShift и LuCI. Адаптеру нужна команда `flock`; на протестированной прошивке она входит в BusyBox. Для base64-подписок PhantomFlow нужна команда `base64`, которая на протестированной прошивке также входит в BusyBox. Если в вашей сборке какого-либо applet нет, установите эквивалентный пакет.

## Установка

Скопируйте файлы из `files/` в такие же пути на роутере:

```sh
cp files/usr/lib/netshift-happ-adapter.sh /usr/lib/netshift-happ-adapter.sh
chmod 0755 /usr/lib/netshift-happ-adapter.sh

cp files/etc/init.d/netshift-happ-feed /etc/init.d/netshift-happ-feed
chmod 0755 /etc/init.d/netshift-happ-feed

cp files/usr/share/luci/menu.d/luci-app-netshift-happ-adapter.json /usr/share/luci/menu.d/
cp files/usr/share/rpcd/acl.d/luci-app-netshift-happ-adapter.json /usr/share/rpcd/acl.d/
mkdir -p /www/luci-static/resources/view/netshift
cp files/www/luci-static/resources/view/netshift/happ-adapter.js /www/luci-static/resources/view/netshift/happ-adapter.js
```

Создайте UCI-конфиг из примера:

```sh
cp files/etc/config/netshift_happ_adapter.example /etc/config/netshift_happ_adapter
vi /etc/config/netshift_happ_adapter
```

Включите приватный feed-сервис:

```sh
/etc/init.d/netshift-happ-feed enable
/etc/init.d/netshift-happ-feed start
```

На существующей установке, где feed ещё доступен как `/www/netshift-happ/main-clean.json`, перенесите уже рабочую копию без обращения к провайдеру:

```sh
/usr/lib/netshift-happ-adapter.sh migrate
```

Миграция проверяет существующий feed, публикует и побайтно проверяет его через loopback, переключает NetShift, запускает `subscription_update` и удаляет публичную копию только после успешного принятия private feed.

Укажите ссылку провайдера через пустое парольное поле **New source URL** в LuCI. Адаптер сохраняет её в `/etc/netshift-happ-adapter/source.url` с правами `0600`, вне UCI/rpcd. На существующей установке `option source_url` автоматически переносится при первом обновлении. Не коммитьте реальные ссылки подписок в Git.

### Настройки DINO

- Выберите провайдера **DINO**, чтобы включить его отдельную политику фильтрации.
- DINO всегда оставляет только поддерживаемые VLESS-ноды, удаляет XHTTP/splitHTTP и исключает все конфигурации, где провайдерское имя содержит `LTE`.
- Галочка **YouTube ad-free nodes only** оставляет только DINO-конфигурации, в исходном названии Happ которых есть `YT без рекламы`.
- Галочка показывается только для DINO и не влияет на exCash или PhantomFlow.
- Настройка `gemini_only` для DINO игнорируется.
- DINO получает детерминированный HWID роутера через root-only curl-конфигурацию; HWID и ссылка подписки не выводятся в LuCI или статус.

Перезагрузите LuCI-сервисы и очистите кэш LuCI:

```sh
rm -f /tmp/luci-indexcache /tmp/luci-modulecache/* /tmp/luci-sessions/*
/etc/init.d/rpcd reload
/etc/init.d/uhttpd reload
```

Откройте LuCI:

```text
Services → Happ Adapter
```

## Настройка NetShift

В NetShift нужно указать локальную сгенерированную подписку:

```text
http://127.0.0.1:9080/main-clean.json
```

Пример UCI:

```text
config section 'main'
    option connection_type 'proxy'
    option proxy_config_type 'subscription'
    option subscription_url 'http://127.0.0.1:9080/main-clean.json'
    option subscription_user_agent 'Happ/1.0'
    option subscription_format_preference 'xray'
```

## Автоматические обновления

Адаптер автоматически устанавливает и поддерживает одно часовое cron-задание. Он удаляет только лишнюю прямую строку `netshift subscription_update`, сохраняя посторонние cron-задания, поэтому загрузка провайдера, валидация, публикация и импорт NetShift остаются единым locked pipeline.

Команда `/usr/lib/netshift-happ-adapter.sh init` сверяет расписание без обновления feed провайдера.

## Статусы

Адаптер атомарно пишет приватный статус в `/tmp/run/netshift-happ-adapter/status`.

Пример успешного статуса:

```text
last_update=ok
provider_mode=dino
source_nodes=291
kept_nodes=35
dropped_nodes=256
dropped_xhttp=25
dropped_double_route=3
dropped_lte=31
dropped_dino_youtube_filter=10
gemini_only=0
dino_youtube_no_ads_only=1
required_min_nodes=1
output_path=/tmp/run/netshift-happ-feed/main-clean.json
persistent_output=/etc/netshift-happ-adapter/main-clean.json
feed_url=http://127.0.0.1:9080/main-clean.json
netshift_update=ok
updated_at=...
```

Значение строк:

- `last_update=ok` — очищенная подписка успешно сгенерирована.
- `source_nodes` — сколько узлов было в исходной подписке.
- `kept_nodes` — сколько узлов осталось после фильтрации и нормализации.
- `dropped_nodes` — сколько узлов отброшено.
- `dropped_xhttp` — сколько узлов использовали XHTTP/split HTTP, который не поддерживается стандартным OpenWrt `sing-box`.
- `dropped_double_route` — сколько узлов отброшено из-за названий с цепочкой double-route.
- `dropped_lte` — сколько DINO VLESS-нод исключено из-за `LTE` в имени конфигурации или outbound.
- `dropped_dino_youtube_filter` — сколько подходящих DINO VLESS-нод исключено опциональным фильтром YouTube без рекламы.
- `gemini_only` — `1`, если адаптер оставляет только VLESS Reality TCP-ноды с паттерном, похожим на рабочий для Gemini, исключая известные плохие exit IP/ASN-группы.
- `dino_youtube_no_ads_only` — `1`, если включена DINO-галочка `YT без рекламы`.
- `required_min_nodes` — фактический минимальный порог текущего обновления; ограниченные режимы Gemini и DINO YouTube используют значение `1`.

Возможные ошибки:

- `invalid_json`
- `filter_failed`
- `normalize_failed`
- `too_few_nodes`
- `migration_feed_missing`
- `migration_listener_failed`
- `migration_netshift_failed`
- `migration_schedule_failed`
- `schedule_failed`

## Безопасность

- Сохранённая ссылка подписки специально не показывается в LuCI.
- На LuCI-странице есть пустое парольное поле `New source URL`. Оно заменяет сохранённую ссылку только если туда введено новое значение.
- Настройки из LuCI проверяются до применения и сохраняются транзакционно. При ошибке UCI, записи секрета или runtime snapshot адаптер восстанавливает прежние настройки и URL.
- Секретные каталоги принадлежат root и имеют `0700`. Runtime feed имеет `0644` внутри непроходимого docroot `0700`; persistent feed, provider cache, URL и временные файлы имеют `0600`. HTTP listener привязан только к IPv4 loopback.
- `output_path`, `status_path` и `name_map_path` фиксированы root-скриптом и не редактируются через LuCI.
- После успешного импорта нового loopback feed адаптер удаляет старый `/www/netshift-happ/main-clean.json` и старые секретные артефакты из `/tmp`.
- Не публикуйте реальные ссылки подписок, токены, UUID узлов, пароли, приватные ключи, public key, short ID, адреса серверов или сгенерированные файлы подписок.
- Считайте `/etc/netshift-happ-adapter/` чувствительным и оставляйте доступ только root.
