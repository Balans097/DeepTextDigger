################################################################
##  engine.nim — поиск по индексу (без GTK и без потоков)
##
##  Тонкий слой над docsWorker: собирает из условий формы поиска
##  (текст, режим, типы файлов, даты, размер, папка) один запрос Xapian
##  и возвращает результаты в удобном для интерфейса виде.
##
##  Текстовая часть запроса строится самим docsWorker (parseQueryString),
##  а фильтры добавляются как булевы условия queryFilter: они сужают
##  выдачу, но не влияют на вес документов.
################################################################

import std/[os, strutils, tables]
import docsWorker, highlight
from TextProcessing import wordSpans, normalizeForSearch
from libXapian import XapianQuery, newQuery, newQueryValueRange, queryMatchAll


type
  SearchRequest* = object
    ## Все условия формы поиска.
    text*:       string
    mode*:       SearchMode
    sort*:       SortMode
    exts*:       seq[string]     ## пусто — любые типы
    lang*:       string          ## код языка документа ("ru", "en"...); "" — любой
    pathPrefix*: string          ## только файлы из этой папки ("" — везде)
    dateAfter*:  string          ## дата изменения файла «от», любые цифры ГГГГММДД...
    dateBefore*: string          ## «до»
    minBytes*:   int64           ## 0 — без нижней границы
    maxBytes*:   int64           ## 0 — без верхней границы
    first*:      int             ## с какого результата (для «показать ещё»)
    limit*:      int
    scheme*:     WeightScheme

  SearchOutcome* = object
    results*:    seq[SearchResult]
    stats*:      SearchStats
    suggestion*: string          ## исправленный запрос («возможно, вы имели в виду»)
    error*:      string          ## не пусто — запрос не выполнен

  IndexInfo* = object
    docs*:       uint64
    avgLen*:     float
    updated*:    string          ## когда индекс обновляли в последний раз


proc defaultRequest*(): SearchRequest =
  SearchRequest(mode: smExact, sort: smRelevance, first: 0, limit: 30,
                scheme: wsBM25)


# ============================================================================
# Открытие индекса
# ============================================================================

proc openSearcher*(dbPath, stemLang: string): tuple[sw: SearchWorker, error: string] =
  ## Открывает индекс только для чтения. Если базы ещё нет (первый запуск) —
  ## sw = nil и пояснение в error.
  if not dirExists(dbPath):
    return (nil, "index-missing")
  try:
    result = (newSearchWorker(dbPath, stemLang), "")
  except CatchableError as e:
    result = (nil, e.msg)


proc readIndexInfo*(sw: SearchWorker): IndexInfo =
  ## Краткая сводка об индексе для панели «Индекс».
  if sw == nil:
    return
  try:
    result.docs    = getDocCount(sw)
    result.avgLen  = getAverageLength(sw)
    result.updated = getMetadata(sw, "dtd:updated")
  except CatchableError:
    discard


# ============================================================================
# Построение запроса
# ============================================================================

proc extFilter(exts: seq[string]): XapianQuery =
  ## «Любое из расширений»: OR по булевым термам E.<ext>.
  result = buildExtensionQuery(exts[0])
  for i in 1 ..< len(exts):
    result = orQuery(result, buildExtensionQuery(exts[i]))


proc buildRequestQuery(sw: SearchWorker, req: SearchRequest): XapianQuery =
  ## Текстовая часть + фильтры. Пустой текст при наличии фильтров означает
  ## «все документы, подходящие под фильтры».
  if len(strip(req.text)) > 0:
    result = parseQueryString(sw, stripMarks(req.text), req.mode)
  else:
    result = queryMatchAll()
  var cleanExts: seq[string] = @[]
  for e in req.exts:
    let t = strip(e, chars = {' ', '.', ','})
    if len(t) > 0:
      add(cleanExts, t)
  if len(cleanExts) > 0:
    result = filterQuery(result, extFilter(cleanExts))
  if len(req.lang) > 0:
    result = filterQuery(result, newQuery(cstring(PREFIX_LANG & req.lang)))
  if len(req.pathPrefix) > 0:
    result = filterQuery(result, newQueryValueRange(SLOT_PATH,
               cstring(req.pathPrefix), cstring(req.pathPrefix & "\xFF")))
  if len(req.dateAfter) > 0 or len(req.dateBefore) > 0:
    let
      da = if len(req.dateAfter) > 0: req.dateAfter else: "00000000000000"
      db = if len(req.dateBefore) > 0: req.dateBefore else: "99991231235959"
    result = filterQuery(result, buildDateRangeQuery(da, db))
  if req.minBytes > 0 or req.maxBytes > 0:
    let hi = if req.maxBytes > 0: req.maxBytes else: high(int64) div 2
    result = filterQuery(result, buildSizeRangeQuery(req.minBytes, hi))


proc stemmedQueryWords(sw: SearchWorker, req: SearchRequest): string =
  ## Основы слов запроса — по ним docsWorker выбирает фрагмент из сохранённого
  ## начала документа.
  let q = parseQueryWords(stripMarks(req.text), req.mode == smFuzzy)
  var parts: seq[string] = @[]
  for w in q.terms:
    add(parts, stemWord(sw, w))
  for w in q.prefixes:
    add(parts, w)
  result = join(parts, " ")


