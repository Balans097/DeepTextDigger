################################################################
##  controller.nim — логика приложения
##
##  Связывает панели с ядром: запускает поиск и индексацию, принимает
##  результаты фоновых потоков и раскладывает их по панелям. Панели
##  о controller не знают — они вызывают hooks, которые назначает
##  wireHooks.
##
##  Фоновые потоки (индексатор, фрагменты, загрузка документа) ничего не
##  рисуют: главный поток раз в pollIntervalMs забирает их результаты в
##  pollTick — единственном месте, где состояние потоков попадает в GTK.
################################################################

import std/[os, strutils]
import docsWorker
import libGTK4, uikit, i18n, appstate, settings, engine, highlight, helpers, indexer, filters, statusbar
import toast, searchpanel, resultspanel, viewer, indexpanel, settingspanel, logview
import config, history, report, pageview, querymenus, dialogs


var
  onRebuildUi*: proc() = nil          ## назначает gui.nim: пересобрать интерфейс (смена языка)
  curSnipGen:   int
  refined:      seq[bool]             ## для каких результатов фрагмент уже уточнён
  finishedRunId: int                  ## номер последней задачи индексации, итог которой уже показан
  pendingConfirm: proc() = nil
  pendingForget: seq[string]          ## папки, убранные во время индексации
  logHistory:   seq[LogEvent]         ## весь журнал сеанса: переживает смену языка


# ============================================================================
# Вспомогательное
# ============================================================================

proc dbPath(): string =
  state.settings.dbPath


proc persist() =
  ## Сохранить настройки на диск (ошибку записи показываем тостом).
  if not saveSettings(state.settings):
    showToast(tr("status.saveFailed"))


proc revealRight(show: bool) =
  ## Открыть/закрыть правую панель через её кнопку — так кнопка и панель согласованы.
  gtk_toggle_button_set_active(state.rightToggle, gbool(show))


proc revealLeft(show: bool) =
  gtk_toggle_button_set_active(state.leftToggle, gbool(show))


proc closeSearcher() =
  ## Закрыть индекс, открытый для поиска (если он открыт).
  if state.searcher != nil:
    try:
      close(state.searcher)
    except CatchableError:
      discard
    state.searcher = nil


proc openSearcherNow() =
  ## (Пере)открыть индекс для поиска. Старый хэндл закрывается.
  closeSearcher()
  let (sw, err) = openSearcher(dbPath(), state.settings.stemLang)
  state.searcher = sw
  if sw == nil and err != "index-missing":
    setStatus(tr("status.indexOpenFailed") & ": " & err)


proc refreshIndexStats() =
  let info = readIndexInfo(state.searcher)
  showIndexStats(info, dbPath())
  if state.searcher == nil or info.docs == 0:
    setWelcomeStats(tr("welcome.noIndex"))
    setIndexInfo(tr("status.indexEmpty"))
  else:
    setWelcomeStats(tr("idx.docs") & ": " & $info.docs)
    setIndexInfo(tr("status.index") & ": " & $info.docs & " " & tr("status.docs"))
  if state.hintLabel != nil:
    gtk_label_set_text(state.hintLabel, cstring(tr("status.hint")))


proc showCenter() =
  ## Какую страницу показывать в центре: в режиме «Индекс» — журнал, иначе
  ## документ (если выбран) или приветствие.
  let name =
    if state.mode == mdIndex: "log"
    elif len(state.docPath) > 0: "viewer"
    else: "welcome"
  gtk_stack_set_visible_child_name(state.centerStack, cstring(name))


proc setMode*(m: Mode, reveal: bool = true) =
  # Кнопка режима должна соответствовать режиму, даже если он выбран из
  # кода (например, индексация переключает на «Индекс»). Нажатие кнопки
  # снова вызовет setMode — уже с активной кнопкой, и работа продолжится.
  if state.modeButtons[ord(m)] != nil and
     gtk_toggle_button_get_active(state.modeButtons[ord(m)]) == FALSE:
    gtk_toggle_button_set_active(state.modeButtons[ord(m)], TRUE)
    return
  state.mode = m
  let name = case m
    of mdSearch:   "search"
    of mdIndex:    "index"
    of mdSettings: "settings"
  gtk_stack_set_visible_child_name(state.leftStack, cstring(name))
  if reveal:
    revealLeft(true)
  showCenter()
  case m
  of mdSearch:
    setStatus(tr("status.modeSearch"))
    focusQuery()
  of mdIndex:
    setStatus(tr("status.modeIndex"))
  of mdSettings:
    setStatus(tr("status.modeSettings"))
    fillSettingsForm()


