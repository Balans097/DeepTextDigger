################################################################
##  resultspanel.nim — правая выдвижная панель: список найденных файлов
##
##  Каждая строка: расширение-«бейдж», название, процент релевантности,
##  путь, фрагмент текста с выделенными словами запроса и размер/дата.
##  Фрагменты потом уточняются фоновым потоком (setSnippet), поэтому
##  метки фрагментов запоминаются по номеру результата.
################################################################

import std/[os, strutils]
import docsWorker
import libGTK4, uikit, i18n, appstate, engine, highlight, config


var
  summaryLabel:  GtkLabel
  suggestBtn:    GtkWidget
  suggestLabel:  GtkLabel
  listBox:       GtkListBox
  contentStack:  GtkStack
  emptyLabel:    GtkLabel
  moreBtn:       GtkWidget
  snippetLabels: seq[GtkLabel]
  rowsShown:     int
  muteSelect:    bool          ## true — выбор строки сделан программно, hook не вызывать
  resScroll:     GtkWidget     ## прокрутка списка (нужна, чтобы показывать выбранную строку)


proc onRowSelected(l: GtkWidget, row: pointer, data: gpointer) {.cdecl.} =
  if muteSelect or row == nil:
    return
  if state.selected == int(gtk_list_box_row_get_index(row)):
    return
  if hooks.selectResult != nil:
    hooks.selectResult(int(gtk_list_box_row_get_index(row)))


proc onRowActivated(l: GtkWidget, row: pointer, data: gpointer) {.cdecl.} =
  ## Enter на строке (или двойной щелчок): файл не открываем — текст уже
  ## в средней панели, а кнопка «Открыть файл» рядом. Переходим к тексту.
  fire(hooks.focusViewer)


proc ensureVisible*(idx: int) =
  ## Прокрутить список так, чтобы строка idx была видна целиком.
  if resScroll == nil or idx < 0:
    return
  let adj = gtk_scrolled_window_get_vadjustment(resScroll)
  if adj == nil:
    return
  var top = 0.0
  for i in 0 ..< idx:
    let r = gtk_list_box_get_row_at_index(listBox, cint(i))
    if r != nil:
      top += float(gtk_widget_get_height(r))
  let row = gtk_list_box_get_row_at_index(listBox, cint(idx))
  if row == nil:
    return
  let
    h = float(gtk_widget_get_height(row))
    value = float(gtk_adjustment_get_value(adj))
    page = float(gtk_adjustment_get_page_size(adj))
  if top < value:
    gtk_adjustment_set_value(adj, top)
  elif top + h > value + page:
    gtk_adjustment_set_value(adj, top + h - page)


proc gotoRow(idx: int) =
  ## Перейти на строку idx с клавиатуры: выбрать, показать, передать фокус.
  if rowsShown == 0:
    return
  let
    i = max(0, min(idx, rowsShown - 1))
    row = gtk_list_box_get_row_at_index(listBox, cint(i))
  if row == nil:
    return
  gtk_list_box_select_row(listBox, row)
  discard gtk_widget_grab_focus(row)
  ensureVisible(i)


proc currentRow(): int =
  if state.selected >= 0: state.selected else: 0


proc onListKey(ctl: pointer, keyval, keycode, mods: cuint, data: gpointer): gboolean {.cdecl.} =
  ## Клавиши списка результатов: ↓/↑ — следующий/предыдущий, →/← — в конец/
  ## в начало списка, Home/End/PgUp/PgDn, Enter — к тексту, Esc — к запросу.
  if (mods and (ctrlMask or altMask)) != 0:
    return 0
  result = 1
  case keyval
  of keyDown:  gotoRow(currentRow() + 1)
  of keyUp:    gotoRow(currentRow() - 1)
  of keyRight, keyEnd: gotoRow(rowsShown - 1)
  of keyLeft, keyHome: gotoRow(0)
  of keyPageDown: gotoRow(currentRow() + 8)
  of keyPageUp:   gotoRow(currentRow() - 8)
  of keyReturn, keyKpEnter: fire(hooks.focusViewer)
  of keyEscape: fire(hooks.focusQuery)
  else: result = 0


proc beforeListMenu(x, y: float): bool =
  ## Правая кнопка: сначала выделяем строку под курсором. С клавиатуры
  ## (y < 0) меню относится к уже выбранной строке.
  if y < 0:
    return state.selected >= 0
  let row = gtk_list_box_get_row_at_y(listBox, cint(y))
  if row == nil:
    return false
  let i = int(gtk_list_box_row_get_index(row))
  if state.selected != i:
    gtk_list_box_select_row(listBox, row)
  result = true


