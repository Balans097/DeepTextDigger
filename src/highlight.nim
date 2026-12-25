################################################################
##  highlight.nim — слова запроса, поиск вхождений, фрагменты
##
##  Индекс Xapian хранит основы слов (стемминг), поэтому и подсветку
##  нужно делать «по основам»: запрос «книги» должен подсвечивать
##  «книга», «книгами», «книгу». Matcher приводит слова запроса к основам
##  тем же стеммером, что и индекс, а затем проходит по тексту документа
##  и отмечает слова с совпавшей основой.
##
##  Разбор запроса, деление текста на слова (wordSpans), приведение к
##  канонической форме (normalizeForSearch: регистр, ё/е, ударения) и
##  выбор фрагмента (makeSnippet) — из TextProcessing.nim. Модуль не
##  зависит от GTK и работает в любом потоке: каждый поток создаёт свой
##  Matcher (стеммер Xapian между потоками не разделяется).
################################################################

import std/[strutils, tables, sets]
import TextProcessing, docsWorker
from std/unicode import runeLen
from libXapian import XapianStem, stemWord


type
  QueryWords* = object
    ## Слова запроса в канонической форме.
    terms*:    seq[string]   ## обычные слова (совпадение по основе)
    prefixes*: seq[string]   ## слова с маской «слов*»; в неточном режиме — все слова
    phrase*:   seq[string]   ## не пусто — режим «Точная фраза»: все слова по порядку
    near*:     seq[string]   ## не пусто — режим «Слова рядом»: все слова в одном окне

  Hit* = object
    ## Одно вхождение в тексте: смещения в байтах (для срезов строки) и в
    ## символах (для GtkTextBuffer, который считает символы, а не байты).
    bytePos*, byteEnd*: int
    charPos*, charEnd*: int
    parts*: seq[tuple[a, b: int]]
      ## Что именно красить внутри вхождения (смещения в символах). Заполняется
      ## в режиме «Слова рядом»: вхождение — вся группа, а подсвечиваются только
      ## слова запроса. Пусто — красится вхождение целиком.

  Matcher* = object
    stem:     XapianStem
    exact:    HashSet[string]
    stems:    HashSet[string]           ## основы слов: совпадение «в любой форме»
    prefixes: seq[string]
    cache:    Table[string, bool]
    snippetTerms: seq[string]
    phrase:       seq[string]           ## слова фразы как в запросе
    phraseStems:  seq[string]           ## их основы
    stemCache:    Table[string, string]
    nearStems:    seq[string]           ## разные основы слов запроса
    nearNeed:     seq[int]              ## сколько раз каждая из них есть в запросе
    nearTotal:    int                   ## всего слов в запросе (0 — режим не «рядом»)
    formsOnly*:   bool  ## итог findHits: точной фразы нет, найдены лишь другие формы слов


const
  skipFields   = ["ext", "type", "path", "lang"]    ## поля-фильтры не подсвечиваются
  markOpen     = "\xEE\x80\x80"                     ## U+E000 — временная метка начала
  markClose    = "\xEE\x80\x81"                     ## U+E001 — временная метка конца
  nearMinWindow = 10
    ## Ширина окна «Слова рядом» в словах. Должна совпадать с правилом поиска
    ## в docsWorker (NEAR_MIN_WINDOW): окно = max(10, число слов + 5).


# ============================================================================
# Слова запроса
# ============================================================================

proc stripMarks*(s: string): string =
  ## Убирает знаки ударения (U+0300, U+0301), пробел нулевой ширины и BOM.
  ## Xapian считает их частью слова или его границей, поэтому «замо́к» без этого
  ## не находится по запросу «замок». Одинаково применяется к тексту, который
  ## идёт в индекс, и к запросу; просмотрщик показывает исходный текст.
  result = multiReplace(s, ("\u0300", ""), ("\u0301", ""),
                        ("\u200B", ""), ("\uFEFF", ""))