# ============================================================================
# Поиск
# ============================================================================

proc requestRefinedSnippets(firstIdx: int) =
  ## Поставить фоновому потоку задачу уточнить фрагменты результатов
  ## начиная с firstIdx (только ещё не уточнённые).
  if isEmpty(state.words):
    return
  var items: seq[SnippetItem] = @[]
  for i in firstIdx ..< len(state.results):
    if i < len(refined) and not refined[i]:
      add(items, SnippetItem(idx: i, path: state.results[i].path))
  if len(items) == 0:
    return
  curSnipGen = requestSnippets(SnippetTask(words: state.words,
    stemLang: state.settings.stemLang, maxChars: state.settings.snippetChars,
    items: items))


proc summaryText(): string =
  let
    shown = len(state.results)
    total =
      if state.haveMore: "≈ " & $state.stats.totalEstimated
      else: $(state.request.first + shown)
  result = tr("res.found") & " " & total & "   ·   " &
           $max(1, int(state.stats.queryTimeMs)) & " " & tr("res.ms")


proc updateResultsInfo() =
  ## Участок строки состояния: сколько найдено, за сколько и какой выбран.
  if len(state.results) == 0:
    setResultsInfo("")
    return
  var t = summaryText()
  if state.selected >= 0:
    t &= "  ·  " & tr("status.selected") & " " & $(state.selected + 1) & "/" & $len(state.results)
  setResultsInfo(t)


proc appendOutcome(oc: SearchOutcome, first: int) =
  ## Добавить результаты в state и подготовить их фрагменты.
  for r in oc.results:
    add(state.results, r)
    add(state.snippets, escapeMarkup(r.snippet))
    add(state.formsOnly, false)
    add(refined, false)
  state.stats = oc.stats
  state.haveMore = len(oc.results) >= state.request.limit and
                   uint64(first + len(oc.results)) < oc.stats.totalEstimated


proc selectResultImpl(idx: int)


proc doSearch() =
  var req = readRequest()
  if not hasAnyCondition(req):
    setStatus(tr("status.enterQuery"))
    focusQuery()
    return
  if state.searcher == nil:
    openSearcherNow()
  revealRight(true)
  if state.searcher == nil:
    setSummary(tr("res.none"))
    showMessage(tr("res.noIndex"))
    showSuggestion("")
    return
  state.settings.searchMode = req.mode
  state.settings.sortMode = req.sort
  req.first = 0
  let oc = runSearch(state.searcher, req)
  cancelSnippets()
  state.request = req
  state.results = @[]
  state.snippets = @[]
  state.formsOnly = @[]
  refined = @[]
  state.selected = -1
  state.docPath = ""
  state.docHits = @[]
  state.words = parseQueryWords(stripMarks(req.text), req.mode == smFuzzy, req.mode == smPhrase,
                                req.mode == smNear)
  if len(oc.error) > 0:
    setSummary(tr("res.none"))
    showMessage(tr("res.error") & "\n\n" & oc.error)
    showSuggestion("")
    setStatus(tr("res.error"))
    return
  addHistory(store, captureQuery())
  discard saveStore(store)
  refillQueryMenus()
  appendOutcome(oc, 0)
  state.suggestion = oc.suggestion
  showSuggestion(oc.suggestion)
  if len(state.results) == 0:
    setSummary(tr("res.none"))
    showMessage(tr("res.nothing"))
    setStatus(tr("res.nothing"))
    setResultsInfo("")
    setDocInfo("")
    showCenter()
    return
  setSummary(summaryText())
  renderResults(false)
  setStatus(summaryText())
  requestRefinedSnippets(0)
  selectRow(0)
  selectResultImpl(0)
  updateResultsInfo()


proc doShowMore() =
  if state.searcher == nil or len(state.results) == 0:
    return
  var req = state.request
  let first = len(state.results)
  req.first = first
  let oc = runSearch(state.searcher, req)
  if len(oc.error) > 0:
    showToast(oc.error)
    return
  appendOutcome(oc, first)
  setSummary(summaryText())
  renderResults(true)
  requestRefinedSnippets(first)
  updateResultsInfo()


