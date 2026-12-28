#!/usr/bin/env bash
################################################################
##  Кросс-сборка Deep Text Digger для Windows x64 на Fedora.
##
##  Poppler (pdftotext), DjVuLibre (djvutxt), unrtf и Xapian
##  компонуются статически внутрь DTD.exe. GTK4 и всё, от чего
##  он зависит, кладётся DLL-файлами в libs/.
##
##      ./win/build-windows.sh --deps           # установить пакеты (sudo dnf)
##      SOURCES=~/Загрузки ./win/build-windows.sh
##
##  SOURCES — каталог с архивами:
##      xapian-main.zip  poppler-master.zip
##      djvulibre-*.zip  unrtf-*.zip
##
##  Результат: win/build/DeepTextDigger-windows-x64.zip
##  Повторный запуск не пересобирает готовые библиотеки
##  (чтобы пересобрать — удалите win/build/static).
################################################################
set -euo pipefail

WIN="$(cd "$(dirname "$0")" && pwd)"
APP="$(dirname "$WIN")"
B="${BUILD:-$WIN/build}"
SOURCES="${SOURCES:-$APP/..}"
HOST="${HOST:-x86_64-w64-mingw32}"
SYSROOT="${SYSROOT:-/usr/$HOST/sys-root/mingw}"
CC="${CC:-$HOST-gcc}"
CXX="${CXX:-$HOST-g++}"
AR="${AR:-$HOST-ar}"
LD="${LD:-$HOST-ld}"
RANLIB="${RANLIB:-$HOST-ranlib}"
OBJCOPY="${OBJCOPY:-$HOST-objcopy}"
OBJDUMP="${OBJDUMP:-$HOST-objdump}"
STRIP="${STRIP:-$HOST-strip}"
WINDRES="${WINDRES:-$HOST-windres}"
PKGCONF="${PKGCONF:-$HOST-pkg-config}"
JOBS="${JOBS:-$(nproc)}"
# Тип машины сборки. Ключ --build вместе с --host заставляет configure считать
# сборку кросс-компиляцией. Без него на системе, где .exe запускаются через
# Wine (binfmt_misc), configure решает «cross compiling... no», собирает свои
# вспомогательные программы компилятором MinGW и не может их найти.
BUILDSYS="${BUILDSYS:-$(gcc -dumpmachine)}"
PREFIX="$B/static"          # сюда ставятся статические библиотеки
SRC="$B/src"
OBJ="$B/obj"
DIST="$B/DeepTextDigger"

say()  { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
fail() { echo "Ошибка: $*" >&2; exit 1; }

if [ "${1:-}" = "--deps" ]; then
  exec sudo dnf install \
    nim git bsdtar zip patch make cmake perl tcl autoconf automake libtool gperf \
    gcc gcc-c++ glib2-devel \
    mingw64-gcc mingw64-gcc-c++ mingw64-binutils mingw64-pkg-config \
    mingw64-winpthreads-static \
    mingw64-gtk4 mingw64-librsvg2 mingw64-freetype mingw64-zlib mingw64-win-iconv \
    mingw64-adwaita-icon-theme mingw64-hicolor-icon-theme
fi

for tool in gcc nim git patch cmake make autoreconf perl tclsh bsdtar zip \
            glib-compile-schemas "$CC" "$CXX" "$OBJCOPY" "$WINDRES" "$PKGCONF"; do
  command -v "$tool" >/dev/null || fail "не найдено: $tool (запустите $0 --deps)"
done
"$PKGCONF" --exists gtk4 || fail "не найден GTK4 для MinGW (пакет mingw64-gtk4)"

mkdir -p "$PREFIX" "$SRC" "$OBJ" "$B/tools"

# libGTK4.nim во время компиляции зовёт просто «pkg-config»: подменяем его
# кросс-версией, чтобы не подхватить заголовки и библиотеки Linux.
printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v "$PKGCONF")" > "$B/tools/pkg-config"
chmod +x "$B/tools/pkg-config"

