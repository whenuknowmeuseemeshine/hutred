#!/usr/bin/env bash
# Hutred: общий Caddyfile домашнего сервера. Запускают home-relay.sh,
# home-supabase.sh и home-mail.sh — чтобы ни один не затирал маршруты другого.
set -euo pipefail
DOMAIN=$(cat /etc/hutred/domain)
WEB=/opt/hutred/web

if [ -f /opt/hutred/supabase/.env ]; then REST="127.0.0.1:8000"; else REST="127.0.0.1:8080"; fi

{
  echo "$DOMAIN {"
  cat <<C
	# Посредник Hutred: сервисы для тех, у кого они заблокированы.
	@relay path /r /yt /sc /sign
	handle @relay {
		reverse_proxy 127.0.0.1:8080 {
			flush_interval -1
		}
	}
	handle /health {
		reverse_proxy 127.0.0.1:8080
	}
C
  if [ -f "$WEB/auth-done.html" ]; then
    cat <<C
	# Ссылки из писем: «почта подтверждена», новый пароль.
	handle /auth-done* {
		root * $WEB
		rewrite * /auth-done.html
		header Cache-Control "no-store"
		file_server
	}
C
  fi
  cat <<C
	handle {
		reverse_proxy $REST
	}
}
C
  if [ -d "$WEB/mail" ]; then
    cat <<C

# Шаблоны писем — только для контейнера Auth (снаружи порт закрыт ufw).
http://:8089 {
	root * $WEB/mail
	file_server
}
C
  fi
} > /etc/caddy/Caddyfile.new

caddy validate --config /etc/caddy/Caddyfile.new --adapter caddyfile >/dev/null 2>&1 \
  || { caddy validate --config /etc/caddy/Caddyfile.new --adapter caddyfile; exit 1; }
mv /etc/caddy/Caddyfile.new /etc/caddy/Caddyfile
systemctl reload caddy 2>/dev/null || systemctl restart caddy
