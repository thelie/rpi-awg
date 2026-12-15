# rpi-awg

AmneziaWG3.1 gateway на Raspberry Pi5 в существующем Docker-проекте. Репозиторий: https://github.com/thelie/rpi-awg . На Pi используется `/home/thelie/rpi-awg`; отдельный native-клиент или параллельная установка не создавались.

16.11.2026 проект обновлён и подключён к собственному Hostkey, домашний роутер направлен через Pi. Правила сопровождения и статус — [AGENTS.md](AGENTS.md). [Рабочий результат, проверки и откат](docs/hostkey-2026-11-16.md), [оставшиеся задачи](Tasks.md).

## Текущая схема

- PiEthernet192.168.8.145, Wi-Fi192.168.8.148; LAN-router192.168.8.1.
- AWG3.1: `10.203.77.2` → Hostkey212.69.85.74:585/UDP, MTU1280.
- Контейнер `awg-client`, `network_mode:host`, NET_ADMIN, `/dev/net/tun`, restartunless-stopped.
- На Pi приоритетный default route черезawg0, metric5. Прежние default routes Ethernet100/Wi-Fi600 сохранены; endpoint закреплён черезLANgateway.
- Доменные исключения и DNS-прокси5354 перенесены из фактической конфигурации Pi, а не заменены более старой Git-версией. Исключения идут напрямую через mark100/table100; остальной трафик Pi идёт в VPN.
- GL-AXT1800 направляет домашний LAN через Pi: резервации обоих адресов Pi, DHCP-исключения для самого Pi, отдельная routing table 51821 для клиентов и AdGuard DNS/bypass. [Настройки, проверки и откат роутера](docs/router-gateway-2026-11-16.md).
- Существующие Docker/Homebridge/Plex/Samba/Tailscale сохранены. IPv6 на Pi был отключён до обновления; глобальные sysctl этим обновлением не менялись.

## Переключение при отказе VPN

**Известная ошибка от 15 декабря.** На Pi проверка маршрута отклоняет строку с пробелом после `metric 5`. В режиме `auto` шлюз может оставаться на прямом выходе даже при исправном VPN. До исправления проверяйте фактический выход. [Ревью и откат](docs/failover-2026-12-15.md).

На Pi под пользователем `thelie` доступны команды

| Команда | Действие |
| --- | --- |
| `~/scripts/vpn.sh status` | Показывает режим и наличие правил LAN и Pi. Доступность интернета нужно проверять отдельно. |
| `~/scripts/vpn.sh direct` | Включает прямой выход через провайдера до команды `auto`. Выбор сохраняется после перезагрузки. |
| `~/scripts/vpn.sh auto` | Возобновляет автоматические проверки. Для возврата в VPN нужны три успешных цикла подряд. |

В прямом режиме сайты видят IP провайдера. Домашний трафик и запросы DNS могут идти вне VPN. Смена шлюза клиента на адрес роутера сама по себе не отключает правило GL.iNet, которое отправляет трафик через Pi. При отказе самого Pi этот механизм не поможет.

Таймер `rpi-awg-failover.timer` запускает проверку через 20 секунд после загрузки и затем через 5 секунд после завершения каждого цикла. По замыслу после проверки маршрута скрипт последовательно обращается через `awg0` к Wikipedia, Google и Cloudflare. На каждый запрос отведено до 3 секунд. Достаточно одного успешного соединения HTTPS. После трёх неудачных циклов скрипт направляет трафик через таблицу 100. После трёх успешных снимает правила прямого выхода. При смене пути открытые соединения могут оборваться.

Скрипты и таймер устанавливаются на хосте отдельно от Docker. Проверить их работу можно командами

```bash
systemctl status rpi-awg-failover.timer
journalctl -u rpi-awg-failover.service -n 20
sudo cat /run/rpi-awg-failover/count
```

## Файлы

```text
config/awg0.conf       # Private VPN profile; ignored, mode600
.env                   # Private deployment settings; ignored
state/                 # Owned route snapshots; ignored, mode700
.backups/              # Previous files/sources/profile and rollback; ignored
Dockerfile
docker-compose.yml
scripts/vpn.sh          # User command on Pi
scripts/failover.sh     # Host-side route repair and switching
scripts/rpi-awg-failover.{service,timer}  # Host systemd units
scripts/entrypoint.sh   # Tunnel, routes, dnsmasq, watchdog
scripts/firewall.sh     # Only RPI_AWG_* chains
scripts/routing.sh      # Only owned routes/rule10000; preserve original defaults
scripts/postup.sh
scripts/dnsmasq.conf    # Existing domain bypass policy, UDP5354
```

