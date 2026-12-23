################################################################
##  searchpanel.nim — левая панель в режиме «Поиск»: условия поиска
##
##  Строка запроса, режим (все слова / фраза / рядом / булев / неточный),
##  сортировка, типы файлов, папка, даты и размер. Модуль только строит
##  форму и превращает её в SearchRequest (readRequest); сам поиск
##  запускает controller через hooks.search.
################################################################

import std/[os, strutils]
import docsWorker
import libGTK4, uikit, i18n, appstate, engine, config


const
  modeDefs: array[5, tuple[mode: SearchMode, key: string]] = [
    (smExact,   "mode.exact"),
    (smPhrase,  "mode.phrase"),
    (smNear,    "mode.near"),
    (smBoolean, "mode.boolean"),
    (smFuzzy,   "mode.fuzzy")]
  sortDefs: array[7, tuple[sort: SortMode, key: string]] = [
    (smRelevance, "sort.relevance"),
    (smDateDesc,  "sort.dateDesc"),
    (smDateAsc,   "sort.dateAsc"),
    (smSizeDesc,  "sort.sizeDesc"),
    (smSizeAsc,   "sort.sizeAsc"),
    (smAlphaAsc,  "sort.alphaAsc"),
    (smAlphaDesc, "sort.alphaDesc")]
  typeGroups: array[4, tuple[key: string, exts, shown: seq[string]]] = [
    ("type.books", @["fb2", "epub", "djvu", "djv", "pdf"], @["pdf", "djvu", "fb2", "epub"]),
    ("type.docs",  @["doc", "docx", "odt", "rtf"],         @["doc", "docx", "odt", "rtf"]),
    ("type.text",  @["txt", "md", "rst"],                  @["txt", "md", "rst"]),
    ("type.web",   @["html", "htm", "xhtml", "xml", "json", "csv"], @["html", "htm", "xhtml", "xml"])]


  langDefs: array[9, tuple[code, name: string]] = [
    ("",   ""),                      # «любой» — подпись из i18n
    ("ru", "Русский"), ("en", "English"), ("de", "Deutsch"), ("fr", "Français"),
    ("es", "Español"), ("it", "Italiano"), ("pt", "Português"), ("uk", "Українська")]


type
  FormValues* = object
    ## Снимок формы — чтобы пересборка интерфейса (смена языка) не стирала ввод.
    text*:      string
    modeIdx*:   int
    sortIdx*:   int
    groups*:    array[4, bool]
    otherExts*: string
    folderIdx*: int
    langIdx*:   int
    dateFrom*, dateTo*, sizeMin*, sizeMax*: string


var
  queryEntry:   GtkEntry
  modeDrop:     GtkDropDown
  sortDrop:     GtkDropDown
  groupChecks:  array[4, GtkCheckButton]
  otherEntry:   GtkEntry
  folderDrop:   GtkDropDown
  langDrop:     GtkDropDown
  dateFromEnt, dateToEnt, sizeMinEnt, sizeMaxEnt: GtkEntry
  syntaxHint:   GtkLabel
  shownFolders: seq[string]   ## пункты списка «Папка» (без «Все папки»)


proc onActivateEntry(e: GtkWidget, data: gpointer) {.cdecl.} =
  fire(hooks.search)


proc onSearchClicked(b: GtkWidget, data: gpointer) {.cdecl.} =
  fire(hooks.search)


proc onResetClicked(b: GtkWidget, data: gpointer) {.cdecl.} =
  fire(hooks.resetForm)


proc updateSyntaxHint() =
  ## Подсказка по булеву синтаксису видна только в булевом режиме.
  let isBool = modeDefs[selectedIndex(modeDrop)].mode == smBoolean
  gtk_widget_set_visible(syntaxHint, gbool(isBool))


proc onModeChanged(d: GtkWidget, pspec: pointer, data: gpointer) {.cdecl.} =
  updateSyntaxHint()


proc folderItems(): seq[string] =
  ## «Все папки» + папки индекса.
  result = @[tr("form.allFolders")]
  for d in state.settings.dirs:
    add(result, d)


proc refreshFolderList*() =
  ## Перечитать список папок из настроек (после добавления/удаления папки).
  if folderDrop == nil:
    return
  # Выбранная папка сохраняется по пути: номера после удаления сдвигаются.
  var
    chosen = ""
    idx = selectedIndex(folderDrop)
  if idx > 0 and idx <= len(shownFolders):
    chosen = shownFolders[idx - 1]
  shownFolders = state.settings.dirs
  setDropdownItems(folderDrop, folderItems(), find(shownFolders, chosen) + 1)


