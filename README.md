# rpi-awg

AmneziaWG3.1 gateway на Raspberry Pi5 в существующем Docker-проекте. Репозиторий: https://github.com/thelie/rpi-awg . На Pi используется `/home/thelie/rpi-awg`; отдельный native-клиент или параллельная установка не создавались.

16.11.2026 проект обновлён и подключён к собственному Hostkey, домашний роутер направлен через Pi. Правила сопровождения и статус — [AGENTS.md](AGENTS.md). [Рабочий результат, проверки и откат](docs/hostkey-2026-11-16.md), [оставшиеся задачи](Tasks.md).

С 17 декабря AdGuard на GL.iNet обращается к двум экземплярам Unbound на Pi. [Основной резолвер](docs/dns-hybrid-2026-12-17.md) использует Cloudflare и Google по DNS-over-TLS через VPN с резервной рекурсией. При переходе шлюза на прямой выход остаётся собственная рекурсия. [Прямой резолвер](docs/unbound-ipset-2026-12-17.md) обслуживает исключения и обновляет ipset по TTL без промежуточного dnsmasq на Pi.

## Текущая схема

[Настройки кеша, мониторинг и прогрев](docs/cache-2026-12-17.md) работают в обоих экземплярах Unbound.

- PiEthernet192.168.8.145, Wi-Fi192.168.8.148; LAN-router192.168.8.1.
- AWG3.1: `10.203.77.2` → Hostkey `151.245.216.130:585/UDP`, MTU1280.
- Контейнер `awg-client`, `network_mode:host`, NET_ADMIN, `/dev/net/tun`, restartunless-stopped.
- На Pi приоритетный default route черезawg0, metric5. Прежние default routes Ethernet100/Wi-Fi600 сохранены; endpoint закреплён черезLANgateway.
- Доменные исключения на порту 5354 обрабатывает прямой Unbound. Исключения идут напрямую через mark100/table100; остальной трафик Pi идёт в VPN.
- GL-AXT1800 направляет домашний LAN через Pi: резервации обоих адресов Pi, DHCP-исключения для самого Pi, отдельная routing table 51821 для клиентов и AdGuard DNS/bypass. [Настройки, проверки и откат роутера](docs/router-gateway-2026-11-16.md).
- Существующие Docker/Homebridge/Plex/Samba/Tailscale сохранены. IPv6 на Pi был отключён до обновления; глобальные sysctl этим обновлением не менялись.

## SSH на Hostkey

