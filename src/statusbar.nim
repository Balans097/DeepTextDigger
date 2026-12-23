################################################################
##  statusbar.nim — строка состояния
##
##  Слева — сообщение о том, что происходит, а при наведении на кнопку
##  или флажок — её подсказка. Правее — отдельные участки:
##    результаты поиска · открытый документ · размер индекса ·
##    ход индексации (полоска и счётчик, только пока идёт работа) ·
##    постоянная подсказка по клавишам.
################################################################

import libGTK4, uikit, i18n, appstate


var
  resultsSeg, docSeg, indexSeg, activitySeg: GtkLabel
  activityBox: GtkWidget
  activityBar: GtkProgressBar


proc segment(classes = ""): GtkLabel =
  result = label("", "status-seg " & classes)
  gtk_widget_set_visible(result, FALSE)
  gtk_label_set_ellipsize(result, PANGO_ELLIPSIZE_END)


proc setSeg(seg: GtkLabel, text: string) =
  ## Участок строки состояния; пустой текст — участок скрыт.
  if seg == nil:
    return
  gtk_label_set_text(seg, cstring(text))
  gtk_widget_set_visible(seg, gbool(len(text) > 0))


proc setResultsInfo*(text: string) =
  setSeg(resultsSeg, text)


proc setDocInfo*(text: string) =
  setSeg(docSeg, text)


proc setIndexInfo*(text: string) =
  setSeg(indexSeg, text)


proc setActivity*(running: bool, text: string, fraction: float) =
  ## Ход фоновой работы. fraction < 0 — полоса «бегает» (объём неизвестен).
  if activityBox == nil:
    return
  gtk_widget_set_visible(activityBox, gbool(running))
  if not running:
    return
  gtk_label_set_text(activitySeg, cstring(text))
  if fraction < 0:
    gtk_progress_bar_pulse(activityBar)
  else:
    gtk_progress_bar_set_fraction(activityBar, fraction)


proc buildStatusBar*(): GtkWidget =
  let
    bar  = hbox(0, "status-strip")
    main = label(tr("status.ready"), "status-main")
    hint = label(tr("status.hint"), "status-hint")
  gtk_widget_set_hexpand(main, TRUE)
  gtk_label_set_ellipsize(main, PANGO_ELLIPSIZE_END)
  gtk_label_set_xalign(main, 0.0)
  gtk_label_set_xalign(hint, 1.0)
  gtk_label_set_ellipsize(hint, PANGO_ELLIPSIZE_END)
  resultsSeg = segment()
  docSeg = segment()
  indexSeg = segment()
  activitySeg = label("", "status-seg-text")
  activityBar = gtk_progress_bar_new()
  css(activityBar, "status-progress")
  gtk_widget_set_valign(activityBar, GTK_ALIGN_CENTER)
  activityBox = hbox(8, "status-seg")
  gtk_box_append(activityBox, activityBar)
  gtk_box_append(activityBox, activitySeg)
  gtk_widget_set_visible(activityBox, FALSE)
  gtk_box_append(bar, main)
  gtk_box_append(bar, activityBox)
  gtk_box_append(bar, resultsSeg)
  gtk_box_append(bar, docSeg)
  gtk_box_append(bar, indexSeg)
  gtk_box_append(bar, hint)
  state.statusLabel = main
  state.hintLabel = hint
  hintHook = setHint
  result = bar
