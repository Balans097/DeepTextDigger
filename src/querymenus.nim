################################################################
##  querymenus.nim — меню «История» и «Сохранённые поиски»
##
##  Модели GMenu создаются один раз и наполняются на месте: их показывают и
##  главное меню «Поиск», и кнопки под строкой запроса.
################################################################

import std/[strutils, unicode]
import libGTK4, uikit, i18n, history


var
  store*: QueryStore
  historyMenu*, savedMenu*: GMenu


proc menuText(s: string): string =
  ## Подпись пункта: не длиннее 60 знаков, «_» не должен стать мнемоникой.
  result = s
  if runeLen(result) > 60:
    result = runeSubStr(result, 0, 59) & "…"
  result = replace(result, "_", "__")


proc historyText(q: SavedQuery): string =
  if len(q.text) == 0:
    return tr("q.filtersOnly")
  result = q.text
  if len(q.groups) > 0 or len(q.otherExts & q.folder & q.lang & q.dateFrom & q.dateTo &
                              q.sizeMin & q.sizeMax) > 0:
    result &= "  ▾"          # у запроса есть фильтры


proc refillQueryMenus*() =
  if historyMenu == nil:
    historyMenu = g_menu_new()
    savedMenu = g_menu_new()
  g_menu_remove_all(historyMenu)
  g_menu_remove_all(savedMenu)

  let entries = g_menu_new()
  for i, q in store.history:
    menuItemIdx(entries, menuText(historyText(q)), "app.historyRun", i)
  if len(store.history) == 0:
    menuItem(entries, tr("q.empty"), "app.none")
  menuSection(historyMenu, entries)
  g_object_unref(entries)
  let tail = g_menu_new()
  menuItem(tail, tr("q.clear"), "app.historyClear")
  menuSection(historyMenu, tail)
  g_object_unref(tail)

  let
    items = g_menu_new()
    actions = g_menu_new()
    removal = g_menu_new()
  for i, q in store.saved:
    menuItemIdx(items, menuText(q.name), "app.savedRun", i)
    menuItemIdx(removal, menuText(q.name), "app.savedDelete", i)
  if len(store.saved) > 0:
    menuSection(savedMenu, items)
  menuItem(actions, tr("q.save"), "app.saveSearch")
  if len(store.saved) > 0:
    g_menu_append_submenu(actions, cstring(tr("q.delete")), cast[GMenuModel](removal))
  menuSection(savedMenu, actions)
  g_object_unref(items)
  g_object_unref(actions)
  g_object_unref(removal)


proc queryButton*(labelKey: string, model: GMenu): GtkWidget =
  let btn = gtk_menu_button_new()
  gtk_menu_button_set_label(btn, cstring(tr(labelKey)))
  gtk_menu_button_set_menu_model(btn, cast[GMenuModel](model))
  css(btn, "query-menu")
  gtk_widget_set_hexpand(btn, TRUE)
  result = btn
