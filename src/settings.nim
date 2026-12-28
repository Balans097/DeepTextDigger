################################################################
##  settings.nim — пользовательские настройки
##
##  Хранятся в JSON (~/.config/DeepTextDigger/settings.json). Чтение
##  терпимо к отсутствующим и лишним ключам: недостающее берётся из
##  значений по умолчанию, поэтому старый файл не ломает новую версию.
##  Модуль не знает про GTK.
################################################################

import std/[os, json, strutils]
import docsWorker
import config


type
  DupMode* = enum
    ## Что делать с дубликатами книг (одна книга в разных папках и форматах).
    dmOff     ## индексировать всё, дубликаты только отмечать в журнале
    dmExact   ## не индексировать точные копии текста
    dmNear    ## не индексировать и точные, и очень похожие тексты

  Settings* = object
    ## Всё, что приложение помнит между запусками.
    uiLang*:        string        ## "" — по системе, "ru" или "en"
    theme*:         string        ## идентификатор темы оформления (themes.nim)
    dirs*:          seq[string]   ## индексируемые папки
    dbPath*:        string        ## каталог базы Xapian
    stemLang*:      string        ## язык стемминга (russian, english...)
    extensions*:    seq[string]   ## какие расширения индексировать
    ignoreDirs*:    seq[string]   ## имена каталогов, которые пропускаются
    ignoreHidden*:  bool
    followLinks*:   bool
    maxFileSizeMb*: int           ## 0 — без ограничения
    removeMissing*: bool          ## при обновлении удалять из индекса пропавшие файлы
    scheme*:        WeightScheme
    dupMode*:       DupMode
    pageSize*:      int           ## сколько результатов за раз
    snippetChars*:  int
    viewerMaxMb*:   int           ## сколько мегабайт текста показывать в просмотрщике
    searchMode*:    SearchMode    ## последний выбранный режим поиска
    sortMode*:      SortMode
    showToolbar*:   bool
    winWidth*:      int           ## размер и вид окна — запоминаются при выходе
    winHeight*:     int
    leftOpen*:      bool
    rightOpen*:     bool
    lastMode*:      int
    pageViewer*:    string        ## своя команда «открыть на странице»; "" — сама


const defaultBookExtensions* = @[
  "fb2", "epub", "pdf", "djvu", "djv", "docx", "odt", "doc", "rtf", "zip",
  "txt", "md", "rst", "html", "htm", "xhtml", "xml", "json", "csv",
  "xls", "xlsx", "ods", "ppt", "pptx", "odp"]


const
  officeExtensions = ["xls", "xlsx", "ods", "ppt", "pptx", "odp"]
  formatsRev = 2      ## растёт, когда в список по умолчанию добавляются форматы


proc xdgDir(envName, fallbackRel: string): string =
  ## Каталог по спецификации XDG: переменная окружения или ~/<fallbackRel>.
  let v = getEnv(envName)
  if len(v) > 0:
    return v
  when defined(windows):
    # Настройки — в %APPDATA%, индекс — в %LOCALAPPDATA%.
    let win = getEnv(if envName == "XDG_CONFIG_HOME": "APPDATA" else: "LOCALAPPDATA")
    if len(win) > 0:
      return win
  result = joinPath(getHomeDir(), fallbackRel)


proc settingsFile*(): string =
  ## Путь к файлу настроек.
  joinPath(xdgDir("XDG_CONFIG_HOME", ".config"), appDirName, "settings.json")


proc defaultSettings*(): Settings =
  ## Значения «из коробки».
  let base = defaultIndexOptions()
  Settings(
    uiLang:        "",
    theme:         "svetlana",
    dirs:          @[],
    dbPath:        joinPath(xdgDir("XDG_DATA_HOME", ".local/share"), appDirName, "index"),
    stemLang:      "russian",
    extensions:    defaultBookExtensions,
    ignoreDirs:    base.ignoreDirs,
    ignoreHidden:  true,
    followLinks:   false,
    maxFileSizeMb: 512,
    removeMissing: true,
    scheme:        wsBM25,
    dupMode:       dmOff,
    pageSize:      30,
    snippetChars:  260,
    viewerMaxMb:   8,
    searchMode:    smExact,
    sortMode:      smRelevance,
    showToolbar:   true,
    winWidth:      windowDefaultWidth,
    winHeight:     windowDefaultHeight,
    leftOpen:      true,
    rightOpen:     false,
    lastMode:      0)


proc strSeq(node: JsonNode, fallback: seq[string]): seq[string] =
  ## Массив строк из JSON; если ключа нет или тип другой — fallback.
  if node == nil or node.kind != JArray:
    return fallback
  result = @[]
  for item in items(node):
    if item.kind == JString:
      add(result, getStr(item))