proc doApplySuggestion() =
  if len(state.suggestion) > 0:
    setQueryText(state.suggestion)
    doSearch()


proc doResetForm() =
  resetForm()
  focusQuery()


# ============================================================================
# История, сохранённые поиски, экспорт
# ============================================================================

proc storeChanged() =
  if not saveStore(store):
    showToast(tr("status.saveFailed"))
  refillQueryMenus()


proc runQuery(q: SavedQuery) =
  setMode(mdSearch)
  applyQuery(q)
  if len(q.folder) > 0 and q.folder notin state.settings.dirs:
    showToast(tr("q.noFolder"))
  doSearch()


proc doHistoryRun(idx: int) =
  if idx >= 0 and idx < len(store.history):
    runQuery(store.history[idx])


proc doSavedRun(idx: int) =
  if idx >= 0 and idx < len(store.saved):
    runQuery(store.saved[idx])


proc doSavedDelete(idx: int) =
  if idx >= 0 and idx < len(store.saved):
    delete(store.saved, idx)
    storeChanged()


proc doClearHistory() =
  store.history = @[]
  storeChanged()


proc exportQuery(req: SearchRequest, path, format: string) =
  ## Выполнить запрос и записать все его результаты в файл.
  if state.searcher == nil and dirExists(state.settings.dbPath):
    openSearcherNow()
  if state.searcher == nil:
    showToast(tr("exp.none"))
    return
  let oc = collectAll(state.searcher, req)
  if len(oc.error) > 0:
    showToast(oc.error)
    return
  try:
    writeFile(path, render(format, oc.results, req.text))
    showToast(tr("exp.done") & ": " & $len(oc.results) & " → " & path)
  except IOError, OSError:
    showToast(tr("exp.failed"))


proc doSaveSearch() =
  var q = captureQuery()
  if not hasAnyCondition(toRequest(q, state.settings)):
    showToast(tr("status.enterQuery"))
    return
  askSaveSearch(strip(q.text), proc(name, folder, format: string) =
    q.name = name
    putSaved(store, q)
    storeChanged()
    if len(folder) == 0:
      showToast(tr("q.stored"))
    else:
      exportQuery(toRequest(q, state.settings), exportPath(folder, name, format), format))


proc writeExport(path: string) =
  let format = if toLowerAscii(splitFile(path).ext) in [".html", ".htm"]: "html" else: "csv"
  exportQuery(state.request, path, format)


proc doExport() =
  if len(state.results) == 0:
    showToast(tr("exp.none"))
    return
  let dlg = gtk_file_dialog_new()
  gtk_file_dialog_set_title(dlg, cstring(tr("menu.file.export")))
  gtk_file_dialog_set_initial_name(dlg, "dtd-results.csv")

  proc onDone(src: gpointer, res: pointer, data: gpointer) {.cdecl.} =
    var err: GError = nil
    let gf = gtk_file_dialog_save_finish(src, res, addr(err))
    g_object_unref(src)
    if err != nil:
      g_error_free(err)
      return
    if gf == nil:
      return
    let cp = g_file_get_path(gf)
    if cp != nil:
      writeExport($cp)
      g_free(cast[gpointer](cp))
    g_object_unref(gf)

  gtk_file_dialog_save(dlg, state.window, nil, cast[pointer](onDone), nil)


# ============================================================================
# Выбор результата и просмотр
# ============================================================================

proc selectResultImpl(idx: int) =
  if idx < 0 or idx >= len(state.results):
    return
  state.selected = idx
  let r = state.results[idx]
  setStatus(r.path)
  updateResultsInfo()
  state.docPath = r.path
  state.docHits = @[]
  state.docText = ""
  showHeader(r)
  showLoading()
  gtk_stack_set_visible_child_name(state.centerStack, "viewer")
  discard requestDoc(DocTask(path: r.path, words: state.words,
    stemLang: state.settings.stemLang,
    maxBytes: state.settings.viewerMaxMb * 1024 * 1024))