# unpack <имя> <маска архива>: распаковка в $SRC/<имя>. bsdtar читает и zip,
# и tar.gz (архив Poppler бывает tar.gz с расширением .zip).
unpack() {
  [ -d "$SRC/$1" ] && return 0
  local archive
  archive="$(compgen -G "$SOURCES/$2" | head -n1 || true)"
  [ -n "$archive" ] || fail "в $SOURCES нет архива $2"
  rm -rf "$SRC/$1.tmp"
  mkdir -p "$SRC/$1.tmp"
  bsdtar -xf "$archive" -C "$SRC/$1.tmp" --strip-components=1
  mv "$SRC/$1.tmp" "$SRC/$1"
}

# ---------------------------------------------------------------- Xapian
if [ ! -f "$PREFIX/lib/libxapian.a" ]; then
  say "Xapian"
  unpack xapian 'xapian-main*.zip'
  core="$SRC/xapian/xapian-core"
  [ -d "$core" ] || core="$SRC/xapian"
  # Срез из git не содержит configure — создаём его.
  if [ ! -x "$core/configure" ]; then
    ( cd "$core"
      [ -f preautoreconf ] && perl preautoreconf
      autoreconf --install --force )
  fi
  rm -rf "$OBJ/xapian"        # остатки прерванной настройки
  mkdir -p "$OBJ/xapian"
  # ICU (разбиение CJK на слова) отключаем: иначе libxapian.a потребует ещё
  # и библиотек ICU. configure ключа для этого не имеет, поэтому прячем
  # icu-uc от pkg-config.
  printf '#!/bin/sh\ncase "$*" in *icu-uc*) exit 1 ;; esac\nexec "%s" "$@"\n' \
    "$(command -v "$PKGCONF")" > "$B/tools/pkg-config-xapian"
  chmod +x "$B/tools/pkg-config-xapian"
  ( cd "$OBJ/xapian"
    "$core/configure" --build="$BUILDSYS" --host="$HOST" --prefix="$PREFIX" \
      CC_FOR_BUILD=gcc PKG_CONFIG="$B/tools/pkg-config-xapian" \
      --disable-shared --enable-static --disable-documentation \
      --disable-backend-remote --enable-maintainer-mode --disable-werror \
      CC="$CC" CXX="$CXX" AR="$AR" RANLIB="$RANLIB" \
      CPPFLAGS="-I$SYSROOT/include" LDFLAGS="-L$SYSROOT/lib"
    make -j"$JOBS"
    make install )
fi

# ---------------------------------------------------------------- DjVuLibre
if [ ! -f "$PREFIX/lib/libdjvulibre.a" ]; then
  say "DjVuLibre"
  unpack djvu 'djvulibre*.zip'
  rm -rf "$OBJ/djvu"
  mkdir -p "$OBJ/djvu"
  ( cd "$OBJ/djvu"
    [ -f "$SRC/djvu/configure" ] || ( cd "$SRC/djvu" && NOCONFIGURE=1 ./autogen.sh )
    bash "$SRC/djvu/configure" --build="$BUILDSYS" --host="$HOST" --prefix="$PREFIX" \
      --disable-shared --enable-static --disable-desktopfiles --disable-xmltools \
      --without-jpeg --without-tiff \
      CC="$CC" CXX="$CXX" AR="$AR" RANLIB="$RANLIB" \
      CXXFLAGS="-O2 -std=gnu++14 -DDDJVUAPI= -DMINILISPAPI= -DDJVUAPI=" \
      CFLAGS="-O2 -DDDJVUAPI= -DMINILISPAPI= -DDJVUAPI="
    make -C libdjvu -j"$JOBS"
    make -C libdjvu install )
fi