proc onQueryKey(ctl: pointer, keyval, keycode, mods: cuint, data: gpointer): gboolean {.cdecl.} =
  ## ↓ в строке запроса — перейти к списку результатов.
  if keyval == keyDown and (mods and (ctrlMask or altMask)) == 0:
    fire(hooks.focusResults)
    return 1
  result = 0


proc buildSearchPanel*(): GtkWidget =
  let
    inner = vbox(10, "panel-inner")
    queryRow = hbox(6)
  queryEntry = entry(tr("form.queryHint"), "query-entry")
  gtk_widget_set_hexpand(queryEntry, TRUE)
  listen(queryEntry, "activate", cast[pointer](onActivateEntry))
  onKeys(queryEntry, cast[pointer](onQueryKey), capture = true)
  # К встроенному меню правой кнопки (вырезать, копировать, вставить) — свои пункты.
  let extra = g_menu_new()
  menuItem(extra, tr("menu.search.run"), "app.searchNow")
  menuItem(extra, tr("menu.search.reset"), "app.resetForm")
  gtk_entry_set_extra_menu(queryEntry, cast[GMenuModel](extra))
  let goBtn = iconButton("search", tr("form.search"), tr("form.searchTip"), "primary-btn", 18)
  listen(goBtn, "clicked", cast[pointer](onSearchClicked))
  gtk_box_append(queryRow, queryEntry)
  gtk_box_append(inner, queryRow)
  gtk_box_append(inner, goBtn)

  modeDrop = dropdown(@[tr(modeDefs[0].key), tr(modeDefs[1].key), tr(modeDefs[2].key),
                        tr(modeDefs[3].key), tr(modeDefs[4].key)], 0)
  for i in 0 ..< len(modeDefs):
    if modeDefs[i].mode == state.settings.searchMode:
      gtk_drop_down_set_selected(modeDrop, guint(i))
  listen(modeDrop, "notify::selected", cast[pointer](onModeChanged))
  gtk_box_append(inner, formRow(tr("form.mode"), modeDrop))
  syntaxHint = wrapLabel(tr("form.syntaxHint"), "hint-label")
  gtk_box_append(inner, syntaxHint)

  var sortNames: seq[string] = @[]
  for sd in sortDefs:
    add(sortNames, tr(sd.key))
  sortDrop = dropdown(sortNames, 0)
  for i in 0 ..< len(sortDefs):
    if sortDefs[i].sort == state.settings.sortMode:
      gtk_drop_down_set_selected(sortDrop, guint(i))
  gtk_box_append(inner, formRow(tr("form.sort"), sortDrop))

  gtk_box_append(inner, sectionTitle(tr("form.filters")))
  let typeBox = vbox(2)
  for i in 0 ..< len(typeGroups):
    # Одной строкой: «Книги (pdf, djvu, fb2, epub, …)»; полный список — в подсказке.
    groupChecks[i] = lineCheckbox(tr(typeGroups[i].key) & " (" &
                                  join(typeGroups[i].shown, ", ") & ", …)",
                                  join(typeGroups[i].exts, ", "))
    gtk_box_append(typeBox, groupChecks[i])
  gtk_box_append(inner, formRow(tr("form.types"), typeBox))
  otherEntry = entry(tr("form.otherExtsHint"))
  listen(otherEntry, "activate", cast[pointer](onActivateEntry))
  gtk_box_append(inner, otherEntry)

  folderDrop = dropdown(folderItems(), 0)
  shownFolders = state.settings.dirs
  gtk_box_append(inner, formRow(tr("form.folder"), folderDrop))

  var langNames: seq[string] = @[tr("form.anyLang")]
  for i in 1 ..< len(langDefs):
    add(langNames, langDefs[i].name)
  langDrop = dropdown(langNames, 0)
  gtk_box_append(inner, formRow(tr("form.lang"), langDrop))

  let dates = hbox(6)
  dateFromEnt = entry(tr("form.dateFrom"))
  dateToEnt = entry(tr("form.dateTo"))
  for e in [dateFromEnt, dateToEnt]:
    gtk_widget_set_hexpand(e, TRUE)
    listen(e, "activate", cast[pointer](onActivateEntry))
    gtk_box_append(dates, e)
  gtk_box_append(inner, formRow(tr("form.date"), dates))

  let sizes = hbox(6)
  sizeMinEnt = entry(tr("form.sizeMin"))
  sizeMaxEnt = entry(tr("form.sizeMax"))
  for e in [sizeMinEnt, sizeMaxEnt]:
    gtk_widget_set_hexpand(e, TRUE)
    listen(e, "activate", cast[pointer](onActivateEntry))
    gtk_box_append(sizes, e)
  gtk_box_append(inner, formRow(tr("form.size"), sizes))

  let resetBtn = iconButton("reset", tr("form.reset"), "", "nav-btn", 18)
  listen(resetBtn, "clicked", cast[pointer](onResetClicked))
  gtk_box_append(inner, resetBtn)

  let
    sc   = scrolled(inner, leftPanelWidth - 6)
    side = vbox(0, "glass clip")
  gtk_widget_set_size_request(side, cint(leftPanelWidth), -1)
  gtk_box_append(side, vbox(0, "accent-line"))
  gtk_box_append(side, sc)
  result = side
  updateSyntaxHint()


