################################################################
##  settingspanel.nim — левая панель в режиме «Настройки»
##
##  Форма с параметрами индексации и поиска. fillSettingsForm заполняет
##  её из state.settings, readIntoSettings — обратно. Кнопка «Применить»
##  вызывает hooks.applySettings; всё остальное делает controller.
################################################################

import std/strutils
import docsWorker
import libGTK4, uikit, i18n, appstate, settings, config


const schemeDefs: array[12, tuple[scheme: WeightScheme, name: string]] = [
  (wsBM25, "BM25"), (wsBM25Plus, "BM25+"), (wsTfIdf, "TF-IDF"), (wsBool, "Boolean"),
  (wsTrad, "Okapi"), (wsDLH, "DLH"), (wsDPH, "DPH"), (wsCoord, "Coordinate"),
  (wsDice, "Dice"), (wsInL2, "InL2"), (wsPL2, "PL2"), (wsLMDirichlet, "LM Dirichlet")]


var
  uiLangDrop, stemDrop, schemeDrop, dupDrop: GtkDropDown
  pageSpin, snippetSpin, viewerSpin, maxSizeSpin: GtkSpinButton
  extEntry, ignoreEntry, dbEntry: GtkEntry
  hiddenCheck, linksCheck, removeCheck: GtkCheckButton
  stemNames: seq[string]


proc onApply(b: GtkWidget, d: gpointer) {.cdecl.} =
  fire(hooks.applySettings)


proc stemLanguages(): seq[string] =
  ## Языки стемминга, которые знает установленный Xapian.
  result = @[]
  for t in splitWhitespace(getStemLanguages()):
    add(result, t)
  if len(result) == 0:
    result = @["russian", "english"]


proc buildSettingsPanel*(): GtkWidget =
  let inner = vbox(10, "panel-inner")

  gtk_box_append(inner, sectionTitle(tr("set.interface")))
  uiLangDrop = dropdown(@[tr("set.langAuto"), "Русский", "English"], 0)
  gtk_box_append(inner, formRow(tr("set.uiLang"), uiLangDrop))

  gtk_box_append(inner, sectionTitle(tr("set.search")))
  stemNames = stemLanguages()
  stemDrop = dropdown(stemNames, 0)
  gtk_box_append(inner, formRow(tr("set.stem"), stemDrop))
  var schemeNames: seq[string] = @[]
  for sd in schemeDefs:
    add(schemeNames, sd.name)
  schemeDrop = dropdown(schemeNames, 0)
  gtk_box_append(inner, formRow(tr("set.scheme"), schemeDrop))
  pageSpin = spin(5, 200, 5, 30)
  gtk_box_append(inner, formRow(tr("set.pageSize"), pageSpin))
  snippetSpin = spin(80, 800, 20, 260)
  gtk_box_append(inner, formRow(tr("set.snippet"), snippetSpin))
  viewerSpin = spin(1, 64, 1, 8)
  gtk_box_append(inner, formRow(tr("set.viewerMb"), viewerSpin))

  gtk_box_append(inner, sectionTitle(tr("set.indexing")))
  extEntry = entry("fb2, epub, pdf…")
  gtk_box_append(inner, formRow(tr("set.extensions"), extEntry))
  ignoreEntry = entry(".git, node_modules…")
  gtk_box_append(inner, formRow(tr("set.ignoreDirs"), ignoreEntry))
  maxSizeSpin = spin(0, 100000, 16, 512)
  gtk_box_append(inner, formRow(tr("set.maxSize"), maxSizeSpin))
  dupDrop = dropdown(@[tr("set.dupOff"), tr("set.dupExact"), tr("set.dupNear")], 0)
  gtk_box_append(inner, formRow(tr("set.dupMode"), dupDrop))
  hiddenCheck = checkbox(tr("set.hidden"))
  linksCheck = checkbox(tr("set.links"))
  removeCheck = checkbox(tr("set.removeMissing"))
  for c in [hiddenCheck, linksCheck, removeCheck]:
    gtk_box_append(inner, c)
  dbEntry = entry()
  gtk_box_append(inner, formRow(tr("set.dbPath"), dbEntry))
  gtk_box_append(inner, wrapLabel(tr("set.rebuildNote"), "hint-label"))

  let apply = iconButton("save", tr("set.apply"), "", "primary-btn", 18)
  listen(apply, "clicked", cast[pointer](onApply))
  gtk_box_append(inner, apply)

  let side = vbox(0, "glass clip")
  gtk_widget_set_size_request(side, cint(leftPanelWidth), -1)
  gtk_box_append(side, vbox(0, "accent-line accent-cool"))
  gtk_box_append(side, scrolled(inner, leftPanelWidth - 6))
  result = side


