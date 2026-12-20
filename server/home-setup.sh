#!/bin/bash
# Hutred: подготовка домашнего сервера (Ubuntu Server 26.04 LTS), этап 1.
#
# Что делает:
#   1. Обновляет систему и включает автоматические обновления безопасности.
#   2. Ставит нужные программы (Docker, файрвол, защиту SSH и т. д.).
#   3. Готовит большой диск (HDD) под треки, кэш и бэкапы — ФОРМАТИРУЕТ ЕГО,
#      только после подтверждения.
#   4. Включает файрвол и защиту SSH от перебора паролей.
#
# Запуск на сервере:
#   curl -fsSL https://raw.githubusercontent.com/whenuknowmeuseemeshine/hutred/main/server/home-setup.sh -o home-setup.sh
#   sudo bash home-setup.sh
#
# Скрипт можно запускать повторно: то, что уже сделано, он пропустит.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

DATA_LABEL="hutred-data"
DATA_DIR="/srv/hutred"
TZ_NAME="Europe/Saratov"

say()  { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mXX  %s\033[0m\n' "$*"; exit 1; }
# Ответ без пробелов и невидимых символов (терминал Windows может добавить \r).
ask()  { local a; read -r -p "$1 " a </dev/tty; printf '%s' "$a" | tr -d '\r\n\t '; }

[ "$(id -u)" -eq 0 ] || die "Запусти так: sudo bash $0"
USER_NAME="${SUDO_USER:-}"
[ -n "$USER_NAME" ] && [ "$USER_NAME" != root ] || die "Запусти от своего пользователя через sudo, не из-под root"

# ---------------------------------------------------------------- 1. Система
say "1/5 Обновляю систему (несколько минут)"
apt-get update
apt-get -y full-upgrade
apt-get install -y \
  curl ca-certificates gnupg git jq htop ncdu \
  ufw fail2ban unattended-upgrades \
  smartmontools parted e2fsprogs \
  python3 python3-venv python3-pip ffmpeg \
  docker.io
# Compose-плагин в разных версиях Ubuntu называется по-разному — не критично.
apt-get install -y docker-compose-v2 2>/dev/null || apt-get install -y docker-compose-plugin 2>/dev/null || \
  echo "docker compose не поставился — не страшно, поставим позже"
timedatectl set-timezone "$TZ_NAME" || true

# Обновления безопасности ставятся сами, перезагрузка — в 5 утра, если нужна.
cat > /etc/apt/apt.conf.d/52hutred-unattended <<'CONF'
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "05:00";
CONF
systemctl enable --now unattended-upgrades >/dev/null 2>&1 || true

# ---------------------------------------------------------------- 2. Docker
say "2/5 Настраиваю Docker"
# Docker Hub из России открывается не всегда — берём образы через зеркало Google.
mkdir -p /etc/docker
if [ ! -f /etc/docker/daemon.json ]; then
  cat > /etc/docker/daemon.json <<'JSON'
{
  "registry-mirrors": ["https://mirror.gcr.io"],
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
JSON
fi
systemctl enable --now docker
usermod -aG docker "$USER_NAME"

# ---------------------------------------------------------------- 3. HDD
say "3/5 Большой диск под треки и бэкапы"
mkdir -p "$DATA_DIR"
EXISTING=$(blkid -L "$DATA_LABEL" 2>/dev/null || true)
if [ -n "$EXISTING" ]; then
  echo "Диск уже подготовлен ($EXISTING) — форматирование пропускаю."
else
  # Диск, на котором стоит система (через LVM — ищем физический диск).
  ROOT_SRC=$(findmnt -no SOURCE /)
  SYS_DISK=$(lsblk -lnso NAME,TYPE "$ROOT_SRC" | awk '$2=="disk"{print $1}' | tail -n1)
  [ -n "$SYS_DISK" ] || die "Не понял, на каком диске система. Проверь: lsblk"
  # Кандидат: самый большой несистемный, не USB, не съёмный диск.
  CANDIDATE=$(lsblk -dnbo NAME,SIZE,TYPE,TRAN,RM | \
    awk -v sys="$SYS_DISK" '$3=="disk" && $1!=sys && $4!="usb" && $5=="0" {print $2, $1}' | \
    sort -nr | head -n1 | awk '{print $2}')
  [ -n "$CANDIDATE" ] || die "Не нашёл второго диска. Проверь: lsblk"
  DEV="/dev/$CANDIDATE"
  echo
  lsblk -o NAME,SIZE,TYPE,FSTYPE,MODEL,MOUNTPOINTS "$DEV"
  echo
  warn "Диск $DEV будет ПОЛНОСТЬЮ СТЁРТ и отформатирован под Hutred."
  warn "Система стоит на /dev/$SYS_DISK — её это не касается."
  CONFIRM=$(ask "Чтобы продолжить, впиши имя диска ($CANDIDATE):")
  CONFIRM="${CONFIRM#/dev/}"
  CONFIRM="$(printf '%s' "$CONFIRM" | tr '[:upper:]' '[:lower:]')"
  if [ "$CONFIRM" != "$CANDIDATE" ]; then
    die "Отменено — диск не тронут. Получено: '$(printf '%s' "$CONFIRM" | od -An -c | tr -s ' ')', нужно: '$CANDIDATE'"
  fi
  # На случай, если диск где-то подключён.
  umount "${DEV}"?* 2>/dev/null || true
  wipefs -a "$DEV"
  parted -s "$DEV" mklabel gpt mkpart "$DATA_LABEL" ext4 1MiB 100%
  partprobe "$DEV" || true
  udevadm settle
  PART=$(lsblk -lnpo NAME,TYPE "$DEV" | awk '$2=="part"{print $1}' | head -n1)
  [ -n "$PART" ] || die "Раздел не появился — запусти скрипт ещё раз"
  # Резерв для root не нужен: это диск с данными, не системный.
  mkfs.ext4 -F -L "$DATA_LABEL" -m 0 "$PART"
  EXISTING="$PART"
fi
UUID=$(blkid -s UUID -o value "$EXISTING")
if ! grep -q "$UUID" /etc/fstab; then
  # nofail — если диск умрёт, сервер всё равно загрузится.
  echo "UUID=$UUID  $DATA_DIR  ext4  defaults,noatime,nofail  0  2" >> /etc/fstab
fi
systemctl daemon-reload
mountpoint -q "$DATA_DIR" || mount "$DATA_DIR"
mkdir -p "$DATA_DIR"/{tracks,cache,backups,config}
chown -R "$USER_NAME:$USER_NAME" "$DATA_DIR"
df -h "$DATA_DIR"

# ---------------------------------------------------------------- 4. Файрвол
say "4/5 Файрвол"
ufw default deny incoming >/dev/null
ufw default allow outgoing >/dev/null
ufw allow OpenSSH >/dev/null
ufw allow 80/tcp >/dev/null    # HTTPS-сертификат и переадресация на 443
ufw allow 443/tcp >/dev/null   # сам сервер Hutred
ufw --force enable >/dev/null
ufw status verbose

# ---------------------------------------------------------------- 5. SSH
say "5/5 Защита SSH"
# Больше 5 неверных паролей за 10 минут — бан адреса на час.
cat > /etc/fail2ban/jail.d/hutred-sshd.local <<'JAIL'
[sshd]
enabled = true
maxretry = 5
findtime = 10m
bantime = 1h
JAIL
systemctl enable --now fail2ban >/dev/null 2>&1
systemctl restart fail2ban

KEYS="/home/$USER_NAME/.ssh/authorized_keys"
if [ -s "$KEYS" ]; then
  echo "Нашёл ключ для входа ($(wc -l <"$KEYS") шт.)."
  OFF=$(ask "Запретить вход по паролю (только по ключу)? Сначала проверь, что ключ работает! [y/N]:")
  if [ "$OFF" = "y" ] || [ "$OFF" = "Y" ]; then
    cat > /etc/ssh/sshd_config.d/10-hutred.conf <<'SSHD'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
SSHD
    sshd -t && systemctl reload ssh
    echo "Вход по паролю выключен."
  fi
else
  warn "Ключа для входа нет — вход по паролю оставлен. Сделай ключ с компьютера и запусти скрипт ещё раз."
fi

say "Готово!"
cat <<DONE
  Диск для данных:  $DATA_DIR  ($(df -h --output=avail "$DATA_DIR" | tail -n1 | tr -d ' ') свободно)
  Docker:           $(docker --version 2>/dev/null || echo 'не найден')
  Часовой пояс:     $(timedatectl show -p Timezone --value)

  Перезайди по SSH (exit и снова ssh), чтобы Docker работал без sudo.
  Дальше — этап 2: сервисы Hutred.
DONE