# ---------------------------------------------------------------- Poppler
if [ ! -f "$PREFIX/lib/libpoppler.a" ]; then
  say "Poppler"
  unpack poppler 'poppler*.zip'
  # Для извлечения текста нужны только FreeType и zlib.
  cmake -S "$SRC/poppler" -B "$OBJ/poppler" \
    -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=x86_64 \
    -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" \
    -DCMAKE_RC_COMPILER="$WINDRES" \
    -DCMAKE_FIND_ROOT_PATH="$SYSROOT" -DCMAKE_PREFIX_PATH="$SYSROOT" \
    -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER \
    -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY \
    -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
    -DFONT_CONFIGURATION=win32 -DENABLE_UTILS=OFF -DENABLE_CPP=OFF \
    -DENABLE_GLIB=OFF -DENABLE_GOBJECT_INTROSPECTION=OFF \
    -DENABLE_QT5=OFF -DENABLE_QT6=OFF -DENABLE_BOOST=OFF \
    -DENABLE_LIBOPENJPEG=OFF -DENABLE_LIBJPEG=OFF -DENABLE_LIBPNG=OFF \
    -DENABLE_LCMS=OFF -DENABLE_LIBCURL=OFF -DENABLE_LIBTIFF=OFF \
    -DENABLE_NSS3=OFF -DENABLE_GPGME=OFF -DENABLE_BROTLI=OFF \
    -DENABLE_HARFBUZZ=OFF -DBUILD_MANUAL_TESTS=OFF \
    -DBUILD_GTK_TESTS=OFF -DBUILD_CPP_TESTS=OFF \
    -DCMAKE_DISABLE_FIND_PACKAGE_PNG=ON -DCMAKE_DISABLE_FIND_PACKAGE_JPEG=ON \
    -DCMAKE_DISABLE_FIND_PACKAGE_Cairo=ON
  cmake --build "$OBJ/poppler" --target poppler -j"$JOBS"
  mkdir -p "$PREFIX/lib"
  cp "$OBJ/poppler/libpoppler.a" "$PREFIX/lib/"
fi

# ---------------------------------------------------------------- конвертеры
say "Встроенные pdftotext, djvutxt, unrtf"
unpack poppler 'poppler*.zip'
unpack djvu 'djvulibre*.zip'
unpack unrtf 'unrtf*.zip'
T="$OBJ/tools"
rm -rf "$T"
mkdir -p "$T/pdf" "$T/unrtf"

# pdftotext: копия нужных файлов, чтобы подставить заглушку Win32Console.h.
cp "$SRC/poppler/utils/"{pdftotext.cc,printencodings.cc,printencodings.h,parseargs.cc,parseargs.h} "$T/pdf/"
cp "$WIN/stubs/Win32Console.h" "$T/pdf/"
PINC=(-I"$T/pdf" -I"$SRC/poppler" -I"$SRC/poppler/poppler" -I"$SRC/poppler/goo"
      -I"$OBJ/poppler" -I"$OBJ/poppler/poppler" $("$PKGCONF" --cflags freetype2))
for f in pdftotext printencodings parseargs; do
  extra=""
  [ "$f" = pdftotext ] && extra="-Dmain=dtd_pdftotext_main"
  "$CXX" -std=gnu++23 -O2 -DPOPPLER_STATIC $extra "${PINC[@]}" -c "$T/pdf/$f.cc" -o "$T/$f.o"
done

# djvutxt
"$CXX" -std=gnu++14 -O2 -DHAVE_CONFIG_H -DDDJVUAPI= -DMINILISPAPI= -DDJVUAPI= \
  -Dmain=dtd_djvutxt_main -I"$OBJ/djvu" -I"$SRC/djvu" \
  -c "$SRC/djvu/tools/djvutxt.cpp" -o "$T/djvutxt.o"

