################################################################
##  actions.nim — действия приложения (меню, клавиши, кнопки)
##
##  Каждое действие — GSimpleAction с именем "app.<имя>". На них ссылаются
##  пункты меню, кнопки панели инструментов и горячие клавиши, поэтому
##  логика не дублируется: все пути ведут в controller.
################################################################

import std/strutils
import libGTK4, uikit, i18n, appstate, themes, controller, toast, dialogs


proc onAddFolder(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.addFolder)
proc onUpdate(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.indexUpdate)
proc onRebuild(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.indexRebuild)
proc onStop(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.indexStop)
proc onClear(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.indexClear)
proc onOpenFile(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.openFile)
proc onOpenFolder(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.openFolder)
proc onCopyPath(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.copyPath)
proc onNextHit(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.hitNext)
proc onPrevHit(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.hitPrev)
proc onNextResult(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.nextResult)
proc onPrevResult(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.prevResult)
proc onSearchNow(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.search)
proc onResetForm(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.resetForm)


proc onQuit(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} =
  ## Выход закрывает главное окно: обработчик close-request (gui.nim) запомнит
  ## размер окна, панели и режим, остановит потоки и сохранит настройки — так
  ## же, как при закрытии крестиком. Приложение завершится вместе с последним окном.
  if state.window != nil:
    gtk_window_close(state.window)


proc onFocusQuery(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.focusQuery)
proc onFocusResults(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.focusResults)
proc onFocusViewer(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.focusViewer)


proc onFolderOpen(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} =
  if hooks.folderOpen != nil and p != nil:
    hooks.folderOpen(int(g_variant_get_int32(p)))


proc onFolderCopy(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} =
  if hooks.folderCopy != nil and p != nil:
    hooks.folderCopy(int(g_variant_get_int32(p)))


proc onFolderRemove(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} =
  if hooks.removeFolder != nil and p != nil:
    hooks.removeFolder(int(g_variant_get_int32(p)))