proc onMoreClicked(b: GtkWidget, data: gpointer) {.cdecl.} =
  fire(hooks.showMore)


proc onSuggestClicked(b: GtkWidget, data: gpointer) {.cdecl.} =
  fire(hooks.applySuggestion)


proc buildResultsPanel*(): GtkWidget =
  let side = vbox(0, "glass clip")
  gtk_widget_set_size_request(side, cint(rightPanelWidth), -1)
  gtk_box_append(side, vbox(0, "accent-line accent-cool"))

  let head = hbox(8, "results-head")
  summaryLabel = label(tr("res.none"), "results-summary")
  gtk_widget_set_hexpand(summaryLabel, TRUE)
  gtk_box_append(head, summaryLabel)
  gtk_box_append(side, head)

  suggestLabel = label("", "suggest-label")
  suggestBtn = gtk_button_new()
  css(suggestBtn, "suggest-btn")
  gtk_button_set_child(suggestBtn, suggestLabel)
  listen(suggestBtn, "clicked", cast[pointer](onSuggestClicked))
  gtk_widget_set_visible(suggestBtn, FALSE)
  gtk_box_append(side, suggestBtn)

  listBox = gtk_list_box_new()
  css(listBox, "results-list")
  # BROWSE: строка, получившая фокус, сразу выбирается — стрелки сами
  # переключают документ. Одиночный щелчок только выбирает, не «активирует».
  gtk_list_box_set_selection_mode(listBox, GTK_SELECTION_BROWSE)
  gtk_list_box_set_activate_on_single_click(listBox, 0)
  onKeys(listBox, cast[pointer](onListKey), capture = true)
  let
    menu = g_menu_new()
    fileMenu = g_menu_new()
  menuItem(fileMenu, tr("menu.file.openFile"), "app.openFile")
  menuItem(fileMenu, tr("menu.file.openFolder"), "app.openFolder")
  menuItem(fileMenu, tr("menu.file.copyPath"), "app.copyPath")
  menuSection(menu, fileMenu)
  let navMenu = g_menu_new()
  menuItem(navMenu, tr("menu.search.nextRes"), "app.nextResult")
  menuItem(navMenu, tr("menu.search.prevRes"), "app.prevResult")
  menuSection(menu, navMenu)
  listen(listBox, "row-selected", cast[pointer](onRowSelected))
  listen(listBox, "row-activated", cast[pointer](onRowActivated))

  moreBtn = gtk_button_new_with_label(cstring(tr("res.more")))
  css(moreBtn, "more-btn")
  listen(moreBtn, "clicked", cast[pointer](onMoreClicked))
  gtk_widget_set_visible(moreBtn, FALSE)
  let listBoxWrap = vbox(0)
  gtk_box_append(listBoxWrap, listBox)
  gtk_box_append(listBoxWrap, moreBtn)
  # Меню крепится к обёртке, а не к самому GtkListBox (см. attachContextMenu).
  # Список стоит в обёртке первым, поэтому координата y у них общая.
  attachContextMenu(listBoxWrap, menu, beforeListMenu)

  emptyLabel = wrapLabel(tr("res.emptyHint"), "empty-hint")
  gtk_widget_set_valign(emptyLabel, GTK_ALIGN_CENTER)
  margins(emptyLabel, 24)

  contentStack = gtk_stack_new()
  resScroll = scrolled(listBoxWrap, rightPanelWidth - 6)
  discard gtk_stack_add_named(contentStack, resScroll, "list")
  discard gtk_stack_add_named(contentStack, emptyLabel, "empty")
  gtk_stack_set_visible_child_name(contentStack, "empty")
  expand(contentStack)
  gtk_box_append(side, contentStack)
  snippetLabels = @[]
  rowsShown = 0
  result = side


proc rowTitle(r: SearchResult): string =
  if len(r.title) > 0: r.title else: splitFile(r.path).name


proc snippetWithNote(i: int): string =
  ## Разметка фрагмента i; у документа без точной фразы — с пояснением.
  result = state.snippets[i]
  if i < len(state.formsOnly) and state.formsOnly[i]:
    result = "<i>" & escapeMarkup(tr("res.formsOnly")) & "</i> " & result


