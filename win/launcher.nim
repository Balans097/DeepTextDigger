## launcher.nim — DeepTextDigger.exe: настраивает окружение для библиотек
## GTK4 из каталога libs и запускает DTD.exe (по образцу Portable GUI).

import std/[os, osproc, strutils]

const mainProgram = "DTD.exe"


proc writeLoadersCache(libs: string): string =
  ## Список загрузчиков картинок gdk-pixbuf с путями под текущее расположение
  ## программы (нужен для SVG-значков). Возвращает путь к файлу.
  var svg = ""
  for f in walkFiles(libs / "lib" / "gdk-pixbuf-2.0" / "2.10.0" / "loaders" / "*svg*.dll"):
    svg = f
  if len(svg) == 0:
    return ""
  let
    dir = getEnv("LOCALAPPDATA", getTempDir()) / "DeepTextDigger"
    path = dir / "loaders.cache"
    entry = "\"" & replace(svg, '\\', '/') & "\"\n" &
      "\"svg\" 6 \"gdk-pixbuf\" \"Scalable Vector Graphics\" \"LGPL\"\n" &
      "\"image/svg+xml\" \"image/svg\" \"image/svg-xml\" \"\"\n" &
      "\"svg\" \"svgz\" \"svg.gz\" \"\"\n" &
      "\" <svg\" \"*    \" 100\n" &
      "\" <!DOCTYPE svg\" \"*             \" 100\n\n"
  try:
    createDir(dir)
    writeFile(path, entry)
    result = path
  except CatchableError:
    result = ""


proc main() =
  let
    root = getAppDir()
    libs = root / "libs"
  putEnv("PATH", libs & ";" & getEnv("PATH"))
  putEnv("XDG_DATA_DIRS", libs / "share")
  putEnv("GSETTINGS_SCHEMA_DIR", libs / "share" / "glib-2.0" / "schemas")
  let cache = writeLoadersCache(libs)
  if len(cache) > 0:
    putEnv("GDK_PIXBUF_MODULE_FILE", cache)

  let
    args = commandLineParams()
    p = startProcess(root / mainProgram, args = args, options = {poParentStreams})
  # Без аргументов (окно) загрузчик сразу завершается; в режиме командной
  # строки ждёт и передаёт код возврата.
  if len(args) > 0:
    quit(waitForExit(p))


main()