Из домашней сети используйте `ssh smm-proxy`. Pi направляет TCP 22 из `LAN_SUBNET` через eth0 к `VPN_ENDPOINT_IP` напрямую с меткой 100. Адрес SSH-клиента для сервера будет публичным адресом провайдера. При смене VPN endpoint правило изменится вместе с ним. На Pi для пересоздания контейнера подготовлен образ `rpi-awg:20261218a-lan-ssh`. [Проверка и откат](docs/vpn-update-2026-12-18.md#ssh-из-домашней-сети).

## Переключение при отказе VPN

На Pi под пользователем `thelie` доступны четыре команды.

| Команда | Действие |
| --- | --- |
| `~/scripts/vpn.sh status` | Режим, правила LAN и Pi, последняя HTTPS-проверка, ping, возраст handshake, DNS, последние переключения и статистика |
| `~/scripts/vpn.sh history` | Последние 40 интервалов и доступность VPN и активного канала за 1, 7 и 30 суток |
| `~/scripts/vpn.sh direct` | Принудительный прямой выход до команды `auto`. Выбор сохраняется после перезагрузки |
| `~/scripts/vpn.sh auto` | Автоматическое переключение с ожиданием стабильного VPN перед возвратом |

Таймер запускается через 20 секунд после загрузки и через 3 секунды после завершения каждого цикла. Три HTTPS-пробы через awg0 выполняются параллельно с общим лимитом 2 секунды. Достаточно одного ответа HTTP 2xx или 3xx с проверенным сертификатом. После двух неудач в следующем цикле дополнительно проверяется прямой выход через eth0. После третьего сбоя подряд шлюз переключается только при успешной проверке провайдера. Обычно это занимает около 15 секунд с учётом фазы таймера и времени выполнения. Если оба пути недоступны, сохраняется текущий маршрут. При исправном VPN `ISP NOT CHECKED` означает, что прямую проверку пропустили.

Для возврата требуются 30 секунд успешных проверок подряд. При третьем автоматическом переходе на прямой выход за 10 минут ожидание увеличивается до 5 минут для этого отказа. Активные соединения могут потребовать переподключения. Во время прямого выхода сайты видят IP провайдера, трафик и DNS могут идти вне VPN. При отказе самого Pi этот механизм не поможет.

[Установка, диагностика, ограничения статистики и откат](docs/failover-2026-12-16.md). [Предыдущие исправления и проверка восстановления](docs/failover-2026-12-15.md#исправления-p0).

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
scripts/failover_monitor.py  # Parallel HTTPS, recovery policy and history
scripts/rpi-awg-failover.{service,timer}  # Host systemd units
scripts/entrypoint.sh   # Tunnel, routes, ipset creation, watchdog
scripts/firewall.sh     # Only RPI_AWG_* chains
scripts/routing.sh      # Only owned routes/rule10000; preserve original defaults
scripts/postup.sh
scripts/dnsmasq.conf    # Bypass domain list for rpi-awg-map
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

[18 декабря](docs/vpn-update-2026-12-18.md) после отката клиента и смены IP сервера сеть автоматически вернулась в VPN в 13:18:35 по Екатеринбургу. Образ отката `rpi-awg:20261218a-rollback`, ID sha256:590b91f91f27f3cd60b3ecab99e3d439bf996a84e244c56ff9f01bed05cba6cc. Старый образ сохранён. Профиль AWG2 не совместим с новыми параметрами AWG3.1: использовать выданный собственным Hostkey профиль.

## Проверки и управление

```bash
docker compose ps
docker compose logs --tail 30
docker exec awg-client awg show awg0 latest-handshakes | cut -f2
docker exec awg-client ping -c1 -W3 -I awg0 10.203.77.1
curl --max-time 15 https://api.ipify.org
```

При выходе через VPN ожидается IP 151.245.216.130. PING_TARGET=10.203.77.1 соответствует текущему серверу. Healthcheck30секунд использует эту переменную, watchdog сохраняет прежнюю схему проверки интерфейса/handshake/ping и полного перезапуска.

Для проверок HTTPS routing.sh сохраняет прямые маршруты к 8.8.8.8 и 1.1.1.1. На Pi порт 5353 занят mDNS/Homebridge. Для 5354 нужны rpi-awg-direct-dns и rpi-awg-map.

`docker compose stop` выключает VPN/его kill switch и восстанавливает исходные маршруты самого Pi. Это не гарантирует прямой доступ домашних клиентов: на роутере сохраняются правила отправки через Pi; для возврата прежней схемы нужен [откат роутера](docs/router-gateway-2026-11-16.md#снимки-и-откат). В аварии только туннеля работающий gateway блокирует прямой немаркированный трафик. Поведение остановленного контейнера не считать fail-closed. [Перезагрузка Pi и автозапуск VPN проверены 12.12.2026](docs/security-2026-12-12.md). Перезагрузка роутера не проверена.

## Изолированный regression test

Никогда не запускать firewall-тест с `--network=host` или непосредственно на хосте. Он создаёт тестовые canary-цепочки в своей network namespace.

```bash
bash tests/routing_metric.sh
docker run --cap-add NET_ADMIN --network bridge \
  -e RPI_AWG_ISOLATED_TEST=1 \
  -v "$PWD/tests:/tests:ro" --entrypoint /bin/bash \
  rpi-awg:20261218a-lan-ssh /tests/firewall_isolation.sh
```

Проверяется повторный apply/cleanup, сохранность чужих filter/nat/mangle chains и политик, наличиеDROPдля неразрешённого direct traffic и отсутствие дублированных hooks. Packet/byte counters исключены из сравнения, сами правила и политики сравниваются точно. Живой туннель и kill switch дополнительно проверены в отдельном Docker namespace перед рабочим переносом.


## Проверка DHCP без изменения аренд

Только на настроенном Linux Pi, с root: `sudo python3 tests/dhcp_inform_check.py`. Скрипт отправляет DHCPINFORM и проверяет, что Ethernet/Wi-Fi Pi получают gateway .1, а обычный клиент — .145; DNS во всех ответах должен быть .1. Он не выделяет, не продлевает и не освобождает аренды.