proc onLaunched(src: gpointer, res: pointer, data: gpointer) {.cdecl.} =
  ## Запуск внешнего приложения закончился: при ошибке сообщаем тостом.
  ## В data лежит 1, если открывалась папка, и 0 — если файл.
  var err: GError = nil
  let ok =
    if cast[int](data) == 1:
      gtk_file_launcher_open_containing_folder_finish(src, res, addr(err))
    else:
      gtk_file_launcher_launch_finish(src, res, addr(err))
  if err != nil:
    g_error_free(err)
    showToast(tr("status.openFailed"))
  elif not toBool(ok):
    showToast(tr("status.openFailed"))
  g_object_unref(src)


proc launchPath*(path: string, folder: bool) =
  ## Открыть файл приложением по умолчанию либо показать его в менеджере
  ## файлов (folder = true — папка открывается с выделенным файлом).
  let
    file     = g_file_new_for_path(cstring(path))
    launcher = gtk_file_launcher_new(file)
  g_object_unref(file)
  if folder:
    gtk_file_launcher_open_containing_folder(launcher, state.window, nil,
      cast[pointer](onLaunched), cast[pointer](1))
  else:
    gtk_file_launcher_launch(launcher, state.window, nil,
      cast[pointer](onLaunched), nil)


proc currentPath(): string =
  if state.selected >= 0 and state.selected < len(state.results):
    result = state.results[state.selected].path


proc doOpenFile() =
  let p = currentPath()
  if len(p) > 0:
    launchPath(p, false)


proc doOpenFolder() =
  let p = currentPath()
  if len(p) > 0:
    launchPath(p, true)


# В обёртке libGTK4 нет g_spawn_async. Без DO_NOT_REAP_CHILD GLib сама
# дожидается процесса: «зомби» не остаётся.
proc g_spawn_async(dir: cstring, argv, envp: cstringArray, flags: cint,
                   setup, data, pid, error: pointer): gboolean {.importc, cdecl.}


proc launchAtPage(res: PageResult) =
  if res.page == 0:
    showToast(tr("page.notFound"))
    launchPath(res.path, false)
    return
  let cmd = viewerCommand(state.settings.pageViewer, res.path, res.page, res.findText)
  if len(cmd) == 0:
    showToast(tr("page.noViewer") & " " & $res.page)
    launchPath(res.path, false)
    return
  let argv = allocCStringArray(cmd)
  let ok = g_spawn_async(nil, argv, nil, cint(4), nil, nil, nil, nil)   # G_SPAWN_SEARCH_PATH
  deallocCStringArray(argv)
  if toBool(ok):
    showToast(tr("page.opened") & " " & $res.page)
  else:
    showToast(tr("status.openFailed"))


proc doOpenAtPage() =
  let p = state.docPath
  if len(p) == 0 or not isPaged(p):
    return
  var task = PageTask(path: p, stemLang: state.settings.stemLang, words: state.words)
  if len(state.docHits) > 0 and state.hitCursor < len(state.docHits):
    let
      h = state.docHits[state.hitCursor]
      a = min(h.bytePos, len(state.docText))
      b = min(h.byteEnd, len(state.docText))
    var
      lo = max(0, a - 200)
      hi = min(len(state.docText), b + 200)
    # Не разрезать символ UTF-8.
    while lo > 0 and (ord(state.docText[lo]) and 0xC0) == 0x80:
      dec(lo)
    while hi < len(state.docText) and (ord(state.docText[hi]) and 0xC0) == 0x80:
      inc(hi)
    task.before = substr(state.docText, lo, b - 1)
    task.after = substr(state.docText, b, hi - 1)
    task.ordinal = state.hitCursor
    # Для поиска внутри просмотрщика — одно слово: фраза может быть разорвана
    # переносом строки.
    let parts = splitWhitespace(substr(state.docText, a, b - 1))
    if len(parts) > 0:
      task.findText = parts[0]
  if requestPage(task):
    showToast(tr("page.search"))
  else:
    showToast(tr("page.busy"))


proc doCopyPath() =
  let p = currentPath()
  if len(p) > 0:
    setClipboardText(p)
    showToast(tr("status.pathCopied"))


# ============================================================================
# Индексация
# ============================================================================

proc makeJob(kind: IndexKind, dirs: seq[string]): IndexJob =
  IndexJob(kind: kind, dbPath: dbPath(), dirs: dirs,
           opts: toIndexOptions(state.settings),
           removeMissing: state.settings.removeMissing,
           dupMode: state.settings.dupMode,
           keepDirs: state.settings.dirs)


