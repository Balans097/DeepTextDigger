################################################################
##  cli.nim — поиск из командной строки (GTK не запускается)
##
##  Коды выхода: 0 — найдено, 1 — ничего не найдено, 2 — ошибка.
################################################################

import std/[parseopt, strutils, os]
import docsWorker, engine, settings, history, report, i18n, config


proc fail(msg: string): int =
  stderr.writeLine("DTD: " & msg)
  result = 2


proc parseMode(s: string): SearchMode =
  case s
  of "all":    smExact
  of "phrase": smPhrase
  of "near":   smNear
  of "bool":   smBoolean
  of "fuzzy":  smFuzzy
  else: raise newException(ValueError, "--mode: " & s)


proc parseSort(s: string): SortMode =
  case s
  of "relevance": smRelevance
  of "newest":    smDateDesc
  of "oldest":    smDateAsc
  of "largest":   smSizeDesc
  of "smallest":  smSizeAsc
  of "name":      smAlphaAsc
  else: raise newException(ValueError, "--sort: " & s)


proc run(args: seq[string], s: Settings): int =
  var
    q = SavedQuery()
    format, outFile, savedName: string
    limit = 0
    listSaved = false
    words: seq[string] = @[]
    p = initOptParser(args, shortNoVal = {'h', 'v'},
                      longNoVal = @["help", "version", "list-saved"])
    pending = ""          ## опция, значение которой идёт следующим аргументом
  # Обе формы: --ext=pdf и --ext pdf.
  var pairs: seq[tuple[key, val: string]] = @[]
  for kind, key, val in getopt(p):
    case kind
    of cmdArgument:
      if len(pending) > 0:
        add(pairs, (pending, key))
        pending = ""
      else:
        add(words, key)
    of cmdShortOption, cmdLongOption:
      if len(pending) > 0:
        return fail(tr("cli.needValue") & " " & pending)
      if key in ["h", "help", "v", "version", "list-saved"] or len(val) > 0:
        add(pairs, (key, val))
      else:
        pending = key
    of cmdEnd:
      discard
  if len(pending) > 0:
    return fail(tr("cli.needValue") & " " & pending)
  # Сначала сохранённый поиск, затем остальные опции поверх него.
  for (key, val) in pairs:
    if key == "saved":
      savedName = val
  if len(savedName) > 0:
    let
      st = loadStore()
      i = findSaved(st, savedName)
    if i < 0:
      return fail(tr("cli.noSaved") & ": " & savedName)
    q = st.saved[i]
  for (key, val) in pairs:
    case key
    of "h", "help":
      echo tr("cli.help")
      return 0
    of "v", "version":
      echo appName & " " & appVersion
      return 0
    of "list-saved": listSaved = true
    of "saved": discard
    of "q", "query": q.text = val
    of "mode": q.mode = parseMode(val)
    of "sort": q.sort = parseSort(val)
    of "ext": q.otherExts = val
    of "dir": q.folder = absolutePath(expandTilde(val))
    of "lang": q.lang = val
    of "from": q.dateFrom = val
    of "to": q.dateTo = val
    of "min-size": q.sizeMin = val
    of "max-size": q.sizeMax = val
    of "n", "limit":
      limit = parseInt(val)
      if limit < 1:
        return fail("--limit: " & val)
    of "format":
      if val notin ["text", "csv", "html"]:
        return fail("--format: " & val)
      format = val
    of "o", "output": outFile = val
    else:
      return fail(tr("cli.unknown") & " " & key)
  if listSaved:
    for item in loadStore().saved:
      echo item.name, "\t", item.text
    return 0
  if len(words) > 0:
    q.text = join(words, " ")
  var req = toRequest(q, s)
  if len(req.text) == 0 and len(req.exts) == 0 and len(req.pathPrefix) == 0 and
     len(req.lang) == 0 and len(req.dateAfter) == 0 and len(req.dateBefore) == 0 and
     req.minBytes == 0 and req.maxBytes == 0:
    return fail(tr("status.enterQuery"))
  if len(format) == 0:
    format = case toLowerAscii(splitFile(outFile).ext)
      of ".csv": "csv"
      of ".html", ".htm": "html"
      else: "text"
  let (sw, err) = openSearcher(s.dbPath, s.stemLang)
  if sw == nil:
    return fail(tr("status.indexOpenFailed") & ": " & err)
  let oc = collectAll(sw, req, if limit > 0: limit else: exportLimit)
  close(sw)
  if len(oc.error) > 0:
    return fail(oc.error)
  let text = render(format, oc.results, q.text)
  if len(outFile) > 0:
    writeFile(outFile, text)
  else:
    stdout.write(text)
  result = if len(oc.results) > 0: 0 else: 1


proc runCli*(args: seq[string], s: Settings): int =
  try:
    result = run(args, s)
  except CatchableError as e:
    result = fail(e.msg)