proc parseQueryWords*(raw: string, partial: bool = false,
                      exactPhrase: bool = false,
                      nearWords: bool = false): QueryWords =
  ## Слова запроса для подсветки (queryTerms из TextProcessing снимает
  ## операторы, кавычки, скобки, «+»/«-» и префиксы полей). Слова с «*» на
  ## конце попадают в prefixes; при partial каждое слово считается ещё и
  ## началом (так же строит запрос docsWorker в режиме smFuzzy).
  result.terms = @[]
  result.prefixes = @[]
  result.phrase = @[]
  result.near = @[]
  if nearWords:
    # Как и во фразе, все слова обычные: поиск не разбирает здесь операторы.
    for (a, b) in wordSpans(raw):
      add(result.near, normalizeForSearch(substr(raw, a, b - 1)))
    result.terms = result.near
    return
  if exactPhrase:
    # Фраза берётся целиком: здесь «and», «not» и т. п. — обычные слова.
    for (a, b) in wordSpans(raw):
      add(result.phrase, normalizeForSearch(substr(raw, a, b - 1)))
    result.terms = result.phrase
    return
  for tok in splitWhitespace(raw):
    if endsWith(tok, "*"):
      for w in queryTerms(tok, skipFields):
        add(result.prefixes, w)
    else:
      for w in queryTerms(tok, skipFields):
        add(result.terms, w)
  if partial:
    for w in result.terms:
      if runeLen(w) >= 2:
        add(result.prefixes, w)


proc isEmpty*(q: QueryWords): bool =
  len(q.terms) == 0 and len(q.prefixes) == 0


proc stemOf(m: var Matcher, norm: string): string =
  if norm notin m.stemCache:
    m.stemCache[norm] = normalizeForSearch($stemWord(m.stem, cstring(norm)))
  result = m.stemCache[norm]


# ============================================================================
# Matcher
# ============================================================================

proc newMatcher*(q: QueryWords, stemLang: string): Matcher =
  ## Создаёт Matcher со своим стеммером. Вызывать в том потоке, где он будет
  ## использоваться.
  result.stem = newStemSafe(stemLang)
  result.exact = initHashSet[string]()
  result.stems = initHashSet[string]()
  result.cache = initTable[string, bool]()
  result.prefixes = q.prefixes
  result.snippetTerms = q.prefixes
  result.stemCache = initTable[string, string]()
  if len(q.near) > 0:
    for w in q.near:
      let
        stem = stemOf(result, w)
        k = find(result.nearStems, stem)
      if k < 0:
        add(result.nearStems, stem)
        add(result.nearNeed, 1)
      else:
        inc(result.nearNeed[k])
    result.nearTotal = len(q.near)
    return
  if len(q.phrase) > 0:
    result.phrase = q.phrase
    for w in q.phrase:
      add(result.phraseStems, stemOf(result, w))
    return
  for w in q.terms:
    incl(result.exact, w)
    add(result.snippetTerms, w)
    # Сравниваются основы целиком, как в индексе. Поиск по основе как по началу
    # слова красил бы «алгоритмический» по запросу «алгоритм», хотя в режиме
    # «Все слова» индекс такое слово не находит.
    let s = stemOf(result, w)
    incl(result.stems, s)
    add(result.snippetTerms, s)


proc isEmpty*(m: Matcher): bool =
  len(m.exact) == 0 and len(m.stems) == 0 and len(m.prefixes) == 0 and len(m.phrase) == 0 and
    m.nearTotal == 0


proc matches(m: var Matcher, norm: string): bool =
  ## Совпадает ли слово текста (уже в канонической форме) с запросом.
  if norm in m.cache:
    return m.cache[norm]
  var hit = norm in m.exact
  if not hit:
    for p in m.prefixes:
      if startsWith(norm, p):
        hit = true
        break
  if not hit and len(m.stems) > 0:
    hit = stemOf(m, norm) in m.stems
  m.cache[norm] = hit
  result = hit


proc runesBetween(text: string, a, b: int): int =
  ## Сколько символов UTF-8 в text[a ..< b] (считаются не-«продолжающие» байты).
  for i in a ..< b:
    if (ord(text[i]) and 0xC0) != 0x80:
      inc(result)


# ============================================================================
# Вхождения в тексте
# ============================================================================

