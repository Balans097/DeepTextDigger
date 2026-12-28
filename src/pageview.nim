################################################################
##  pageview.nim — открыть PDF/DjVu на странице с найденным местом (без GTK)
##
##  Текст в просмотрщике очищен и не хранит границ страниц. Поэтому файл
##  заново читается постранично (pdftotext / djvutxt разделяют страницы
##  символом \f), и ищется страница с теми же соседними словами, что
##  вокруг текущего вхождения. Работает в отдельном потоке.
################################################################

import std/[os, osproc, strutils, sets, atomics]
import TextProcessing
import highlight, config, selftool


type
  PageTask* = object
    path*, stemLang*: string
    before*, after*:  string      ## текст до вхождения (с ним) и после него
    findText*:        string      ## что передать просмотрщику для поиска
    words*:           QueryWords
    ordinal*:         int         ## номер вхождения в документе, с нуля

  PageResult* = object
    path*, findText*: string
    page*:            int         ## 0 — страницу найти не удалось


const contextWords = 8


proc isPaged*(path: string): bool =
  toLowerAscii(splitFile(path).ext) in [".pdf", ".djvu", ".djv"]


proc normWords(text: string): seq[string] =
  for (a, b) in wordSpans(text):
    add(result, normalizeForSearch(substr(text, a, b - 1)))


proc grams(words: seq[string]): HashSet[string] =
  ## Тройки соседних слов.
  for i in 0 .. len(words) - 3:
    incl(result, words[i] & " " & words[i + 1] & " " & words[i + 2])


proc findPage*(pages: seq[string], t: PageTask): int =
  ## Номер страницы с 1; 0 — не найдена.
  let
    head = normWords(t.before)
    tail = normWords(t.after)
    context = grams(head[max(0, len(head) - contextWords) .. ^1] &
                    tail[0 ..< min(len(tail), contextWords)])
  var
    m = newMatcher(t.words, t.stemLang)
    seen = 0
    byOrdinal, firstHit, best, bestScore = 0
  for i, page in pages:
    let
      n = len(findHits(page, m))
      score = len(intersection(context, grams(normWords(page))))
    if n > 0 and firstHit == 0:
      firstHit = i + 1
    if byOrdinal == 0 and t.ordinal < seen + n:
      byOrdinal = i + 1
    inc(seen, n)
    # При равенстве (повторяющийся текст) — страница, ближайшая к номеру по порядку.
    if score > bestScore or (score == bestScore and score > 0 and byOrdinal == i + 1):
      best = i + 1
      bestScore = score
  result = if best > 0: best elif byOrdinal > 0: byOrdinal else: firstHit


proc readPages*(path: string): seq[string] =
  ## Тексты страниц; пусто — нет программы или текстового слоя.
  let pdf = toLowerAscii(splitFile(path).ext) == ".pdf"
  var args = if pdf: @["pdftotext", "-enc", "UTF-8", path, "-"] else: @["djvutxt", path]
  when defined(dtdStatic):
    let extra = if pdf: @["-enc", "UTF-8", path] else: @[path]
    let text = runSelfTool(args[0], extra, extractTimeoutSec)
    if len(strip(text)) > 0:
      result = split(text, '\f')
  else:
    if len(findExe(args[0])) == 0:
      return
    if len(findExe("timeout")) > 0:
      args = @["timeout", $extractTimeoutSec] & args
    try:
      let (outp, code) = execCmdEx(quoteShellCommand(args) & " 2>/dev/null")
      if code == 0 and len(strip(outp)) > 0:
        result = split(outp, '\f')
    except CatchableError:
      discard


# ============================================================================
# Команда просмотрщика
# ============================================================================

const knownViewers = ["evince", "papers", "okular", "zathura", "atril", "xreader", "djview"]


proc defaultViewer(path: string): string =
  ## Просмотрщик: назначенный в системе по умолчанию, иначе первый найденный.
  let
    mime = if toLowerAscii(splitFile(path).ext) == ".pdf": "application/pdf" else: "image/vnd.djvu"
  var desktop = ""
  try:
    if len(findExe("xdg-mime")) > 0:
      desktop = toLowerAscii(execProcess("xdg-mime", args = ["query", "default", mime],
                                         options = {poUsePath}))
  except CatchableError:
    discard
  for v in knownViewers:
    if v in desktop and len(findExe(v)) > 0:
      return v
  for v in knownViewers:
    if len(findExe(v)) > 0 and (v != "djview" or mime == "image/vnd.djvu"):
      return v


proc viewerCommand*(tpl, path: string, page: int, findText: string, viewer = ""): seq[string] =
  ## Аргументы запуска (без оболочки). tpl — своя команда из настроек с
  ## подстановками {file}, {page}, {word}. Пусто — подходящей программы нет.
  if len(strip(tpl)) > 0:
    for a in parseCmdLine(tpl):
      add(result, multiReplace(a, ("{file}", path), ("{page}", $page), ("{word}", findText)))
    return
  let v = if len(viewer) > 0: viewer else: defaultViewer(path)
  let find = len(findText) > 0
  case v
  of "evince":
    result = @[v, "--page-index=" & $page]
    if find:
      add(result, "--find=" & findText)
  of "okular":
    result = @[v, "-p", $page]
    if find:
      add(result, @["--find", findText])
  of "zathura":
    result = @[v, "-P", $page]
    if find:
      add(result, "--find=" & findText)
  of "papers", "atril", "xreader":
    # У новых версий papers нет --find: незнакомый ключ сорвал бы запуск.
    result = @[v, "--page-index=" & $page]
  of "djview":
    result = @[v, "-page=" & $page]
  else:
    return
  add(result, path)


# ============================================================================
# Фоновый поток
# ============================================================================

var
  pageThread: Thread[PageTask]
  pageDone:   Atomic[bool]
  pageBusy:   bool
  pageChan:   Channel[PageResult]

open(pageChan)


proc pageMain(t: PageTask) {.thread.} =
  {.cast(gcsafe).}:
    var res = PageResult(path: t.path, findText: t.findText)
    try:
      res.page = findPage(readPages(t.path), t)
    except CatchableError, Defect:
      res.page = 0
    send(pageChan, res)
    store(pageDone, true)


proc requestPage*(t: PageTask): bool =
  ## false — предыдущий поиск страницы ещё идёт.
  if pageBusy:
    return false
  pageBusy = true
  store(pageDone, false)
  createThread(pageThread, pageMain, t)
  result = true


proc takePage*(): tuple[ready: bool, res: PageResult] =
  if pageBusy and load(pageDone):
    joinThread(pageThread)
    pageBusy = false
    result = (true, recv(pageChan))
