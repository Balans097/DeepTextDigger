#!/bin/sh
# Сборка Deep Text Digger (бинарник DTD).
#
# Что нужно заранее:
#   * nim >= 2.0 (бэкенд C++), gtk4-devel, xapian-core-devel, pkgconf;
#   * ваши библиотеки libXapian, TextProcessing, libGTK4 — они должны находиться
#     через глобальный nim.cfg (строки --path), как у вас и настроено;
#   * пакеты nimble: zippy, htmlparser — скрипт поставит их сам, если их нет.
# Во время работы желательны: poppler-utils (pdf), djvulibre (djvu),
# antiword или catdoc (doc), unrtf (rtf). Для zip/epub/docx/odt ничего не нужно.
cd "$(dirname "$0")" || exit 1

fail() { echo "Ошибка: $*" >&2; exit 1; }

command -v nim >/dev/null 2>&1 || fail "не найден nim (нужен >= 2.0)."
command -v pkg-config >/dev/null 2>&1 || fail "не найден pkg-config (pkgconf)."
pkg-config --exists gtk4 || fail "не найдены заголовки GTK4 (Fedora: sudo dnf install gtk4-devel)."
pkg-config --exists xapian-core || fail "не найден Xapian (Fedora: sudo dnf install xapian-core-devel)."

# Пакеты nimble, которые нужны TextProcessing.nim.
for pkg in zippy htmlparser; do
  if ! nimble path "$pkg" >/dev/null 2>&1; then
    echo "Ставлю пакет nimble: $pkg ..."
    nimble install -y "$pkg" || fail "не удалось установить $pkg (nimble install $pkg)."
  fi
done

# Ваши библиотеки: пробный модуль в пустом каталоге, чтобы проверялся именно
# глобальный nim.cfg, а не настройки проекта.
probe="$(mktemp -d)"
trap 'rm -rf "$probe"' EXIT
printf 'import libXapian, TextProcessing, libGTK4\n' > "$probe/probe.nim"
if ! (cd "$probe" && nim check --backend:cpp --hints:off --warnings:off probe.nim >"$probe/log" 2>&1); then
  cat "$probe/log" >&2
  fail "модули libXapian / TextProcessing / libGTK4 не найдены через nim.cfg.
Добавьте в ~/.config/nim/nim.cfg строки --path на их каталоги:
  libXapian      https://github.com/Balans097/libXapian   (каталог src)
  libGTK4        https://github.com/Balans097/libGTK4
  TextProcessing (ваш репозиторий)"
fi

nim cpp -d:release -o:DTD main.nim