proc phraseSpans(text: string, m: var Matcher,
                 maxHits: int): seq[tuple[a, b: int]] =
  ## Байтовые границы вхождений фразы целиком (непересекающиеся). Знаки
  ## препинания и переводы строк между словами не мешают. Если точных
  ## вхождений нет, возвращает вхождения в других формах слов (по основам —
  ## так документ нашёл индекс) и ставит m.formsOnly.
  let n = len(m.phrase)
  var
    window: seq[tuple[a, b: int, norm: string]] = @[]
    exact, forms: seq[tuple[a, b: int]] = @[]
    exactEnd, formsEnd = 0
  for (a, b) in wordSpans(text):
    add(window, (a, b, normalizeForSearch(substr(text, a, b - 1))))
    if len(window) > n:
      delete(window, 0)
    if len(window) < n:
      continue
    var
      same = true
      similar = true
    for i in 0 ..< n:
      if window[i].norm != m.phrase[i]:
        same = false
        if stemOf(m, window[i].norm) != m.phraseStems[i]:
          similar = false
          break
    let start = window[0].a
    if same and start >= exactEnd:
      add(exact, (start, b))
      exactEnd = b
      if len(exact) >= maxHits:
        break
    if similar and start >= formsEnd and len(forms) < maxHits:
      add(forms, (start, b))
      formsEnd = b
  if len(exact) > 0:
    return exact
  m.formsOnly = len(forms) > 0
  result = forms


proc nearGroups(text: string, m: var Matcher,
                maxHits: int): seq[seq[tuple[a, b: int]]] =
  ## Группы «слова рядом»: в каждой есть ВСЕ слова запроса (в любом порядке),
  ## и от первого до последнего не больше окна слов. Одиночные слова вдали
  ## от остальных не считаются. Группы не пересекаются; из возможных берётся
  ## самая тесная. Результат — байтовые границы слов каждой группы.
  let window = max(nearMinWindow, m.nearTotal + 5)
  # Счётчики — обычные массивы по номеру основы в nearStems. CountTable здесь
  # не годится: с уменьшением счётчиков на Nim 2.2 подбор зависал.
  var
    found: seq[tuple[pos, a, b, k: int]] = @[]  ## слова запроса в окне
    have = newSeq[int](len(m.nearStems))        ## сколько каких в found
    covered = 0                                 ## сколько слов запроса набрано
    pos = 0                                     ## номер слова в тексте
  result = @[]
  for (a, b) in wordSpans(text):
    inc(pos)
    let k = find(m.nearStems, stemOf(m, normalizeForSearch(substr(text, a, b - 1))))
    if k < 0:
      continue
    add(found, (pos, a, b, k))
    inc(have[k])
    if have[k] <= m.nearNeed[k]:
      inc(covered)
    # выбросить слева то, что вышло за окно, и лишние повторы
    while len(found) > 0:
      let first = found[0]
      if pos - first.pos >= window:
        if have[first.k] <= m.nearNeed[first.k]:
          dec(covered)
      elif have[first.k] <= m.nearNeed[first.k]:
        break
      dec(have[first.k])
      delete(found, 0)
    if covered == m.nearTotal:
      var group: seq[tuple[a, b: int]] = @[]
      for f in found:
        add(group, (f.a, f.b))
      add(result, group)
      if len(result) >= maxHits:
        break
      setLen(found, 0)
      for c in mitems(have):
        c = 0
      covered = 0


