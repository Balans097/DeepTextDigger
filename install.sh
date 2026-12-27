#!/bin/sh
# Установка Deep Text Digger в домашний каталог пользователя (root не нужен).
#
#   ./install.sh               собрать и установить (или обновить)
#   ./install.sh --no-build    установить уже собранный ./DTD
#   ./install.sh --uninstall   удалить программу (настройки и индекс остаются)
#
# Что и куда ставится (DATA = $XDG_DATA_HOME, обычно ~/.local/share):
#   DATA/DTD/                                  бинарник и значки интерфейса
#   ~/.local/bin/DTD                           ссылка для запуска из терминала
#   DATA/applications/<appId>.desktop          пункт меню GNOME
#   DATA/icons/hicolor/scalable/apps/<appId>.svg   значок приложения
#
# <appId> берётся из src/config.nim, менять его нужно только там.
set -eu

fail() { echo "Ошибка: $*" >&2; exit 1; }

mode=build
case "${1:-}" in
  "")          ;;
  --no-build)  mode=nobuild ;;
  --uninstall) mode=uninstall ;;
  -h|--help)   sed -n '2,/^set -eu/{/^#/s/^# \{0,1\}//p}' "$0"; exit 0 ;;
  *)           fail "неизвестный параметр: $1 (см. $0 --help)" ;;
esac

[ "$(id -u)" -ne 0 ] || fail "не запускайте через sudo: установка идёт в ваш домашний каталог."

cd "$(dirname "$0")"

data="${XDG_DATA_HOME:-$HOME/.local/share}"
dest="$data/DTD"
bin="$HOME/.local/bin"
apps="$data/applications"
theme="$data/icons/hicolor"
icons="$theme/scalable/apps"

# Удалить пункты меню и значки этой программы, в том числе под прежними ID.
# Чужие файлы не трогаются: проверяется, что Exec указывает на нашу установку.
remove_entries() {
  for f in "$apps/DTD.desktop" "$apps"/*.DeepTextDigger.desktop; do
    [ -f "$f" ] || continue
    grep -qF "$dest/DTD" "$f" || continue
    id="$(basename "$f" .desktop)"
    rm -f "$f" "$icons/$id.svg"
  done
}

# Сообщить GNOME об изменении значков.
refresh_icons() {
  [ -d "$theme" ] || return 0
  touch "$theme"
  if [ -f "$theme/icon-theme.cache" ] && command -v gtk4-update-icon-cache >/dev/null 2>&1; then
    gtk4-update-icon-cache -f -t "$theme" || true
  fi
}

if [ "$mode" = uninstall ]; then
  remove_entries
  if [ "$(readlink "$bin/DTD" 2>/dev/null || true)" = "$dest/DTD" ]; then
    rm -f "$bin/DTD"
  fi
  rm -rf "$dest"
  refresh_icons
  echo "Программа удалена. Настройки и индекс сохранены:"
  echo "  ${XDG_CONFIG_HOME:-$HOME/.config}/DeepTextDigger"
  echo "  $data/DeepTextDigger"
  exit 0
fi

app_id="$(sed -n 's/^[[:space:]]*appId\*[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' src/config.nim)"
[ -n "$app_id" ] || fail "не удалось прочитать appId из src/config.nim."

# По умолчанию всегда собираем заново, чтобы не установить устаревший бинарник.
if [ "$mode" = build ]; then
  ./build.sh || fail "сборка не удалась, установка отменена."
fi
[ -x ./DTD ] || fail "нет ./DTD, запустите без --no-build."
grep -qaF "$app_id" DTD || fail "./DTD собран с другим appId (не $app_id), пересоберите."

mkdir -p "$dest" "$bin" "$apps" "$icons"
remove_entries

# Через временный файл и mv: обновление работает, даже если программа запущена.
cp DTD "$dest/DTD.new"
chmod 755 "$dest/DTD.new"
mv -f "$dest/DTD.new" "$dest/DTD"
rm -rf "$dest/icons"
cp -r icons "$dest/icons"
ln -sfn "$dest/DTD" "$bin/DTD"
cp icons/logo.svg "$icons/$app_id.svg"

cat > "$apps/$app_id.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=Deep Text Digger
GenericName=Full-text book search
GenericName[ru]=Полнотекстовый поиск по книгам
Comment=Index huge book collections and search inside them
Comment[ru]=Индексация больших собраний книг и поиск по их тексту
Keywords=search;index;book;library;
Keywords[ru]=поиск;индекс;книги;библиотека;
Exec="$dest/DTD"
TryExec=$dest/DTD
Icon=$app_id
Terminal=false
StartupNotify=true
StartupWMClass=$app_id
Categories=Utility;TextTools;
DESK
refresh_icons

if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "$apps/$app_id.desktop" || echo "Внимание: замечания к .desktop-файлу (см. выше)." >&2
fi

# Необязательные программы для чтения отдельных форматов.
for need in pdftotext:poppler-utils djvutxt:djvulibre; do
  command -v "${need%:*}" >/dev/null 2>&1 ||
    echo "Совет: нет ${need%:*}, установите пакет ${need#*:}."
done
case ":$PATH:" in
  *":$bin:"*) ;;
  *) echo "Совет: $bin нет в PATH, команда DTD в терминале не найдётся." ;;
esac

echo "Готово ($app_id). Если DTD был открыт, закройте его и запустите снова."
