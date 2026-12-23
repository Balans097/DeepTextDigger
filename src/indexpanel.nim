################################################################
##  indexpanel.nim — левая панель в режиме «Индекс»
##
##  Список индексируемых папок, кнопки управления индексом, полоса
##  прогресса и сводка (сколько документов, когда обновлялся). Модуль
##  только показывает состояние, которое ему передаёт controller, и
##  сообщает о нажатиях через hooks.
################################################################

import libGTK4, uikit, i18n, appstate, engine, indexer, config


var
  folderList:   GtkListBox
  updateBtn, stopBtn, rebuildBtn, clearBtn: GtkWidget
  progress:     GtkProgressBar
  phaseLabel, countsLabel, currentLabel, statsLabel: GtkLabel


proc onAdd(b: GtkWidget, d: gpointer) {.cdecl.} = fire(hooks.addFolder)
proc onUpdate(b: GtkWidget, d: gpointer) {.cdecl.} = fire(hooks.indexUpdate)
proc onStop(b: GtkWidget, d: gpointer) {.cdecl.} = fire(hooks.indexStop)
proc onRebuild(b: GtkWidget, d: gpointer) {.cdecl.} = fire(hooks.indexRebuild)
proc onClear(b: GtkWidget, d: gpointer) {.cdecl.} = fire(hooks.indexClear)


proc onRemove(b: GtkWidget, d: gpointer) {.cdecl.} =
  ## В d лежит номер папки + 1 (0 нельзя отличить от nil).
  if hooks.removeFolder != nil:
    hooks.removeFolder(cast[int](d) - 1)


proc refreshFolderRows*() =
  ## Перестроить список папок по state.settings.dirs.
  if folderList == nil:
    return
  clearList(folderList)
  if len(state.settings.dirs) == 0:
    let l = wrapLabel(tr("idx.noFolders"), "empty-hint")
    margins(l, 10)
    gtk_list_box_append(folderList, l)
    return
  for i in 0 ..< len(state.settings.dirs):
    let
      row = hbox(6, "folder-row")
      nm  = label(state.settings.dirs[i], "folder-name")
      del = iconButton("trash", "", tr("idx.removeFolder"), "chip-btn", 14)
    gtk_label_set_ellipsize(nm, PANGO_ELLIPSIZE_MIDDLE)
    gtk_label_set_max_width_chars(nm, 10)
    gtk_widget_set_hexpand(nm, TRUE)
    gtk_widget_set_tooltip_text(nm, cstring(state.settings.dirs[i]))
    listen(del, "clicked", cast[pointer](onRemove), cast[gpointer](i + 1))
    gtk_box_append(row, nm)
    gtk_box_append(row, del)
    gtk_list_box_append(folderList, row)
    # Правая кнопка / клавиша «Menu» на строке: открыть, скопировать, убрать.
    let menu = g_menu_new()
    menuItemIdx(menu, tr("menu.folder.open"), "app.folderOpen", i)
    menuItemIdx(menu, tr("menu.folder.copy"), "app.folderCopy", i)
    let danger = g_menu_new()
    menuItemIdx(danger, tr("menu.folder.remove"), "app.folderRemove", i)
    menuSection(menu, danger)
    attachContextMenu(gtk_widget_get_parent(row), menu)