proc startIndex(kind: IndexKind, dirs: seq[string]) =
  if kind in {ikUpdate, ikRebuild} and len(dirs) == 0:
    showToast(tr("idx.needFolder"))
    setMode(mdIndex)
    return
  if kind in {ikRebuild, ikClear}:
    closeSearcher()
  dropCache()
  if not startIndexJob(makeJob(kind, dirs)):
    showToast(tr("idx.busy"))
    return
  setMode(mdIndex)
  setStatus(tr("idx.started"))


proc askConfirm(title, detail, okLabel: string, action: proc()) =
  ## Диалог подтверждения; action вызывается, только если выбрана вторая кнопка.
  pendingConfirm = action
  let dlg = gtk_alert_dialog_new(cstring(title))
  gtk_alert_dialog_set_detail(dlg, cstring(detail))
  var buttons = [cstring(tr("dlg.cancel")), cstring(okLabel), nil]
  gtk_alert_dialog_set_buttons(dlg, addr(buttons[0]))
  gtk_alert_dialog_set_cancel_button(dlg, 0)
  gtk_alert_dialog_set_default_button(dlg, 0)

  proc onChosen(src: gpointer, res: pointer, data: gpointer) {.cdecl.} =
    var err: GError = nil
    let which = gtk_alert_dialog_choose_finish(src, res, addr(err))
    if err != nil:
      g_error_free(err)
    elif which == 1 and pendingConfirm != nil:
      let a = pendingConfirm
      pendingConfirm = nil
      a()

  gtk_alert_dialog_choose(dlg, state.window, nil, cast[pointer](onChosen), nil)


proc doIndexUpdate() =
  startIndex(ikUpdate, state.settings.dirs)


proc doIndexRebuild() =
  askConfirm(tr("dlg.rebuild.title"), tr("dlg.rebuild.body"), tr("dlg.rebuild.ok"),
    proc() = startIndex(ikRebuild, state.settings.dirs))


proc doIndexClear() =
  askConfirm(tr("dlg.clear.title"), tr("dlg.clear.body"), tr("dlg.clear.ok"),
    proc() = startIndex(ikClear, @[]))


proc doIndexStop() =
  cancelIndexJob()
  setStatus(tr("idx.stopping"))


proc folderAdded(path: string) =
  ## Папка выбрана в диалоге: запоминаем и сразу запускаем индексацию.
  for d in state.settings.dirs:
    if d == path:
      showToast(tr("idx.alreadyAdded"))
      return
  add(state.settings.dirs, path)
  let queued = find(pendingForget, path)
  if queued >= 0:
    delete(pendingForget, queued)
  persist()
  refreshFolderRows()
  refreshFolderList()
  showToast(tr("idx.folderAdded"))
  startIndex(ikUpdate, state.settings.dirs)


proc doAddFolder() =
  let dlg = gtk_file_dialog_new()
  gtk_file_dialog_set_title(dlg, cstring(tr("dlg.chooseFolder")))

  proc onDone(src: gpointer, res: pointer, data: gpointer) {.cdecl.} =
    var err: GError = nil
    let gf = gtk_file_dialog_select_folder_finish(src, res, addr(err))
    if err != nil:
      g_error_free(err)      # пользователь закрыл диалог без выбора
      return
    if gf == nil:
      return
    let cp = g_file_get_path(gf)
    if cp != nil:
      let p = $cp
      g_free(cast[gpointer](cp))
      folderAdded(p)
    g_object_unref(gf)

  gtk_file_dialog_select_folder(dlg, state.window, nil, cast[pointer](onDone), nil)


proc doRemoveFolder(idx: int) =
  if idx < 0 or idx >= len(state.settings.dirs):
    return
  let d = state.settings.dirs[idx]
  delete(state.settings.dirs, idx)
  persist()
  refreshFolderRows()
  refreshFolderList()
  # Папка внутри другой индексируемой остаётся в индексе вместе с той.
  for other in state.settings.dirs:
    if isRelativeTo(d, other):
      return
  if not dirExists(dbPath()):
    return
  if isIndexRunning():
    add(pendingForget, d)      # уберём, когда текущая задача закончится
  else:
    startIndex(ikForget, @[d])
  showToast(tr("idx.folderRemoved"))


