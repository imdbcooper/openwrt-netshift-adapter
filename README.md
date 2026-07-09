# OpenWrt NetShift Adapter

**English** | [Русский](#русский)

A small OpenWrt helper for using provider subscriptions with [NetShift](https://github.com/yandexru45/netshift) when the original subscription contains nodes that NetShift or the standard OpenWrt `sing-box` package cannot use directly.

The project contains:

- a shell adapter that downloads a private provider subscription;
- filters unsupported, placeholder, or double-route nodes;
- adds readable country-based node names where possible;
- converts the remaining nodes through NetShift's own `normalize_subscription_to_singbox` helper;
- writes a local clean subscription for NetShift;
- exposes a LuCI page under **Services → Happ Adapter**;
- shows update status such as `last_update=ok`, node counts, and dropped XHTTP nodes;
- hides the saved subscription URL in LuCI and only provides a blank replacement field.

No real subscription URLs, tokens, UUIDs, server addresses, passwords, or provider secrets are included in this repository.

## Why this exists

Some mobile VPN providers expose real nodes only to their own app or to a specific User-Agent. Their raw subscription may also contain transports unsupported by the standard OpenWrt `sing-box` package, for example XHTTP / split HTTP. NetShift can work well with supported nodes, but a direct subscription import may fail, produce red LuCI errors, or leave no valid nodes after validation.

This adapter sits between the provider and NetShift:

```text
Provider subscription → adapter → /www/netshift-happ/main-clean.json → NetShift
```

NetShift then uses the local URL:

```text
http://127.0.0.1/netshift-happ/main-clean.json
```

## Current capabilities

- Input: JSON subscription where one or more top-level configs contain `outbounds`.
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
- LuCI status page and manual refresh button.

## Not supported yet

- URI-list subscriptions such as `vless://...`, `trojan://...`, `ss://...`.
- Base64 URI-list subscriptions.
- Clash YAML subscriptions.
- Automatic installation as an `.ipk` / `.apk` package.

Those formats can be added later, but the current version intentionally mirrors the tested OpenWrt/NetShift setup.

## Requirements

Tested on OpenWrt 25.x with NetShift 0.9.5 and standard `sing-box`.

Required packages:

```sh
apk add curl jq
```

You also need NetShift and LuCI installed and working.

## Installation

Copy files from `files/` to the same paths on the router:

```sh
cp files/usr/lib/netshift-happ-adapter.sh /usr/lib/netshift-happ-adapter.sh
chmod 0755 /usr/lib/netshift-happ-adapter.sh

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

Set your real provider URL only on the router:

```text
option source_url 'https://example.com/path/to/your/subscription'
```

Do not commit real subscription URLs to Git.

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
http://127.0.0.1/netshift-happ/main-clean.json
```

Example UCI snippet:

```text
config section 'main'
    option connection_type 'proxy'
    option proxy_config_type 'subscription'
    option subscription_url 'http://127.0.0.1/netshift-happ/main-clean.json'
    option subscription_user_agent 'Happ/1.0'
    option subscription_format_preference 'xray'
```

## Cron example

Run the adapter before NetShift's subscription update:

```sh
7 * * * * /usr/lib/netshift-happ-adapter.sh >/tmp/netshift-happ-adapter.cron.log 2>&1
17 * * * * /usr/bin/netshift subscription_update >/tmp/netshift-subscription-update.log 2>&1
```

## Status values

The adapter writes a status file, usually `/tmp/netshift-happ-adapter.status`.

Common values:

```text
last_update=ok
source_nodes=291
kept_nodes=35
dropped_nodes=256
dropped_xhttp=25
dropped_double_route=3
gemini_only=0
output_path=/www/netshift-happ/main-clean.json
updated_at=...
```

Meaning:

- `last_update=ok` — clean subscription was generated successfully.
- `source_nodes` — nodes found in the source subscription.
- `kept_nodes` — nodes kept after filtering and normalization.
- `dropped_nodes` — nodes removed by filtering or unsupported by NetShift/sing-box.
- `dropped_xhttp` — nodes using XHTTP/split HTTP, unsupported by the standard OpenWrt `sing-box` package.
- `dropped_double_route` — nodes removed because their mapped name contains a double-route chain.
- `gemini_only` — `1` when the adapter keeps only VLESS Reality TCP nodes that match the Gemini-working pattern, excluding known bad exit IPs.

Failure values include:

- `invalid_json`
- `filter_failed`
- `normalize_failed`
- `too_few_nodes`

## Security notes

- The saved subscription URL is intentionally hidden in LuCI.
- The LuCI page has a blank password-style `New source URL` field. It only replaces the saved URL when a new value is entered.
- Do not publish real subscription URLs, tokens, node UUIDs, passwords, private keys, public keys, short IDs, server hostnames, or generated subscription files.
- Treat `/etc/config/netshift_happ_adapter` as sensitive if it contains your real subscription URL.

---

# Русский

Небольшой помощник для OpenWrt, который позволяет использовать подписки провайдеров с [NetShift](https://github.com/yandexru45/netshift), когда исходная подписка напрямую не подходит NetShift или стандартному OpenWrt-пакету `sing-box`.

В проекте есть:

- shell-адаптер, который скачивает приватную подписку провайдера;
- фильтрует неподдерживаемые, заглушечные или двойные узлы;
- добавляет понятные названия стран там, где это можно определить;
- прогоняет оставшиеся узлы через штатный NetShift-хелпер `normalize_subscription_to_singbox`;
- записывает локальную очищенную подписку для NetShift;
- добавляет LuCI-страницу **Services → Happ Adapter**;
- показывает статус обновления: `last_update=ok`, количество узлов, сколько отброшено XHTTP и т.д.;
- скрывает сохранённую ссылку подписки в LuCI и даёт только пустое поле для замены ссылки.

В репозитории нет реальных ссылок подписок, токенов, UUID, адресов серверов, паролей или секретов провайдера.

## Зачем это нужно

Некоторые VPN-провайдеры отдают реальные узлы только своему приложению или только при определённом User-Agent. Также в подписке могут быть транспорты, которые стандартный `sing-box` из OpenWrt не поддерживает, например XHTTP / split HTTP. NetShift может нормально работать с совместимыми узлами, но прямой импорт такой подписки может падать, показывать красные ошибки в LuCI или оставлять ноль валидных узлов.

Адаптер стоит между провайдером и NetShift:

```text
Подписка провайдера → адаптер → /www/netshift-happ/main-clean.json → NetShift
```

А NetShift использует локальную ссылку:

```text
http://127.0.0.1/netshift-happ/main-clean.json
```

## Что сейчас умеет

- Входной формат: JSON-подписка, где один или несколько верхнеуровневых конфигов содержат `outbounds`.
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
- LuCI-страница со статусом и кнопкой ручного обновления.

## Что пока не поддерживается

- URI-list подписки вида `vless://...`, `trojan://...`, `ss://...`.
- Base64 URI-list подписки.
- Clash YAML подписки.
- Автоматическая установка как `.ipk` / `.apk` пакет.

Эти форматы можно добавить позже, но текущая версия специально отражает уже проверенный OpenWrt/NetShift-сценарий.

## Требования

Проверялось на OpenWrt 25.x с NetShift 0.9.5 и стандартным `sing-box`.

Нужные пакеты:

```sh
apk add curl jq
```

Также нужны уже установленные и рабочие NetShift и LuCI.

## Установка

Скопируйте файлы из `files/` в такие же пути на роутере:

```sh
cp files/usr/lib/netshift-happ-adapter.sh /usr/lib/netshift-happ-adapter.sh
chmod 0755 /usr/lib/netshift-happ-adapter.sh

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

Реальную ссылку провайдера указывайте только на роутере:

```text
option source_url 'https://example.com/path/to/your/subscription'
```

Не коммитьте реальные ссылки подписок в Git.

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
http://127.0.0.1/netshift-happ/main-clean.json
```

Пример UCI:

```text
config section 'main'
    option connection_type 'proxy'
    option proxy_config_type 'subscription'
    option subscription_url 'http://127.0.0.1/netshift-happ/main-clean.json'
    option subscription_user_agent 'Happ/1.0'
    option subscription_format_preference 'xray'
```

## Пример cron

Адаптер лучше запускать до штатного обновления подписки NetShift:

```sh
7 * * * * /usr/lib/netshift-happ-adapter.sh >/tmp/netshift-happ-adapter.cron.log 2>&1
17 * * * * /usr/bin/netshift subscription_update >/tmp/netshift-subscription-update.log 2>&1
```

## Статусы

Адаптер пишет статус обычно в `/tmp/netshift-happ-adapter.status`.

Пример успешного статуса:

```text
last_update=ok
source_nodes=291
kept_nodes=35
dropped_nodes=256
dropped_xhttp=25
dropped_double_route=3
gemini_only=0
output_path=/www/netshift-happ/main-clean.json
updated_at=...
```

Значение строк:

- `last_update=ok` — очищенная подписка успешно сгенерирована.
- `source_nodes` — сколько узлов было в исходной подписке.
- `kept_nodes` — сколько узлов осталось после фильтрации и нормализации.
- `dropped_nodes` — сколько узлов отброшено.
- `dropped_xhttp` — сколько узлов использовали XHTTP/split HTTP, который не поддерживается стандартным OpenWrt `sing-box`.
- `dropped_double_route` — сколько узлов отброшено из-за названий с цепочкой double-route.
- `gemini_only` — `1`, если адаптер оставляет только VLESS Reality TCP-ноды с паттерном, похожим на рабочий для Gemini, исключая известные плохие exit IP/ASN-группы.

Возможные ошибки:

- `invalid_json`
- `filter_failed`
- `normalize_failed`
- `too_few_nodes`

## Безопасность

- Сохранённая ссылка подписки специально не показывается в LuCI.
- На LuCI-странице есть пустое парольное поле `New source URL`. Оно заменяет сохранённую ссылку только если туда введено новое значение.
- Не публикуйте реальные ссылки подписок, токены, UUID узлов, пароли, приватные ключи, public key, short ID, адреса серверов или сгенерированные файлы подписок.
- Считайте `/etc/config/netshift_happ_adapter` чувствительным файлом, если в нём есть реальная подписка.