proc buildRow(i: int, r: SearchResult): GtkWidget =
  ## Строка списка для результата r с номером i.
  let
    row  = vbox(3, "result-row")
    top  = hbox(8)
    ext  = label(toUpperAscii(strip(r.fileType, chars = {'.'})), "ext-badge")
    ttl  = label(rowTitle(r), "result-title")
    pct  = label($r.percent & "%", "result-pct")
    path = label(r.path, "result-path")
    snip = label("", "result-snippet")
    meta = label(humanSize(r.fileSize) & "  ·  " & fileDateText(r.modified) &
                 (if len(r.lang) > 0 and r.lang != "und": "  ·  " & r.lang else: ""), "result-meta")
  gtk_label_set_ellipsize(ttl, PANGO_ELLIPSIZE_END)
  gtk_widget_set_hexpand(ttl, TRUE)
  gtk_label_set_ellipsize(path, PANGO_ELLIPSIZE_MIDDLE)
  gtk_label_set_max_width_chars(path, 10)
  gtk_widget_set_tooltip_text(path, cstring(r.path))
  gtk_label_set_wrap(snip, TRUE)
  gtk_label_set_wrap_mode(snip, PANGO_WRAP_WORD_CHAR)
  gtk_label_set_lines(snip, 3)
  gtk_label_set_ellipsize(snip, PANGO_ELLIPSIZE_END)
  gtk_label_set_max_width_chars(snip, 10)
  gtk_label_set_use_markup(snip, TRUE)
  if i < len(state.snippets) and len(state.snippets[i]) > 0:
    gtk_label_set_markup(snip, cstring(snippetWithNote(i)))
  gtk_box_append(top, ext)
  gtk_box_append(top, ttl)
  if r.percent > 0:
    gtk_box_append(top, pct)
  gtk_box_append(row, top)
  gtk_box_append(row, path)
  gtk_box_append(row, snip)
  gtk_box_append(row, meta)
  add(snippetLabels, snip)
  result = row


proc setSummary*(text: string) =
  gtk_label_set_text(summaryLabel, cstring(text))


proc showMessage*(text: string) =
  ## Показать вместо списка пояснение (ничего не найдено, ошибка и т. п.).
  gtk_label_set_text(emptyLabel, cstring(text))
  gtk_stack_set_visible_child_name(contentStack, "empty")
  gtk_widget_set_visible(moreBtn, FALSE)


proc showSuggestion*(text: string) =
  ## Кнопка «Возможно, вы имели в виду: …»; "" — скрыть.
  if len(text) == 0:
    gtk_widget_set_visible(suggestBtn, FALSE)
    return
  gtk_label_set_markup(suggestLabel,
    cstring(escapeMarkup(tr("res.didYouMean")) & " <b>" & escapeMarkup(text) & "</b>"))
  gtk_widget_set_visible(suggestBtn, TRUE)


proc renderResults*(append: bool) =
  ## Показать state.results. append = true — дописать строки после уже
  ## показанных (кнопка «Показать ещё»), иначе список строится заново.
  if not append:
    muteSelect = true
    clearList(listBox)
    muteSelect = false
    snippetLabels = @[]
    rowsShown = 0
  muteSelect = true
  for i in rowsShown ..< len(state.results):
    gtk_list_box_append(listBox, buildRow(i, state.results[i]))
  muteSelect = false
  rowsShown = len(state.results)
  if rowsShown > 0:
    gtk_stack_set_visible_child_name(contentStack, "list")
  gtk_widget_set_visible(moreBtn, gbool(state.haveMore))


proc selectRow*(idx: int) =
  ## Выделить строку программно (без вызова hooks.selectResult) и показать её.
  if idx < 0:
    muteSelect = true
    gtk_list_box_unselect_all(listBox)
    muteSelect = false
    return
  let row = gtk_list_box_get_row_at_index(listBox, cint(idx))
  if row != nil:
    muteSelect = true
    gtk_list_box_select_row(listBox, row)
    muteSelect = false
    ensureVisible(idx)


proc focusList*() =
  ## Передать фокус списку (выбранной строке, а если выбора нет — первой).
  if rowsShown == 0:
    return
  let i = if state.selected >= 0 and state.selected < rowsShown: state.selected else: 0
  gotoRow(i)


proc setSnippet*(idx: int, markup: string, formsOnly: bool) =
  ## Подставить уточнённый фрагмент в строку idx.
  if idx >= 0 and idx < len(snippetLabels):
    if idx < len(state.snippets):
      state.snippets[idx] = markup
      if idx < len(state.formsOnly):
        state.formsOnly[idx] = formsOnly
      gtk_label_set_markup(snippetLabels[idx], cstring(snippetWithNote(idx)))
