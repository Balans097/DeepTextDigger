################################################################
##  viewer.nim — центральная область: приветствие, просмотр документа
##
##  Страница «viewer» показывает полный текст выбранного файла с
##  подсвеченными словами запроса и навигацией по вхождениям
##  (предыдущее / следующее). Страница «welcome» — экран приветствия с
##  краткой инструкцией и сводкой об индексе.
##  Текст приходит уже готовым из фонового потока (helpers.DocOut):
##  здесь он только вставляется в GtkTextBuffer и размечается тегами.
################################################################

import std/os
import docsWorker
import libGTK4, uikit, i18n, appstate, engine, highlight, helpers, config, themes, pageview


var
  titleLabel, pathLabel, metaLabel, hitLabel: GtkLabel
  prevBtn, nextBtn, pageBtn: GtkWidget
  textView:      GtkWidget
  buffer:        GtkTextBuffer
  hitTag, curTag: GtkTextTag
  viewStack:     GtkStack
  msgLabel:      GtkLabel
  scrollMark:    pointer
  currentShown:  bool                      ## выделено ли сейчас текущее вхождение
  welcomeStats:  GtkLabel
  lastMeta:      string


proc onPrev(b: GtkWidget, data: gpointer) {.cdecl.} =
  fire(hooks.hitPrev)


proc onNext(b: GtkWidget, data: gpointer) {.cdecl.} =
  fire(hooks.hitNext)


proc onOpenFile(b: GtkWidget, data: gpointer) {.cdecl.} =
  fire(hooks.openFile)


proc onOpenFolder(b: GtkWidget, data: gpointer) {.cdecl.} =
  fire(hooks.openFolder)


proc onCopyPath(b: GtkWidget, data: gpointer) {.cdecl.} =
  fire(hooks.copyPath)


proc onOpenPage(b: GtkWidget, data: gpointer) {.cdecl.} =
  fire(hooks.openAtPage)


# ============================================================================
# Страница документа
# ============================================================================

proc buildViewerPage(): GtkWidget =
  let panel = vbox(0, "glass clip")
  gtk_box_append(panel, vbox(0, "accent-line"))

  # ---- шапка: название, путь, действия ----
  let head = vbox(4, "viewer-head")
  titleLabel = label("", "viewer-title")
  gtk_label_set_ellipsize(titleLabel, PANGO_ELLIPSIZE_END)
  pathLabel = label("", "viewer-path")
  gtk_label_set_ellipsize(pathLabel, PANGO_ELLIPSIZE_MIDDLE)
  gtk_label_set_selectable(pathLabel, TRUE)
  metaLabel = label("", "viewer-meta")
  gtk_box_append(head, titleLabel)
  gtk_box_append(head, pathLabel)
  gtk_box_append(head, metaLabel)

  let actions = hbox(6)
  let
    openB   = iconButton("open", tr("view.openFile"), "", "chip-btn", 16)
    folderB = iconButton("folder", "", tr("view.openFolder"), "chip-btn", 16)
    copyB   = iconButton("copy", "", tr("view.copyPath"), "chip-btn", 16)
  listen(openB, "clicked", cast[pointer](onOpenFile))
  pageBtn = iconButton("open", tr("view.openPage"), tr("view.openPageTip"), "chip-btn", 16)
  listen(pageBtn, "clicked", cast[pointer](onOpenPage))
  gtk_widget_set_visible(pageBtn, FALSE)
  listen(folderB, "clicked", cast[pointer](onOpenFolder))
  listen(copyB, "clicked", cast[pointer](onCopyPath))
  let spacer = hbox(0)
  gtk_widget_set_hexpand(spacer, TRUE)
  prevBtn = iconButton("prev", "", tr("view.prevHit"), "chip-btn", 16)
  nextBtn = iconButton("next", "", tr("view.nextHit"), "chip-btn", 16)
  listen(prevBtn, "clicked", cast[pointer](onPrev))
  listen(nextBtn, "clicked", cast[pointer](onNext))
  hitLabel = label("", "hit-label")
  for w in [GtkWidget(openB), pageBtn, folderB, copyB, spacer, prevBtn, hitLabel, nextBtn]:
    gtk_box_append(actions, w)
  gtk_box_append(head, actions)
  gtk_box_append(panel, head)

  # ---- тело: текст / загрузка / ошибка ----
  textView = gtk_text_view_new()
  css(textView, "doc-view")
  gtk_text_view_set_editable(textView, FALSE)
  # Каретка нужна, чтобы по тексту можно было ходить стрелками и выделять
  # его с клавиатуры (Shift+стрелки); править текст всё равно нельзя.
  gtk_text_view_set_cursor_visible(textView, TRUE)
  setTextWrap(textView, GTK_WRAP_WORD_CHAR)
  gtk_text_view_set_left_margin(textView, 28)
  gtk_text_view_set_right_margin(textView, 28)
  gtk_text_view_set_top_margin(textView, 18)
  gtk_text_view_set_bottom_margin(textView, 24)
  buffer = gtk_text_view_get_buffer(textView)
  hitTag = gtk_text_buffer_create_tag(buffer, "hit", "background", cstring(activePalette.hitBg),
                                      "foreground", cstring(textColor(activePalette)), nil)
  curTag = gtk_text_buffer_create_tag(buffer, "current", "background", cstring(activePalette.hitCur),
                                      "foreground", cstring(textColor(activePalette)),
                                      "weight", cint(700), nil)
  # К встроенному меню (Копировать, Выделить всё) добавляем свои пункты.
  let
    extra = g_menu_new()
    navSec = g_menu_new()
  menuItem(navSec, tr("menu.search.next"), "app.nextHit")
  menuItem(navSec, tr("menu.search.prev"), "app.prevHit")
  menuSection(extra, navSec)
  let fileSec = g_menu_new()
  menuItem(fileSec, tr("menu.file.openFile"), "app.openFile")
  menuItem(fileSec, tr("menu.file.openFolder"), "app.openFolder")
  menuItem(fileSec, tr("menu.file.copyPath"), "app.copyPath")
  menuSection(extra, fileSec)
  gtk_text_view_set_extra_menu(textView, cast[GMenuModel](extra))
  var it: GtkTextIter
  gtk_text_buffer_get_start_iter(buffer, addr(it))
  scrollMark = gtk_text_buffer_create_mark(buffer, "scroll-target", addr(it), TRUE)
  currentShown = false

  msgLabel = wrapLabel("", "empty-hint")
  gtk_widget_set_valign(msgLabel, GTK_ALIGN_CENTER)
  margins(msgLabel, 40)

  viewStack = gtk_stack_new()
  discard gtk_stack_add_named(viewStack, scrolled(textView), "text")
  discard gtk_stack_add_named(viewStack, msgLabel, "message")
  expand(viewStack)
  gtk_box_append(panel, viewStack)
  expand(panel)
  margins(panel, panelMargin)
  result = panel