proc buildIndexPanel*(): GtkWidget =
  let inner = vbox(10, "panel-inner")
  gtk_box_append(inner, sectionTitle(tr("idx.folders")))
  folderList = gtk_list_box_new()
  css(folderList, "folder-list")
  gtk_list_box_set_selection_mode(folderList, GTK_SELECTION_NONE)
  gtk_box_append(inner, folderList)
  let addB = iconButton("folderadd", tr("idx.addFolder"), "", "nav-btn", 18)
  listen(addB, "clicked", cast[pointer](onAdd))
  gtk_box_append(inner, addB)

  gtk_box_append(inner, sectionTitle(tr("idx.actions")))
  updateBtn = iconButton("refresh", tr("idx.update"), tr("idx.updateTip"), "primary-btn", 18)
  stopBtn = iconButton("stop", tr("idx.stop"), "", "nav-btn", 18)
  rebuildBtn = iconButton("rebuild", tr("idx.rebuild"), tr("idx.rebuildTip"), "nav-btn", 18)
  clearBtn = iconButton("trash", tr("idx.clear"), "", "nav-btn", 18)
  listen(updateBtn, "clicked", cast[pointer](onUpdate))
  listen(stopBtn, "clicked", cast[pointer](onStop))
  listen(rebuildBtn, "clicked", cast[pointer](onRebuild))
  listen(clearBtn, "clicked", cast[pointer](onClear))
  for b in [updateBtn, stopBtn, rebuildBtn, clearBtn]:
    gtk_box_append(inner, b)
  gtk_widget_set_sensitive(stopBtn, FALSE)

  gtk_box_append(inner, sectionTitle(tr("idx.progress")))
  progress = gtk_progress_bar_new()
  css(progress, "index-progress")
  phaseLabel = label(tr("idx.idle"), "info-value")
  countsLabel = wrapLabel("", "hint-label")
  currentLabel = label("", "hint-label")
  gtk_label_set_ellipsize(currentLabel, PANGO_ELLIPSIZE_MIDDLE)
  gtk_label_set_max_width_chars(currentLabel, 10)
  for w in [GtkWidget(progress), phaseLabel, countsLabel, currentLabel]:
    gtk_box_append(inner, w)

  gtk_box_append(inner, sectionTitle(tr("idx.stats")))
  statsLabel = wrapLabel("", "info-value")
  gtk_box_append(inner, statsLabel)

  let side = vbox(0, "glass clip")
  gtk_widget_set_size_request(side, cint(leftPanelWidth), -1)
  gtk_box_append(side, vbox(0, "accent-line accent-warm"))
  gtk_box_append(side, scrolled(inner, leftPanelWidth - 6))
  refreshFolderRows()
  result = side


proc phaseText(p: IndexPhase): string =
  case p
  of ipIdle:       tr("idx.idle")
  of ipScanning:   tr("idx.phase.scan")
  of ipIndexing:   tr("idx.phase.index")
  of ipCleaning:   tr("idx.phase.clean")
  of ipCommitting: tr("idx.phase.commit")
  of ipDone:       tr("idx.phase.done")
  of ipCancelled:  tr("idx.phase.cancelled")
  of ipFailed:     tr("idx.phase.failed")


proc refreshProgress*(s: IndexSnapshot) =
  ## Показать состояние задачи индексации.
  if progress == nil:
    return
  gtk_label_set_text(phaseLabel, cstring(phaseText(s.phase)))
  if s.running and s.phase == ipScanning:
    gtk_progress_bar_pulse(progress)
  elif s.total > 0:
    gtk_progress_bar_set_fraction(progress, float(s.done) / float(s.total))
  elif not s.running:
    gtk_progress_bar_set_fraction(progress, 0.0)
  if s.runId > 0:
    var line = tr("idx.cnt.done") & " " & $s.done & "/" & $s.total & "   " &
               tr("idx.cnt.added") & " " & $s.added & "   " &
               tr("idx.cnt.updated") & " " & $s.updated & "   " &
               tr("idx.cnt.skipped") & " " & $s.skipped & "   " &
               tr("idx.cnt.removed") & " " & $s.removed & "   " &
               tr("idx.cnt.dups") & " " & $s.duplicates & "   " &
               tr("idx.cnt.failed") & " " & $s.failed
    gtk_label_set_text(countsLabel, cstring(line))
  gtk_label_set_text(currentLabel, cstring(s.current))
  gtk_widget_set_sensitive(updateBtn, gbool(not s.running))
  gtk_widget_set_sensitive(rebuildBtn, gbool(not s.running))
  gtk_widget_set_sensitive(clearBtn, gbool(not s.running))
  gtk_widget_set_sensitive(stopBtn, gbool(s.running))


proc showIndexStats*(info: IndexInfo, dbPath: string) =
  if statsLabel == nil:
    return
  var t = tr("idx.docs") & ": " & $info.docs & "\n"
  if len(info.updated) > 0:
    t &= tr("idx.updatedAt") & ": " & info.updated & "\n"
  t &= tr("idx.location") & ": " & dbPath
  gtk_label_set_text(statsLabel, cstring(t))
