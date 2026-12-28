################################################################
##  filters.nim — подготовка книги для индексатора и просмотрщика
##
##  Всё чтение форматов, определение кодировок и языка, очистка текста,
##  метаданные и отпечатки дубликатов делает библиотека TextProcessing.nim
##  (подключается через nim.cfg). Здесь только тонкая обвязка:
##
##    loadBook (TextProcessing) -> ExtractResult
##      текст, «Автор — Название», язык, число слов, отпечатки дубликатов
##
##  Word старше 6-й версии читает oldword.nim, редкие и вложенные .doc —
##  oledoc.nim; для .rtf, с которым не
##  справилась TextProcessing, пробуется unrtf.
##
##  Модуль потокобезопасен: индексатор, загрузчик документа и поток
##  фрагментов вызывают extractCached параллельно; недавно прочитанные
##  тексты кэшируются, чтобы не запускать pdftotext дважды.
################################################################

import std/[os, osproc, strutils, tables, locks, times]
import TextProcessing
import config, oldword, oledoc, selftool


type
  ExtractResult* = object
    ok*:          bool      ## текст получен
    skip*:        bool      ## формат не поддерживается сознательно (не ошибка)
    transient*:   bool      ## сбой может пройти сам (нет программы, таймаут)
    title*:       string    ## «Автор — Название»
    text*:        string
    lang*:        string    ## "ru", "en"... (из метаданных или по тексту)
    words*:       int
    contentHash*: uint64    ## точный дубликат
    simHash*:     uint64    ## почти-дубликат
    error*:       string    ## причина неудачи


# ============================================================================
# Внешние конвертеры для форматов, которых нет в TextProcessing
# ============================================================================

proc runLegacyTool(args: seq[string]): string =
  ## Запускает конвертер и возвращает его stdout. Пустая строка — неудача.
  ## Таймаут задаёт утилита timeout, если она есть в системе.
  when defined(dtdStatic):
    result = runSelfTool(args[0], args[1 .. ^1], extractTimeoutSec)
  else:
    if len(findExe(args[0])) == 0:
      return ""
    let timeoutExe = findExe("timeout")
    var full = args
    if len(timeoutExe) > 0:
      full = @["timeout", "--kill-after=5", $extractTimeoutSec] & args
    try:
      # stderr отбрасывается: его никто не читает, а переполненный канал
      # остановил бы конвертер до истечения таймаута.
      let (outp, code) = execCmdEx(quoteShellCommand(full) & " 2>/dev/null",
                                   options = {poUsePath})
      if code == 0:
        result = outp
    except CatchableError:
      result = ""


proc readFallback(path, kind: string): string =
  ## То, что не взяла TextProcessing: Word старше 6-й версии, редкие и вложенные
  ## .doc (свой разбор) и .rtf через unrtf. Результат очищается функцией cleanText из TextProcessing.
  var raw = ""
  try:
    if kind == "rtf":
      raw = runLegacyTool(@["unrtf", "--text", "--quiet", path])
    elif toLowerAscii(splitFile(path).ext) == ".doc" and
         getFileSize(path) <= extractMaxBytes:
      let data = readFile(path)
      raw = oldWordText(data)
      if len(raw) == 0:
        raw = oleDocText(data)
  except CatchableError:
    return ""
  if len(strip(raw)) > 0:
    result = cleanText(sanitizeUtf8(raw), BestClean)


# ============================================================================
# Главная функция
# ============================================================================

proc looksUnsupported(err: string): bool =
  ## Сообщения TextProcessing об «этот файл читать нечем» — это не ошибка
  ## книги: архив с картинками, неизвестный бинарный формат.
  result = "формат не поддерж" in err or "неизвестный формат" in err or
           "нет читаемого текста" in err


proc langCode(raw: string): string =
  ## Код языка к виду фильтра: "ru-RU", "RU", "rus" -> "ru". "" — неизвестен.
  result = toLowerAscii(strip(raw))
  let cut = find(result, {'-', '_'})
  if cut >= 0:
    setLen(result, cut)
  case result
  of "rus": result = "ru"
  of "eng": result = "en"
  else: discard


