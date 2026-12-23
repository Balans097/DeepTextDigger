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



import src/[i18n, settings, appstate, gui]


proc main() =
  state.settings = loadSettings()
  # Язык выбирается один раз до создания виджетов: к первому tr() он уже известен.
  case state.settings.uiLang
  of "ru": setLanguage(langRu)
  of "en": setLanguage(langEn)
  else: setLanguage(detectSystemLocale())
  quit(runApp())


main()


