# GL-AXT1800 → Pi → Hostkey — 16.11.2026

По поручению Максима настроен домашний роутер GL-AXT1800 v4.8.3. Изменения применены 03:45 Екатеринбург через авторизованный LuCI UCI с `rollback=true`, timeout 180 s; после проверки доступа, DHCP и установленных маршрутов подтверждены. AdGuard DNS сохранён после отдельного успешного штатного upstream test. Пароли, ключи, ACL, прошивка, LAN IP и WAN default не менялись.

## Рабочая схема

Домашние устройства → Pi 192.168.8.145 → AWG3.1 → Hostkey 212.69.85.74. Существующие аренды со шлюзом .1 направляются через Pi правилом роутера; новые DHCP-ответы предлагают шлюз .145. Переподключать устройства для начала маршрутизации не потребовалось. Собственные VPN устройств могут сохранять свой конечный выход; их настройки не менялись.

- Резервации `rpi_eth`: d8:3a:dd:dc:5b:67 → .145; `rpi_wifi`: d8:3a:dd:dc:5b:69 → .148.
- LAN DHCP: option 3 = 192.168.8.145, option 6 = 192.168.8.1.
- Обе резервации имеют tag `rpi_direct`: для Pi option 3 и 6 = 192.168.8.1. Это исключает собственный адрес Pi в качестве его шлюза после renewal.
- В network добавлены `rpi_eth_direct` (priority 900), `rpi_wifi_direct` (901): source Pi /32, in lan, lookup main. Клиентский `rpi_lan_gateway` (910): source LAN /24, in lan, lookup 51821. В table 51821 — `rpi_gateway_default`, default via .145 / lan. Существующие правила GL-iNet, включая priority 800/table 9910, сохранены.
- Два main-table /32 маршрута `rpi_dns_google` / `rpi_dns_cloudflare`: 8.8.4.4 и 1.0.0.1 via Pi .145. Прежние direct pins Pi 8.8.8.8 / 1.1.1.1 НЕ направлены обратно в Pi: DNS loop отсутствует.
- AdGuard оставлен включённым, Handle Client Requests выключен как раньше. Режим parallel, bootstrap, фильтры и остальные поля сохранены; после reload сравнение формы показало изменение только upstream_dns.
- Default upstream: `https://8.8.4.4/dns-query` и `https://1.0.0.1/dns-query`, те же провайдеры Google/Cloudflare, теперь через Pi/VPN. Literal IP не требует bootstrap resolution для этих upstream.
- Domain-specific upstream к Pi UDP5354 сформирован точно из активных ipset-строк scripts/dnsmasq.conf: ru, captive.apple.com, lenta.com, vk.com, vk.me, vkuseraudio.net, vkuservideo.net, userapi.com, yandex.net, yandex.com, yastatic.net, boosty.to, steampowered.com, steamcontent.com, steamstatic.com, steamusercontent.com, steamgames.com, steam-chat.com, t-ru.org. Фильтрация AdGuard выполняется до upstream. Для автоматического заполнения bypass ipset клиенты должны пользоваться DNS роутера; произвольный клиентский DoH сам по себе этот список не наполняет.

## Проверки

1. Свежие UCI DHCP/network и runtime rules/routes сохранены до изменения; pending changes отсутствовали. 10 операций проверены на копии: прежние опции сохранены, имена/адреса не конфликтуют, прямые DNS pins не замыкаются в цикл.
2. После apply реальные ip rules/routes содержат все запланированные правила. После confirm все 10 операций перечитаны через UCI; pending changes пусты.
3. Реальный клиентский FORWARD eth0→awg0 и awg0→eth0 растёт: 9,367 / 22,566 пакетов (4.1 / 29.4 MB), затем 23,258 / 65,541 (10.3 / 84.0 MB). Это трафик LAN, не только собственные запросы Pi.
4. `tests/dhcp_inform_check.py` отправляет DHCPINFORM и проверяет DHCPACK без allocation/renew/release и без занятия UDP68: Ethernet Pi и Wi-Fi Pi получают gateway .1, обычный незарезервированный test MAC — .145; во всех трёх ответах DNS .1. Проверка выполнена дважды. Первый вариант с обычным UDP bind остановился на Address already in use до отправки; заменён raw packet capture, действующий DHCP client не останавливался.
5. AdGuard сообщил «Указанные серверы DNS работают корректно», после Apply — «DNS-серверы успешно обновлены». Reload подтвердил точное сохранённое значение и неизменность остальных полей. Первая UI fill добавила текст к прежнему; повреждённое поле НЕ сохранялось, исправлено и проверено до Apply.
6. Через DNS роутера api.telegram.org → A, yandex.ru → A и три адреса в bypass_domains; doubleclick.net → 0.0.0.0, фильтрация работает. HTTPS ya.ru = 302; mark100 route к Yandex идёт через table100/.1. HTTPS Telegram = 302, Pi exit = 212.69.85.74, awg-client healthy.
7. Доступ Mac→Pi SSH22, Plex32400 и Homebridge8581 сохранился (HTTP200). Router HTTP200. Mac имеет собственный VPN; bound-en0 curl не смог соединиться и не использован как доказательство конечного exit каждого клиента. Персональный VPN не отключался.

Полные reboot Pi/router и живая остановка домашнего VPN в этой сессии не выполнялись. Изолированные tunnel-failure/kill-switch/full-restart проверки — [предыдущий отчёт](hostkey-2026-11-16.md). Остановка всего awg-client снимает его kill switch; fail-closed после stop не обещается. Автоматический fallback домашних устройств при выключенном Pi не настроен.

## Снимки и откат

Полный pre-change router archive и Pi backup: [инвентарь](../../smm-bot/deploy/home-network-backup-2026-11-16.md). Текущие preimage, scoped plan, rollback operations, UCI final snapshot и DHCP evidence — ignored `data/router-gateway-2026-11-16/`, mode700/600, без session token. Дополнительная копия на Pi: `/home/thelie/rpi-awg/.backups/router-gateway-20261116/`.

При необходимости отката этого этапа, оставляя рабочий VPN Pi:

1. В авторизованном LuCI удалить только созданные этим этапом sections: DHCP rpi_direct, rpi_eth, rpi_wifi; network rpi_eth_direct, rpi_wifi_direct, rpi_gateway_default, rpi_lan_gateway, rpi_dns_google, rpi_dns_cloudflare. У LAN DHCP убрать добавленные option3/option6 (до этапа их не было). Использовать Save & Apply с rollback; не применять посторонние pending changes. Готовый scoped список операций хранится локально в rollback-operations-private.json.
2. AdGuard upstream вернуть к `https://dns.google/dns-query` и `https://cloudflare-dns.com/dns-query`; проверить и применить. Остальные DNS-поля не менять.
3. Устройства, уже получившие .145 как gateway, после возврата DHCP должны переподключиться/обновить аренду, чтобы снова получить .1. Старые leases автоматически не переписываются.
4. Проверить LAN/DNS/WAN, затем подтвердить LuCI apply. Полное восстановление archive — только для той же firmware версии и после просмотра последующих изменений. Старый Docker image с global firewall flush не запускать.

Это изменение домашней сети. Оно не переключает ownership отправителей lead-intercept с Mac на Rust/Pi.