proc fromInfo(info: BookInfo): ExtractResult =
  result.ok = true
  result.text = info.text
  result.lang = langCode(info.lang)
  result.words = info.stats.words
  result.contentHash = info.contentHash
  result.simHash = info.simHash
  var parts: seq[string] = @[]
  if len(info.meta.authors) > 0:
    add(parts, join(info.meta.authors, ", "))
  if len(info.meta.title) > 0:
    add(parts, info.meta.title)
  result.title = join(parts, " — ")


proc extractBook*(path: string): ExtractResult =
  ## Текст и сведения о книге. Никогда не бросает исключений: неудача — это
  ## ok = false и пояснение в error.
  try:
    var
      info: BookInfo
      err = ""
    if loadBook(path, info, err, 0, int64(extractMaxBytes), BestClean):
      return fromInfo(info)
    let kind = getFileType(path)
    let txt = readFallback(path, kind)
    if len(txt) > 0:
      info = BookInfo(path: path, fileType: (if kind == "rtf": kind else: "doc"),
                      text: txt, meta: readBookMeta(path))
      info.lang = detectLanguage(txt)
      info.stats = textStats(txt)
      info.contentHash = contentHash(txt)
      info.simHash = simHash64(txt)
      return fromInfo(info)
    # Программы нет — повторим при следующем обновлении индекса.
    result.transient = not defined(dtdStatic) and kind == "rtf" and
                       len(findExe("unrtf")) == 0
    result.error = err
    if looksUnsupported(err):
      result.skip = true
    # Нет утилиты pdftotext/djvutxt или не хватило времени — повторим при
    # следующем обновлении, а не запомним как постоянную неудачу.
    result.transient = result.transient or "нужна утилита" in err or
                       "не уложилась" in err
  except CatchableError as e:
    result.error = "ошибка разбора: " & e.msg
  except Defect as e:
    # Внутренняя ошибка библиотеки разбора (например, AssertionDefect на
    # необычной разметке). Один «плохой» файл не должен ронять приложение:
    # в рабочем потоке необработанный Defect заканчивается SIGSEGV.
    result.error = "внутренняя ошибка разбора: " & e.msg


# ============================================================================
# Кэш извлечённых текстов
# ============================================================================

var
  cacheLock:  Lock
  cacheOrder: seq[string]
  cacheItems: Table[string, ExtractResult]
  cacheBytes: int

initLock(cacheLock)


proc cacheKey(path: string): string =
  ## Ключ включает время изменения и размер: изменённый файл перечитается.
  try:
    let info = getFileInfo(path)
    result = path & "|" & $toUnix(info.lastWriteTime) & "|" & $info.size
  except CatchableError:
    result = path


proc extractCached*(path: string): ExtractResult =
  ## extractBook с кэшем последних textCacheMaxEntries текстов.
  let key = cacheKey(path)
  {.cast(gcsafe).}:
    withLock cacheLock:
      if key in cacheItems:
        return cacheItems[key]
  result = extractBook(path)
  if not result.ok:
    return
  {.cast(gcsafe).}:
    withLock cacheLock:
      if key notin cacheItems:
        add(cacheOrder, key)
        inc(cacheBytes, len(result.text))
      cacheItems[key] = result
      while len(cacheOrder) > textCacheMaxEntries or
            (cacheBytes > textCacheMaxBytes and len(cacheOrder) > 1):
        let old = cacheOrder[0]
        delete(cacheOrder, 0)
        if old in cacheItems:
          dec(cacheBytes, len(cacheItems[old].text))
          del(cacheItems, old)


proc dropCache*() =
  ## Сбросить кэш (например, после переиндексации).
  {.cast(gcsafe).}:
    withLock cacheLock:
      cacheOrder = @[]
      cacheItems = initTable[string, ExtractResult]()
      cacheBytes = 0