# unrtf: все объекты склеиваются в один, наружу виден только dtd_unrtf_main —
# так его внутренние имена не столкнутся с чужими.
( cd "$T/unrtf"
  bash "$SRC/unrtf/configure" --build="$BUILDSYS" --host="$HOST" CC="$CC" LIBS=-liconv \
    CPPFLAGS="-I$SYSROOT/include" LDFLAGS="-L$SYSROOT/lib" >configure.log
  names="$(sed -e ':a;/\\$/{N;s/\\\n//;ba}' "$SRC/unrtf/src/Makefile.am" |
           sed -n 's/^unrtf_SOURCES *=//p' | tr ' \t' '\n\n' | grep '\.c$' |
           grep -vx execdir.c)"
  for c in $names; do
    "$CC" -O2 -std=gnu11 -w -Werror=implicit-function-declaration \
      -include "$WIN/stubs/unrtf_win.h" -DHAVE_CONFIG_H -D__USE_MINGW_ACCESS \
      -DPKGDATADIR='"."' -Dmain=dtd_unrtf_main \
      -I. -I"$SRC/unrtf/src" -idirafter "$SYSROOT/include" -c "$SRC/unrtf/src/$c" -o "${c%.c}.o"
  done
  "$CC" -O2 -c "$WIN/stubs/unrtf_win.c" -o unrtf_win.o
  "$LD" -r ./*.o -o ../unrtf_all.partial
  "$OBJCOPY" --keep-global-symbol=dtd_unrtf_main ../unrtf_all.partial ../unrtf_all.o )

"$CXX" -O2 -c "$WIN/tools.cpp" -o "$T/dispatch.o"
rm -f "$T/libdtdtools.a"
"$AR" rcs "$T/libdtdtools.a" "$T"/{dispatch,pdftotext,printencodings,parseargs,djvutxt,unrtf_all}.o

# ---------------------------------------------------------------- модули Nim
say "Библиотеки Nim"
# fetch <переменная> <репозиторий> <подкаталог>: каталог из переменной
# окружения, а если она не задана — клон репозитория в win/build/deps.
fetch() {
  local var="$1" url="$2" sub="$3" dir
  dir="${!var:-}"
  if [ -z "$dir" ]; then
    local name="${url##*/}"
    [ -d "$B/deps/$name" ] || git clone --depth 1 "$url" "$B/deps/$name"
    dir="$B/deps/$name$sub"
  fi
  [ -d "$dir" ] || fail "нет каталога $dir ($var)"
  printf -v "$var" '%s' "$dir"
}
fetch LIBXAPIAN_DIR      https://github.com/Balans097/libXapian      /src
fetch LIBGTK4_DIR        https://github.com/Balans097/libGTK4        ""
fetch TEXTPROCESSING_DIR https://github.com/Balans097/TextProcessing /src
fetch ZIPPY_DIR          https://github.com/guzba/zippy              /src
fetch HTMLPARSER_DIR     https://github.com/nim-lang/htmlparser      /src

# TextProcessing: правим копию, ваш репозиторий не трогается.
rm -rf "$B/TextProcessing"
cp -r "$TEXTPROCESSING_DIR" "$B/TextProcessing"
patch -d "$B/TextProcessing" -p1 < "$WIN/patches/textprocessing-static.patch" ||
  fail "патч TextProcessing не накладывается (изменился external.nim)"
grep -q dtdStatic "$B/TextProcessing/textprocessing/readers/external.nim" ||
  fail "патч TextProcessing не применился"

# ---------------------------------------------------------------- ресурсы
say "Ресурсы Windows"
cp "$WIN/app.manifest" "$T/"
printf '1 24 "app.manifest"\n' > "$T/dtd.rc"
# Значок exe — если есть rsvg-convert и ImageMagick.
if command -v rsvg-convert >/dev/null && command -v magick >/dev/null; then
  rsvg-convert -w 256 -h 256 "$APP/icons/logo.svg" -o "$T/logo.png"
  magick "$T/logo.png" -define icon:auto-resize=256,64,48,32,16 "$T/dtd.ico"
  printf '2 ICON "dtd.ico"\n' >> "$T/dtd.rc"
fi
( cd "$T" && "$WINDRES" dtd.rc -O coff -o dtd.res.o )

# ---------------------------------------------------------------- DTD.exe
say "DTD.exe и загрузчик"
rm -rf "$DIST"
mkdir -p "$DIST/libs"
export PATH="$B/tools:$PATH"
NIMX=(--skipUserCfg --skipParentCfg --os:windows --cpu:amd64 -d:mingw -d:release
      --gcc.exe:"$CC" --gcc.linkerexe:"$CC"
      --gcc.cpp.exe:"$CXX" --gcc.cpp.linkerexe:"$CXX")

# Порядок важен: сначала конвертеры, затем библиотеки, затем их зависимости.
LINK="-Wl,--start-group $T/libdtdtools.a $PREFIX/lib/libpoppler.a"
LINK="$LINK $PREFIX/lib/libdjvulibre.a $PREFIX/lib/libxapian.a -Wl,--end-group"
LINK="$LINK $("$PKGCONF" --libs freetype2 zlib) -liconv -lrpcrt4 -lws2_32"
LINK="$LINK -lgdi32 -lole32 -luuid -ladvapi32 -lshell32 -lshlwapi $T/dtd.res.o"
LINK="$LINK -static-libgcc -static-libstdc++"

