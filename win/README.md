# Сборка Deep Text Digger для Windows x64 на Fedora

```
./win/build-windows.sh --deps                 # пакеты (sudo dnf)
SOURCES=~/Загрузки ./win/build-windows.sh     # сборка
```

В `SOURCES` нужны архивы `xapian-main*.zip`, `poppler*.zip`, `djvulibre*.zip`,
`unrtf*.zip`. Результат — `win/build/DeepTextDigger-windows-x64.zip`.
Запускать в Windows следует `DeepTextDigger.exe` (нужна Windows 10 1903 или новее).

Свои копии библиотек: `LIBXAPIAN_DIR`, `LIBGTK4_DIR`, `TEXTPROCESSING_DIR`
(каталоги с .nim-файлами). Без них репозитории клонируются с GitHub.

Пересобрать статические библиотеки: удалить `win/build/static` и `win/build/obj`.

Кнопка «На странице»: задайте в `%APPDATA%\DeepTextDigger\settings.json`, например
`"pageViewer": "\"C:/Program Files/SumatraPDF/SumatraPDF.exe\" -page {page} {file}"`