# ============================================================================
# Настройки
# ============================================================================

proc doApplySettings() =
  let before = state.settings
  readIntoSettings(state.settings)
  persist()
  if state.settings.stemLang != before.stemLang or state.settings.dbPath != before.dbPath:
    openSearcherNow()
  refreshIndexStats()
  let langChanged = state.settings.uiLang != before.uiLang
  if langChanged:
    setLanguage(if state.settings.uiLang == "ru": langRu
                elif state.settings.uiLang == "en": langEn
                else: detectSystemLocale())
    # Отметка в меню «Язык» должна совпадать с выбранным в настройках.
    let action = g_action_map_lookup_action(cast[GActionMap](state.app), "language")
    if action != nil:
      g_simple_action_set_state(cast[GSimpleAction](action), g_variant_new_string(
        cstring(if currentLanguage() == langEn: "en" else: "ru")))
    if onRebuildUi != nil:
      onRebuildUi()
  # Тост показывается после возможной пересборки окна: иначе он появился бы
  # на старых, уже уничтоженных виджетах и остался бы незамеченным.
  showToast(tr("set.saved"))
  if not langChanged and (state.settings.extensions != before.extensions or
                          state.settings.stemLang != before.stemLang):
    showToast(tr("set.needRebuild"))


proc doFocusQuery() =
  ## Перейти к строке запроса (режим «Поиск», левая панель открыта).
  gtk_toggle_button_set_active(state.modeButtons[0], TRUE)
  if gtk_revealer_get_reveal_child(state.leftRevealer) == FALSE:
    gtk_toggle_button_set_active(state.leftToggle, TRUE)
  focusQuery()


proc doFocusResults() =
  ## Перейти к списку результатов (правая панель открывается).
  revealRight(true)
  focusList()


proc doFolderOpen(idx: int) =
  if idx >= 0 and idx < len(state.settings.dirs):
    launchPath(state.settings.dirs[idx], false)


proc doFolderCopy(idx: int) =
  if idx >= 0 and idx < len(state.settings.dirs):
    setClipboardText(state.settings.dirs[idx])
    showToast(tr("status.pathCopied"))


proc stepResult(delta: int) =
  ## Перейти к следующему/предыдущему результату (Ctrl+↓ / Ctrl+↑).
  if len(state.results) == 0:
    return
  let idx = clamp(state.selected + delta, 0, len(state.results) - 1)
  if idx != state.selected:
    selectRow(idx)
    selectResultImpl(idx)


# ============================================================================
# Навигация по вхождениям
# ============================================================================

proc doHitNext() =
  gotoHit(state.hitCursor + 1)


proc doHitPrev() =
  gotoHit(state.hitCursor - 1)


# ============================================================================
# Журнал индексации
# ============================================================================

proc errorText(msg: string): string =
  if msg == foreignDirError:
    result = tr("idx.foreignDir") & " " & dbPath()
  else:
    result = msg


proc formatLog(ev: LogEvent): string =
  case ev.kind
  of lkStart:
    result = tr("log.start")
  of lkScanDir:
    result = tr("log.scanDir") & " " & ev.a & " — " & $ev.n & " " & tr("log.files")
  of lkEmptyDir:
    result = tr("log.emptyDir") & " " & ev.a
  of lkMissingDir:
    result = tr("log.missingDir") & " " & ev.a
  of lkFileFailed:
    result = tr("log.failed") & " " & ev.a & " — " & ev.b
  of lkAdded:
    result = tr("log.added") & " " & ev.a
  of lkUpdated:
    result = tr("log.updated") & " " & ev.a
  of lkRemoved:
    result = tr("log.removed") & " " & ev.a
  of lkCancelled:
    result = tr("log.cancelled")
  of lkError:
    result = tr("log.error") & " " & errorText(ev.a)
  of lkCleared:
    result = tr("log.cleared")
  of lkForgotten:
    result = tr("log.forgotten") & " " & $ev.n
  of lkDuplicate:
    let
      kind = if (ev.n and 1) != 0: tr("log.dupExact") else: tr("log.dupNear")
      fate = if (ev.n and 2) != 0: tr("log.dupSkipped") else: tr("log.dupKept")
    result = kind & " " & ev.a & "  =  " & ev.b & " (" & fate & ")"
  of lkSummary:
    let p = split(ev.a, '|')
    if len(p) == 5:
      result = tr("log.summary") & ": " & tr("idx.cnt.added") & " " & $ev.n & ", " & tr("idx.cnt.updated") & " " & p[0] &
               ", " & tr("idx.cnt.skipped") & " " & p[1] & ", " & tr("idx.cnt.removed") & " " &
               p[2] & ", " & tr("idx.cnt.dups") & " " & p[4] & ", " & tr("idx.cnt.failed") & " " & p[3] & " (" & ev.b & " " & tr("log.sec") & ")"