nim cpp "${NIMX[@]}" --app:gui --nimcache:"$OBJ/nim-dtd" \
  --path:"$LIBXAPIAN_DIR" --path:"$LIBGTK4_DIR" --path:"$B/TextProcessing" \
  --path:"$ZIPPY_DIR" --path:"$HTMLPARSER_DIR" \
  -d:dtdStatic -d:unrtfDir="$SRC/unrtf/outputs" \
  --passC:"-I$PREFIX/include" --passL:"-L$PREFIX/lib" --passL:"$LINK" \
  -o:"$DIST/DTD.exe" "$APP/main.nim"

nim c "${NIMX[@]}" --app:gui --nimcache:"$OBJ/nim-launcher" \
  --passL:"$T/dtd.res.o -static" \
  -o:"$DIST/DeepTextDigger.exe" "$WIN/launcher.nim"
"$STRIP" "$DIST/DTD.exe" "$DIST/DeepTextDigger.exe"

# ---------------------------------------------------------------- libs/
say "Библиотеки GTK4 → libs/"
cp -r "$APP/icons" "$DIST/icons"
L="$DIST/libs"

# Помощник GLib для запуска программ («Открыть на странице»).
helper="$SYSROOT/bin/gspawn-win64-helper.exe"
[ -f "$helper" ] && cp "$helper" "$L/" || echo "Внимание: нет $helper"

# Загрузчик SVG для gdk-pixbuf (значки интерфейса).
pix="lib/gdk-pixbuf-2.0/2.10.0/loaders"
mkdir -p "$L/$pix"
find "$SYSROOT/$pix" -maxdepth 1 -iname '*svg*.dll' -exec cp {} "$L/$pix/" \;
compgen -G "$L/$pix/*.dll" >/dev/null || echo "Внимание: нет SVG-загрузчика (mingw64-librsvg2)"

# Схемы настроек (без них падают диалоги GTK) и значки темы.
mkdir -p "$L/share/glib-2.0/schemas" "$L/share/icons"
cp "$SYSROOT"/share/glib-2.0/schemas/*.gschema.xml "$L/share/glib-2.0/schemas/" &&
  glib-compile-schemas "$L/share/glib-2.0/schemas" ||
  echo "Внимание: схемы GSettings не собраны"
for theme in Adwaita hicolor; do
  if [ -d "$SYSROOT/share/icons/$theme" ]; then
    cp -r "$SYSROOT/share/icons/$theme" "$L/share/icons/"
  else
    echo "Внимание: нет темы значков $theme"
  fi
done

# DLL: обход импортов начиная с exe и загрузчиков. Берём всё, что есть в
# MinGW-окружении; остальное — системные библиотеки самой Windows.
declare -A seen=()
queue=("$DIST/DTD.exe")
while IFS= read -r f; do queue+=("$f"); done < <(find "$L" -name '*.dll' -o -name '*.exe')
i=0
while [ "$i" -lt "${#queue[@]}" ]; do
  while IFS= read -r dll; do
    key="${dll,,}"
    [ -n "${seen[$key]:-}" ] && continue
    seen[$key]=system
    found="$(find "$SYSROOT/bin" -maxdepth 1 -iname "$dll" -print -quit)"
    if [ -n "$found" ]; then
      cp "$found" "$L/"
      queue+=("$found")
      seen[$key]=copied
    fi
  done < <("$OBJDUMP" -p "${queue[$i]}" | sed -n 's/^[[:space:]]*DLL Name: //p' | tr -d '\r')
  i=$((i + 1))
done
echo "Системные DLL (берутся из Windows):"
for k in "${!seen[@]}"; do
  [ "${seen[$k]}" = system ] && printf '  %s\n' "$k"
done | sort

compgen -G "$L/*gtk-4-1.dll" >/dev/null || fail "библиотека GTK4 не попала в libs/"

( cd "$B" && rm -f DeepTextDigger-windows-x64.zip &&
  zip -qr DeepTextDigger-windows-x64.zip DeepTextDigger )
say "Готово: $B/DeepTextDigger-windows-x64.zip"
