################################################################
##  logview.nim — центральная страница «Журнал индексации»
##
##  Показывается в режиме «Индекс»: крупные счётчики и прокручиваемый
##  журнал событий (какие папки просмотрены, какие файлы добавлены,
##  обновлены и удалены, какие не удалось прочитать и почему).
################################################################

import libGTK4, uikit, i18n, indexer, config


var
  tileValues: array[6, GtkLabel]
  logBuffer:  GtkTextBuffer
  logView:    GtkWidget
  endMark:    pointer

const tileKeys = ["idx.cnt.added", "idx.cnt.updated", "idx.cnt.skipped",
                  "idx.cnt.removed", "idx.cnt.dups", "idx.cnt.failed"]


proc buildLogPage*(): GtkWidget =
  let panel = vbox(0, "glass clip")
  gtk_box_append(panel, vbox(0, "accent-line accent-warm"))
  let tiles = hbox(10, "tiles")
  for i in 0 ..< 6:
    let
      card = vbox(2, "stat-card")
      v    = label("0", "stat-value", true)
      n    = label(tr(tileKeys[i]), "stat-name", true)
    gtk_widget_set_hexpand(card, TRUE)
    gtk_box_append(card, v)
    gtk_box_append(card, n)
    gtk_box_append(tiles, card)
    tileValues[i] = v
  gtk_box_append(panel, tiles)
  gtk_box_append(panel, label(tr("log.title"), "page-caption"))
  logView = gtk_text_view_new()
  css(logView, "log-view")
  gtk_text_view_set_editable(logView, FALSE)
  gtk_text_view_set_cursor_visible(logView, FALSE)
  setTextWrap(logView, GTK_WRAP_WORD_CHAR)
  gtk_text_view_set_left_margin(logView, 16)
  gtk_text_view_set_right_margin(logView, 16)
  gtk_text_view_set_top_margin(logView, 10)
  gtk_text_view_set_monospace(logView, TRUE)
  logBuffer = gtk_text_view_get_buffer(logView)
  var it0: GtkTextIter
  gtk_text_buffer_get_end_iter(logBuffer, addr(it0))
  endMark = gtk_text_buffer_create_mark(logBuffer, "log-end", addr(it0), FALSE)
  gtk_box_append(panel, scrolled(logView))
  expand(panel)
  margins(panel, panelMargin)
  result = panel


proc setTiles*(s: IndexSnapshot) =
  ## Обновить крупные счётчики.
  if tileValues[0] == nil:
    return
  let vals = [s.added, s.updated, s.skipped, s.removed, s.duplicates, s.failed]
  for i in 0 ..< 6:
    gtk_label_set_text(tileValues[i], cstring($vals[i]))


proc appendLog*(line: string) =
  ## Дописать строку (или пачку строк через \n) в конец журнала.
  if logBuffer == nil:
    return
  let t = line & "\n"
  var endIt: GtkTextIter
  gtk_text_buffer_get_end_iter(logBuffer, addr(endIt))
  gtk_text_buffer_insert(logBuffer, addr(endIt), cstring(t), cint(len(t)))
  # Прокрутка к последней строке — через метку в конце буфера.
  gtk_text_buffer_get_end_iter(logBuffer, addr(endIt))
  gtk_text_buffer_move_mark(logBuffer, endMark, addr(endIt))
  gtk_text_view_scroll_to_mark(logView, endMark, 0.0, FALSE, 0.0, 1.0)