# ============================================================================
# Страница приветствия
# ============================================================================

proc buildWelcomePage(): GtkWidget =
  let
    panel = vbox(0, "glass clip")
    inner = vbox(10, "welcome-inner")
  gtk_box_append(panel, vbox(0, "accent-line accent-warm"))
  gtk_widget_set_valign(inner, GTK_ALIGN_CENTER)
  gtk_widget_set_halign(inner, GTK_ALIGN_CENTER)
  gtk_box_append(inner, iconImage("logo", 72))
  gtk_box_append(inner, label(appName, "welcome-title", true))
  gtk_box_append(inner, label(tr("welcome.subtitle"), "welcome-sub", true))
  for k in ["welcome.step1", "welcome.step2", "welcome.step3"]:
    let l = wrapLabel(tr(k), "welcome-step")
    gtk_label_set_max_width_chars(l, 56)
    gtk_box_append(inner, l)
  welcomeStats = label("", "welcome-stats", true)
  gtk_box_append(inner, welcomeStats)
  gtk_box_append(panel, inner)
  expand(inner)
  expand(panel)
  margins(panel, panelMargin)
  result = panel


proc setWelcomeStats*(text: string) =
  if welcomeStats != nil:
    gtk_label_set_text(welcomeStats, cstring(text))


proc applyViewerTheme*(pal: Palette) =
  ## Цвета подсветки слов под новую тему: на светлых — чёрный текст на светлом
  ## маркере, на тёмной — белый на тёмном.
  if hitTag == nil:
    return
  g_object_set(hitTag, "background", cstring(pal.hitBg),
               "foreground", cstring(textColor(pal)), nil)
  g_object_set(curTag, "background", cstring(pal.hitCur),
               "foreground", cstring(textColor(pal)), nil)


proc focusDoc*() =
  ## Фокус — в текст документа (стрелки, PgUp/PgDn, выделение с клавиатуры).
  if textView != nil:
    discard gtk_widget_grab_focus(textView)


proc buildViewer*(): tuple[viewer, welcome: GtkWidget] =
  result = (buildViewerPage(), buildWelcomePage())


# ============================================================================
# Показ документа
# ============================================================================

proc updateHitUi() =
  ## Подпись «вхождение 3 из 27» и доступность кнопок.
  let n = len(state.docHits)
  if n == 0:
    gtk_label_set_text(hitLabel, cstring(tr("view.noHits")))
  else:
    # Если вхождений больше лимита подсветки, честно пишем «20000+».
    let total = if n >= maxViewerHits: $n & "+" else: $n
    var text = $(state.hitCursor + 1) & " / " & total
    if state.docFormsOnly:
      text = tr("view.formsOnly") & ": " & text
    gtk_label_set_text(hitLabel, cstring(text))
  # Кнопки активны и при единственном вхождении: пользователь мог пролистать
  # текст далеко в сторону, и нажатие вернёт его к найденному месту
  # (gotoHit берёт номер по модулю n, поэтому при n == 1 это всегда оно).
  gtk_widget_set_sensitive(prevBtn, gbool(n > 0))
  gtk_widget_set_sensitive(nextBtn, gbool(n > 0))