proc showLogEvents(events: openArray[LogEvent]) =
  ## Дописать события в журнал одной вставкой: после первой индексации или
  ## удаления большой папки их могут быть тысячи.
  var lines: seq[string] = @[]
  for ev in events:
    let line = formatLog(ev)
    if len(line) > 0:
      add(lines, line)
  if len(lines) > 0:
    appendLog(join(lines, "\n"))


proc refreshStaleResults() =
  ## Убрать из списка документы, которых после задачи в индексе больше нет
  ## (удалена папка или файл, очищен индекс). Если пропал хотя бы один,
  ## тот же запрос выполняется заново: так верны и список, и счётчики.
  if state.searcher == nil or len(state.results) == 0:
    return
  var stale = false
  for r in state.results:
    if not isIndexed(state.searcher, r.path):
      stale = true
      break
  if not stale:
    return
  let selectedPath = currentPath()
  var req = state.request
  req.first = 0
  req.limit = max(req.limit, len(state.results))
  let oc = runSearch(state.searcher, req)
  cancelSnippets()
  state.results = @[]
  state.snippets = @[]
  state.formsOnly = @[]
  refined = @[]
  state.selected = -1
  appendOutcome(oc, 0)
  state.haveMore = uint64(len(state.results)) < oc.stats.totalEstimated and
                   len(oc.results) >= req.limit
  # Открытый документ остаётся на экране, пока он есть в индексе.
  if len(state.docPath) > 0 and not isIndexed(state.searcher, state.docPath):
    state.docPath = ""
    state.docHits = @[]
    setDocInfo("")
  renderResults(false)
  if len(state.results) == 0:
    setSummary(tr("res.none"))
    showMessage(tr("res.nothing"))
    showSuggestion("")
  else:
    setSummary(summaryText())
    for i, r in state.results:
      if r.path == selectedPath:
        state.selected = i
        break
    selectRow(state.selected)
    requestRefinedSnippets(0)
  updateResultsInfo()
  showCenter()


proc onIndexFinished(s: IndexSnapshot) =
  ## Задача индексации закончилась: переоткрываем индекс и сообщаем итог.
  reapIndexThread()
  openSearcherNow()
  refreshIndexStats()
  refreshStaleResults()
  var msg = tr("idx.finished")
  if s.phase == ipCancelled:
    msg = tr("idx.cancelled")
  elif s.phase == ipFailed:
    msg = tr("idx.failedMsg") & ": " & errorText(s.error)
  elif s.kind in {ikUpdate, ikRebuild}:
    msg &= "  +" & $s.added & " / " & $s.updated
  showToast(msg)
  setStatus(msg)
  if len(pendingForget) > 0:
    let dirs = pendingForget
    pendingForget = @[]
    startIndex(ikForget, dirs)


# ============================================================================
# Опрос фоновых потоков
# ============================================================================

