#!/usr/bin/env bash
# Hutred: письма (подтверждение почты, сброс пароля) и страница «почта подтверждена».
#
#   curl -fsSL https://raw.githubusercontent.com/whenuknowmeuseemeshine/hutred/main/server/home-mail.sh -o home-mail.sh
#   sudo bash home-mail.sh
#
# Нужен ящик с паролем приложения (Яндекс: id.yandex.ru → Безопасность →
# Пароли приложений → Почта). Пароль вводится здесь, на сервере.
set -euo pipefail
CONF=/etc/hutred
SB=/opt/hutred/supabase
WEB=/opt/hutred/web
REPO="https://raw.githubusercontent.com/whenuknowmeuseemeshine/hutred/main/server"

step() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mXX  %s\033[0m\n' "$*"; exit 1; }
[ "$(id -u)" -eq 0 ] || die "Запусти через sudo"
[ -f "$SB/.env" ] || die "Сначала свой Supabase: sudo bash home-supabase.sh"
DOMAIN=$(cat "$CONF/domain")
ask() { local a; read -r -p "$1 " a </dev/tty || true; printf '%s' "$a" | tr -d '\r\n\t '; }
setenv() {
  python3 - "$SB/.env" "$1" "$2" <<'PY'
import sys
p, k, v = sys.argv[1:]
lines = open(p).read().rstrip("\n").split("\n")
out, done = [], False
for l in lines:
    if l.startswith(k + "="):
        out.append(f"{k}={v}"); done = True
    else:
        out.append(l)
if not done:
    out.append(f"{k}={v}")
open(p, "w").write("\n".join(out) + "\n")
PY
}
getenv() { grep "^$1=" "$SB/.env" | head -n1 | cut -d= -f2-; }

# ---------------------------------------------------------------- 1. Страница и шаблоны
step "1/4 Страница «почта подтверждена» и шаблоны писем"
mkdir -p "$WEB/mail"
curl -fsSL "$REPO/web/auth-done.html" -o /tmp/auth-done.html
sed "s|__ANON_KEY__|$(getenv ANON_KEY)|" /tmp/auth-done.html > "$WEB/auth-done.html"
for f in confirm recovery email_change magic_link; do
  curl -fsSL "$REPO/web/mail/$f.html" -o "$WEB/mail/$f.html"
done
chmod -R a+rX "$WEB"
ufw allow from 172.16.0.0/12 to any port 8089 proto tcp comment 'mail templates for docker' >/dev/null
echo "Готово: https://$DOMAIN/auth-done"

# ---------------------------------------------------------------- 2. Ящик
step "2/4 Почтовый ящик, с которого уходят письма"
OLD_USER=$(getenv SMTP_USER)
case "$OLD_USER" in fake_mail_user|"") OLD_USER="";; esac
if [ -n "$OLD_USER" ]; then
  EMAIL=$(ask "Почта (Enter — оставить $OLD_USER):"); EMAIL=${EMAIL:-$OLD_USER}
else
  EMAIL=$(ask "Почта, например hutred.app@yandex.ru:")
fi
case "$EMAIL" in *@*.*) ;; *) die "Это не похоже на почту";; esac
case "${EMAIL##*@}" in
  yandex.ru|ya.ru|yandex.com) HOST=smtp.yandex.ru;;
  mail.ru|bk.ru|inbox.ru|list.ru) HOST=smtp.mail.ru;;
  gmail.com) HOST=smtp.gmail.com;;
  *) HOST=$(ask "SMTP-сервер для ${EMAIL##*@} (например smtp.${EMAIL##*@}):");;
esac
echo "Пароль приложения для $EMAIL (на экране не покажется; Enter — оставить прежний):"
read -r -s -p "> " PASS </dev/tty || true; echo
PASS=$(printf '%s' "$PASS" | tr -d '\r\n\t ')
if [ -z "$PASS" ]; then
  PASS=$(getenv SMTP_PASS)
  [ -n "$PASS" ] && [ "$PASS" != "fake_mail_password" ] || die "Пароль не введён"
fi

setenv SMTP_HOST "$HOST"
setenv SMTP_PORT 465
setenv SMTP_USER "$EMAIL"
setenv SMTP_PASS "$PASS"
setenv SMTP_ADMIN_EMAIL "$EMAIL"
setenv SMTP_SENDER_NAME Hutred
setenv ENABLE_EMAIL_AUTOCONFIRM false
# Все ссылки из писем — на страницу сервера (работает на любом устройстве,
# даже где Hutred не установлен).
setenv SITE_URL "https://$DOMAIN/auth-done"
setenv ADDITIONAL_REDIRECT_URLS ""
chmod 600 "$SB/.env"
echo "Ящик: $EMAIL через $HOST:465"

# ---------------------------------------------------------------- 3. Применяем
step "3/4 Перезапуск входа (Auth) и адреса"
curl -fsSL "$REPO/tools/compose-override.sh" -o /opt/hutred/compose-override.sh
bash /opt/hutred/compose-override.sh
curl -fsSL "$REPO/tools/write-caddy.sh" -o /opt/hutred/write-caddy.sh
bash /opt/hutred/write-caddy.sh
(cd "$SB" && docker compose up -d auth >/dev/null)
sleep 5
docker ps --format '{{.Names}} {{.Status}}' | grep supabase-auth || die "Auth не запустился"

# ---------------------------------------------------------------- 4. Проверка
step "4/4 Проверка"
TO=$(ask "Куда прислать тестовое письмо «сброс пароля»? (почта твоего аккаунта Hutred, Enter — пропустить):")
if [ -n "$TO" ]; then
  ANON=$(getenv ANON_KEY)
  CODE=$(curl -s -o /tmp/recover.out -w '%{http_code}' -m 30 --resolve "$DOMAIN:443:127.0.0.1" \
    -H "apikey: $ANON" -H "Content-Type: application/json" \
    -d "{\"email\":\"$TO\"}" "https://$DOMAIN/auth/v1/recover" || true)
  if [ "$CODE" = "200" ]; then
    echo "Сервер принял ✓ — проверь ящик $TO (и «Спам»). Ссылка из письма откроет страницу нового пароля."
  else
    warn "Ответ $CODE: $(head -c 300 /tmp/recover.out)"
  fi
  sleep 3
  docker logs supabase-auth --since 1m 2>&1 | grep -iE 'smtp|mail|535|auth' | grep -iE 'error|fail' | tail -5 | cut -c1-250 || true
fi

step "Готово!"
echo "  Новые аккаунты теперь подтверждают почту письмом."
echo "  Ссылки из писем ведут на https://$DOMAIN/auth-done"