proc spellingSuggestion(sw: SearchWorker, req: SearchRequest): string =
  ## Исправление опечаток по словарю индекса: в исходном запросе заменяются
  ## только слова, для которых Xapian предложил другое написание; остальное
  ## (маски «слов*», кавычки, знаки) остаётся. "" — исправлять нечего.
  let text = stripMarks(req.text)
  var fixes = initTable[string, string]()
  try:
    for w in parseQueryWords(text).terms:
      # Слово, которое есть в индексе, опечаткой не считается: иначе Xapian
      # предлагает вместо верного «мама» похожее, но более частое «мыла».
      let s = if termExists(sw, stemWord(sw, w)): "" else: getSpellingSuggestion(sw, w)
      if len(s) > 0 and s != w:
        fixes[w] = s
  except CatchableError:
    return ""
  if len(fixes) == 0:
    return
  var last = 0
  for (a, b) in wordSpans(text):
    let w = normalizeForSearch(substr(text, a, b - 1))
    if w in fixes and not (b < len(text) and text[b] == '*'):
      add(result, substr(text, last, a - 1))
      add(result, fixes[w])
      last = b
  add(result, substr(text, last))


# ============================================================================
# Выполнение
# ============================================================================

proc runSearch*(sw: SearchWorker, req: SearchRequest): SearchOutcome =
  ## Выполняет поиск. Никогда не бросает исключений: ошибка запроса
  ## (например, неверный булев синтаксис) попадает в outcome.error.
  if sw == nil:
    result.error = "index-missing"
    return
  try:
    # Индексатор мог успеть сделать commit: без reopen старый «снимок» базы
    # после нескольких записей перестаёт читаться (DatabaseModifiedError).
    discard reopen(sw)
    let query = buildRequestQuery(sw, req)
    var (res, stats) = searchQuery(sw.db, query, sw.stem, req.first,
                                   max(1, req.limit),
                                   sortMode = req.sort,
                                   scheme = req.scheme,
                                   snippetQuery = stemmedQueryWords(sw, req))
    result.results = res
    result.stats = stats
    if len(strip(req.text)) > 0 and req.mode != smBoolean and
       req.first == 0 and stats.totalEstimated <= 3:
      result.suggestion = spellingSuggestion(sw, req)
  except CatchableError as e:
    result.error = e.msg


proc isIndexed*(sw: SearchWorker, path: string): bool =
  ## Есть ли файл в индексе на текущий момент. При ошибке чтения — true:
  ## по сбою нельзя убирать результат из списка.
  try:
    discard reopen(sw)
    result = termExists(sw, PREFIX_HASH & pathHash(path))
  except CatchableError:
    result = true


proc fileDateText*(stamp: string): string =
  ## "20240131120000" -> "2024-01-31"; пустая или короткая строка — как есть.
  if len(stamp) >= 8:
    result = stamp[0 .. 3] & "-" & stamp[4 .. 5] & "-" & stamp[6 .. 7]
  else:
    result = stamp


proc humanSize*(bytes: int64): string =
  ## 1536 -> "1.5 KB"; (подписи единиц — латиницей, как принято в файловых менеджерах).
  const units = ["B", "KB", "MB", "GB", "TB"]
  var
    v = float(bytes)
    u = 0
  while v >= 1024.0 and u < high(units):
    v = v / 1024.0
    inc(u)
  if u == 0:
    result = $bytes & " B"
  else:
    result = formatFloat(v, ffDecimal, 1) & " " & units[u]


proc parseDateInput*(s: string): string =
  ## Разбор даты из поля формы -> ГГГГ, ГГГГММ или ГГГГММДД; "" — условие не
  ## задано. Понимает «2024», «2024-05-01», «20240501», а также неполные
  ## месяц и день («2024-5-1») и порядок «1.5.2024»: без дополнения нулями
  ## такой ввод давал бы другую дату.
  var
    parts: seq[string] = @[]
    digits, cur = ""
  for ch in s & " ":
    if ch in {'0' .. '9'}:
      add(cur, ch)
      add(digits, ch)
    elif len(cur) > 0:
      add(parts, cur)
      cur = ""

  proc two(x: string): string =
    if len(x) == 1: "0" & x else: x

  let n = len(parts)
  if n in [2, 3] and len(parts[0]) == 4 and len(parts[1]) <= 2 and len(parts[n - 1]) <= 2:
    result = parts[0] & two(parts[1])                 # год-месяц[-день]
    if n == 3:
      add(result, two(parts[2]))
  elif n in [2, 3] and len(parts[n - 1]) == 4 and len(parts[0]) <= 2 and len(parts[n - 2]) <= 2:
    result = parts[n - 1] & two(parts[n - 2])         # [день.]месяц.год
    if n == 3:
      add(result, two(parts[0]))
  elif len(digits) in [4, 6, 8]:
    result = digits
  elif len(digits) > 8:
    result = digits[0 .. 7]


proc parseSizeMb*(s: string): int64 =
  ## "2.5" или "2,5" (мегабайты) -> байты; не число или пусто -> 0.
  let t = replace(strip(s), ',', '.')
  if len(t) == 0:
    return 0
  try:
    result = int64(parseFloat(t) * 1024.0 * 1024.0)
  except ValueError:
    result = 0
  if result < 0:
    result = 0
