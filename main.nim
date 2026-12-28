################################################################
##  main.nim — точка входа Deep Text Digger (DTD)
##
##  Только: загрузка настроек, выбор языка, запуск GTK-приложения.
##  Всё остальное — в src/:
##    config, i18n, settings, appstate — основа
##    filters, highlight, engine, indexer, helpers — ядро без GTK
##    libGTK4 (внешняя обёртка), uikit, themes, aurora, toast, statusbar — слой GTK
##    searchpanel, resultspanel, viewer, indexpanel, settingspanel,
##    logview — панели; controller — логика; actions, gui — сборка
##
##  Сборка (бэкенд C++ нужен для libXapian):
##    nim cpp -d:release main.nim
################################################################



import std/os
import src/[i18n, settings, appstate, gui, cli, selftool]

when defined(windows):
  import src/wincon


proc main() =
  when defined(dtdStatic):
    dispatchSelfTool()   # режим встроенного конвертера: не возвращается
  state.settings = loadSettings()
  # Язык выбирается один раз до создания виджетов: к первому tr() он уже известен.
  case state.settings.uiLang
  of "ru": setLanguage(langRu)
  of "en": setLanguage(langEn)
  else: setLanguage(detectSystemLocale())
  # С аргументами — поиск в командной строке, без окна.
  if paramCount() > 0:
    when defined(windows):
      attachParentConsole()
    quit(runCli(commandLineParams(), state.settings))
  quit(runApp())


main()


