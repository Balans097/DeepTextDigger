#!/bin/sh
# Установка в домашний каталог пользователя (root не нужен):
#   ~/.local/share/DTD/        бинарник DTD и значки
#   ~/.local/bin/DTD           ссылка для запуска из терминала
#   ~/.local/share/applications/DTD.desktop   пункт меню GNOME
cd "$(dirname "$0")" || exit 1
[ -x ./DTD ] || ./build.sh || exit 1
dest="$HOME/.local/share/DTD"
mkdir -p "$dest" "$HOME/.local/bin" "$HOME/.local/share/applications"
cp DTD "$dest/DTD"
rm -rf "$dest/icons" && cp -r icons "$dest/icons"
ln -sf "$dest/DTD" "$HOME/.local/bin/DTD"
cat > "$HOME/.local/share/applications/DTD.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=Deep Text Digger
GenericName=Full-text book search
Comment=Index huge book collections and search inside them
Exec=$dest/DTD
Icon=$dest/icons/logo.svg
Terminal=false
Categories=Utility;Office;
DESK
echo "Готово: запуск — DTD или пункт «Deep Text Digger» в меню приложений."
