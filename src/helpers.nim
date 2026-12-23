################################################################
##  helpers.nim — два фоновых «помощника» для интерфейса
##
##  1. Поток фрагментов. Сохранённый в индексе текст — это только первые
##     64 КБ документа, поэтому для книги фрагмент из индекса часто взят
##     «с начала», а не из того места, где слово встретилось. Поток берёт
##     найденные файлы по одному, читает их полностью и присылает
##     фрагмент вокруг самых плотных вхождений.
##  2. Поток загрузки документа. Читает выбранный файл целиком (для pdf это
##     вызов pdftotext, он может занять секунды), находит вхождения слов
##     запроса и присылает всё готовым к показу.
##
##  Оба потока работают по принципу «важна только последняя задача»: новый
##  запрос заменяет прежний, а устаревшие результаты по номеру поколения
##  (gen) выбрасываются интерфейсом. Результаты забираются опросом
##  (takeSnippets / takeDoc) — как и состояние индексации.
################################################################

import std/[locks, atomics]
import filters, highlight
import config


type
  SnippetItem* = object
    idx*:  int
    path*: string

  SnippetTask* = object
    gen*:      int
    words*:    QueryWords
    stemLang*: string
    maxChars*: int
    items*:    seq[SnippetItem]

  SnippetOut* = object
    gen*:    int
    idx*:    int
    markup*: string
    formsOnly*: bool     ## точной фразы в документе нет, только другие формы

  DocTask* = object
    gen*:      int
    path*:     string
    words*:    QueryWords
    stemLang*: string
    maxBytes*: int

  DocOut* = object
    gen*:        int
    ok*:         bool
    path*:       string
    title*:      string
    text*:       string
    error*:      string
    hits*:       seq[Hit]
    formsOnly*:  bool      ## hits — фраза в других формах слов, точных нет
    truncated*:  bool
    totalBytes*: int       ## размер всего извлечённого текста
    lang*:       string    ## язык документа ("ru", "en"...)
    words*:      int       ## число слов во всём тексте


var
  helperLock:  Lock
  snipCond:    Cond
  docCond:     Cond
  snipSlot:    SnippetTask
  snipPending: bool
  docSlot:     DocTask
  docPending:  bool
  snipOutbox:  seq[SnippetOut]
  docOutbox:   seq[DocOut]
  quitFlag:    Atomic[bool]
  snipGen:     Atomic[int]
  docGen:      Atomic[int]
  snipThread:  Thread[void]
  docThread:   Thread[void]
  helpersLive: bool

initLock(helperLock)
initCond(snipCond)
initCond(docCond)


template withHelpers(body: untyped) =
  {.cast(gcsafe).}:
    withLock helperLock:
      body


# ============================================================================
# Рабочие потоки
# ============================================================================

proc cutAtRune(text: string, maxBytes: int): string =
  ## Обрезка до maxBytes байт без разрезания символа UTF-8.
  if len(text) <= maxBytes:
    return text
  var cut = maxBytes
  while cut > 0 and (ord(text[cut]) and 0xC0) == 0x80:
    dec(cut)
  result = substr(text, 0, cut - 1)


proc snippetMain() {.thread.} =
  {.cast(gcsafe).}:
    while true:
      var task: SnippetTask
      withHelpers:
        while not snipPending and not load(quitFlag):
          wait(snipCond, helperLock)
        if load(quitFlag):
          return
        task = snipSlot
        snipPending = false
      var m = newMatcher(task.words, task.stemLang)
      for it in task.items:
        if load(snipGen) != task.gen or load(quitFlag):
          break
        let ex = extractCached(it.path)
        if not ex.ok:
          continue
        let mk = snippetMarkup(ex.text, m, task.maxChars)
        withHelpers:
          add(snipOutbox, SnippetOut(gen: task.gen, idx: it.idx, markup: mk,
                                     formsOnly: m.formsOnly))


proc docMain() {.thread.} =
  {.cast(gcsafe).}:
    while true:
      var task: DocTask
      withHelpers:
        while not docPending and not load(quitFlag):
          wait(docCond, helperLock)
        if load(quitFlag):
          return
        task = docSlot
        docPending = false
      var o = DocOut(gen: task.gen, path: task.path)
      let ex = extractCached(task.path)
      if not ex.ok:
        o.error = ex.error
      else:
        o.ok = true
        o.title = ex.title
        o.totalBytes = len(ex.text)
        o.lang = ex.lang
        o.words = ex.words
        if len(ex.text) > task.maxBytes:
          o.text = cutAtRune(ex.text, task.maxBytes)
          o.truncated = true
        else:
          o.text = ex.text
        if load(docGen) == task.gen and not isEmpty(task.words):
          var m = newMatcher(task.words, task.stemLang)
          o.hits = findHits(o.text, m, maxViewerHits)
          o.formsOnly = m.formsOnly
      if load(docGen) == task.gen:
        withHelpers:
          add(docOutbox, o)


# ============================================================================
# Интерфейс модуля
# ============================================================================

proc startHelpers*() =
  ## Запустить оба потока (один раз при старте).
  if helpersLive:
    return
  store(quitFlag, false)
  createThread(snipThread, snippetMain)
  createThread(docThread, docMain)
  helpersLive = true


proc stopHelpers*() =
  ## Остановить потоки (при выходе из программы).
  if not helpersLive:
    return
  store(quitFlag, true)
  withHelpers:
    signal(snipCond)
    signal(docCond)
  joinThread(snipThread)
  joinThread(docThread)
  helpersLive = false


proc requestSnippets*(task: SnippetTask): int =
  ## Поставить задачу уточнения фрагментов; возвращает её номер поколения.
  ## Все прежние задачи считаются устаревшими.
  result = load(snipGen) + 1
  store(snipGen, result)
  var t = task
  t.gen = result
  withHelpers:
    snipOutbox = @[]
    snipSlot = t
    snipPending = true
    signal(snipCond)


proc cancelSnippets*() =
  ## Отменить текущую задачу фрагментов (например, при новом поиске).
  store(snipGen, load(snipGen) + 1)
  withHelpers:
    snipPending = false
    snipOutbox = @[]


proc takeSnippets*(): seq[SnippetOut] =
  ## Забрать готовые фрагменты.
  withHelpers:
    result = snipOutbox
    snipOutbox = @[]


proc requestDoc*(task: DocTask): int =
  ## Поставить задачу загрузки документа; возвращает номер поколения.
  result = load(docGen) + 1
  store(docGen, result)
  var t = task
  t.gen = result
  withHelpers:
    docOutbox = @[]
    docSlot = t
    docPending = true
    signal(docCond)


proc takeDoc*(): seq[DocOut] =
  ## Забрать готовый документ (0 или 1 элемент для актуального поколения).
  withHelpers:
    result = docOutbox
    docOutbox = @[]
  let cur = load(docGen)
  var keep: seq[DocOut] = @[]
  for d in result:
    if d.gen == cur:
      add(keep, d)
  result = keep
