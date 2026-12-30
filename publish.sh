#!/usr/bin/env bash
# Выпуск «Пост А-Групп» одной командой с Mac (Windows-компьютер не нужен):
#   ./publish.sh 1.0.1 "Что изменилось"   — новая версия: поднять номер, тесты, коммит, метка v1.0.1, push;
#                                          GitHub соберёт установщик на Windows (10–15 минут);
#                                          скрипт дождётся его, подпишет и выложит на сервер.
#   ./publish.sh 1.0.1 "…" --min 1.0.1    — то же, обновление обязательное для версий ниже 1.0.1
#   ./publish.sh                          — выложить текущую версию из pubspec.yaml (если её нет на сервере)
#
# Нужно на Mac (уже есть): Flutter, git с доступом к github.com/dmiittry/flutter_post,
#   ~/.agroup-post-update-key — ключ подписи обновлений, ~/.ssh/gsm_deploy — SSH-ключ выкладки.
set -euo pipefail
cd "$(dirname "$0")"

REPO=dmiittry/flutter_post
SIGNING_KEY="$HOME/.agroup-post-update-key"
SSH_KEY="$HOME/.ssh/gsm_deploy"
TARGET=gsm-deploy@109.71.242.5
DEST=/var/www/post-updates
URL=https://agroup14.ru/downloads/post

step() { printf '\n\033[36m==> %s\033[0m\n' "$1"; }
fail() { printf '\n\033[31mОШИБКА: %s\033[0m\n' "$1" >&2; exit 1; }
json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)" 2>/dev/null; }
SSH_OPTS=(-i "$SSH_KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$PWD/tool/deploy_known_hosts")

step 'Проверка'
command -v flutter >/dev/null || fail 'Не найден flutter.'
[ -f "$SIGNING_KEY" ] || fail "Нет ключа подписи $SIGNING_KEY."
[ -f "$SSH_KEY" ] || fail "Нет SSH-ключа $SSH_KEY."
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || fail 'Переключитесь на ветку main: git checkout main'
[ -z "$(git status --porcelain)" ] || fail 'Есть незакоммиченные изменения. Сначала: git add -A && git commit -m "…"'
git pull --ff-only --quiet || fail 'git pull не прошёл — разберитесь с изменениями на GitHub.'

if [ $# -gt 0 ]; then
  dart run tool/bump.dart "$@" | grep -v '^Дальше'
  BUMPED=1
else
  BUMPED=0
fi
VERSION=$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' pubspec.yaml)
TAG="v$VERSION"
EXE="post-agroup-setup-$VERSION.exe"
echo "Версия: $VERSION"

ONLINE=$(curl -fsS "$URL/latest.json?t=$(date +%s)" 2>/dev/null | json "d['version']" || echo '')
echo "На сервере сейчас: ${ONLINE:-нет}"
if [ -n "$ONLINE" ] && [ "$(printf '%s\n%s\n' "$ONLINE" "$VERSION" | sort -V | tail -1)" = "$ONLINE" ]; then
  [ "$BUMPED" = 1 ] && git checkout -- pubspec.yaml lib/core/controller.dart installer/release.json
  fail "Версия $VERSION не новее опубликованной $ONLINE. Укажите новую: ./publish.sh <версия> \"что изменилось\""
fi

if [ "${SKIP_TESTS:-0}" != 1 ]; then
  step 'Анализ кода и тесты'
  # GitHub собирает установщик, только если анализатор не нашёл ни одного замечания, — проверить до отправки метки.
  flutter analyze || fail 'Анализатор нашёл замечания — исправьте и запустите снова (git checkout -- . отменит поднятую версию).'
  flutter test || fail 'Тесты не прошли — исправьте и запустите снова (поднятая версия осталась в файлах: git checkout -- . чтобы отменить).'
fi

step "Отправка на GitHub ($TAG)"
if [ "$BUMPED" = 1 ]; then
  git commit -qam "Версия $VERSION"
fi
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || git tag -a "$TAG" -m "Пост А-Групп $VERSION"
git push -q origin main "$TAG"
echo "Сборка: https://github.com/$REPO/actions"

step 'Ждём установщик с GitHub (обычно 10–15 минут)'
SHA=$(git rev-parse "$TAG^{commit}")
ASSET=""
for i in $(seq 1 90); do
  ASSET=$(curl -fsS "https://api.github.com/repos/$REPO/releases/tags/$TAG" 2>/dev/null \
    | json "next((a['browser_download_url'] for a in d.get('assets', []) if a['name']=='$EXE'), '')" || true)
  [ -n "$ASSET" ] && break
  RUN=$(curl -fsS "https://api.github.com/repos/$REPO/actions/runs?head_sha=$SHA&event=push" 2>/dev/null \
    | json "' '.join((r['head_branch'] or '')+':'+(r['conclusion'] or r['status']) for r in d['workflow_runs'])" || true)
  case " $RUN " in *" $TAG:failure "*|*" $TAG:cancelled "*)
    fail "Сборка на GitHub не прошла: https://github.com/$REPO/actions — исправьте, затем снова ./publish.sh";;
  esac
  printf '\r  прошло %d мин… %s   ' $((i / 2)) "${RUN:-}"
  sleep 20
done
echo
[ -n "$ASSET" ] || fail "Установщик так и не появился: https://github.com/$REPO/releases/tag/$TAG"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# Связь с GitHub бывает нестабильной: HTTP/1.1, повторы и докачка с места обрыва.
curl -fsSL --http1.1 --retry 8 --retry-all-errors --retry-delay 5 -C - -o "$TMP/$EXE" "$ASSET" || fail "Не скачался $ASSET"
echo "Скачан $EXE ($(( $(stat -f%z "$TMP/$EXE") / 1024 / 1024 )) МБ)"

step 'Подпись'
UPDATE_SIGNING_KEY="$(tr -d '\r\n' < "$SIGNING_KEY")" dart run tool/sign_update.dart "$TMP/$EXE" "$VERSION" "$TMP/latest.json"

step 'Выкладка на сервер'
scp -q "${SSH_OPTS[@]}" "$TMP/$EXE" "$TARGET:$DEST/$EXE.part"
scp -q "${SSH_OPTS[@]}" "$TMP/latest.json" "$TARGET:$DEST/latest.json.part"
# Сначала файлы под временными именами, потом переименование: программы не увидят недокачанное.
ssh "${SSH_OPTS[@]}" "$TARGET" "cd $DEST && mv '$EXE.part' '$EXE' && cp '$EXE' post-agroup-setup.exe.part && mv post-agroup-setup.exe.part post-agroup-setup.exe && mv latest.json.part latest.json"

step 'Проверка'
NOW=$(curl -fsS "$URL/latest.json?t=$(date +%s)" | json "d['version']")
[ "$NOW" = "$VERSION" ] || fail "На сервере версия $NOW, ожидалась $VERSION"
printf '\n\033[32mВерсия %s опубликована.\033[0m\n' "$VERSION"
echo "Скачать (всегда последняя): $URL/post-agroup-setup.exe"
echo 'Установленные программы обновятся в течение 6 часов или сразу: Настройки → «Проверить обновления».'