proc readRequest*(): SearchRequest =
  ## Условия формы -> SearchRequest (первая страница результатов).
  result = defaultRequest()
  result.text   = strip(entryText(queryEntry))
  result.mode   = modeDefs[selectedIndex(modeDrop)].mode
  result.sort   = sortDefs[selectedIndex(sortDrop)].sort
  result.scheme = state.settings.scheme
  result.limit  = state.settings.pageSize
  for i in 0 ..< len(typeGroups):
    if toBool(gtk_check_button_get_active(groupChecks[i])):
      for e in typeGroups[i].exts:
        add(result.exts, e)
  for e in split(entryText(otherEntry), {',', ' ', ';'}):
    let t = strip(e, chars = {'.', ' '})
    if len(t) > 0:
      add(result.exts, toLowerAscii(t))
  let fi = selectedIndex(folderDrop)
  if fi > 0 and fi <= len(state.settings.dirs):
    var p = state.settings.dirs[fi - 1]
    if len(p) > 0:
      if p[^1] notin {DirSep, AltSep}:
        add(p, DirSep)
      result.pathPrefix = p
  result.lang       = langDefs[selectedIndex(langDrop)].code
  result.dateAfter  = parseDateInput(entryText(dateFromEnt))
  result.dateBefore = parseDateInput(entryText(dateToEnt))
  result.minBytes   = parseSizeMb(entryText(sizeMinEnt))
  result.maxBytes   = parseSizeMb(entryText(sizeMaxEnt))


proc hasAnyCondition*(r: SearchRequest): bool =
  ## Есть ли что искать: текст или хотя бы один фильтр.
  len(r.text) > 0 or len(r.exts) > 0 or len(r.pathPrefix) > 0 or len(r.lang) > 0 or
    len(r.dateAfter) > 0 or len(r.dateBefore) > 0 or r.minBytes > 0 or r.maxBytes > 0


proc captureForm*(): FormValues =
  if queryEntry == nil:
    return
  result.text      = entryText(queryEntry)
  result.modeIdx   = selectedIndex(modeDrop)
  result.sortIdx   = selectedIndex(sortDrop)
  for i in 0 ..< 4:
    result.groups[i] = toBool(gtk_check_button_get_active(groupChecks[i]))
  result.otherExts = entryText(otherEntry)
  result.folderIdx = selectedIndex(folderDrop)
  result.langIdx   = selectedIndex(langDrop)
  result.dateFrom  = entryText(dateFromEnt)
  result.dateTo    = entryText(dateToEnt)
  result.sizeMin   = entryText(sizeMinEnt)
  result.sizeMax   = entryText(sizeMaxEnt)


proc applyForm*(f: FormValues) =
  setEntryText(queryEntry, f.text)
  gtk_drop_down_set_selected(modeDrop, guint(f.modeIdx))
  gtk_drop_down_set_selected(sortDrop, guint(f.sortIdx))
  for i in 0 ..< 4:
    gtk_check_button_set_active(groupChecks[i], gbool(f.groups[i]))
  setEntryText(otherEntry, f.otherExts)
  gtk_drop_down_set_selected(folderDrop, guint(f.folderIdx))
  gtk_drop_down_set_selected(langDrop, guint(f.langIdx))
  setEntryText(dateFromEnt, f.dateFrom)
  setEntryText(dateToEnt, f.dateTo)
  setEntryText(sizeMinEnt, f.sizeMin)
  setEntryText(sizeMaxEnt, f.sizeMax)
  updateSyntaxHint()


proc resetForm*() =
  ## Очистить все поля (режим и сортировка остаются).
  var f = captureForm()
  f.text = ""
  f.groups = [false, false, false, false]
  f.otherExts = ""
  f.folderIdx = 0
  f.langIdx = 0
  f.dateFrom = ""
  f.dateTo = ""
  f.sizeMin = ""
  f.sizeMax = ""
  applyForm(f)


proc focusQuery*() =
  if queryEntry != nil:
    discard gtk_widget_grab_focus(queryEntry)


proc setQueryText*(text: string) =
  setEntryText(queryEntry, text)