proc findHits*(text: string, m: var Matcher, maxHits: int = 20000): seq[Hit] =
  ## Все слова текста, совпавшие с запросом, в порядке следования.
  ## Для каждого уникального слова проверка делается один раз (кэш).
  result = @[]
  m.formsOnly = false
  if isEmpty(m):
    return
  var
    spans: seq[tuple[a, b: int]] = @[]
    lastByte = 0
    lastChar = 0
  if m.nearTotal > 0:
    for group in nearGroups(text, m, maxHits):
      var hit = Hit(bytePos: group[0].a, byteEnd: group[^1].b)
      for (a, b) in group:
        # смещения в символах считаются одним проходом по тексту
        let
          cp = lastChar + runesBetween(text, lastByte, a)
          ce = cp + runesBetween(text, a, b)
        add(hit.parts, (cp, ce))
        lastByte = b
        lastChar = ce
      hit.charPos = hit.parts[0].a
      hit.charEnd = hit.parts[^1].b
      add(result, hit)
    return
  if len(m.phrase) > 0:
    spans = phraseSpans(text, m, maxHits)
  else:
    for (a, b) in wordSpans(text):
      if len(spans) >= maxHits:
        break
      if matches(m, normalizeForSearch(substr(text, a, b - 1))):
        add(spans, (a, b))
  for (a, b) in spans:
    let
      cp = lastChar + runesBetween(text, lastByte, a)
      ce = cp + runesBetween(text, a, b)
    add(result, Hit(bytePos: a, byteEnd: b, charPos: cp, charEnd: ce))
    lastByte = b
    lastChar = ce


# ============================================================================
# Фрагмент для списка результатов
# ============================================================================

proc escapeMarkup*(s: string): string =
  ## Экранирование для разметки Pango; управляющие символы заменяются пробелом.
  result = newStringOfCap(len(s) + 8)
  for ch in s:
    case ch
    of '&': add(result, "&amp;")
    of '<': add(result, "&lt;")
    of '>': add(result, "&gt;")
    of '\n', '\t', '\r', '\f', '\v': add(result, ' ')
    else:
      if ord(ch) >= 32:
        add(result, ch)


proc withoutMarkers(s: string): string =
  ## U+E000/U+E001 из самой книги (встречаются в PDF) приняли бы за наши метки и
  ## сломали бы разметку Pango. Замена той же длины в байтах (3), чтобы смещения
  ## не сдвигались.
  multiReplace(s, (markOpen, "\u2003"), (markClose, "\u2003"))


proc snippetMarkup*(text: string, m: var Matcher, maxChars: int): string =
  ## Фрагмент текста длиной около maxChars символов (makeSnippet из
  ## TextProcessing: вокруг первого совпадения, по границам слов) в разметке
  ## Pango: слова запроса выделены <b>. Нет совпадений — начало текста.
  m.formsOnly = false
  if len(text) == 0:
    return ""
  var
    snip = ""
    spans: seq[tuple[a, b: int]] = @[]
    formsOnly = false
  if len(m.phrase) > 0 or m.nearTotal > 0:
    # Фрагмент строится вокруг первого вхождения всей фразы (или группы слов
    # «рядом»), а не первого попавшегося слова.
    let hits = findHits(text, m, 1)
    var
      start = 0
      back = 0
    formsOnly = m.formsOnly
    if len(hits) > 0:
      start = hits[0].bytePos
      while start > 0 and back < 45:
        dec(start)
        if (ord(text[start]) and 0xC0) != 0x80:
          inc(back)
      while start > 0 and start < hits[0].bytePos and text[start - 1] notin Whitespace:
        inc(start)
    snip = withoutMarkers(makeSnippet(substr(text, start), newSeq[string](), maxChars))
    for h in findHits(snip, m):
      if m.nearTotal > 0:
        # выделить только слова группы, а не всё между ними
        for group in nearGroups(substr(snip, h.bytePos, h.byteEnd - 1), m, 1):
          for (a, b) in group:
            add(spans, (h.bytePos + a, h.bytePos + b))
      else:
        add(spans, (h.bytePos, h.byteEnd))
    if start > 0:
      snip = "…" & snip
      for s in mitems(spans):
        s = (s.a + len("…"), s.b + len("…"))
  else:
    snip = withoutMarkers(makeSnippet(text, m.snippetTerms, maxChars, 45))
    for (a, b) in wordSpans(snip):
      if matches(m, normalizeForSearch(substr(snip, a, b - 1))):
        add(spans, (a, b))
  m.formsOnly = formsOnly
  # Сначала расставляем временные метки, потом экранируем разметку, и только
  # затем метки превращаются в теги: так в тексте не может появиться чужой тег.
  let marked = highlightSpans(snip, spans, markOpen, markClose)
  result = replace(replace(escapeMarkup(marked), markOpen, "<b>"), markClose, "</b>")