proc onSaveSearch(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.saveSearch)
proc onClearHistory(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.clearHistory)
proc onExport(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.exportResults)
proc onOpenAtPage(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = fire(hooks.openAtPage)


proc onHistoryRun(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} =
  if hooks.historyRun != nil and p != nil:
    hooks.historyRun(int(g_variant_get_int32(p)))


proc onSavedRun(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} =
  if hooks.savedRun != nil and p != nil:
    hooks.savedRun(int(g_variant_get_int32(p)))


proc onSavedDelete(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} =
  if hooks.savedDelete != nil and p != nil:
    hooks.savedDelete(int(g_variant_get_int32(p)))


proc onToggleLeft(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} =
  ## Панель открывается/закрывается через свою кнопку ☰ — так кнопка и
  ## панель никогда не расходятся.
  let show = gtk_revealer_get_reveal_child(state.leftRevealer) == FALSE
  gtk_toggle_button_set_active(state.leftToggle, gbool(show))


proc onToggleRight(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} =
  let show = gtk_revealer_get_reveal_child(state.rightRevealer) == FALSE
  gtk_toggle_button_set_active(state.rightToggle, gbool(show))


proc onToggleToolbar(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} =
  let show = gtk_revealer_get_reveal_child(state.toolRevealer) == FALSE
  gtk_revealer_set_reveal_child(state.toolRevealer, gbool(show))
  state.settings.showToolbar = show


proc activateMode(i: int) =
  if state.modeButtons[i] != nil:
    gtk_toggle_button_set_active(state.modeButtons[i], TRUE)


proc onModeSearch(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = activateMode(0)
proc onModeIndex(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = activateMode(1)
proc onModeSettings(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} = activateMode(2)


proc onLanguage(a: GSimpleAction, param: GVariant, d: gpointer) {.cdecl.} =
  let
    raw  = g_variant_get_string(param, nil)
    code = if raw != nil: $raw else: "ru"
  state.settings.uiLang = code
  setLanguage(langFromCode(code))
  g_simple_action_set_state(a, param)
  if onRebuildUi != nil:
    onRebuildUi()
  showToast(tr("status.langChanged"))


proc onTheme(a: GSimpleAction, param: GVariant, d: gpointer) {.cdecl.} =
  let raw = g_variant_get_string(param, nil)
  if raw == nil or onApplyTheme == nil:
    return
  onApplyTheme($raw)
  g_simple_action_set_state(a, param)
  showToast(tr("status.theme") & ": " & tr(findTheme($raw).nameKey))


proc onDocs(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} =
  showHelpDialog()


proc onAbout(a: GSimpleAction, p: GVariant, d: gpointer) {.cdecl.} =
  showAboutDialog()


type ActionDef = tuple[name: string, callback: GCallback]

const
  actionDefs: array[30, ActionDef] = [
    ("saveSearch",    cast[GCallback](onSaveSearch)),
    ("historyClear",  cast[GCallback](onClearHistory)),
    ("export",        cast[GCallback](onExport)),
    ("openAtPage",    cast[GCallback](onOpenAtPage)),
    ("addFolder",     cast[GCallback](onAddFolder)),
    ("indexUpdate",   cast[GCallback](onUpdate)),
    ("indexRebuild",  cast[GCallback](onRebuild)),
    ("indexStop",     cast[GCallback](onStop)),
    ("indexClear",    cast[GCallback](onClear)),
    ("openFile",      cast[GCallback](onOpenFile)),
    ("openFolder",    cast[GCallback](onOpenFolder)),
    ("copyPath",      cast[GCallback](onCopyPath)),
    ("nextHit",       cast[GCallback](onNextHit)),
    ("prevHit",       cast[GCallback](onPrevHit)),
    ("nextResult",    cast[GCallback](onNextResult)),
    ("prevResult",    cast[GCallback](onPrevResult)),
    ("searchNow",     cast[GCallback](onSearchNow)),
    ("resetForm",     cast[GCallback](onResetForm)),
    ("focusQuery",    cast[GCallback](onFocusQuery)),
    ("focusResults",  cast[GCallback](onFocusResults)),
    ("focusViewer",   cast[GCallback](onFocusViewer)),
    ("quit",          cast[GCallback](onQuit)),
    ("toggleLeft",    cast[GCallback](onToggleLeft)),
    ("toggleRight",   cast[GCallback](onToggleRight)),
    ("toggleToolbar", cast[GCallback](onToggleToolbar)),
    ("modeSearch",    cast[GCallback](onModeSearch)),
    ("modeIndex",     cast[GCallback](onModeIndex)),
    ("modeSettings",  cast[GCallback](onModeSettings)),
    ("docs",          cast[GCallback](onDocs)),
    ("about",         cast[GCallback](onAbout))]

  paramActionDefs: array[6, ActionDef] = [
    ("historyRun",    cast[GCallback](onHistoryRun)),
    ("savedRun",      cast[GCallback](onSavedRun)),
    ("savedDelete",   cast[GCallback](onSavedDelete)),
    ("folderOpen",    cast[GCallback](onFolderOpen)),
    ("folderCopy",    cast[GCallback](onFolderCopy)),
    ("folderRemove",  cast[GCallback](onFolderRemove))]

type AccelDef = tuple[action, keys: string]   ## несколько сочетаний — через пробел

const accelDefs: array[24, AccelDef] = [
  ("app.saveSearch",    "<Control>s"),
  ("app.openAtPage",    "<Control>g"),
  ("app.focusQuery",    "<Control>f <Control>l"),
  ("app.focusResults",  "F6"),
  ("app.focusViewer",   "<Shift>F6"),
  ("app.searchNow",     "<Control>Return"),
  ("app.addFolder",     "<Control>o"),
  ("app.indexUpdate",   "F5"),
  ("app.indexStop",     "<Control>period"),
  ("app.openFile",      "<Control>e"),
  ("app.openFolder",    "<Control><Shift>e"),
  ("app.copyPath",      "<Control><Shift>c"),
  ("app.nextHit",       "F3"),
  ("app.prevHit",       "<Shift>F3"),
  ("app.nextResult",    "<Control>Down"),
  ("app.prevResult",    "<Control>Up"),
  ("app.quit",          "<Control>q"),
  ("app.toggleLeft",    "F9"),
  ("app.toggleRight",   "F10"),
  ("app.toggleToolbar", "F8"),
  ("app.modeSearch",    "<Control>1"),
  ("app.modeIndex",     "<Control>2"),
  ("app.modeSettings",  "<Control>3"),
  ("app.docs",          "F1")]


proc registerAccels(app: GtkApplication) =
  for ad in accelDefs:
    # Массив обязан заканчиваться nil — так GTK понимает, где конец.
    # Строки живут в parts до конца итерации — cstring ссылается на них.
    let parts = split(ad.keys, ' ')
    var keys: seq[cstring] = @[]
    for i in 0 ..< len(parts):
      add(keys, cstring(parts[i]))
    add(keys, nil)
    gtk_application_set_accels_for_action(app, cstring(ad.action), addr(keys[0]))


proc registerActions*(app: GtkApplication) =
  for ad in actionDefs:
    let action = g_simple_action_new(cstring(ad.name), nil)
    discard g_signal_connect_data(action, "activate", ad.callback, nil, nil, 0)
    g_action_map_add_action(cast[GActionMap](app), cast[GAction](action))
  # Действия с номером строки (контекстное меню списка папок): параметр — int32.
  let intType = cast[GVariantType](cstring("i"))
  for ad in paramActionDefs:
    let action = g_simple_action_new(cstring(ad.name), intType)
    discard g_signal_connect_data(action, "activate", ad.callback, nil, nil, 0)
    g_action_map_add_action(cast[GActionMap](app), cast[GAction](action))
  # «app.theme» — как язык: одно действие, у каждого пункта меню свой target.
  let themeAction = g_simple_action_new_stateful(cstring("theme"), cast[GVariantType](cstring("s")),
                      g_variant_new_string(cstring(findTheme(state.settings.theme).id)))
  discard g_signal_connect_data(themeAction, "activate", cast[GCallback](onTheme), nil, nil, 0)
  g_action_map_add_action(cast[GActionMap](app), cast[GAction](themeAction))
  # «app.language» — stateful-действие с параметром-строкой: пункты меню
  # «Русский»/«English» — одно действие с разным target. GVariantType
  # строки — это указатель на строку формата "s".
  let
    stringType = cast[GVariantType](cstring("s"))
    initial    = g_variant_new_string(cstring(if currentLanguage() == langEn: "en" else: "ru"))
    langAction = g_simple_action_new_stateful(cstring("language"), stringType, initial)
  discard g_signal_connect_data(langAction, "activate", cast[GCallback](onLanguage), nil, nil, 0)
  g_action_map_add_action(cast[GActionMap](app), cast[GAction](langAction))
  registerAccels(app)