proc fillSettingsForm*() =
  ## Заполнить форму из state.settings.
  let s = state.settings
  gtk_drop_down_set_selected(uiLangDrop,
    guint(if s.uiLang == "ru": 1 elif s.uiLang == "en": 2 else: 0))
  for i in 0 ..< len(stemNames):
    if stemNames[i] == s.stemLang:
      gtk_drop_down_set_selected(stemDrop, guint(i))
  for i in 0 ..< len(schemeDefs):
    if schemeDefs[i].scheme == s.scheme:
      gtk_drop_down_set_selected(schemeDrop, guint(i))
  gtk_drop_down_set_selected(dupDrop, guint(ord(s.dupMode)))
  gtk_spin_button_set_value(pageSpin, float(s.pageSize))
  gtk_spin_button_set_value(snippetSpin, float(s.snippetChars))
  gtk_spin_button_set_value(viewerSpin, float(s.viewerMaxMb))
  gtk_spin_button_set_value(maxSizeSpin, float(s.maxFileSizeMb))
  setEntryText(extEntry, join(s.extensions, ", "))
  setEntryText(ignoreEntry, join(s.ignoreDirs, ", "))
  setEntryText(dbEntry, s.dbPath)
  gtk_check_button_set_active(hiddenCheck, gbool(s.ignoreHidden))
  gtk_check_button_set_active(linksCheck, gbool(s.followLinks))
  gtk_check_button_set_active(removeCheck, gbool(s.removeMissing))


proc splitList(s: string): seq[string] =
  result = @[]
  for t in split(s, {',', ';', ' '}):
    let v = strip(t, chars = {' ', '.'})
    if len(v) > 0:
      add(result, v)


proc readIntoSettings*(s: var Settings) =
  ## Прочитать форму в настройки (без сохранения на диск).
  case selectedIndex(uiLangDrop)
  of 1: s.uiLang = "ru"
  of 2: s.uiLang = "en"
  else: s.uiLang = ""
  let si = selectedIndex(stemDrop)
  if si >= 0 and si < len(stemNames):
    s.stemLang = stemNames[si]
  s.scheme        = schemeDefs[selectedIndex(schemeDrop)].scheme
  s.dupMode       = DupMode(selectedIndex(dupDrop))
  s.pageSize      = int(gtk_spin_button_get_value(pageSpin))
  s.snippetChars  = int(gtk_spin_button_get_value(snippetSpin))
  s.viewerMaxMb   = int(gtk_spin_button_get_value(viewerSpin))
  s.maxFileSizeMb = int(gtk_spin_button_get_value(maxSizeSpin))
  let exts = splitList(entryText(extEntry))
  if len(exts) > 0:
    s.extensions = exts
  s.ignoreDirs    = splitList(entryText(ignoreEntry))
  let db = strip(entryText(dbEntry))
  if len(db) > 0:
    s.dbPath = db
  s.ignoreHidden  = toBool(gtk_check_button_get_active(hiddenCheck))
  s.followLinks   = toBool(gtk_check_button_get_active(linksCheck))
  s.removeMissing = toBool(gtk_check_button_get_active(removeCheck))