proc showHeader*(r: SearchResult) =
  ## Заполнить шапку по результату поиска (до прихода текста).
  let ttl = if len(r.title) > 0: r.title else: splitFile(r.path).name
  gtk_label_set_text(titleLabel, cstring(ttl))
  gtk_label_set_text(pathLabel, cstring(r.path))
  lastMeta = humanSize(r.fileSize) & "  ·  " & fileDateText(r.modified)
  if len(r.lang) > 0 and r.lang != "und":
    lastMeta &= "  ·  " & r.lang
  gtk_label_set_text(metaLabel, cstring(lastMeta))
  gtk_widget_set_visible(pageBtn, gbool(isPaged(r.path)))


proc showLoading*() =
  gtk_label_set_text(msgLabel, cstring(tr("view.loading")))
  gtk_stack_set_visible_child_name(viewStack, "message")
  gtk_label_set_text(hitLabel, "")
  gtk_widget_set_sensitive(prevBtn, FALSE)
  gtk_widget_set_sensitive(nextBtn, FALSE)


proc showError*(msg: string) =
  gtk_label_set_text(msgLabel, cstring(tr("view.error") & "\n\n" & msg))
  gtk_stack_set_visible_child_name(viewStack, "message")
  gtk_label_set_text(hitLabel, "")
  state.docHits = @[]
  gtk_widget_set_sensitive(prevBtn, FALSE)
  gtk_widget_set_sensitive(nextBtn, FALSE)


proc scrollToHit() =
  ## Прокрутить к метке. scroll_to_mark сам дожидается раскладки текста, так что
  ## откладывать вызов не нужно (отложенный через idle мог не выполняться, пока
  ## идёт анимация фона, а затем сработать по уже удалённому виджету).
  gtk_text_view_scroll_to_mark(textView, scrollMark, 0.1, TRUE, 0.0, 0.3)


proc iterAt(charPos: int): GtkTextIter =
  gtk_text_buffer_get_iter_at_offset(buffer, addr(result), cint(charPos))


proc tagHit(tag: GtkTextTag, h: Hit, on: bool) =
  ## Наложить (on) или снять тег со всего, что красится у вхождения: со слов
  ## группы «рядом» по отдельности, иначе — с вхождения целиком.
  let ranges = if len(h.parts) > 0: h.parts else: @[(a: h.charPos, b: h.charEnd)]
  for r in ranges:
    var
      a = iterAt(r.a)
      b = iterAt(r.b)
    if on:
      gtk_text_buffer_apply_tag(buffer, tag, addr(a), addr(b))
    else:
      gtk_text_buffer_remove_tag(buffer, tag, addr(a), addr(b))


proc gotoHit*(i: int) =
  ## Перейти к i-му вхождению: выделить его цветом и прокрутить к нему.
  let n = len(state.docHits)
  if n == 0:
    updateHitUi()
    return
  var k = i mod n
  if k < 0:
    k += n
  # снять выделение с прежнего (его номер ещё в state.hitCursor)
  if currentShown:
    tagHit(curTag, state.docHits[state.hitCursor], false)
  state.hitCursor = k
  tagHit(curTag, state.docHits[k], true)
  currentShown = true
  var a = iterAt(state.docHits[k].charPos)
  gtk_text_buffer_move_mark(buffer, scrollMark, addr(a))
  scrollToHit()
  updateHitUi()


proc showDoc*(d: DocOut) =
  ## Вставить загруженный документ, подсветить вхождения, перейти к первому.
  gtk_text_buffer_set_text(buffer, cstring(d.text), cint(len(d.text)))
  currentShown = false
  state.docHits = d.hits
  state.docText = d.text
  state.docFormsOnly = d.formsOnly
  state.hitCursor = 0
  # Подсветка: итератор двигается вперёд от вхождения к вхождению, поэтому
  # весь проход линеен по длине текста (а не «по длине × число вхождений»).
  var
    cur: GtkTextIter
    last = 0
  gtk_text_buffer_get_start_iter(buffer, addr(cur))
  for h in d.hits:
    let ranges = if len(h.parts) > 0: h.parts else: @[(a: h.charPos, b: h.charEnd)]
    for r in ranges:
      discard gtk_text_iter_forward_chars(addr(cur), cint(r.a - last))
      last = r.a
      var e = cur
      discard gtk_text_iter_forward_chars(addr(e), cint(r.b - r.a))
      gtk_text_buffer_apply_tag(buffer, hitTag, addr(cur), addr(e))
  gtk_stack_set_visible_child_name(viewStack, "text")
  var meta = lastMeta
  if d.words > 0:
    meta &= "  ·  " & $d.words & " " & tr("view.words")
  if d.truncated:
    meta &= "  ·  " & tr("view.truncated")
  gtk_label_set_text(metaLabel, cstring(meta))
  if len(d.title) > 0:
    gtk_label_set_text(titleLabel, cstring(d.title))
  if len(d.hits) > 0:
    gotoHit(0)
  else:
    var it0: GtkTextIter
    gtk_text_buffer_get_start_iter(buffer, addr(it0))
    gtk_text_buffer_move_mark(buffer, scrollMark, addr(it0))
    scrollToHit()
    updateHitUi()
