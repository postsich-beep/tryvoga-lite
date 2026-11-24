#!/usr/bin/env bash
# Перевіряє Telegram-канали з переліку: чи існує канал, як він називається, скільки
# має підписників і чи показує дописи у вебперегляді (t.me/s/<канал>).
# Друкує лише назву й лічильники; дописи не зберігаються.
# Запуск: tools/feed/check_channels.sh канал1 канал2 ...
set -u
AGENT="Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Mobile Safari/537.36"
for handle in "$@"; do
  page=$(curl -sS -m 30 -L -A "$AGENT" -w '\n__CODE__%{http_code} %{url_effective}' "https://t.me/s/$handle" || true)
  code=$(printf '%s' "$page" | sed -n 's/^__CODE__//p')
  title=$(printf '%s' "$page" | grep -o '<meta property="og:title" content="[^"]*"' | head -n 1 | sed 's/.*content="//; s/"$//')
  subs=$(printf '%s' "$page" | grep -o '<span class="counter_value">[^<]*</span> <span class="counter_type">subscribers' | head -n 1 | sed 's/<[^>]*>//g; s/ subscribers//')
  posts=$(printf '%s' "$page" | grep -o 'tgme_widget_message_wrap' | wc -l)
  echo "$handle | $code | назва: ${title:-?} | підписників: ${subs:-?} | дописів у вебперегляді: $posts"
  sleep 2
done