Ключи не коммитить, не печатать конфиг или `.env` в общие логи. `.dockerignore` исключает private config/env/state/backups из build context.

## Сборка

Dockerfile использует Go1.25 и Alpine3.24. Для новой копии репозитория нужны официальные исходники в двух ignored-каталогах. На рабочем Pi они уже обновлены; повторно поверх существующих каталогов команды клонирования не выполнять.

```bash
git clone https://github.com/amnezia-vpn/amneziawg-go amneziawg-go
git -C amneziawg-go checkout b5928efb6ca19f0153958460c3d141f04abc5c2e
git clone https://github.com/amnezia-vpn/amneziawg-tools amneziawg-tools
git -C amneziawg-tools checkout ee0f0a9aa34ff0a0da4b3433b9512781cfe02843
# Back up an existing deployment before replacing its profile/settings.
docker compose build
docker compose config --quiet
docker compose up -d --no-build --pull never
```

Для [обновления 12 декабря](docs/security-2026-12-12.md#vpn-gateway) использовали прежний образ с обновлением пакетов Alpine и заменой routing.sh. Обычная сборка из исходников может дать другой ID. Перед сборкой выберите новый тег, чтобы сохранить проверенный образ.

Текущий образ `rpi-awg:hostkey-3.1-20261212-r3`, ID sha256:1db3cf8679eb6f1bfea2ccffb293c969f35aeeb98ffc66bea4ee7b9556c62743. Старый образ сохранён. Профиль AWG2 не совместим с новыми параметрами AWG3.1: использовать выданный собственным Hostkey профиль.

## Проверки и управление

```bash
docker compose ps
docker compose logs --tail 30
docker exec awg-client awg show awg0 latest-handshakes | cut -f2
docker exec awg-client ping -c1 -W3 -I awg0 10.203.77.1
curl --max-time 15 https://api.ipify.org
```

При выходе через VPN ожидается IP 212.69.85.74. PING_TARGET=10.203.77.1 соответствует текущему серверу. Healthcheck30секунд использует эту переменную, watchdog сохраняет прежнюю схему проверки интерфейса/handshake/ping и полного перезапуска.

DNS-маршруты формируются по фактическим `server=` в dnsmasq.conf. Не направлять upstream dnsmasq обратно вAdGuard, который сам пересылает ему bypass-домены: получитсяDNSloop. Порт5353 занят mDNS/Homebridge, используется5354.

`docker compose stop` выключает VPN/его kill switch и восстанавливает исходные маршруты самого Pi. Это не гарантирует прямой доступ домашних клиентов: на роутере сохраняются правила отправки через Pi; для возврата прежней схемы нужен [откат роутера](docs/router-gateway-2026-11-16.md#снимки-и-откат). В аварии только туннеля работающий gateway блокирует прямой немаркированный трафик. Поведение остановленного контейнера не считать fail-closed. [Перезагрузка Pi и автозапуск VPN проверены 12.12.2026](docs/security-2026-12-12.md). Перезагрузка роутера не проверена.

## Изолированный regression test

Никогда не запускать firewall-тест с `--network=host` или непосредственно на хосте. Он создаёт тестовые canary-цепочки в своей network namespace.

```bash
bash tests/routing_metric.sh
docker run --cap-add NET_ADMIN --network bridge \
  -e RPI_AWG_ISOLATED_TEST=1 \
  -v "$PWD/tests:/tests:ro" --entrypoint /bin/bash \
  rpi-awg:hostkey-3.1-20261212-r3 /tests/firewall_isolation.sh
```

Проверяется повторный apply/cleanup, сохранность чужих filter/nat/mangle chains и политик, наличиеDROPдля неразрешённого direct traffic и отсутствие дублированных hooks. Packet/byte counters исключены из сравнения, сами правила и политики сравниваются точно. Живой туннель и kill switch дополнительно проверены в отдельном Docker namespace перед рабочим переносом.


## Проверка DHCP без изменения аренд

Только на настроенном Linux Pi, с root: `sudo python3 tests/dhcp_inform_check.py`. Скрипт отправляет DHCPINFORM и проверяет, что Ethernet/Wi-Fi Pi получают gateway .1, а обычный клиент — .145; DNS во всех ответах должен быть .1. Он не выделяет, не продлевает и не освобождает аренды.
