#!/usr/bin/env bash
# Hutred: дополнения к docker-compose Supabase (docker-compose.hutred.yml).
#  - функции ходят в интернет через VLESS (если xray запущен);
#  - Auth берёт русские шаблоны писем с Caddy (если они установлены).
# Запускают home-fixups.sh и home-mail.sh. После — docker compose up -d.
set -euo pipefail
SB=/opt/hutred/supabase
OUT=$SB/docker-compose.hutred.yml
MAIL=http://host.docker.internal:8089

{
  echo "# Создано server/tools/compose-override.sh — не править руками."
  echo "services:"
  if systemctl is-active -q xray; then
    cat <<'Y'
  functions:
    extra_hosts:
      - "host.docker.internal:host-gateway"
    environment:
      HTTP_PROXY: http://host.docker.internal:10810
      HTTPS_PROXY: http://host.docker.internal:10810
      NO_PROXY: api-gw,kong,envoy,db,auth,rest,storage,realtime,meta,studio,imgproxy,supavisor,localhost,127.0.0.1
Y
  fi
  # Своё хранилище без облачных лимитов: файлы до 200 МБ.
  cat <<'Y'
  storage:
    environment:
      FILE_SIZE_LIMIT: 209715200
Y
  if [ -d /opt/hutred/web/mail ]; then
    cat <<Y
  auth:
    extra_hosts:
      - "host.docker.internal:host-gateway"
    environment:
      GOTRUE_MAILER_TEMPLATES_CONFIRMATION: $MAIL/confirm.html
      GOTRUE_MAILER_TEMPLATES_RECOVERY: $MAIL/recovery.html
      GOTRUE_MAILER_TEMPLATES_EMAIL_CHANGE: $MAIL/email_change.html
      GOTRUE_MAILER_TEMPLATES_MAGIC_LINK: $MAIL/magic_link.html
      GOTRUE_MAILER_SUBJECTS_CONFIRMATION: "Подтвердите почту в Hutred"
      GOTRUE_MAILER_SUBJECTS_RECOVERY: "Сброс пароля Hutred"
      GOTRUE_MAILER_SUBJECTS_EMAIL_CHANGE: "Смена почты в Hutred"
      GOTRUE_MAILER_SUBJECTS_MAGIC_LINK: "Вход в Hutred"
Y
  fi
} > "$OUT"

CF=$(grep '^COMPOSE_FILE=' "$SB/.env" | cut -d= -f2- || true)
[ -n "$CF" ] || CF=docker-compose.yml
case ":$CF:" in *:docker-compose.hutred.yml:*) ;; *)
  sed -i '/^COMPOSE_FILE=/d' "$SB/.env"
  echo "COMPOSE_FILE=$CF:docker-compose.hutred.yml" >> "$SB/.env" ;;
esac
(cd "$SB" && docker compose config -q)