proc pollTick(data: gpointer): gboolean {.cdecl.} =
  # ---- уточнённые фрагменты ----
  for s in takeSnippets():
    if s.gen == curSnipGen and s.idx < len(refined):
      setSnippet(s.idx, s.markup, s.formsOnly)
      refined[s.idx] = true
  # ---- загруженный документ ----
  for d in takeDoc():
    if d.path == state.docPath:
      if d.ok:
        showDoc(d)
      else:
        showError(d.error)
  # ---- страница для просмотрщика ----
  let page = takePage()
  if page.ready and page.res.path == state.docPath:
    launchAtPage(page.res)
  # ---- индексация ----
  let s = indexSnapshot()
  if s.running:
    let
      frac = if s.phase == ipScanning or s.total <= 0: -1.0
             else: float(s.done) / float(s.total)
      cur = if len(s.current) > 0: "  ·  " & extractFilename(s.current) else: ""
    setActivity(true, tr("status.indexing") & " " & $s.done & "/" & $s.total & cur, frac)
  # Задача, итог которой ещё не показан: идёт сейчас либо только что закончилась.
  # Завершение отслеживается по номеру запуска, а не по тому, что опрос «застал»
  # задачу работающей: короткая задача (очистка индекса, пересчёт без изменений)
  # успевает закончиться между двумя опросами.
  let justFinished = s.runId > 0 and not s.running and s.runId != finishedRunId
  if s.running or justFinished:
    refreshProgress(s)
    setTiles(s)
  let events = drainIndexLog()
  add(logHistory, events)
  showLogEvents(events)
  if justFinished:
    finishedRunId = s.runId
    setActivity(false, "", 0.0)
    onIndexFinished(s)
  result = TRUE


# ============================================================================
# Запуск и завершение
# ============================================================================

proc wireHooks*() =
  ## Подключить обработчики действий панелей. Вызывается один раз при старте.
  hooks.search         = doSearch
  hooks.resetForm      = doResetForm
  hooks.showMore       = doShowMore
  hooks.applySuggestion = doApplySuggestion
  hooks.selectResult   = selectResultImpl
  hooks.focusQuery     = doFocusQuery
  hooks.focusResults   = doFocusResults
  hooks.focusViewer    = focusDoc
  hooks.folderOpen     = doFolderOpen
  hooks.folderCopy     = doFolderCopy
  hooks.addFolder      = doAddFolder
  hooks.removeFolder   = doRemoveFolder
  hooks.indexUpdate    = doIndexUpdate
  hooks.indexRebuild   = doIndexRebuild
  hooks.indexClear     = doIndexClear
  hooks.indexStop      = doIndexStop
  hooks.applySettings  = doApplySettings
  hooks.hitPrev        = doHitPrev
  hooks.nextResult     = proc() = stepResult(1)
  hooks.prevResult     = proc() = stepResult(-1)
  hooks.hitNext        = doHitNext
  hooks.openFile       = doOpenFile
  hooks.openFolder     = doOpenFolder
  hooks.copyPath       = doCopyPath
  hooks.saveSearch     = doSaveSearch
  hooks.clearHistory   = doClearHistory
  hooks.exportResults  = doExport
  hooks.openAtPage     = doOpenAtPage
  hooks.historyRun     = doHistoryRun
  hooks.savedRun       = doSavedRun
  hooks.savedDelete    = doSavedDelete
  hooks.modeChanged    = proc(m: Mode) = setMode(m)


proc startController*() =
  ## Первичная инициализация: фоновые потоки, индекс, таймер опроса.
  startHelpers()
  openSearcherNow()
  discard g_timeout_add(guint(pollIntervalMs), pollTick, nil)


proc refreshAfterBuild*() =
  ## Привести новые (только что построенные) виджеты в соответствие с состоянием.
  refreshFolderRows()
  refreshFolderList()
  fillSettingsForm()
  refreshIndexStats()
  let snap = indexSnapshot()
  refreshProgress(snap)
  setTiles(snap)
  showLogEvents(logHistory)     # новый журнал пуст: заполняем на новом языке
  updateResultsInfo()
  if len(state.results) > 0:
    renderResults(false)
    setSummary(summaryText())
    showSuggestion(state.suggestion)
    selectRow(state.selected)
    if state.selected >= 0:
      let r = state.results[state.selected]
      showHeader(r)
      showLoading()
      discard requestDoc(DocTask(path: r.path, words: state.words,
        stemLang: state.settings.stemLang,
        maxBytes: state.settings.viewerMaxMb * 1024 * 1024))
  showCenter()


proc shutdown*() =
  ## Корректное завершение: остановить индексацию (с commit), потоки, сохранить настройки.
  cancelIndexJob()
  waitIndexJob()
  # Папки, убранные во время индексации, забываются до выхода: иначе их
  # документы остались бы в индексе навсегда.
  if len(pendingForget) > 0 and startIndexJob(makeJob(ikForget, pendingForget)):
    pendingForget = @[]
    waitIndexJob()
  stopHelpers()
  closeSearcher()
  discard saveSettings(state.settings)
