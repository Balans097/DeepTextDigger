################################################################
##  history.nim — история запросов и сохранённые поиски (без GTK)
##
##  SavedQuery — всё содержимое формы поиска. Из него строится запрос и в
##  окне программы, и в командной строке. Хранится в searches.json рядом с
##  настройками.
################################################################

import std/[os, json, strutils, sequtils]
import docsWorker, engine, settings, config


type
  SavedQuery* = object
    name*, text*: string
    mode*:        SearchMode
    sort*:        SortMode
    groups*:      seq[string]   ## отмеченные группы типов (ключи typeGroups)
    otherExts*, folder*, lang*, dateFrom*, dateTo*, sizeMin*, sizeMax*: string

  QueryStore* = object
    history*, saved*: seq[SavedQuery]   ## history: новые — в начале


const
  maxHistory* = 30
  typeGroups*: array[5, tuple[key: string, exts, shown: seq[string]]] = [
    ("type.books",  @["fb2", "epub", "djvu", "djv", "pdf"], @["pdf", "djvu", "fb2", "epub"]),
    ("type.docs",   @["doc", "docx", "odt", "rtf"],         @["doc", "docx", "odt", "rtf"]),
    ("type.office", @["xls", "xlsx", "ods", "ppt", "pptx", "odp"], @["xlsx", "ods", "pptx", "odp"]),
    ("type.text",   @["txt", "md", "rst"],                  @["txt", "md", "rst"]),
    ("type.web",    @["html", "htm", "xhtml", "xml", "json", "csv"], @["html", "htm", "xhtml", "xml"])]


proc splitExts*(s: string): seq[string] =
  ## "pdf, .TXT;md" -> @["pdf", "txt", "md"].
  for e in split(s, {',', ' ', ';'}):
    let t = strip(e, chars = {'.', ' '})
    if len(t) > 0:
      add(result, toLowerAscii(t))


proc toRequest*(q: SavedQuery, s: Settings): SearchRequest =
  result = defaultRequest()
  result.text   = strip(q.text)
  result.mode   = q.mode
  result.sort   = q.sort
  result.scheme = s.scheme
  result.limit  = s.pageSize
  for g in typeGroups:
    if g.key in q.groups:
      add(result.exts, g.exts)
  add(result.exts, splitExts(q.otherExts))
  if len(q.folder) > 0:
    result.pathPrefix = q.folder
    if result.pathPrefix[^1] != DirSep:
      add(result.pathPrefix, DirSep)
  result.lang       = q.lang
  result.dateAfter  = parseDateInput(q.dateFrom)
  result.dateBefore = parseDateInput(q.dateTo)
  result.minBytes   = parseSizeMb(q.sizeMin)
  result.maxBytes   = parseSizeMb(q.sizeMax)


proc sameQuery(a, b: SavedQuery): bool =
  ## Совпадают ли условия (имя не учитывается).
  var x = a
  x.name = b.name
  result = x == b


proc addHistory*(st: var QueryStore, q: SavedQuery) =
  var item = q
  item.name = ""
  keepItIf(st.history, not sameQuery(it, item))
  insert(st.history, item, 0)
  if len(st.history) > maxHistory:
    setLen(st.history, maxHistory)


proc findSaved*(st: QueryStore, name: string): int =
  for i, q in st.saved:
    if q.name == name:
      return i
  result = -1


proc putSaved*(st: var QueryStore, q: SavedQuery) =
  ## Поиск с тем же именем заменяется.
  let i = findSaved(st, q.name)
  if i >= 0:
    st.saved[i] = q
  else:
    add(st.saved, q)


proc storeFile*(): string =
  joinPath(parentDir(settingsFile()), "searches.json")


proc parseQuery(j: JsonNode): SavedQuery =
  result.name      = getStr(j{"name"})
  result.text      = getStr(j{"text"})
  result.mode      = parseEnum[SearchMode](getStr(j{"mode"}), smExact)
  result.sort      = parseEnum[SortMode](getStr(j{"sort"}), smRelevance)
  for g in getElems(j{"groups"}):
    add(result.groups, getStr(g))
  result.otherExts = getStr(j{"otherExts"})
  result.folder    = getStr(j{"folder"})
  result.lang      = getStr(j{"lang"})
  result.dateFrom  = getStr(j{"dateFrom"})
  result.dateTo    = getStr(j{"dateTo"})
  result.sizeMin   = getStr(j{"sizeMin"})
  result.sizeMax   = getStr(j{"sizeMax"})


proc loadStore*(path: string = storeFile()): QueryStore =
  if not fileExists(path):
    return
  try:
    let j = parseJson(readFile(path))
    for x in getElems(j{"history"}):
      add(result.history, parseQuery(x))
    for x in getElems(j{"saved"}):
      add(result.saved, parseQuery(x))
  except CatchableError:
    # Повреждённый файл сохраняется рядом: следующая запись его бы затёрла.
    try:
      copyFile(path, path & ".bad")
    except CatchableError:
      discard


proc saveStore*(st: QueryStore, path: string = storeFile()): bool =
  let tmp = path & ".tmp"
  try:
    createDir(parentDir(path))
    writeFile(tmp, pretty(%* {"history": st.history, "saved": st.saved}))
    moveFile(tmp, path)
    result = true
  except CatchableError:
    result = false