proc loadSettings*(path: string = settingsFile()): Settings =
  ## Читает настройки; при любой проблеме с файлом возвращает значения по умолчанию.
  result = defaultSettings()
  if not fileExists(path):
    return
  var j: JsonNode
  try:
    j = parseJson(readFile(path))
  except CatchableError:
    return
  if j.kind != JObject:
    return
  let d = result
  result.uiLang        = getStr(j{"uiLang"}, d.uiLang)
  result.theme         = getStr(j{"theme"}, d.theme)
  result.dirs          = strSeq(j{"dirs"}, d.dirs)
  result.dbPath        = getStr(j{"dbPath"}, d.dbPath)
  result.stemLang      = getStr(j{"stemLang"}, d.stemLang)
  result.extensions    = strSeq(j{"extensions"}, d.extensions)
  result.ignoreDirs    = strSeq(j{"ignoreDirs"}, d.ignoreDirs)
  result.ignoreHidden  = getBool(j{"ignoreHidden"}, d.ignoreHidden)
  result.followLinks   = getBool(j{"followLinks"}, d.followLinks)
  result.maxFileSizeMb = getInt(j{"maxFileSizeMb"}, d.maxFileSizeMb)
  result.removeMissing = getBool(j{"removeMissing"}, d.removeMissing)
  result.scheme        = parseEnum[WeightScheme](getStr(j{"scheme"}), d.scheme)
  result.dupMode       = parseEnum[DupMode](getStr(j{"dupMode"}), d.dupMode)
  result.pageSize      = clamp(getInt(j{"pageSize"}, d.pageSize), 5, 200)
  result.snippetChars  = clamp(getInt(j{"snippetChars"}, d.snippetChars), 80, 800)
  result.viewerMaxMb   = clamp(getInt(j{"viewerMaxMb"}, d.viewerMaxMb), 1, 64)
  result.searchMode    = parseEnum[SearchMode](getStr(j{"searchMode"}), d.searchMode)
  result.sortMode      = parseEnum[SortMode](getStr(j{"sortMode"}), d.sortMode)
  result.showToolbar   = getBool(j{"showToolbar"}, d.showToolbar)
  result.winWidth      = clamp(getInt(j{"winWidth"}, d.winWidth), 900, 7680)
  result.winHeight     = clamp(getInt(j{"winHeight"}, d.winHeight), 560, 4320)
  result.leftOpen      = getBool(j{"leftOpen"}, d.leftOpen)
  result.rightOpen     = getBool(j{"rightOpen"}, d.rightOpen)
  result.lastMode      = clamp(getInt(j{"lastMode"}, d.lastMode), 0, 2)
  result.pageViewer    = getStr(j{"pageViewer"}, d.pageViewer)
  if len(result.extensions) == 0:
    result.extensions = d.extensions
  # Настройки прежней версии: табличные форматы и презентации добавляются один
  # раз. Убранные пользователем позже не возвращаются.
  if getInt(j{"formatsRev"}, 1) < formatsRev:
    for e in officeExtensions:
      if e notin result.extensions:
        add(result.extensions, e)


proc saveSettings*(s: Settings, path: string = settingsFile()): bool =
  ## Записывает настройки; false — если записать не удалось.
  let j = %* {
    "uiLang":        s.uiLang,
    "theme":         s.theme,
    "dirs":          s.dirs,
    "dbPath":        s.dbPath,
    "stemLang":      s.stemLang,
    "extensions":    s.extensions,
    "ignoreDirs":    s.ignoreDirs,
    "ignoreHidden":  s.ignoreHidden,
    "followLinks":   s.followLinks,
    "maxFileSizeMb": s.maxFileSizeMb,
    "removeMissing": s.removeMissing,
    "scheme":        $s.scheme,
    "dupMode":       $s.dupMode,
    "pageSize":      s.pageSize,
    "snippetChars":  s.snippetChars,
    "viewerMaxMb":   s.viewerMaxMb,
    "searchMode":    $s.searchMode,
    "sortMode":      $s.sortMode,
    "showToolbar":   s.showToolbar,
    "winWidth":      s.winWidth,
    "winHeight":     s.winHeight,
    "leftOpen":      s.leftOpen,
    "rightOpen":     s.rightOpen,
    "lastMode":      s.lastMode,
    "pageViewer":    s.pageViewer,
    "formatsRev":    formatsRev}
  # Сначала пишется временный файл, затем он переименовывается: сбой или
  # выключение питания посреди записи не оставит наполовину записанный файл
  # (а прочитать такой нельзя — настройки сбросились бы на значения по умолчанию).
  let tmp = path & ".tmp"
  try:
    createDir(parentDir(path))
    writeFile(tmp, pretty(j))
    moveFile(tmp, path)
    result = true
  except CatchableError:
    result = false


proc toIndexOptions*(s: Settings): IndexOptions =
  ## Параметры для docsWorker, собранные из пользовательских настроек.
  result = defaultIndexOptions()
  result.stemLang       = s.stemLang
  result.extensions     = s.extensions
  result.ignoreDirs     = s.ignoreDirs
  result.ignoreHidden   = s.ignoreHidden
  result.followSymlinks = s.followLinks
  result.maxFileSize    = int64(s.maxFileSizeMb) * 1024 * 1024
  result.minFileSize    = 1
  result.weightScheme   = s.scheme
  result.maxResults     = s.pageSize
  result.snippetLength  = s.snippetChars
