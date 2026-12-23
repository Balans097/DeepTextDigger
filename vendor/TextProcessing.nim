################################################################
#     АЛГОРИТМЫ ИЗВЛЕЧЕНИЯ, ОБРАБОТКИ И СОХРАНЕНИЯ ТЕКСТОВ
#
# Версия:   1.2
# Дата:     2026-12-22
# Автор:    github.com/Balans097
#
# НАЗНАЧЕНИЕ
# Работа с текстами (русский и другие языки) в больших коллекциях книг:
#   1. Символы и нормализация     — классы Unicode-символов, свёртка регистра.
#   2. Пробелы и типографика      — trimWhitespaces, manageWs, prettyString.
#   3. Кодировки и очистка        — определение кодировки, UTF-8, чистка мусора.
#   4. Анализ текста              — токены, предложения, абзацы, чанки,
#                                   статистика, язык, частоты, отпечатки.
#   5. Файлы и CritBit-деревья    — тип файла по сигнатуре, сохранение данных.
#   6. Чтение документов          — FB2, EPUB, DOC, DOCX, RTF, XLS, XLSX, PPT,
#                                   PPTX, ODT, ODS, ODP, TXT, HTML, ZIP, GZ
#                                   (свой разбор); PDF/DjVu (внешние утилиты).
#   7. Пакетная обработка         — обход каталогов, безопасное чтение,
#                                   блочное чтение больших файлов.
#
# ЗАВИСИМОСТИ (в .nimble):
#   requires "zippy >= 0.10.0"
#   requires "htmlparser"
#
# СОГЛАШЕНИЯ
#   • Все строки — UTF-8; индексы — байтовые, если не сказано иное.
#   • Функции читателей бросают TextError (подтип IOError);
#     для неподдерживаемого формата — UnsupportedFormatError.
#   • Для массовой обработки используйте tryReadText или loadBook: они не
#     бросают исключений.
#   • Каждая процедура описана в `##`-комментарии; блок «ПРИМЕРЫ» содержит
#     проверяемые строки «выражение → результат» (см. tests/examples_test.nim).
#   • Вызовы пишутся в функциональной форме: startsWith(s, "а"), без точки
#     (точка — только для полей); объявления нескольких переменных — блоком.
#
# ВЕРСИЯ 1.2: НОВОЕ
#   readDoc, readXls, readRtf, readRtfBytes — без внешних программ; readText их
#   вызывает сам.
#   readPpt: PowerPoint 95 и файлы «двойного формата» 95+97 (раньше — пустой текст).
# ВЕРСИЯ 1.2: ИСПРАВЛЕНИЯ
#   • Читатели ZIP-форматов: повреждённая запись бросала ZippyError, а не TextError.
#   • Тип OLE2-файла определялся по любому потоку, в том числе вложенного объекта
#     (таблица с вставленным документом Word считалась doc).
#   • OLE2: повреждённый заголовок мог запросить огромную FAT.
#   • readPpt: одиночный суррогат давал недопустимый UTF-8; зашифрованный файл
#     выдавал мусор.
#   • readXlsx: _xHHHH_ оставались в тексте, TAB внутри ячейки ломал TSV;
#     значение «nan» в ячейке с датой вызывало FloatInvalidOpDefect.
#
# ВЕРСИЯ 1.1: ИСПРАВЛЕНИЯ
#   • fingerprintHex: RangeDefect для хэшей ≥ 2^63.
#   • splitIntoChunks/chunkSpans: зависание при maxBytes < 2 (бесконечный цикл,
#     «out of memory»); разрезы слов посередине, когда в последней четверти куска
#     нет пробела; возможное зацикливание при overlap, близком к размеру куска.
#   • fileBlocks: блок мог обрываться посреди символа UTF-8.
#   • runTool (pdftotext/djvutxt): взаимная блокировка при большом выводе в
#     stderr и отсутствие таймаута; теперь вывод — во временный файл, есть timeoutMs.
#   • readHead(FN, 0): IndexDefect.
#   • simHash64: все тексты короче shingle слов получали хэш 0 (ложные дубликаты).
#   • utf16ToUtf8: одиночные суррогаты давали недопустимый UTF-8 (теперь U+FFFD).
#   • putRune: недопустимые кодовые точки (отрицательные, суррогаты, > 10FFFF).
#   • wordSpans/normalizeForSearch/detectLanguage/looksMojibake: битый или
#     оборванный UTF-8 «съедал» соседний символ и порождал мусорные руны.
#   • utf8Plausible: короткий текст в cp1251 с одним «валидным» байтом мог
#     приниматься за UTF-8; оборванный хвост теперь допускается явно.
#   • sentenceSpans: неверный приоритет and/or в проверке тире после «.».
#   • htmlToText: падение на пустом/без тегов тексте; &nbsp; оставался U+00A0.
#   • readBookMeta: название для «книга.fb2.zip» получалось «книга.fb2».
#   • sniffTextKind: UTF-16 без BOM считался бинарным; fb2Text: дубль текста ячеек.
#   • saveCBTtoFile: TAB/перевод строки в ключе или значении ломали файл.
#   • readTextFromBytes: защита от gzip-«бомб» (MaxUnpackedBytes).
#   • isThisInArray: копировал весь массив в строку.
# ВЕРСИЯ 1.1: НОВОЕ
#   truncateRunes, ellipsize, escapeHtml, unescapeHtml, stripTags, queryTerms,
#   wordMatchSpans, highlightSpans, highlightWords, makeSnippet, hashHex,
#   SimHashIndex (newSimHashIndex, addHash, findNear), titleFromFileName,
#   completeUtf8Prefix, BookInfo + loadBook, tryReadText(maxFileBytes),
#   readPdf/readDjvu(timeoutMs).
################################################################



import os, osproc, streams, unicode, sequtils, tables, sets, algorithm, bitops, encodings, xmltree, xmlparser, parsexml, times, std/[critbits, tempfiles]
import strutils except toLower, toUpper, splitWhitespace   # одноимённые есть у unicode
import pkg/htmlparser, zippy, zippy/ziparchives




# =============================================================================
# ИСКЛЮЧЕНИЯ, КОНСТАНТЫ, ТИПЫ
# =============================================================================

type
  TextError* = object of IOError
    ## Ошибка чтения/разбора текстового документа.

  UnsupportedFormatError* = object of TextError
    ## Формат распознан, но извлечение текста для него недоступно.

const
  CoreDocs*: seq[string] = @["pdf", "djv", "djvu", "fb2"]
    ## Основные форматы хранения книг.

  ExtendedDocs*: seq[string] = CoreDocs & @["odt", "docx", "doc", "epub",
    "xlsx", "xlsm", "xls", "ods", "pptx", "pptm", "ppsx", "ppt", "odp"]
    ## CoreDocs плюс офисные и контейнерные форматы.

  BookExts*: seq[string] = ExtendedDocs & @["txt", "zip", "gz", "html", "htm", "rtf"]
    ## Расширения, которые разумно пробовать при обходе библиотеки книг.

  SentencePunct* = {'.', ',', ';', ':', '?', '!'}
    ## Знаки, перед которыми пробел не ставится, а после — ставится.

  OpenBrackets* = {'(', '[', '{'}
  CloseBrackets* = {')', ']', '}'}

  MaxXapianTermBytes* = 240
    ## Безопасная длина терма Xapian (жёсткий предел библиотеки — 245 байт).

type
  WsFlags* = enum
    ## Флаги trimWhitespaces.
    fRmBorderWs   ## удалить граничные пробелы (иначе — сжать до одного)
    fSetWs        ## заменить любые пробельные символы на ' '

  WsPref* = set[WsFlags]

  StrProcFlags* = enum
    ## Флаги prettyString; каждый включает ровно одно правило.
    fRemoveWsBefore            ## нет пробела перед . , ; : ? ! ) ] } »
    fAddWsAfter                ## есть пробел после . , ; : ? !  (кроме 1.5, т.е., ...)
    fRemoveWsAfter             ## нет пробела после ( [ { «
    fSetFrenchQuotes           ## " → «ёлочки» (вложенные — „лапки“), пробелы вокруг них
    fReplaceHyphensWithDashes1 ## « - » → « – » (короткое тире U+2013)
    fReplaceHyphensWithDashes2 ## « - » → « — » (длинное тире U+2014); приоритетнее Dashes1

  FmtPref* = set[StrProcFlags]

  CleanFlags* = enum
    ## Флаги cleanText (мусор убирается всегда; флаги — дополнительные правила).
    cfDehyphenate  ## склеить слова, перенесённые через дефис в конце строки
    cfUnwrap       ## склеить «жёстко» разбитые строки внутри абзаца
    cfCollapse     ## сжать серии пробелов и пустых строк

  CleanPref* = set[CleanFlags]

  TextStats* = object
    ## Результат textStats: единый проход по тексту.
    bytes*, runes*, letters*, digits*, spaces*, punct*, upper*: int
    cyrillic*, latin*, lines*, words*: int
    replacement*, control*, invalid*: int  ## U+FFFD, управляющие, битый UTF-8

  BookMeta* = object
    ## Библиографические данные книги.
    title*, lang*, date*, series*, annotation*: string
    authors*, genres*: seq[string]

  WordFreq* = CountTable[string]

  BookInfo* = object
    ## Результат loadBook: всё, что нужно индексатору об одной книге.
    path*, fileType*, lang*, text*: string
    meta*: BookMeta
    stats*: TextStats
    contentHash*, simHash*: uint64

let
  BestFormat*: FmtPref = {fRemoveWsBefore, fAddWsAfter, fRemoveWsAfter,
                          fSetFrenchQuotes, fReplaceHyphensWithDashes1}
    ## Профиль для русскоязычных текстов. Для художественных —
    ## замените Dashes1 на Dashes2.

  BestClean*: CleanPref = {cfDehyphenate, cfCollapse}



# =============================================================================
# 1. СИМВОЛЫ И НОРМАЛИЗАЦИЯ
# =============================================================================

func putRune*(s: var string; c: int) =
  ## Дописывает в s кодовую точку c в UTF-8 (быстрее toUTF8: без выделения строки).
  ## Недопустимые значения (отрицательные, > 0x10FFFF, суррогаты D800–DFFF) пишутся
  ## как U+FFFD, поэтому результат всегда корректный UTF-8.
  ##
  ## ПРИМЕРЫ
  ##   (var s = ""; putRune(s, 0x44F); s) → "я"
  ##   (var s = ""; putRune(s, 0x41); s) → "A"
  ##   (var s = ""; putRune(s, 0x1F600); len(s)) → 4
  ##   (var s = ""; putRune(s, 0xD800); s) → "\xEF\xBF\xBD"
  ##   (var s = ""; putRune(s, -1); s) → "\xEF\xBF\xBD"
  if c in 0 .. 0x7F:
    add(s, char(c))
  elif c in 0x80 .. 0x7FF:
    add(s, char(0xC0 or (c shr 6)))
    add(s, char(0x80 or (c and 0x3F)))
  elif c in 0x800 .. 0xFFFF and c notin 0xD800 .. 0xDFFF:
    add(s, char(0xE0 or (c shr 12)))
    add(s, char(0x80 or ((c shr 6) and 0x3F)))
    add(s, char(0x80 or (c and 0x3F)))
  elif c in 0x10000 .. 0x10FFFF:
    add(s, char(0xF0 or (c shr 18)))
    add(s, char(0x80 or ((c shr 12) and 0x3F)))
    add(s, char(0x80 or ((c shr 6) and 0x3F)))
    add(s, char(0x80 or (c and 0x3F)))
  else:
    add(s, "\xEF\xBF\xBD")   # U+FFFD: суррогат, отрицательное или > 0x10FFFF

func isAt*(s, sub: string; i: int): bool =
  ## true, если подстрока sub стоит в s ровно с позиции i (байтовой).
  ##
  ## ПРИМЕРЫ
  ##   isAt("привет", "ив", 4) → true
  ##   isAt("abc", "c", 2) → true
  ##   isAt("abc", "bcd", 1) → false
  ##   isAt("abc", "a", -1) → false
  ##   isAt("abc", "", 3) → true
  ##   isAt("abc", "", 4) → false
  if i < 0 or i + len(sub) > len(s): return false
  for k in 0 ..< len(sub):
    if s[i + k] != sub[k]: return false
  result = true

func isContByte(s: string; j: int): bool =
  ## Служебная: байт s[j] — продолжение многобайтового символа UTF-8 (10xxxxxx).
  ## Выход за границы строки даёт false.
  ##
  ## ПРИМЕРЫ
  ##   isContByte("я", 1) → true
  ##   isContByte("я", 0) → false
  ##   isContByte("a", 5) → false
  j < len(s) and (ord(s[j]) and 0xC0) == 0x80

func utf8SeqLen(s: string; i: int): int =
  ## Служебная: длина корректной последовательности UTF-8, начинающейся в s[i],
  ## либо 0, если она битая (обрыв, «overlong»-форма, суррогат, код > U+10FFFF).
  ##
  ## ПРИМЕРЫ
  ##   utf8SeqLen("a", 0) → 1
  ##   utf8SeqLen("яa", 0) → 2
  ##   utf8SeqLen("😀", 0) → 4
  ##   utf8SeqLen("\xD1", 0) → 0
  ##   utf8SeqLen("\xC0\x80", 0) → 0
  ##   utf8SeqLen("\xED\xA0\x80", 0) → 0
  let b = ord(s[i])
  if b < 0x80: return 1
  if b in 0xC2 .. 0xDF:
    return (if isContByte(s, i + 1): 2 else: 0)
  if b in 0xE0 .. 0xEF:
    if not (isContByte(s, i + 1) and isContByte(s, i + 2)): return 0
    let b2 = ord(s[i + 1])
    if (b == 0xE0 and b2 < 0xA0) or (b == 0xED and b2 >= 0xA0): return 0
    return 3
  if b in 0xF0 .. 0xF4:
    if not (isContByte(s, i + 1) and isContByte(s, i + 2) and isContByte(s, i + 3)): return 0
    let b2 = ord(s[i + 1])
    if (b == 0xF0 and b2 < 0x90) or (b == 0xF4 and b2 >= 0x90): return 0
    return 4
  result = 0

func nextRune(s: string; i: var int): Rune {.inline.} =
  ## Служебная: читает руну в позиции i и сдвигает i за неё. Безопасна для битого
  ## UTF-8: недопустимый байт даёт U+FFFD и сдвиг на 1 байт (никогда не выходит
  ## за границы строки, в отличие от fastRuneAt).
  ##
  ## ПРИМЕРЫ
  ##   (var i = 0; let r = nextRune("яb", i); (int(r), i)) → (1103, 2)
  ##   (var i = 0; let r = nextRune("\xFFb", i); (int(r), i)) → (0xFFFD, 1)
  ##   (var i = 0; let r = nextRune("\xD1", i); (int(r), i)) → (0xFFFD, 1)
  let b = ord(s[i])
  if b < 0x80:
    inc(i)
    return Rune(b)
  if b in 0xC2 .. 0xDF and i + 1 < len(s) and (ord(s[i + 1]) and 0xC0) == 0x80:
    result = Rune(((b and 0x1F) shl 6) or (ord(s[i + 1]) and 0x3F))
    inc(i, 2)
    return
  let k = utf8SeqLen(s, i)
  if k == 0:
    inc(i)
    return Rune(0xFFFD)
  fastRuneAt(s, i, result, true)

func completeUtf8Prefix*(s: string; n: int): int =
  ## Наибольшее k ≤ n, при котором s[0 ..< k] не обрывается посреди символа UTF-8.
  ## Байты s[n ..] не учитываются (в буфере чтения за n могут быть ещё не
  ## прочитанные данные) — нужна при блочном чтении файлов.
  ##
  ## ПРИМЕРЫ
  ##   completeUtf8Prefix("привет", 3) → 2
  ##   completeUtf8Prefix("привет", 4) → 4
  ##   completeUtf8Prefix("😀", 3) → 0
  ##   completeUtf8Prefix("abc", 10) → 3
  ##   completeUtf8Prefix("", 5) → 0
  let e = clamp(n, 0, len(s))
  var j = e
  while j > 0 and e - j < 3 and isContByte(s, j - 1): dec(j)
  if j == 0: return e
  let
    b = ord(s[j - 1])
    need = (if b >= 0xF0: 4 elif b >= 0xE0: 3 elif b >= 0xC0: 2 else: 1)
  result = (if e - (j - 1) < need: j - 1 else: e)

func isLetterRune*(r: Rune): bool =
  ## Буква любого алфавита (ASCII и кириллица проверяются без обращения к таблицам Unicode).
  ##
  ## ПРИМЕРЫ
  ##   isLetterRune(Rune('q')) → true
  ##   isLetterRune(Rune(0x451)) → true
  ##   isLetterRune(Rune(0x4E2D)) → true
  ##   isLetterRune(Rune('5')) → false
  ##   isLetterRune(Rune('_')) → false
  let c = int(r)
  if c < 0x80: return c in 65 .. 90 or c in 97 .. 122
  if c in 0x410 .. 0x44F or c == 0x401 or c == 0x451: return true
  result = isAlpha(r)

func isDigitRune*(r: Rune): bool =
  ## Цифра ASCII 0–9. Цифры других письменностей (арабо-индийские и т.п.) — false.
  ##
  ## ПРИМЕРЫ
  ##   isDigitRune(Rune('7')) → true
  ##   isDigitRune(Rune('a')) → false
  ##   isDigitRune(Rune(0x663)) → false
  result = int(r) in 48 .. 57

func isWordRune*(r: Rune): bool =
  ## Символ, из которого состоят слова: буква или цифра ASCII.
  ##
  ## ПРИМЕРЫ
  ##   isWordRune(Rune(0x44F)) → true
  ##   isWordRune(Rune('9')) → true
  ##   isWordRune(Rune('-')) → false
  ##   isWordRune(Rune(' ')) → false
  result = isLetterRune(r) or isDigitRune(r)

func isUpperRune*(r: Rune): bool =
  ## Заглавная буква (ASCII и кириллица — быстрым путём, остальные — через unicode.isUpper).
  ##
  ## ПРИМЕРЫ
  ##   isUpperRune(Rune('Q')) → true
  ##   isUpperRune(Rune(0x401)) → true
  ##   isUpperRune(Rune(0x391)) → true
  ##   isUpperRune(Rune('q')) → false
  ##   isUpperRune(Rune('1')) → false
  let c = int(r)
  if c < 0x80: return c in 65 .. 90
  if c in 0x410 .. 0x42F or c == 0x401: return true
  result = isUpper(r)

func isLowerRune*(r: Rune): bool =
  ## Строчная буква (ASCII и кириллица — быстрым путём, остальные — через unicode.isLower).
  ##
  ## ПРИМЕРЫ
  ##   isLowerRune(Rune('q')) → true
  ##   isLowerRune(Rune(0x451)) → true
  ##   isLowerRune(Rune(0x44F)) → true
  ##   isLowerRune(Rune('Q')) → false
  ##   isLowerRune(Rune(' ')) → false
  let c = int(r)
  if c < 0x80: return c in 97 .. 122
  if c in 0x430 .. 0x44F or c == 0x451: return true
  result = isLower(r)

func isIgnorableRune*(c: int): bool =
  ## Невидимые символы, не несущие смысла для поиска: мягкий перенос, символы
  ## нулевой ширины, BOM, управление направлением, ударения (U+0300–036F).
  ## Принимает КОДОВУЮ ТОЧКУ (int), а не Rune.
  ##
  ## ПРИМЕРЫ
  ##   isIgnorableRune(0xAD) → true
  ##   isIgnorableRune(0x301) → true
  ##   isIgnorableRune(0xFEFF) → true
  ##   isIgnorableRune(0x200B) → true
  ##   isIgnorableRune(0x41) → false
  result = c == 0xAD or c in 0x200B .. 0x200F or c in 0x202A .. 0x202E or
           c == 0x2060 or c == 0xFEFF or c in 0x0300 .. 0x036F

func isPunctRune*(r: Rune): bool =
  ## Знак препинания: ASCII-пунктуация и символы (PunctuationChars), « » ¡ ¿ § ¶ ·,
  ## блок «Общая пунктуация» (тире, кавычки „“”‘’, многоточие …) и CJK-пунктуация.
  ##
  ## ПРИМЕРЫ
  ##   isPunctRune(Rune('.')) → true
  ##   isPunctRune(Rune(0x2014)) → true
  ##   isPunctRune(Rune(0xAB)) → true
  ##   isPunctRune(Rune(0x2026)) → true
  ##   isPunctRune(Rune('a')) → false
  ##   isPunctRune(Rune(0x20AC)) → false
  let c = int(r)
  if c < 0x80: return char(c) in PunctuationChars
  result = c in [0xA1, 0xA7, 0xAB, 0xB6, 0xB7, 0xBB, 0xBF] or
           c in 0x2010 .. 0x2027 or c in 0x2030 .. 0x205E or
           c in 0x3001 .. 0x3003 or c in 0x3008 .. 0x3011

func isSpaceRune*(r: Rune): bool =
  ## Пробельный символ Unicode (включая неразрывный пробел U+00A0).
  ##
  ## ПРИМЕРЫ
  ##   isSpaceRune(Rune(' ')) → true
  ##   isSpaceRune(Rune(0xA0)) → true
  ##   isSpaceRune(Rune('\t')) → true
  ##   isSpaceRune(Rune('a')) → false
  result = isWhiteSpace(r)

func firstRune(s: string): Rune =
  ## Служебная: первая руна строки; для пустой строки — Rune(0).
  ##
  ## ПРИМЕРЫ
  ##   int(firstRune("Ёж")) → 0x401
  ##   int(firstRune("a")) → 97
  ##   int(firstRune("")) → 0
  if len(s) == 0: return Rune(0)
  result = runeAt(s, 0)

func isTextSymbol*(tt: string): bool =
  ## true, если первый символ tt — «текстовый»: не пробельный и не знак препинания.
  ##
  ## ПРИМЕРЫ
  ##   isTextSymbol("Ў") → true
  ##   isTextSymbol("7") → true
  ##   isTextSymbol(";") → false
  ##   isTextSymbol("«") → false
  ##   isTextSymbol(" ") → false
  ##   isTextSymbol("") → false
  if len(tt) == 0: return false
  let r = firstRune(tt)
  result = not isSpaceRune(r) and not isPunctRune(r)

func isPunctMark*(tt: string; punct: set[char] = PunctuationChars): bool =
  ## true, если первый символ tt — знак препинания. Для ASCII-символа используется
  ## набор punct (его можно сузить), для остальных — isPunctRune (тире, «ёлочки»,
  ## „лапки“, многоточие).
  ##
  ## ПРИМЕРЫ
  ##   isPunctMark(".") → true
  ##   isPunctMark(".", {','}) → false
  ##   isPunctMark("a") → false
  ##   isPunctMark("«") → true
  ##   isPunctMark("—") → true
  ##   isPunctMark("") → false
  if len(tt) == 0: return false
  if int(tt[0]) < 0x80: return tt[0] in punct
  result = isPunctRune(firstRune(tt))

func foldRune*(r: Rune; foldYo: bool = true): Rune =
  ## Нижний регистр руны; при foldYo — «ё» → «е» (общепринятая свёртка для поиска).
  ##
  ## ПРИМЕРЫ
  ##   foldRune(Rune('Q')) → Rune('q')
  ##   foldRune(Rune(0x416)) → Rune(0x436)
  ##   foldRune(Rune(0x401)) → Rune(0x435)
  ##   foldRune(Rune(0x401), false) → Rune(0x451)
  ##   foldRune(Rune(0x404)) → Rune(0x454)
  ##   foldRune(Rune('5')) → Rune('5')
  let c = int(r)
  if c < 0x80:
    if c in 65 .. 90: return Rune(c + 32)
    return r
  if c in 0x410 .. 0x42F: return Rune(c + 32)
  if c == 0x401 or c == 0x451:
    return (if foldYo: Rune(0x435) else: Rune(0x451))
  if c in 0x400 .. 0x40F: return Rune(c + 80)
  result = toLower(r)

func normalizeForSearch*(text: string; foldYo: bool = true): string =
  ## Каноническая форма для сравнения, подсчёта и индексации: нижний регистр,
  ## «ё»→«е» (если foldYo), без невидимых символов и ударений, любые Unicode-пробелы
  ## и битые байты → ' ', типографские апострофы ’ ‘ → ', неразрывный дефис → '-'.
  ##
  ## ПРИМЕРЫ
  ##   normalizeForSearch("Ёж ТУТ") → "еж тут"
  ##   normalizeForSearch("Ёж", false) → "ёж"
  ##   normalizeForSearch("Ёлка\u0301") → "елка"
  ##   normalizeForSearch("пере\u00ADнос") → "перенос"
  ##   normalizeForSearch("a\u00A0b") → "a b"
  ##   normalizeForSearch("it’s") → "it's"
  ##   normalizeForSearch("a\xFFb") → "a b"
  ##   normalizeForSearch("") → ""
  result = newStringOfCap(len(text))
  var
    i = 0
    r: Rune
  while i < len(text):
    if int(text[i]) < 0x80:
      let c = int(text[i])
      add(result, (if c in 65 .. 90: char(c + 32) else: text[i]))
      inc(i)
      continue
    r = nextRune(text, i)
    let c = int(r)
    if isIgnorableRune(c): continue
    if isSpaceRune(r) or c == 0xFFFD: add(result, ' ')
    elif c == 0x2019 or c == 0x2018: add(result, '\'')
    elif c == 0x2011: add(result, '-')
    else: putRune(result, int(foldRune(r, foldYo)))

func truncateUtf8*(text: string; maxBytes: int): string =
  ## Первые не более maxBytes байт text без разрезания символа UTF-8.
  ## maxBytes < 0 — без ограничения.
  ##
  ## ПРИМЕРЫ
  ##   truncateUtf8("привет", 4) → "пр"
  ##   truncateUtf8("привет", 5) → "пр"
  ##   truncateUtf8("привет", 0) → ""
  ##   truncateUtf8("abc", 10) → "abc"
  ##   truncateUtf8("abc", -1) → "abc"
  if maxBytes < 0 or len(text) <= maxBytes: return text
  var cut = maxBytes
  while cut > 0 and (ord(text[cut]) and 0xC0) == 0x80: dec(cut)
  result = text[0 ..< cut]

func alignToRuneStart*(text: string; i: int): int =
  ## Ближайшая слева (≤ i) граница символа UTF-8; i за пределами строки приводится
  ## к 0 .. len(text).
  ##
  ## ПРИМЕРЫ
  ##   alignToRuneStart("привет", 3) → 2
  ##   alignToRuneStart("привет", 4) → 4
  ##   alignToRuneStart("абв", 100) → 6
  ##   alignToRuneStart("абв", -3) → 0
  result = clamp(i, 0, len(text))
  while result > 0 and result < len(text) and (ord(text[result]) and 0xC0) == 0x80:
    dec(result)

func truncateRunes*(text: string; maxRunes: int): string =
  ## Первые maxRunes символов (рун) text; на символ приходится от 1 до 4 байт.
  ##
  ## ПРИМЕРЫ
  ##   truncateRunes("Привет, мир", 6) → "Привет"
  ##   truncateRunes("Привет", 100) → "Привет"
  ##   truncateRunes("Привет", 0) → ""
  ##   truncateRunes("", 3) → ""
  var
    i = 0
    count = 0
  while i < len(text) and count < maxRunes:
    discard nextRune(text, i)
    inc(count)
  result = substr(text, 0, i - 1)

func ellipsize*(text: string; maxRunes: int; mark: string = "…"): string =
  ## text, если в нём не больше maxRunes символов, иначе первые maxRunes символов + mark.
  ##
  ## ПРИМЕРЫ
  ##   ellipsize("Привет, мир", 6) → "Привет…"
  ##   ellipsize("Привет", 6) → "Привет"
  ##   ellipsize("Привет, мир", 6, "...") → "Привет..."
  ##   ellipsize("", 6) → ""
  if runeLen(text) <= maxRunes: return text
  result = truncateRunes(text, maxRunes) & mark



# =============================================================================
# 2. ПРОБЕЛЫ И ТИПОГРАФИКА
# =============================================================================

func trimWhitespaces*(str: string; flag: WsPref = {fRmBorderWs, fSetWs}): string =
  ## Сжимает серии пробельных символов (' ' \t \v \r \n \f) до одного символа.
  ## Остаётся ПОСЛЕДНИЙ символ серии, либо ' ', если задан fSetWs.
  ##   fRmBorderWs — граничные серии удаляются (иначе сжимаются до одного);
  ##   fSetWs      — одиночные \t \n и т.п. тоже заменяются на ' '.
  ##
  ## ПРИМЕРЫ
  ##   trimWhitespaces("  Тише,  \t Танечка,   не плачь!  ") → "Тише, Танечка, не плачь!"
  ##   trimWhitespaces(" a  b ", {}) → " a b "
  ##   trimWhitespaces("a \tb", {fRmBorderWs}) → "a\tb"
  ##   trimWhitespaces("a\n\nb") → "a b"
  ##   trimWhitespaces("   ") → ""
  ##   trimWhitespaces("   ", {}) → " "
  ##   trimWhitespaces("") → ""
  let n = len(str)
  result = newStringOfCap(n)
  var i = 0
  while i < n:
    if str[i] in Whitespace:
      var j = i
      while j < n and str[j] in Whitespace: inc(j)
      let atBorder = i == 0 or j == n
      if not (fRmBorderWs in flag and atBorder):
        add(result, (if fSetWs in flag: ' ' else: str[j - 1]))
      i = j
    else:
      add(result, str[i])
      inc(i)

func manageWs*(str, ss: string; fLeft, fRight: int): string =
  ## Управляет пробелами вокруг каждого вхождения подстроки ss в str.
  ## fLeft / fRight: -1 — удалить пробелы с этой стороны, 0 — не трогать,
  ## 1 — обеспечить ровно один пробел. Трогает только обычный пробел ' '.
  ## В начале строки пробел слева, а в конце — справа не добавляется.
  ## Подряд идущие вхождения ss («...», «««») пробелом не разделяются.
  ##
  ## ПРИМЕРЫ
  ##   manageWs("Тише ,Танечка,не плачь!", ",", -1, 1) → "Тише, Танечка, не плачь!"
  ##   manageWs("абВ гдВ", "В", 1, -1) → "аб Вгд В"
  ##   manageWs("а...б", "...", 1, 1) → "а ... б"
  ##   manageWs("a , b", ",", -1, -1) → "a,b"
  ##   manageWs("a,,b", ",", 1, 1) → "a ,, b"
  ##   manageWs("abc", "", 1, 1) → "abc"
  ##   manageWs("", ",", 1, 1) → ""
  if len(ss) == 0 or len(str) == 0: return str
  let n = len(str)
  result = newStringOfCap(n + 8)
  var i = 0
  while i < n:
    if not isAt(str, ss, i):
      add(result, str[i])
      inc(i)
      continue
    case fLeft
    of -1:
      while len(result) > 0 and result[^1] == ' ': setLen(result, len(result) - 1)
    of 1:
      if len(result) > 0 and result[^1] notin Whitespace and not endsWith(result, ss):
        add(result, ' ')
    else: discard
    add(result, ss)
    inc(i, len(ss))
    if fRight != 0:
      while i < n and str[i] == ' ': inc(i)
      if fRight == 1 and i < n and not isAt(str, ss, i): add(result, ' ')

func isOpeningQuoteBytes(s: string; i: int): bool =
  ## Служебная: в позиции i начинается открывающая кавычка «, „ или “.
  ##
  ## ПРИМЕРЫ
  ##   isOpeningQuoteBytes("«a", 0) → true
  ##   isOpeningQuoteBytes("a„", 1) → true
  ##   isOpeningQuoteBytes("»", 0) → false
  ##   isOpeningQuoteBytes("a", 0) → false
  isAt(s, "«", i) or isAt(s, "„", i) or isAt(s, "“", i)

func isClosingQuoteBytes(s: string; i: int): bool =
  ## Служебная: в позиции i начинается закрывающая кавычка », ”, ’ или “.
  ##
  ## ПРИМЕРЫ
  ##   isClosingQuoteBytes("a»", 1) → true
  ##   isClosingQuoteBytes("”", 0) → true
  ##   isClosingQuoteBytes("«", 0) → false
  isAt(s, "»", i) or isAt(s, "”", i) or isAt(s, "’", i) or isAt(s, "“", i)

func peekRune(s: string; i: int): Rune =
  ## Служебная: руна в позиции i без сдвига; Rune(0) за концом строки,
  ## U+FFFD на битом байте.
  ##
  ## ПРИМЕРЫ
  ##   int(peekRune("яa", 0)) → 0x44F
  ##   int(peekRune("a", 5)) → 0
  ##   int(peekRune("\xFF", 0)) → 0xFFFD
  if i >= len(s): return Rune(0)
  var j = i
  result = nextRune(s, j)

func setFrenchQuotes(s: string): string =
  ## Служебная: прямые кавычки " → «ёлочки»; вложенные — „лапки“ (русская
  ## типографика). Открывающая/закрывающая определяется по соседним символам,
  ## при неоднозначности — по глубине вложенности.
  ##
  ## ПРИМЕРЫ
  ##   setFrenchQuotes("Он сказал \"да\".") → "Он сказал «да»."
  ##   setFrenchQuotes("\"вложенные \"кавычки\" тут\"") → "«вложенные „кавычки“ тут»"
  ##   setFrenchQuotes("без кавычек") → "без кавычек"
  ##   setFrenchQuotes("") → ""
  result = newStringOfCap(len(s) + 8)
  var depth = 0
  for i in 0 ..< len(s):
    if s[i] != '"':
      add(result, s[i])
      continue
    let
      prevSep = i == 0 or s[i - 1] in {' ', '(', '[', '{', '\t'} or
                (i >= 2 and isOpeningQuoteBytes(s, i - 2))
      nextSep = i == len(s) - 1 or s[i + 1] in {' ', ')', ']', '}', '.', ',', ';', ':', '!', '?'}
    var opening = depth == 0
    if prevSep and not nextSep: opening = true
    elif nextSep and not prevSep: opening = false
    if opening:
      add(result, (if depth == 0: "«" else: "„"))
      inc(depth)
    else:
      add(result, (if depth <= 1: "»" else: "“"))
      depth = max(0, depth - 1)

func spacingPass(s: string; flag: FmtPref): string =
  ## Служебная: расстановка пробелов вокруг знаков препинания, скобок и «ёлочек» по
  ## флагам fRemoveWsBefore, fAddWsAfter, fRemoveWsAfter, fSetFrenchQuotes.
  ## Числа 1.5, 1,5, 12:30 и сокращения «т.е.», «Ф.И.О.» не разрываются.
  ##
  ## ПРИМЕРЫ
  ##   spacingPass("а ,б", {fRemoveWsBefore, fAddWsAfter}) → "а, б"
  ##   spacingPass("1.5 и 12:30", {fAddWsAfter}) → "1.5 и 12:30"
  ##   spacingPass("( а )", {fRemoveWsBefore, fRemoveWsAfter}) → "(а)"
  ##   spacingPass("т.е. так", {fAddWsAfter}) → "т.е. так"
  ##   spacingPass("конец.Начало", {fAddWsAfter}) → "конец. Начало"
  let n = len(s)
  result = newStringOfCap(n + 16)
  var i = 0
  while i < n:
    let c = s[i]
    if c == ' ':
      var drop = false
      if fRemoveWsBefore in flag and i + 1 < n and
          (s[i + 1] in SentencePunct + CloseBrackets or isAt(s, "»", i + 1)):
        drop = true
      if fRemoveWsAfter in flag and len(result) > 0 and
          (result[^1] in OpenBrackets or endsWith(result, "«")): drop = true
      if not drop: add(result, ' ')
      inc(i)
      continue
    if fSetFrenchQuotes in flag and isAt(s, "«", i):
      if len(result) > 0 and result[^1] notin {' ', '(', '[', '{'} and
          not endsWith(result, "„") and not endsWith(result, "«"):
        add(result, ' ')
      add(result, "«")
      inc(i, 2)
      continue
    if fSetFrenchQuotes in flag and isAt(s, "»", i):
      add(result, "»")
      inc(i, 2)
      if i < n and isWordRune(peekRune(s, i)): add(result, ' ')
      continue
    add(result, c)
    inc(i)
    if fAddWsAfter in flag and c in SentencePunct and i < n:
      let nx = s[i]
      if nx == ' ' or nx in SentencePunct or nx in CloseBrackets or nx in {'"', '\''} or
          isClosingQuoteBytes(s, i):
        continue
      if c in {'.', ',', ':'} and i >= 2 and s[i - 2] in Digits and nx in Digits:
        continue   # 1.5  1,5  12:30
      let nr = peekRune(s, i)
      if c == '.' and isLetterRune(nr):
        # «т.е.», «e.g.», «Ф.И.О.» — без пробела; «конец.Начало», «ул.Ленина» — с пробелом
        let (pr, _) = lastRune(s, i - 2)
        if not (isUpperRune(nr) and isLowerRune(pr)): continue
        add(result, ' ')
      elif isWordRune(nr) or nx in OpenBrackets or isOpeningQuoteBytes(s, i) or nx == '"':
        add(result, ' ')

func prettyString*(str: string; flag: FmtPref = BestFormat): string =
  ## Типографское форматирование ОДНОЙ строки (названия, заголовки, реплики).
  ## Порядок: пробелы → кавычки → пробелы у знаков → тире. Идемпотентна.
  ## Затрагиваются только знаки из SentencePunct/OpenBrackets/CloseBrackets:
  ## дефисы, слэши, % и т.п. остаются («что-то», «1/2»).
  ##
  ## ПРИМЕРЫ
  ##   prettyString(" Тише ,  Танечка  ,\"не\tплачь \"   -  не утонет  в речке мяч ! . .  ") → "Тише, Танечка, «не плачь» – не утонет в речке мяч!.."
  ##   prettyString("конец.Начало и ул.Ленина") → "конец. Начало и ул. Ленина"
  ##   prettyString("1.5 и 12:30, Т.е. всё") → "1.5 и 12:30, Т.е. всё"
  ##   prettyString("- Привет! - сказал он.") → "– Привет! – сказал он."
  ##   prettyString("a - b", {fReplaceHyphensWithDashes2}) → "a — b"
  ##   prettyString("что-то 1/2") → "что-то 1/2"
  ##   prettyString(prettyString("Привет ,мир !Как дела?")) → "Привет, мир! Как дела?"
  ##   prettyString("") → ""
  var s = trimWhitespaces(replace(str, "\u00A0", " "))
  if len(s) == 0: return s
  if fSetFrenchQuotes in flag: s = setFrenchQuotes(s)
  s = spacingPass(s, flag)
  if fReplaceHyphensWithDashes1 in flag or fReplaceHyphensWithDashes2 in flag:
    let dash = if fReplaceHyphensWithDashes2 in flag: "—" else: "–"
    s = replace(replace(s, " -- ", " " & dash & " "), " - ", " " & dash & " ")
    if startsWith(s, "- "): s = dash & s[1 .. ^1]     # начало реплики диалога
  result = s


# --- HTML-сущности -----------------------------------------------------------------------

func htmlEntityCode(name: string): int =
  ## Служебная: код символа по имени HTML-сущности (без & и ;); -1 — имя неизвестно.
  ##
  ## ПРИМЕРЫ
  ##   htmlEntityCode("mdash") → 0x2014
  ##   htmlEntityCode("amp") → 38
  ##   htmlEntityCode("zzz") → -1
  ##   htmlEntityCode("") → -1
  case name
  of "amp": 0x26
  of "lt": 0x3C
  of "gt": 0x3E
  of "quot": 0x22
  of "apos": 0x27
  of "nbsp": 0x20
  of "shy": 0xAD
  of "ndash": 0x2013
  of "mdash": 0x2014
  of "hellip": 0x2026
  of "laquo": 0xAB
  of "raquo": 0xBB
  of "lsquo": 0x2018
  of "rsquo": 0x2019
  of "ldquo": 0x201C
  of "rdquo": 0x201D
  of "bdquo": 0x201E
  of "copy": 0xA9
  of "reg": 0xAE
  of "deg": 0xB0
  of "plusmn": 0xB1
  of "middot": 0xB7
  of "bull": 0x2022
  of "euro": 0x20AC
  else: -1

func escapeHtml*(text: string): string =
  ## Экранирует & < > " для вставки текста в HTML/XML.
  ##
  ## ПРИМЕРЫ
  ##   escapeHtml("a<b & \"c\">") → "a&lt;b &amp; &quot;c&quot;&gt;"
  ##   escapeHtml("Привет") → "Привет"
  ##   escapeHtml("") → ""
  result = newStringOfCap(len(text) + len(text) div 8)
  for ch in text:
    case ch
    of '&': add(result, "&amp;")
    of '<': add(result, "&lt;")
    of '>': add(result, "&gt;")
    of '"': add(result, "&quot;")
    else: add(result, ch)

func unescapeHtml*(text: string): string =
  ## Декодирует HTML-сущности: именованные (&amp; &lt; &gt; &quot; &apos; &nbsp; &mdash;
  ## &ndash; &hellip; &laquo; &raquo; и др.; &nbsp; → обычный пробел) и числовые
  ## (&#1078; &#x436;). Неизвестные, неоконченные и недопустимые (&#0;, суррогаты,
  ## > U+10FFFF) остаются как есть.
  ##
  ## ПРИМЕРЫ
  ##   unescapeHtml("&lt;p&gt; &amp;amp;") → "<p> &amp;"
  ##   unescapeHtml("&#1078;&#x436; &mdash;") → "жж —"
  ##   unescapeHtml("a&nbsp;b") → "a b"
  ##   unescapeHtml("&bogus; &#0; &#xD800; & ;") → "&bogus; &#0; &#xD800; & ;"
  ##   unescapeHtml("AT&T") → "AT&T"
  ##   unescapeHtml("") → ""
  result = newStringOfCap(len(text))
  var i = 0
  while i < len(text):
    if text[i] == '&':
      let semi = find(text, ';', i + 1, min(len(text) - 1, i + 10))
      if semi > i + 1:
        let ent = substr(text, i + 1, semi - 1)
        var cp = -1
        if ent[0] == '#' and len(ent) > 1:
          try:
            cp = (if ent[1] in {'x', 'X'}: parseHexInt(substr(ent, 2)) else: parseInt(substr(ent, 1)))
          except ValueError:
            cp = -1
        else:
          cp = htmlEntityCode(ent)
        if cp > 0 and cp <= 0x10FFFF and cp notin 0xD800 .. 0xDFFF:
          putRune(result, cp)
          i = semi + 1
          continue
    add(result, text[i])
    inc(i)



# =============================================================================
# 3. КОДИРОВКИ И ОЧИСТКА
# =============================================================================

const
  Cp1251High: array[64, int] = [
    # 0x80..0xBF; 0 — символ без представления (→ пробел)
    0x0402, 0x0403, 0x201A, 0x0453, 0x201E, 0x2026, 0x2020, 0x2021,
    0x20AC, 0x2030, 0x0409, 0x2039, 0x040A, 0x040C, 0x040B, 0x040F,
    0x0452, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0,      0x2122, 0x0459, 0x203A, 0x045A, 0x045C, 0x045B, 0x045F,
    0x0020, 0x040E, 0x045E, 0x0408, 0x00A4, 0x0490, 0x00A6, 0x00A7,
    0x0401, 0x00A9, 0x0404, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x0407,
    0x00B0, 0x00B1, 0x0406, 0x0456, 0x0491, 0x00B5, 0x00B6, 0x00B7,
    0x0451, 0x2116, 0x0454, 0x00BB, 0x0458, 0x0405, 0x0455, 0x0457]

  Koi8Lower = "юабцдефгхийклмнопярстужвьызшэщчъ"
    ## Буквы KOI8-R в порядке кодов 0xC0..0xDF (строчные); 0xE0..0xFF — прописные.

const
  Koi8LowerRunes = toRunes(Koi8Lower)

func cp1251ToUtf8*(raw: string): string =
  ## windows-1251 → UTF-8 без iconv. Байт 0x98 (в cp1251 не определён) → пробел.
  ##
  ## ПРИМЕРЫ
  ##   cp1251ToUtf8("\xCF\xF0\xE8\xE2\xE5\xF2") → "Привет"
  ##   cp1251ToUtf8("\xB8\xA8") → "ёЁ"
  ##   cp1251ToUtf8("abc 123") → "abc 123"
  ##   cp1251ToUtf8("\x98") → " "
  ##   cp1251ToUtf8("") → ""
  result = newStringOfCap(len(raw) * 2)
  for ch in raw:
    let b = ord(ch)
    if b < 0x80: add(result, ch)
    elif b >= 0xC0: putRune(result, 0x410 + b - 0xC0)
    else: putRune(result, (if Cp1251High[b - 0x80] == 0: 0x20 else: Cp1251High[b - 0x80]))

func cp866ToUtf8*(raw: string): string =
  ## CP866 (DOS) → UTF-8. Символы псевдографики заменяются пробелом.
  ##
  ## ПРИМЕРЫ
  ##   cp866ToUtf8("\x8F\xE0\xA8\xA2\xA5\xE2") → "Привет"
  ##   cp866ToUtf8("\xF0\xF1") → "Ёё"
  ##   cp866ToUtf8("\xB0") → " "
  ##   cp866ToUtf8("abc") → "abc"
  result = newStringOfCap(len(raw) * 2)
  for ch in raw:
    let b = ord(ch)
    if b < 0x80: add(result, ch)
    elif b in 0x80 .. 0xAF: putRune(result, 0x410 + b - 0x80)
    elif b in 0xE0 .. 0xEF: putRune(result, 0x440 + b - 0xE0)
    elif b == 0xF0: putRune(result, 0x401)
    elif b == 0xF1: putRune(result, 0x451)
    else: add(result, ' ')

func koi8rToUtf8*(raw: string): string =
  ## KOI8-R → UTF-8. Символы псевдографики заменяются пробелом.
  ##
  ## ПРИМЕРЫ
  ##   koi8rToUtf8("\xF0\xD2\xC9\xD7\xC5\xD4") → "Привет"
  ##   koi8rToUtf8("\xB3\xA3") → "Ёё"
  ##   koi8rToUtf8("\xB0") → " "
  ##   koi8rToUtf8("abc") → "abc"
  result = newStringOfCap(len(raw) * 2)
  for ch in raw:
    let b = ord(ch)
    if b < 0x80: add(result, ch)
    elif b in 0xC0 .. 0xDF: putRune(result, int(Koi8LowerRunes[b - 0xC0]))
    elif b in 0xE0 .. 0xFF: putRune(result, int(toUpper(Koi8LowerRunes[b - 0xE0])))
    elif b == 0xA3: putRune(result, 0x451)
    elif b == 0xB3: putRune(result, 0x401)
    else: add(result, ' ')

func utf16Unit(raw: string; i: int; be: bool): int =
  ## Служебная: 16-битная единица UTF-16 из двух байт raw[i], raw[i + 1];
  ## be — порядок байт «старший первым».
  ##
  ## ПРИМЕРЫ
  ##   utf16Unit("\x3F\x04", 0, false) → 0x043F
  ##   utf16Unit("\x04\x3F", 0, true) → 0x043F
  if be: (ord(raw[i]) shl 8) or ord(raw[i + 1])
  else: (ord(raw[i + 1]) shl 8) or ord(raw[i])

func utf16ToUtf8*(raw: string; bigEndian: bool): string =
  ## UTF-16 (без BOM; сам BOM U+FEFF отбрасывается) → UTF-8, включая суррогатные
  ## пары. Одиночный суррогат → U+FFFD; непарный последний байт отбрасывается.
  ##
  ## ПРИМЕРЫ
  ##   utf16ToUtf8("\x3F\x04\x40\x04", false) → "пр"
  ##   utf16ToUtf8("\x04\x3F\x04\x40", true) → "пр"
  ##   utf16ToUtf8("\x3D\xD8\x00\xDE", false) → "😀"
  ##   utf16ToUtf8("\xFF\xFEa\x00", false) → "a"
  ##   utf16ToUtf8("\x00\xD8a\x00", false) → "\xEF\xBF\xBDa"
  ##   utf16ToUtf8("a\x00b", false) → "a"
  ##   utf16ToUtf8("", true) → ""
  result = newStringOfCap(len(raw))
  var i = 0
  while i + 1 < len(raw):
    var cp = utf16Unit(raw, i, bigEndian)
    inc(i, 2)
    if cp in 0xD800 .. 0xDBFF and i + 1 < len(raw):
      let lo = utf16Unit(raw, i, bigEndian)
      if lo in 0xDC00 .. 0xDFFF:
        cp = 0x10000 + ((cp - 0xD800) shl 10) + (lo - 0xDC00)
        inc(i, 2)
    if cp != 0xFEFF: putRune(result, cp)

func normEncodingName(name: string): string =
  ## Служебная: имя кодировки без регистра, «-», «_» и пробелов.
  ##
  ## ПРИМЕРЫ
  ##   normEncodingName("Windows-1251") → "windows1251"
  ##   normEncodingName("UTF_8") → "utf8"
  ##   normEncodingName("koi8 r") → "koi8r"
  ##   normEncodingName("") → ""
  replace(replace(replace(toLowerAscii(name), "-", ""), "_", ""), " ", "")

func isValidUtf8*(s: string): bool =
  ## true, если вся строка — корректный UTF-8 (пустая тоже).
  ##
  ## ПРИМЕРЫ
  ##   isValidUtf8("Привет") → true
  ##   isValidUtf8("") → true
  ##   isValidUtf8("a\xFF") → false
  ##   isValidUtf8("\xD0") → false
  result = validateUtf8(s) < 0

func isTruncatedTail(s: string; i: int): bool =
  ## Служебная: s[i ..] — начало корректного символа UTF-8, оборванное концом данных
  ## (типичный случай — файл, обрезанный на середине буквы).
  ##
  ## ПРИМЕРЫ
  ##   isTruncatedTail("a\xD0", 1) → true
  ##   isTruncatedTail("a\xE2\x80", 1) → true
  ##   isTruncatedTail("a\xD0b", 1) → false
  ##   isTruncatedTail("\xFF", 0) → false
  ##   isTruncatedTail("\xE2\x80\x94", 0) → false
  let
    b = ord(s[i])
    need = (if b in 0xC2 .. 0xDF: 1 elif b in 0xE0 .. 0xEF: 2 elif b in 0xF0 .. 0xF4: 3 else: 0)
    rest = len(s) - i - 1
  if need == 0 or rest >= need: return false
  for k in 1 .. rest:
    if not isContByte(s, i + k): return false
  result = true

func utf8Plausible*(s: string): bool =
  ## Данные — UTF-8 с допустимым числом дефектов: оборванный на середине символа
  ## хвост (при ≥ 4 нормальных не-ASCII символах) или единичные битые байты
  ## (≤ 1 + 2% при ≥ 20 не-ASCII символах) не должны превращать весь текст
  ## в «кракозябры» при автоопределении кодировки. Короткий текст с битым байтом
  ## в середине — НЕ UTF-8 (скорее всего однобайтовая кодировка).
  ##
  ## ПРИМЕРЫ
  ##   utf8Plausible("Привет, мир") → true
  ##   utf8Plausible("Привет, мир\xD0") → true
  ##   utf8Plausible("abc") → true
  ##   utf8Plausible("") → true
  ##   utf8Plausible("\xCF\xF0\xE8\xE2\xE5\xF2") → false
  ##   utf8Plausible("a\xE9b") → false
  var
    i = 0
    good = 0
    bad = 0
    tailCut = false
  while i < len(s):
    if int(s[i]) < 0x80:
      inc(i)
      continue
    let k = utf8SeqLen(s, i)
    if k > 0:
      inc(good)
      inc(i, k)
    elif isTruncatedTail(s, i):
      tailCut = true
      break
    else:
      inc(bad)
      inc(i)
  if bad == 0: return not tailCut or good >= 4
  result = good + bad >= 20 and bad <= 1 + (good + bad) div 50

func sanitizeUtf8*(s: string; replacement: string = "\xEF\xBF\xBD"): string =
  ## Заменяет каждый байт битой последовательности UTF-8 на replacement (по умолчанию
  ## U+FFFD). Корректная строка возвращается без копирования.
  ##
  ## ПРИМЕРЫ
  ##   sanitizeUtf8("a\xFFb") → "a\xEF\xBF\xBDb"
  ##   sanitizeUtf8("a\xFFb", "?") → "a?b"
  ##   sanitizeUtf8("\xE2\x80", "?") → "??"
  ##   sanitizeUtf8("Привет") → "Привет"
  ##   sanitizeUtf8("") → ""
  if isValidUtf8(s): return s
  result = newStringOfCap(len(s) + 16)
  var i = 0
  while i < len(s):
    let k = utf8SeqLen(s, i)
    if k == 0:
      add(result, replacement)
      inc(i)
    else:
      add(result, substr(s, i, i + k - 1))
      inc(i, k)

func cyrillicScore(utf8: string): int =
  ## Служебная: правдоподобие русского текста. Строчные кириллические буквы дают +1,
  ## прописные и «чужие» символы вне ASCII/кириллицы/пунктуации — −3.
  ## Нужна для выбора между cp1251, koi8-r и cp866.
  ##
  ## ПРИМЕРЫ
  ##   cyrillicScore("привет") → 6
  ##   cyrillicScore("Привет") → 2
  ##   cyrillicScore("hello, world") → 0
  ##   cyrillicScore("é") → -3
  ##   cyrillicScore("") → 0
  var
    i = 0
    r: Rune
  while i < len(utf8):
    if int(utf8[i]) < 0x80:
      inc(i)
      continue
    r = nextRune(utf8, i)
    let c = int(r)
    if c in 0x430 .. 0x44F or c == 0x451: inc(result)
    elif c in 0x410 .. 0x42F or c == 0x401: dec(result, 3)
    elif c in 0x2010 .. 0x2026 or c in [0xAB, 0xBB, 0xA0, 0x2116]: discard
    else: dec(result, 3)

func decodeCyrillic(raw, enc: string): string =
  ## Служебная: декодирует raw из «cp1251», «koi8r» или «cp866»; прочие имена —
  ## данные возвращаются как есть.
  ##
  ## ПРИМЕРЫ
  ##   decodeCyrillic("\xCF\xF0\xE8", "cp1251") → "При"
  ##   decodeCyrillic("\xD0\xD2\xC9", "koi8r") → "при"
  ##   decodeCyrillic("\xAF\xE0\xA8", "cp866") → "при"
  ##   decodeCyrillic("abc", "utf8") → "abc"
  case enc
  of "cp1251": cp1251ToUtf8(raw)
  of "koi8r": koi8rToUtf8(raw)
  of "cp866": cp866ToUtf8(raw)
  else: raw

func detectCyrillicEncoding*(raw: string; sampleBytes: int = 32768): string =
  ## Выбирает среди "cp1251", "koi8r", "cp866" наиболее правдоподобную кодировку
  ## 8-битного русского текста по частоте строчных букв (cyrillicScore). Анализируются
  ## начало и середина данных (по sampleBytes). Для пустого/ASCII-текста — "cp1251".
  ##
  ## ПРИМЕРЫ
  ##   detectCyrillicEncoding("\xEF\xF0\xE8\xE2\xE5\xF2\x20\xEC\xE8\xF0\x2C\x20\xEA\xE0\xEA\x20\xE4\xE5\xEB\xE0\x20\xF3\x20\xF2\xE5\xE1\xFF\x20\xF1\xE5\xE3\xEE\xE4\xED\xFF") → "cp1251"
  ##   detectCyrillicEncoding("\xD0\xD2\xC9\xD7\xC5\xD4\x20\xCD\xC9\xD2\x2C\x20\xCB\xC1\xCB\x20\xC4\xC5\xCC\xC1\x20\xD5\x20\xD4\xC5\xC2\xD1\x20\xD3\xC5\xC7\xCF\xC4\xCE\xD1") → "koi8r"
  ##   detectCyrillicEncoding("\xAF\xE0\xA8\xA2\xA5\xE2\x20\xAC\xA8\xE0\x2C\x20\xAA\xA0\xAA\x20\xA4\xA5\xAB\xA0\x20\xE3\x20\xE2\xA5\xA1\xEF\x20\xE1\xA5\xA3\xAE\xA4\xAD\xEF") → "cp866"
  ##   detectCyrillicEncoding("") → "cp1251"
  var sample = newStringOfCap(sampleBytes)
  for part in [0, max(0, len(raw) div 2 - sampleBytes div 2)]:
    for k in part ..< min(len(raw), part + sampleBytes div 2): add(sample, raw[k])
  var
    best = "cp1251"
    bestScore = low(int)
  for enc in ["cp1251", "koi8r", "cp866"]:
    let sc = cyrillicScore(decodeCyrillic(sample, enc))
    if sc > bestScore:
      bestScore = sc
      best = enc
  result = best

proc decodeFrom*(raw, enc: string): string =
  ## Декодирует raw из кодировки enc (имя в любом регистре, «-» и «_» не важны).
  ## utf-8, windows-1251, koi8-r, cp866, utf-16 (LE/BE) — встроенные реализации,
  ## остальные — через iconv (std/encodings). Бросает TextError, если кодировка
  ## неизвестна или данные не перекодируются.
  ##
  ## ПРИМЕРЫ
  ##   decodeFrom("\xCF\xF0", "windows-1251") → "Пр"
  ##   decodeFrom("\xD0\xD2", "KOI8-R") → "пр"
  ##   decodeFrom("\x3F\x04", "UTF-16LE") → "п"
  ##   decodeFrom("\x04\x3F", "utf-16be") → "п"
  ##   decodeFrom("abc", "utf-8") → "abc"
  ##   decodeFrom("\xCF", "iso-8859-5") → "Я"
  let e = normEncodingName(enc)
  case e
  of "utf8", "":
    result = raw
  of "windows1251", "cp1251", "1251":
    result = cp1251ToUtf8(raw)
  of "koi8r", "koi8":
    result = koi8rToUtf8(raw)
  of "cp866", "ibm866", "866":
    result = cp866ToUtf8(raw)
  of "utf16", "utf16le":
    result = utf16ToUtf8(raw, false)
  of "utf16be":
    result = utf16ToUtf8(raw, true)
  else:
    try:
      result = convert(raw, "UTF-8", enc)
    except CatchableError:
      raise newException(TextError,
        "decodeFrom: не удалось перекодировать из «" & enc & "»: " & getCurrentExceptionMsg())

func looksLikeUtf16(raw: string): int =
  ## Служебная: 0 — не UTF-16, 1 — UTF-16LE, 2 — UTF-16BE; решает по доле нулевых
  ## байтов в чётных/нечётных позициях первых 2 КБ (латиница и цифры в UTF-16
  ## дают нули в одной из позиций). Для кириллицы без латиницы может дать 0 —
  ## тогда нужен BOM.
  ##
  ## ПРИМЕРЫ
  ##   looksLikeUtf16("a\x00b\x00c\x00d\x00") → 1
  ##   looksLikeUtf16("\x00a\x00b\x00c\x00d") → 2
  ##   looksLikeUtf16("abcd") → 0
  ##   looksLikeUtf16("ab") → 0
  let n = min(len(raw), 2048) div 2 * 2
  if n < 4: return 0
  var
    even = 0
    odd = 0
  for k in 0 ..< n:
    if raw[k] == '\0':
      if k mod 2 == 0: inc(even) else: inc(odd)
  if odd * 4 > n div 2 and even == 0: return 1
  if even * 4 > n div 2 and odd == 0: return 2
  result = 0

proc decodeToUtf8*(raw: string; enc: string = ""): string =
  ## Приводит содержимое к UTF-8 по порядку: BOM UTF-16/UTF-8 → UTF-16 без BOM →
  ## корректный (или почти корректный, utf8Plausible) UTF-8 → кодировка enc, если
  ## задана → автоопределение cp1251/koi8-r/cp866. Корректный UTF-8 возвращается
  ## как есть, даже если enc утверждает иное: заголовки часто лгут.
  ## Бинарные данные (NUL-байты) не обрабатываются — вызывающий проверяет сам.
  ##
  ## ПРИМЕРЫ
  ##   decodeToUtf8("\xEF\xF0\xE8\xE2\xE5\xF2\x20\xEC\xE8\xF0\x2C\x20\xEA\xE0\xEA\x20\xE4\xE5\xEB\xE0\x20\xF3\x20\xF2\xE5\xE1\xFF\x20\xF1\xE5\xE3\xEE\xE4\xED\xFF") → "привет мир, как дела у тебя сегодня"
  ##   decodeToUtf8("\xD0\xD2\xC9\xD7\xC5\xD4\x20\xCD\xC9\xD2\x2C\x20\xCB\xC1\xCB\x20\xC4\xC5\xCC\xC1\x20\xD5\x20\xD4\xC5\xC2\xD1\x20\xD3\xC5\xC7\xCF\xC4\xCE\xD1") → "привет мир, как дела у тебя сегодня"
  ##   decodeToUtf8("\xAF\xE0\xA8\xA2\xA5\xE2\x20\xAC\xA8\xE0\x2C\x20\xAA\xA0\xAA\x20\xA4\xA5\xAB\xA0\x20\xE3\x20\xE2\xA5\xA1\xEF\x20\xE1\xA5\xA3\xAE\xA4\xAD\xEF") → "привет мир, как дела у тебя сегодня"
  ##   decodeToUtf8("\xEF\xBB\xBFПривет") → "Привет"
  ##   decodeToUtf8("\xFF\xFE\x3F\x04") → "п"
  ##   decodeToUtf8("Привет", "windows-1251") → "Привет"
  ##   decodeToUtf8("\xB8", "windows-1251") → "ё"
  ##   decodeToUtf8("") → ""
  if len(raw) >= 2 and raw[0] == '\xFF' and raw[1] == '\xFE':
    return utf16ToUtf8(raw[2 .. ^1], false)
  if len(raw) >= 2 and raw[0] == '\xFE' and raw[1] == '\xFF':
    return utf16ToUtf8(raw[2 .. ^1], true)
  var data = raw
  if startsWith(data, "\xEF\xBB\xBF"): data = data[3 .. ^1]
  let u16 = looksLikeUtf16(data)
  if u16 != 0: return utf16ToUtf8(data, u16 == 2)
  if utf8Plausible(data): return sanitizeUtf8(data)
  let e = normEncodingName(enc)
  if e in ["", "utf8", "ascii", "usascii"]:
    return decodeCyrillic(data, detectCyrillicEncoding(data))
  result = decodeFrom(data, enc)

func xmlDeclaredEncoding*(head: string): string =
  ## Кодировка из XML-декларации в начале данных (в нижнем регистре); "utf-8", если
  ## декларации или атрибута encoding нет. Смотрит только первые 512 байт.
  ##
  ## ПРИМЕРЫ
  ##   xmlDeclaredEncoding("<?xml version=\"1.0\" encoding=\"Windows-1251\"?>") → "windows-1251"
  ##   xmlDeclaredEncoding("<?xml version='1.0' encoding='KOI8-R'?>") → "koi8-r"
  ##   xmlDeclaredEncoding("<?xml version=\"1.0\"?><a/>") → "utf-8"
  ##   xmlDeclaredEncoding("<a/>") → "utf-8"
  ##   xmlDeclaredEncoding("") → "utf-8"
  result = "utf-8"
  let
    lo = toLowerAscii(head[0 ..< min(len(head), 512)])
    decl = find(lo, "<?xml")
  if decl < 0: return
  let
    endDecl = find(lo, "?>", decl)
    pos = find(lo, "encoding", decl)
  if pos < 0 or (endDecl >= 0 and pos > endDecl): return
  var q = pos + len("encoding")
  while q < len(lo) and lo[q] in {' ', '='}: inc(q)
  if q >= len(lo) or lo[q] notin {'"', '\''}: return
  let stop = find(lo, lo[q], q + 1)
  if stop > q + 1: result = lo[q + 1 ..< stop]

func forceXmlUtf8Decl*(s: string): string =
  ## Заменяет значение encoding="…" в XML-декларации на "UTF-8" (нужно после
  ## перекодирования текста). Без декларации или без encoding — строка не меняется.
  ##
  ## ПРИМЕРЫ
  ##   forceXmlUtf8Decl("<?xml version=\"1.0\" encoding=\"windows-1251\"?><a/>") → "<?xml version=\"1.0\" encoding=\"UTF-8\"?><a/>"
  ##   forceXmlUtf8Decl("<?xml version=\"1.0\"?><a/>") → "<?xml version=\"1.0\"?><a/>"
  ##   forceXmlUtf8Decl("<a/>") → "<a/>"
  result = s
  let
    lo = toLowerAscii(s[0 ..< min(len(s), 512)])
    declEnd = find(lo, "?>")
    pos = find(lo, "encoding=")
  if pos < 0 or declEnd < 0 or pos > declEnd: return
  let q = pos + len("encoding=")
  if q < len(lo) and lo[q] in {'"', '\''}:
    let stop = find(lo, lo[q], q + 1)
    if stop > q: result = s[0 ..< q] & "\"UTF-8\"" & s[stop + 1 .. ^1]

proc decodeXmlBytes*(data: string): string =
  ## Приводит XML (FB2, XHTML…) к UTF-8 по BOM, XML-декларации или содержимому;
  ## декларацию в результате заменяет на encoding="UTF-8".
  ##
  ## ПРИМЕРЫ
  ##   decodeXmlBytes("<?xml version=\"1.0\" encoding=\"windows-1251\"?><a>\xCF\xF0</a>") → "<?xml version=\"1.0\" encoding=\"UTF-8\"?><a>Пр</a>"
  ##   decodeXmlBytes("<a>Привет</a>") → "<a>Привет</a>"
  result = forceXmlUtf8Decl(decodeToUtf8(data, xmlDeclaredEncoding(data)))

func looksMojibake*(text: string): bool =
  ## Эвристика «кракозябр»: UTF-8, прочитанный как Latin-1 («Ð¿Ñ€…»), либо cp1251,
  ## прочитанный как Latin-1 («Ïðèâåò»). Анализирует до 20 000 букв.
  ##
  ## ПРИМЕРЫ
  ##   looksMojibake("Ð¿Ñ€Ð¸Ð²ÐµÑ‚ Ð¼Ð¸Ñ€ Ð¿Ñ€Ð¸Ð²ÐµÑ‚") → true
  ##   looksMojibake("Ïðèâåò ìèð, êàê äåëà") → true
  ##   looksMojibake("Привет, как дела") → false
  ##   looksMojibake("Hello, world") → false
  ##   looksMojibake("") → false
  var
    i = 0
    r: Rune
    letters = 0
    pairs = 0
    latin1 = 0
    prevLead = false
  while i < len(text) and letters < 20000:
    if int(text[i]) < 0x80:
      if text[i] in Letters: inc(letters)
      prevLead = false
      inc(i)
      continue
    r = nextRune(text, i)
    let c = int(r)
    if prevLead and c in 0x80 .. 0xBF: inc(pairs)
    prevLead = c == 0xD0 or c == 0xD1
    if c in 0xC0 .. 0xFF:
      inc(latin1)
      inc(letters)
    elif isLetterRune(r): inc(letters)
  result = letters > 0 and (pairs * 20 > letters or latin1 * 10 > letters * 6)

const
  CleanKeepControls = {'\t', '\n'}

func collapseBlankLines*(text: string): string =
  ## Серии ' ' и '\t' → один пробел; пробелы у краёв строк удаляются; три и более
  ## перевода строки подряд → два (одна пустая строка); края текста обрезаются.
  ##
  ## ПРИМЕРЫ
  ##   collapseBlankLines("  a   b \n\n\n\n c  ") → "a b\n\nc"
  ##   collapseBlankLines("a\t\tb") → "a b"
  ##   collapseBlankLines("x \n y") → "x\ny"
  ##   collapseBlankLines("a\n\nb") → "a\n\nb"
  ##   collapseBlankLines("  \n  ") → ""
  ##   collapseBlankLines("") → ""
  result = newStringOfCap(len(text))
  var
    i = 0
    nl = 0
  let n = len(text)
  while i < n:
    let c = text[i]
    if c == '\n':
      while len(result) > 0 and result[^1] == ' ': setLen(result, len(result) - 1)
      inc(nl)
      if nl <= 2: add(result, '\n')
      inc(i)
    elif c in {' ', '\t'}:
      var j = i
      while j < n and text[j] in {' ', '\t'}: inc(j)
      if len(result) > 0 and result[^1] notin {'\n', ' '}: add(result, ' ')
      i = j
    else:
      nl = 0
      add(result, c)
      inc(i)
  result = strip(result)

func dehyphenate*(text: string): string =
  ## Склеивает слова, перенесённые через дефис в конце строки: "пере-\nнос" → "перенос".
  ## Склеивание — только если перед дефисом буква, а следующая строка начинается
  ## со строчной буквы (иначе дефис законный: «Из-\nНик», «5-\nй»).
  ## Ограничение: настоящее дефисное слово на границе строки («кафе-\nбар») тоже склеится.
  ##
  ## ПРИМЕРЫ
  ##   dehyphenate("пере-\nнос") → "перенос"
  ##   dehyphenate("пере-  \n  нос") → "перенос"
  ##   dehyphenate("Из-\nНик") → "Из-\nНик"
  ##   dehyphenate("5-\nй") → "5-\nй"
  ##   dehyphenate("a - b") → "a - b"
  ##   dehyphenate("слово-") → "слово-"
  ##   dehyphenate("") → ""
  let n = len(text)
  result = newStringOfCap(n)
  var i = 0
  while i < n:
    if text[i] == '-' and i > 0 and i + 1 < n:
      var j = i + 1
      while j < n and text[j] in {' ', '\t'}: inc(j)
      if j < n and text[j] == '\n':
        var k = j + 1
        while k < n and text[k] in {' ', '\t'}: inc(k)
        if k < n and isLowerRune(peekRune(text, k)) and
            isLetterRune(lastRune(text, i - 1)[0]):
          i = k
          continue
    add(result, text[i])
    inc(i)

func looksHardWrapped*(text: string): bool =
  ## true, если текст набран «в столбик» (книги .txt с переносом на ~60–80 колонке):
  ## не меньше 20 строк длиной ≥ 20 байт, максимальная длина 45–140 байт, и не менее
  ## 15% строк почти равны максимальной. Анализирует первые 200 000 байт.
  ##
  ## ПРИМЕРЫ
  ##   looksHardWrapped(repeat("абвгд".repeat(12) & "\n", 25)) → true
  ##   looksHardWrapped("короткий текст") → false
  ##   looksHardWrapped("") → false
  ##   looksHardWrapped(repeat("слово ".repeat(100) & "\n", 25)) → false
  var
    lens: seq[int] = @[]
    maxLen = 0
  for line in splitLines(text[0 ..< min(len(text), 200_000)]):
    if len(line) >= 20:
      add(lens, len(line))
      maxLen = max(maxLen, len(line))
  if len(lens) < 20 or maxLen < 45 or maxLen > 140: return false
  var near = 0
  for l in lens:
    if l >= maxLen - 8: inc(near)
  result = near * 100 >= len(lens) * 15

func unwrapParagraphs*(text: string): string =
  ## Склеивает строки внутри абзаца пробелом; пустая строка остаётся границей
  ## абзацев. Строка, начинающаяся с тире (диалог), всегда начинает новый абзац.
  ##
  ## ПРИМЕРЫ
  ##   unwrapParagraphs("строка один\nстрока два\n\nабзац") → "строка один строка два\n\nабзац"
  ##   unwrapParagraphs("— реплика\n— ещё") → "— реплика\n\n— ещё"
  ##   unwrapParagraphs("a\n  b  \nc") → "a b c"
  ##   unwrapParagraphs("") → ""
  result = newStringOfCap(len(text))
  var
    pendingNl = 0
    first = true
  for line in splitLines(text):
    let t = strip(line)
    if len(t) == 0:
      inc(pendingNl)
      continue
    if not first:
      if pendingNl > 0 or startsWith(t, "—") or startsWith(t, "–") or startsWith(t, "- "):
        add(result, "\n\n")
      else:
        add(result, ' ')
    add(result, t)
    pendingNl = 0
    first = false

func normalizeParagraphs*(raw: string): string =
  ## Нормализация вывода читателей. Серия пробельных символов:
  ##   с '\n'          → "\n\n" (граница абзаца);
  ##   без '\n', с '\t' → один '\t' (разделитель ячеек таблиц);
  ##   иначе            → один ' '.
  ## Края текста обрезаются.
  ##
  ## ПРИМЕРЫ
  ##   normalizeParagraphs("  a \n\n\n b\t\tc  d ") → "a\n\nb\tc d"
  ##   normalizeParagraphs("a\tb") → "a\tb"
  ##   normalizeParagraphs("a \r\n b") → "a\n\nb"
  ##   normalizeParagraphs("   ") → ""
  ##   normalizeParagraphs("") → ""
  result = newStringOfCap(len(raw))
  let n = len(raw)
  var i = 0
  while i < n:
    if raw[i] in Whitespace:
      var
        hasNl = false
        hasTab = false
        j = i
      while j < n and raw[j] in Whitespace:
        if raw[j] == '\n': hasNl = true
        elif raw[j] == '\t': hasTab = true
        inc(j)
      if len(result) > 0 and j < n:
        add(result, (if hasNl: "\n\n" elif hasTab: "\t" else: " "))
      i = j
    else:
      add(result, raw[i])
      inc(i)

func cleanText*(text: string; flag: CleanPref = BestClean): string =
  ## Приводит «сырой» текст книги к виду, пригодному для индексации.
  ## ВСЕГДА: битый UTF-8 → U+FFFD; NUL и управляющие символы удаляются; \r\n и \r →
  ## \n; \f → пустая строка; NBSP и Unicode-пробелы → ' '; невидимые символы и ударения
  ## удаляются; NEL/U+2028/U+2029 → \n. По флагам: cfDehyphenate, cfUnwrap (только
  ## для текстов, набранных «в столбик»), cfCollapse. Cтрока без NUL безопасна для
  ## cstring-API Xapian.
  ##
  ## ПРИМЕРЫ
  ##   cleanText("пере-\nнос  \r\n\r\n\r\n\r\nслово\x00\x01 конец") → "перенос\n\nслово конец"
  ##   cleanText("a\u00A0b\u200Bc\u00ADd") → "a bcd"
  ##   cleanText("a\xFFb") → "a\xEF\xBF\xBDb"
  ##   cleanText("a\r\nb\rc", {}) → "a\nb\nc"
  ##   cleanText("\x00\x01", {}) → ""
  ##   cleanText("a\fb", {}) → "a\n\nb"
  ##   cleanText("a   b", {}) → "a   b"
  ##   cleanText("a   b", {cfCollapse}) → "a b"
  ##   cleanText("") → ""
  var
    buf = newStringOfCap(len(text))
    i = 0
  let n = len(text)
  while i < n:
    let c = text[i]
    if int(c) < 0x80:
      if c == '\r':
        add(buf, '\n')
        if i + 1 < n and text[i + 1] == '\n': inc(i)
      elif c == '\f': add(buf, "\n\n")
      elif ord(c) < 0x20 and c notin CleanKeepControls: discard
      elif ord(c) == 0x7F: discard
      else: add(buf, c)
      inc(i)
      continue
    let k = utf8SeqLen(text, i)
    if k == 0:
      add(buf, "\xEF\xBF\xBD")
      inc(i)
      continue
    let
      r = runeAt(text, i)
      cp = int(r)
    if isIgnorableRune(cp): discard
    elif cp == 0x85 or cp == 0x2028 or cp == 0x2029: add(buf, '\n')
    elif cp in 0x80 .. 0x9F: discard
    elif isSpaceRune(r): add(buf, ' ')
    else: add(buf, substr(text, i, i + k - 1))
    inc(i, k)
  result = buf
  if cfDehyphenate in flag: result = dehyphenate(result)
  if cfUnwrap in flag and looksHardWrapped(result): result = unwrapParagraphs(result)
  if cfCollapse in flag: result = collapseBlankLines(result)



# =============================================================================
# 4. АНАЛИЗ ТЕКСТА (рассчитан на гигабайтные объёмы: итераторы без копий)
# =============================================================================

func countWords*(text: string): int =
  ## Число слов = число серий непробельных символов (ASCII-пробелы). Быстрее tokenize
  ## и не зависит от Unicode: «слово,другое» — одно слово. Для «настоящих» слов
  ## (буквы и цифры) используйте countTokens.
  ##
  ## ПРИМЕРЫ
  ##   countWords("слово,другое  третье") → 2
  ##   countWords("a\tb\nc") → 3
  ##   countWords("   ") → 0
  ##   countWords("") → 0
  var inWord = false
  for c in text:
    if c in Whitespace: inWord = false
    elif not inWord:
      inc(result)
      inWord = true

func peekIsWordRune(s: string; i: int): bool =
  ## Служебная: в позиции i строки стоит буква или цифра (за концом — false).
  ##
  ## ПРИМЕРЫ
  ##   peekIsWordRune("a-b", 0) → true
  ##   peekIsWordRune("a-b", 1) → false
  ##   peekIsWordRune("a", 5) → false
  i < len(s) and isWordRune(peekRune(s, i))

iterator wordSpans*(text: string; keepConnectors: bool = true): tuple[a, b: int] =
  ## Лениво выдаёт байтовые границы [a, b) слов (буквы и цифры любых алфавитов).
  ## Внутри слова допускаются дефис, апостроф и невидимые символы/ударения
  ## («что-то», «don't», «уда́рение»), если keepConnectors = true; на краях слова
  ## они не входят в него. Битые байты UTF-8 разделяют слова. Ничего не выделяет в
  ## памяти — основа всех подсчётов ниже.
  ##
  ## ПРИМЕРЫ
  ##   toSeq(wordSpans("ab cd")) → @[(a: 0, b: 2), (a: 3, b: 5)]
  ##   toSeq(wordSpans("don't")) → @[(a: 0, b: 5)]
  ##   toSeq(wordSpans("don't", false)) → @[(a: 0, b: 3), (a: 4, b: 5)]
  ##   toSeq(wordSpans("-ab-")) → @[(a: 1, b: 3)]
  ##   toSeq(wordSpans("a1, б2")) → @[(a: 0, b: 2), (a: 4, b: 7)]
  ##   len(toSeq(wordSpans(""))) → 0
  let n = len(text)
  var
    i = 0
    start = -1
    last = 0
    r: Rune
  while i < n:
    let p = i
    if int(text[i]) < 0x80:
      r = Rune(int(text[i]))
      inc(i)
    else:
      r = nextRune(text, i)
    let c = int(r)
    if isWordRune(r):
      if start < 0: start = p
      last = i
    elif start >= 0 and isIgnorableRune(c):
      discard
    elif start >= 0 and keepConnectors and c in [0x27, 0x2019, 0x2D] and
        peekIsWordRune(text, i):
      discard
    elif start >= 0:
      yield (start, last)
      start = -1
  if start >= 0: yield (start, last)

iterator words*(text: string; lower: bool = false): string =
  ## Слова текста по одному; при lower — в канонической форме normalizeForSearch
  ## (нижний регистр, ё→е, без ударений).
  ##
  ## ПРИМЕРЫ
  ##   toSeq(words("Мама мыла Ёлку")) → @["Мама", "мыла", "Ёлку"]
  ##   toSeq(words("Мама мыла Ёлку", true)) → @["мама", "мыла", "елку"]
  ##   toSeq(words("а-б, в")) → @["а-б", "в"]
  ##   len(toSeq(words(""))) → 0
  for (a, b) in wordSpans(text):
    let w = substr(text, a, b - 1)
    yield (if lower: normalizeForSearch(w) else: w)

func tokenize*(text: string; lower: bool = true; minLen: int = 1;
               maxBytes: int = MaxXapianTermBytes): seq[string] =
  ## Список слов. Слова короче minLen РУН и длиннее maxBytes БАЙТ отбрасываются
  ## (последнее защищает Xapian от термов длиннее 245 байт). maxBytes ≤ 0 — без предела.
  ##
  ## ПРИМЕРЫ
  ##   tokenize("Что-то don't 3.14") → @["что-то", "don't", "3", "14"]
  ##   tokenize("Ёж", lower = false) → @["Ёж"]
  ##   tokenize("а бв где", minLen = 2) → @["бв", "где"]
  ##   tokenize("abcdef gh", maxBytes = 4) → @["gh"]
  ##   tokenize("ab\xD0cd ef") → @["ab", "cd", "ef"]
  ##   len(tokenize("")) → 0
  for w in words(text, lower):
    if maxBytes > 0 and len(w) > maxBytes: continue
    if minLen > 1 and runeLen(w) < minLen: continue
    add(result, w)

func countTokens*(text: string): int =
  ## Число слов в смысле wordSpans (без выделения памяти).
  ##
  ## ПРИМЕРЫ
  ##   countTokens("слово,другое  третье") → 3
  ##   countTokens("что-то там") → 2
  ##   countTokens("... !!!") → 0
  ##   countTokens("") → 0
  for _ in wordSpans(text): inc(result)

# --- Предложения и абзацы -----------------------------------------------------

const
  TitleAbbrevs = ["г", "ул", "им", "св", "проф", "акад", "тов", "пр", "пер",
                  "mr", "mrs", "ms", "dr", "prof", "st", "sr", "jr"]
    ## После них точка не заканчивает предложение, даже перед заглавной буквой.

  PlainAbbrevs = ["т.е", "т.д", "т.п", "т.к", "т.н", "и т.д", "и т.п", "др",
                  "см", "рис", "табл", "стр", "напр", "руб", "коп", "тыс", "млн",
                  "млрд", "гг", "etc", "vs", "e.g", "i.e", "fig", "no", "p", "pp",
                  "с", "о", "ср", "англ", "лат", "нем", "франц", "ок"]
    ## После них точка не заканчивает предложение, если дальше — строчная буква/цифра.

func terminatorLen(s: string; i: int): int =
  ## Служебная: длина терминатора предложения в байтовой позиции i: «.», «!», «?» — 1,
  ## «…» — 3, иначе 0.
  ##
  ## ПРИМЕРЫ
  ##   terminatorLen("а.", 2) → 1
  ##   terminatorLen("а?", 2) → 1
  ##   terminatorLen("а…", 2) → 3
  ##   terminatorLen("а,", 2) → 0
  if s[i] in {'.', '!', '?'}: return 1
  if isAt(s, "…", i): return 3
  result = 0

func closerLen(s: string; i: int): int =
  ## Служебная: длина закрывающей кавычки или скобки в позиции i (" ' ) ] } » ” ’ “), иначе 0.
  ##
  ## ПРИМЕРЫ
  ##   closerLen(")", 0) → 1
  ##   closerLen("»", 0) → 2
  ##   closerLen("a", 0) → 0
  if s[i] in {'"', '\'', ')', ']', '}'}: return 1
  for q in ["»", "”", "’", "“"]:
    if isAt(s, q, i): return len(q)
  result = 0

func prevWordLower(s: string; endPos: int): string =
  ## Служебная: слово (с внутренними точками, до 24 байт), оканчивающееся перед
  ## endPos, в нижнем регистре. Слово ограничено пробелом, «(», кавычкой, «,», «;», «:».
  ##
  ## ПРИМЕРЫ
  ##   prevWordLower("Hello. World", 5) → "hello"
  ##   prevWordLower("Hello. World", 6) → "hello."
  ##   prevWordLower("(см", 5) → "см"
  ##   prevWordLower("т.е. да", 5) → "т.е"
  ##   prevWordLower("", 0) → ""
  var a = endPos
  while a > 0 and endPos - a < 24 and s[a - 1] notin Whitespace and
      s[a - 1] notin {'(', '"', '\'', ',', ';', ':'}: dec(a)
  a = alignToRuneStart(s, a)
  result = toLower(substr(s, a, endPos - 1))

func isSentenceBoundary(s: string; termStart, after: int; dotOnly: bool): bool =
  ## Служебная: заканчивает ли предложение терминатор в termStart (after — позиция
  ## сразу после терминаторов и закрывающих кавычек/скобок; dotOnly — терминатор
  ## состоит из одной точки). Не граница: следующее слово строчное, «3.14»,
  ## инициалы «А. С.», «ул.», «т.е.», «см.» перед строчной буквой/цифрой.
  ##
  ## ПРИМЕРЫ
  ##   isSentenceBoundary("Да. Нет.", 4, 5, true) → true
  ##   isSentenceBoundary("Да.", 4, 5, true) → true
  ##   isSentenceBoundary("Привет. мир", 12, 13, true) → false
  ##   isSentenceBoundary("т.е. да", 5, 6, true) → false
  ##   isSentenceBoundary("А. С. Пушкин", 6, 7, true) → false
  ##   isSentenceBoundary("ул. Ленина", 4, 5, true) → false
  ##   isSentenceBoundary("3.14", 1, 2, true) → false
  if after < len(s) and s[after] notin Whitespace: return false
  var nx = after
  while nx < len(s) and s[nx] in Whitespace: inc(nx)
  if nx >= len(s): return true
  let nr = peekRune(s, nx)
  if isLowerRune(nr): return false
  if not dotOnly and (isAt(s, "—", nx) or isAt(s, "–", nx)):
    var q = nx + 3
    while q < len(s) and s[q] == ' ': inc(q)
    if q < len(s) and isLowerRune(peekRune(s, q)): return false
  if dotOnly:
    let w = prevWordLower(s, termStart)
    if len(w) > 0:
      # инициалы: «А. С. Пушкин»
      let (lr, lsz) = lastRune(s, termStart - 1)
      if runeLen(w) == 1 and isUpperRune(lr) and
          (termStart - lsz == 0 or s[termStart - lsz - 1] in Whitespace + {'.'}):
        return false
      if w in TitleAbbrevs: return false
      if w in PlainAbbrevs and (isDigitRune(nr) or isLowerRune(nr)): return false
  result = true

iterator sentenceSpans*(text: string): tuple[a, b: int] =
  ## Лениво выдаёт границы предложений [a, b) без пробелов по краям. Терминаторы
  ## (. ! ? …) и закрывающие кавычки остаются в предложении. Не разрывает: «т.е.»,
  ## «ул. Ленина», «А. С. Пушкин», «3.14», «Что? — спросил он». Жёсткие границы:
  ## пустая строка и строка, начинающаяся с тире (диалог).
  ##
  ## ПРИМЕРЫ
  ##   toSeq(sentenceSpans("Hi. Go.")) → @[(a: 0, b: 3), (a: 4, b: 7)]
  ##   toSeq(sentenceSpans("No end")) → @[(a: 0, b: 6)]
  ##   toSeq(sentenceSpans("  Yes!  ")) → @[(a: 2, b: 6)]
  ##   len(toSeq(sentenceSpans("   "))) → 0
  let n = len(text)
  var
    i = 0
    start = 0
  while i < n:
    var
      cut = -1       # конец предложения (не включая); -1 — не граница
      resume = i + 1
    let c = text[i]
    if c == '\n':
      var j = i + 1
      while j < n and text[j] in {' ', '\t', '\r'}: inc(j)
      if j < n and text[j] == '\n':
        cut = i
        while j < n and text[j] in Whitespace: inc(j)
        resume = j
      elif j < n and (isAt(text, "—", j) or isAt(text, "–", j) or
                      (text[j] == '-' and j + 1 < n and text[j + 1] == ' ')):
        cut = i
        resume = j
    else:
      let tl = terminatorLen(text, i)
      if tl > 0:
        var
          j = i + tl
          dots = text[i] == '.' and tl == 1
        while j < n and (terminatorLen(text, j) > 0 or closerLen(text, j) > 0):
          if terminatorLen(text, j) > 0 and not (text[j] == '.' and tl == 1): dots = false
          j += max(terminatorLen(text, j), closerLen(text, j))
        if isSentenceBoundary(text, i, j, dots and j == i + 1):
          cut = j
          resume = j
        else:
          resume = j
    if cut >= 0:
      var
        a = start
        b = cut
      while a < b and text[a] in Whitespace: inc(a)
      while b > a and text[b - 1] in Whitespace: dec(b)
      if b > a: yield (a, b)
      while resume < n and text[resume] in Whitespace and text[resume] != '\n': inc(resume)
      start = resume
    i = max(resume, i + 1)
  var
    a = start
    b = n
  while a < b and text[a] in Whitespace: inc(a)
  while b > a and text[b - 1] in Whitespace: dec(b)
  if b > a: yield (a, b)

func splitIntoSentences*(text: string): seq[string] =
  ## Предложения текста (терминаторы сохраняются: разбиение без потерь).
  ##
  ## ПРИМЕРЫ
  ##   splitIntoSentences("Тише! Не плачь. Всё хорошо.") → @["Тише!", "Не плачь.", "Всё хорошо."]
  ##   splitIntoSentences("Т.е. он пришёл. А. С. Пушкин жил на ул. Ленина. Число 3.14 верно.") → @["Т.е. он пришёл.", "А. С. Пушкин жил на ул. Ленина.", "Число 3.14 верно."]
  ##   splitIntoSentences("Привет!!! Как дела?! Хорошо… Да.") → @["Привет!!!", "Как дела?!", "Хорошо…", "Да."]
  ##   splitIntoSentences("«Что?» — спросил он. Да.") → @["«Что?» — спросил он.", "Да."]
  ##   splitIntoSentences("Конец...\nНовая строка.\n\nАбзац два.\n— Диалог.\n— Ещё.") → @["Конец...", "Новая строка.", "Абзац два.", "— Диалог.", "— Ещё."]
  ##   splitIntoSentences("Без точки") → @["Без точки"]
  ##   len(splitIntoSentences("")) → 0
  for (a, b) in sentenceSpans(text): add(result, substr(text, a, b - 1))

func countSentences*(text: string): int =
  ## Число предложений (без выделения памяти).
  ##
  ## ПРИМЕРЫ
  ##   countSentences("Тише! Не плачь.") → 2
  ##   countSentences("Без точки") → 1
  ##   countSentences("") → 0
  for _ in sentenceSpans(text): inc(result)

iterator paragraphSpans*(text: string): tuple[a, b: int] =
  ## Абзацы — фрагменты, разделённые одной и более пустыми строками (строка из
  ## одних пробелов тоже пустая). Выдаёт байтовые границы [a, b) без пробелов по краям.
  ##
  ## ПРИМЕРЫ
  ##   toSeq(paragraphSpans("a\n\nb")) → @[(a: 0, b: 1), (a: 3, b: 4)]
  ##   toSeq(paragraphSpans("a\nb")) → @[(a: 0, b: 3)]
  ##   toSeq(paragraphSpans("\n\n a \n\n\n\n b \n")) → @[(a: 3, b: 4), (a: 10, b: 11)]
  ##   len(toSeq(paragraphSpans(""))) → 0
  let n = len(text)
  var
    i = 0
    start = 0
  while i < n:
    if text[i] == '\n':
      var j = i + 1
      while j < n and text[j] in {' ', '\t', '\r'}: inc(j)
      if j < n and text[j] == '\n':
        var
          a = start
          b = i
        while a < b and text[a] in Whitespace: inc(a)
        while b > a and text[b - 1] in Whitespace: dec(b)
        if b > a: yield (a, b)
        while j < n and text[j] in Whitespace: inc(j)
        start = j
        i = j
        continue
    inc(i)
  var
    a = start
    b = n
  while a < b and text[a] in Whitespace: inc(a)
  while b > a and text[b - 1] in Whitespace: dec(b)
  if b > a: yield (a, b)

func splitIntoParagraphs*(text: string): seq[string] =
  ## Абзацы текста (см. paragraphSpans).
  ##
  ## ПРИМЕРЫ
  ##   splitIntoParagraphs("a\n\nb\n \n\nc") → @["a", "b", "c"]
  ##   splitIntoParagraphs("один\nабзац") → @["один\nабзац"]
  ##   len(splitIntoParagraphs("")) → 0
  for (a, b) in paragraphSpans(text): add(result, substr(text, a, b - 1))

# --- Разбиение на чанки -----------------------------------------------------------

func findCut(text: string; lo, hi, floor: int): int =
  ## Служебная: лучшее место разреза в (lo, hi]: граница абзаца, затем предложения,
  ## затем пробела. Если в этом окне границ нет — ближайший пробел в (floor, lo];
  ## иначе — граница UTF-8 символа не правее hi. Возвращает позицию разреза
  ## (первый байт следующего куска).
  ##
  ## ПРИМЕРЫ
  ##   findCut("ab\n\ncd efgh", 1, 8, 1) → 4
  ##   findCut("Hi. Go on now", 2, 8, 1) → 4
  ##   findCut("aaa bbb ccc", 6, 10, 1) → 8
  ##   findCut("aa bbbbbbbbbb", 8, 12, 1) → 3
  ##   findCut("абвгдежз", 6, 7, 1) → 6
  var k = hi
  while k > lo:
    if text[k - 1] == '\n' and k >= 2 and text[k - 2] == '\n': return k
    dec(k)
  k = hi
  while k > lo + 1:
    if text[k - 1] in Whitespace and text[k - 2] in {'.', '!', '?', '"', ')'}: return k
    dec(k)
  k = hi
  while k > lo:
    if text[k - 1] in Whitespace: return k
    dec(k)
  k = lo
  while k > floor:
    if text[k - 1] in Whitespace: return k
    dec(k)
  result = completeUtf8Prefix(text, hi)

iterator chunkSpans*(text: string; maxBytes: int; overlap: int = 0): tuple[a, b: int] =
  ## Режет текст на куски не более maxBytes байт по естественным границам
  ## (абзац → предложение → слово → граница UTF-8); слово не разрезается, пока в
  ## куске есть хоть один пробел. overlap — сколько байт конца предыдущего куска
  ## повторить в начале следующего (контекст для поиска/анализа); повтор начинается
  ## с целого слова. maxBytes < 4 считается равным 4 (самый длинный символ UTF-8):
  ## так цикл всегда продвигается вперёд. Пустой текст — ни одного куска.
  ##
  ## ПРИМЕРЫ
  ##   toSeq(chunkSpans("abc def ghi", 7)) → @[(a: 0, b: 4), (a: 4, b: 11)]
  ##   toSeq(chunkSpans("abcdefghij", 4)) → @[(a: 0, b: 4), (a: 4, b: 8), (a: 8, b: 10)]
  ##   toSeq(chunkSpans("абв", 1)) → @[(a: 0, b: 4), (a: 4, b: 6)]
  ##   len(toSeq(chunkSpans("", 10))) → 0
  let
    n = len(text)
    size = max(4, maxBytes)
  var pos = 0
  while pos < n:
    var stop = min(n, pos + size)
    if stop < n:
      stop = findCut(text, pos + (size * 3) div 4, stop, pos + 1)
      if stop <= pos: stop = alignToRuneStart(text, min(n, pos + size))
      if stop <= pos: stop = min(n, pos + size)
    yield (pos, stop)
    if stop >= n: break
    var nextPos = stop
    if overlap > 0 and stop - overlap > pos:
      var k = stop - overlap
      while k < stop and text[k] notin Whitespace: inc(k)
      while k < stop and text[k] in Whitespace: inc(k)
      if k < stop: nextPos = k
    nextPos = alignToRuneStart(text, nextPos)
    pos = (if nextPos > pos: nextPos else: stop)

func splitIntoChunks*(text: string; maxBytes: int; overlap: int = 0): seq[string] =
  ## Чанки text (см. chunkSpans). Типично: maxBytes = 64 КБ для индексатора.
  ##
  ## ПРИМЕРЫ
  ##   splitIntoChunks("aa bb cc dd", 5) → @["aa ", "bb ", "cc dd"]
  ##   splitIntoChunks("aa bb cc dd ee ff", 8, 4) → @["aa bb ", "bb cc ", "cc dd ", "dd ee ff"]
  ##   splitIntoChunks("Para one.\n\nPara two is longer.", 14) → @["Para one.\n\n", "Para two is ", "longer."]
  ##   splitIntoChunks("абв", 0) → @["аб", "в"]
  ##   splitIntoChunks("😀😀", 4) → @["😀", "😀"]
  ##   len(splitIntoChunks("", 10)) → 0
  for (a, b) in chunkSpans(text, maxBytes, overlap): add(result, substr(text, a, b - 1))

# --- Статистика -------------------------------------------------------------------------

func textStats*(text: string): TextStats =
  ## Один проход: размеры, классы символов, строки, слова, мусор. Основа для
  ## фильтрации плохих книг (OCR-шум, неверная кодировка). Поле lines = число '\n' + 1
  ## (пустой текст — 0). Битый байт UTF-8 считается в invalid и не входит в runes.
  ##
  ## ПРИМЕРЫ
  ##   textStats("Привет, Мир 123!\nabc").words → 4
  ##   textStats("Привет, Мир 123!\nabc").letters → 12
  ##   textStats("Привет, Мир 123!\nabc").upper → 2
  ##   textStats("Привет, Мир 123!\nabc").cyrillic → 9
  ##   textStats("Привет, Мир 123!\nabc").latin → 3
  ##   textStats("Привет, Мир 123!\nabc").digits → 3
  ##   textStats("Привет, Мир 123!\nabc").lines → 2
  ##   textStats("a\xD0b").invalid → 1
  ##   textStats("Ёё").upper → 1
  ##   textStats("").lines → 0
  result.bytes = len(text)
  var
    i = 0
    r: Rune
    inWord = false
  let n = len(text)
  if n > 0: result.lines = 1
  while i < n:
    let b = text[i]
    var cp: int
    if int(b) < 0x80:
      cp = int(b)
      inc(i)
    else:
      let k = utf8SeqLen(text, i)
      if k == 0:
        inc(result.invalid)
        inc(i)
        inWord = false
        continue
      fastRuneAt(text, i, r, true)
      cp = int(r)
    inc(result.runes)
    let rr = Rune(cp)
    var isW = false
    if cp == 0xFFFD: inc(result.replacement)
    if cp == 10: inc(result.lines)
    if cp < 0x20 and cp notin [9, 10, 13] or cp in 0x7F .. 0x9F:
      inc(result.control)
    elif isSpaceRune(rr): inc(result.spaces)
    elif isDigitRune(rr):
      inc(result.digits)
      isW = true
    elif isLetterRune(rr):
      inc(result.letters)
      isW = true
      if isUpperRune(rr): inc(result.upper)
      if cp in 0x400 .. 0x4FF: inc(result.cyrillic)
      elif cp < 0x250: inc(result.latin)
    elif isPunctRune(rr): inc(result.punct)
    if isW and not inWord: inc(result.words)
    inWord = isW

func garbageRatio*(st: TextStats): float =
  ## Доля «мусора» (битые байты, U+FFFD, управляющие) среди символов, 0..1.
  ##
  ## ПРИМЕРЫ
  ##   garbageRatio(textStats("ab\xFFcd")) → 0.2
  ##   garbageRatio(textStats("abc")) → 0.0
  ##   garbageRatio(textStats("")) → 0.0
  let total = st.runes + st.invalid
  if total == 0: return 0.0
  result = float(st.invalid + st.replacement + st.control) / float(total)

func looksLikeText*(text: string; maxGarbage: float = 0.02;
                    minLetterRatio: float = 0.3): bool =
  ## Быстрая проверка «это человекочитаемый текст»: мало мусора (≤ maxGarbage),
  ## достаточно букв (≥ minLetterRatio от всех символов), нет «кракозябр».
  ## Проверяйте на фрагменте (например, из середины книги).
  ##
  ## ПРИМЕРЫ
  ##   looksLikeText("Привет мир, как дела?") → true
  ##   looksLikeText("") → false
  ##   looksLikeText("12 34 56 78 90 12") → false
  ##   looksLikeText("a\x01\x02\x03\x04\x05\x06\x07") → false
  ##   looksLikeText("Ð¿Ñ€Ð¸Ð²ÐµÑ‚ Ð¼Ð¸Ñ€ Ð¿Ñ€Ð¸Ð²ÐµÑ‚") → false
  if len(text) == 0: return false
  let st = textStats(text)
  if st.runes == 0: return false
  result = garbageRatio(st) <= maxGarbage and
           float(st.letters) / float(st.runes) >= minLetterRatio and
           not looksMojibake(text)

# --- Язык ------------------------------------------------------------------------------------

const
  RuStopList = ["и", "в", "во", "не", "что", "он", "на", "я", "с", "со", "как", "а",
    "то", "все", "она", "так", "его", "но", "да", "ты", "к", "у", "же", "вы", "за",
    "бы", "по", "только", "ее", "мне", "было", "вот", "от", "меня", "еще", "нет",
    "о", "из", "ему", "теперь", "когда", "даже", "ну", "вдруг", "ли", "если", "уже",
    "или", "ни", "быть", "был", "него", "до", "вас", "нибудь", "опять", "уж", "вам",
    "ведь", "там", "потом", "себя", "ничего", "ей", "может", "они", "тут", "где",
    "есть", "надо", "ней", "для", "мы", "тебя", "их", "чем", "была", "сам", "чтоб",
    "без", "будто", "чего", "раз", "тоже", "себе", "под", "будет", "ж", "тогда",
    "кто", "этот", "того", "потому", "этого", "какой", "совсем", "ним", "здесь",
    "этом", "один", "почти", "мой", "тем", "чтобы", "нее", "сейчас", "были", "куда",
    "зачем", "всех", "никогда", "можно", "при", "наконец", "два", "об", "другой",
    "хоть", "после", "над", "больше", "тот", "через", "эти", "нас", "про", "всего",
    "них", "какая", "много", "разве", "три", "эту", "моя", "впрочем", "хорошо",
    "свою", "этой", "перед", "иногда", "лучше", "чуть", "том", "нельзя", "такой",
    "им", "более", "всегда", "конечно", "всю", "между"]
    ## Русские стоп-слова (в форме normalizeForSearch: без «ё»).

  EnStopList = ["a", "about", "after", "all", "also", "an", "and", "any", "are", "as",
    "at", "be", "because", "been", "but", "by", "can", "could", "did", "do", "does",
    "for", "from", "had", "has", "have", "he", "her", "him", "his", "how", "i", "if",
    "in", "into", "is", "it", "its", "just", "me", "more", "my", "no", "not", "of",
    "on", "one", "only", "or", "other", "our", "out", "over", "she", "so", "some",
    "such", "than", "that", "the", "their", "them", "then", "there", "these", "they",
    "this", "to", "up", "was", "we", "were", "what", "when", "which", "who", "will",
    "with", "would", "you", "your"]

  LatinLangWords = [
    ("en", ["the", "of", "and", "to", "in", "is", "that", "was", "for", "with", "his", "he", "it", "as", "on", "had", "you", "not", "be", "at"]),
    ("de", ["der", "die", "das", "und", "ist", "nicht", "ein", "eine", "zu", "den", "mit", "von", "sich", "auf", "auch", "dem", "es", "er", "sie", "ich"]),
    ("fr", ["le", "la", "les", "de", "des", "du", "et", "est", "un", "une", "que", "qui", "pas", "pour", "dans", "ne", "se", "ce", "il", "elle"]),
    ("es", ["el", "los", "las", "del", "y", "es", "en", "un", "una", "que", "por", "con", "no", "se", "su", "para", "lo", "al", "como", "pero"]),
    ("it", ["il", "lo", "gli", "di", "del", "della", "e", "è", "un", "una", "che", "non", "per", "con", "si", "da", "al", "come", "più", "ma"]),
    ("pt", ["os", "as", "do", "da", "dos", "das", "é", "um", "uma", "que", "não", "para", "com", "se", "em", "por", "mais", "são", "está", "ao"])]

let
  RuStopWords*: HashSet[string] = toHashSet(RuStopList)
  EnStopWords*: HashSet[string] = toHashSet(EnStopList)

proc isStopWord*(word: string; lang: string = "ru"): bool =
  ## Стоп-слово ли word. Слово должно быть в канонической форме (normalizeForSearch).
  ## lang: "ru" | "en"; для других языков всегда false.
  ##
  ## ПРИМЕРЫ
  ##   isStopWord("и") → true
  ##   isStopWord("книга") → false
  ##   isStopWord(normalizeForSearch("Всё")) → true
  ##   isStopWord("the", "en") → true
  ##   isStopWord("и", "en") → false
  ##   isStopWord("the", "de") → false
  case lang
  of "ru": result = word in RuStopWords
  of "en": result = word in EnStopWords
  else: result = false

proc sampleMiddle(text: string; sampleBytes: int): string =
  ## Служебная: фрагмент не более sampleBytes байт из СЕРЕДИНЫ текста (в начале и в
  ## конце книг — служебные страницы), без разрезания символа UTF-8.
  ##
  ## ПРИМЕРЫ
  ##   sampleMiddle("abc", 10) → "abc"
  ##   sampleMiddle("0123456789", 4) → "3456"
  ##   sampleMiddle("абвгд", 4) → "бв"
  if len(text) <= sampleBytes: return text
  let a = alignToRuneStart(text, (len(text) - sampleBytes) div 2)
  result = truncateUtf8(substr(text, a), sampleBytes)

proc detectLanguage*(text: string; sampleBytes: int = 65536): string =
  ## Язык по фрагменту из СЕРЕДИНЫ текста: "ru" "uk" "be" "en" "de" "fr" "es" "it" "pt"
  ## "el" "ar" "he" "zh" "ja" "ko", либо "" — если букв слишком мало (< 20) или язык
  ## неопределим. Кириллица различается по буквам (ы э ъ — ru; ї є ґ — uk; ў — be),
  ## латиница — по частоте служебных слов. Родственные языки (болгарский, сербский,
  ## казахский) определяются как ru/uk по набору букв — результат приблизителен.
  ##
  ## ПРИМЕРЫ
  ##   detectLanguage("Привет, как у тебя дела сегодня? Всё хорошо, спасибо большое за вопрос") → "ru"
  ##   detectLanguage("Привіт, як у тебе справи сьогодні? Все добре, дякую за питання їжак") → "uk"
  ##   detectLanguage("Прывітанне, як ты сёння? Ўсё добра, дзякуй за пытанне, ўсё ў парадку") → "be"
  ##   detectLanguage("The quick brown fox jumps over the lazy dog and it was not that he had been") → "en"
  ##   detectLanguage("Das ist nicht der Hund und die Katze ist mit dem Mann von der Frau auf dem Tisch") → "de"
  ##   detectLanguage("Γειά σου κόσμε, πώς είσαι σήμερα φίλε μου") → "el"
  ##   detectLanguage("你好世界这是一个测试文本用于语言检测的例子") → "zh"
  ##   detectLanguage("hi") → ""
  ##   detectLanguage("") → ""
  let s = sampleMiddle(text, sampleBytes)
  var
    cyr, lat, greek, arabic, hebrew, cjk, kana, hangul = 0
    ru, uk, be = 0
    i = 0
    r: Rune
  while i < len(s):
    if int(s[i]) < 0x80:
      if s[i] in Letters: inc(lat)
      inc(i)
      continue
    r = nextRune(s, i)
    let c = int(foldRune(r, false))
    if c in 0x400 .. 0x4FF:
      inc(cyr)
      case c
      of 0x44B, 0x44D, 0x44A: inc(ru)
      of 0x457, 0x454, 0x491: inc(uk, 3)
      of 0x456:
        inc(uk)
        inc(be)
      of 0x45E: inc(be, 5)
      else: discard
    elif c in 0x370 .. 0x3FF: inc(greek)
    elif c in 0x590 .. 0x5FF: inc(hebrew)
    elif c in 0x600 .. 0x6FF: inc(arabic)
    elif c in 0x3040 .. 0x30FF: inc(kana)
    elif c in 0x4E00 .. 0x9FFF: inc(cjk)
    elif c in 0xAC00 .. 0xD7AF: inc(hangul)
    elif c in 0xC0 .. 0x24F and isLetterRune(r): inc(lat)
  let total = cyr + lat + greek + arabic + hebrew + cjk + kana + hangul
  if total < 20: return ""
  let top = max([cyr, lat, greek, arabic, hebrew, cjk + kana, hangul])
  if top == cyr:
    if ru * 3 >= uk + be: return "ru"
    return (if be > uk: "be" else: "uk")
  if top == greek: return "el"
  if top == arabic: return "ar"
  if top == hebrew: return "he"
  if top == hangul: return "ko"
  if top == cjk + kana: return (if kana > 0: "ja" else: "zh")
  var
    bestLang = ""
    bestHits = 0
    tokens = 0
    hits = initCountTable[string]()
  for w in words(s, true):
    inc(tokens)
    if tokens > 4000: break
    for (lang, list) in LatinLangWords:
      if w in list: inc(hits, lang)
  for lang, cnt in pairs(hits):
    if cnt > bestHits:
      bestHits = cnt
      bestLang = lang
  result = bestLang

func xapianStemmer*(lang: string): string =
  ## Имя стеммера Xapian по коду языка; "none" — если стеммера нет.
  ##
  ## ПРИМЕРЫ
  ##   xapianStemmer("ru") → "russian"
  ##   xapianStemmer("en") → "english"
  ##   xapianStemmer("uk") → "none"
  ##   xapianStemmer("") → "none"
  case lang
  of "ru": "russian"
  of "en": "english"
  of "de": "german"
  of "fr": "french"
  of "es": "spanish"
  of "it": "italian"
  of "pt": "portuguese"
  else: "none"

# --- Частоты слов -------------------------------------------------------------------------

proc countWordFreqs*(freq: var WordFreq; text: string; minLen: int = 1;
                     stop: HashSet[string] = initHashSet[string]()) =
  ## Добавляет слова text (в канонической форме) в таблицу частот. Слова короче
  ## minLen рун, длиннее MaxXapianTermBytes или из stop пропускаются.
  ##
  ## ПРИМЕРЫ
  ##   (var f: WordFreq; countWordFreqs(f, "Мама мыла раму. Мама!"); (f["мама"], f["мыла"])) → (2, 1)
  ##   (var f: WordFreq; countWordFreqs(f, "я мама", 2); len(f)) → 1
  ##   (var f: WordFreq; countWordFreqs(f, "и мама и", stop = RuStopWords); len(f)) → 1
  ##   (var f: WordFreq; countWordFreqs(f, ""); len(f)) → 0
  for w in words(text, true):
    if len(w) > MaxXapianTermBytes: continue
    if minLen > 1 and runeLen(w) < minLen: continue
    if len(stop) > 0 and w in stop: continue
    inc(freq, w)

proc mergeFreqs*(dst: var WordFreq; src: WordFreq) =
  ## dst += src: объединяет частоты из потоков или пачек книг.
  ##
  ## ПРИМЕРЫ
  ##   (var a, b: WordFreq; countWordFreqs(a, "x y x"); countWordFreqs(b, "x z"); mergeFreqs(a, b); (a["x"], a["y"], a["z"])) → (3, 1, 1)
  ##   (var a, b: WordFreq; mergeFreqs(a, b); len(a)) → 0
  for w, c in pairs(src): inc(dst, w, c)

proc pruneFreqs*(freq: var WordFreq; minCount: int): int {.discardable.} =
  ## Удаляет слова с частотой < minCount — ограничивает память при обработке сотен
  ## тысяч книг (вызывайте периодически). Возвращает число удалённых.
  ##
  ## ПРИМЕРЫ
  ##   (var f: WordFreq; countWordFreqs(f, "a a a b"); let removed = pruneFreqs(f, 2); (removed, len(f))) → (1, 1)
  ##   (var f: WordFreq; countWordFreqs(f, "a b"); pruneFreqs(f, 1)) → 0
  var kept = initCountTable[string](max(64, len(freq) div 2))
  for w, c in pairs(freq):
    if c >= minCount: inc(kept, w, c)
  result = len(freq) - len(kept)
  freq = kept

proc topWords*(freq: WordFreq; n: int): seq[tuple[word: string, count: int]] =
  ## n самых частых слов (по убыванию; при равенстве — по алфавиту). n < 0 — все.
  ##
  ## ПРИМЕРЫ
  ##   (var f: WordFreq; countWordFreqs(f, "б а б в а б"); topWords(f, 2)) → @[(word: "б", count: 3), (word: "а", count: 2)]
  ##   (var f: WordFreq; countWordFreqs(f, "б а"); topWords(f, -1)) → @[(word: "а", count: 1), (word: "б", count: 1)]
  ##   (var f: WordFreq; countWordFreqs(f, "б а"); len(topWords(f, 0))) → 0
  for w, c in pairs(freq): add(result, (w, c))
  sort(result, proc(x, y: tuple[word: string, count: int]): int =
    if x.count != y.count: cmp(y.count, x.count) else: cmp(x.word, y.word))
  if n >= 0 and len(result) > n: setLen(result, n)

proc countNgrams*(freq: var WordFreq; text: string; n: int = 2;
                  maxBytes: int = MaxXapianTermBytes) =
  ## Подсчёт словосочетаний из n слов (через пробел) в канонической форме;
  ## словосочетания длиннее maxBytes байт пропускаются. Фильтрацию редких делайте
  ## через pruneFreqs.
  ##
  ## ПРИМЕРЫ
  ##   (var f: WordFreq; countNgrams(f, "а б в а б"); (f["а б"], f["б в"], f["в а"])) → (2, 1, 1)
  ##   (var f: WordFreq; countNgrams(f, "а б в", 3); len(f)) → 1
  ##   (var f: WordFreq; countNgrams(f, "а б", 3); len(f)) → 0
  ##   (var f: WordFreq; countNgrams(f, "а б", 0); len(f)) → 0
  if n < 1: return
  var window: seq[string] = @[]
  for w in words(text, true):
    add(window, w)
    if len(window) > n: delete(window, 0)
    if len(window) == n:
      let g = join(window, " ")
      if len(g) <= maxBytes: inc(freq, g)

# --- Запросы, сниппеты, подсветка ------------------------------------------------------

const
  QueryOperators = ["AND", "OR", "NOT", "XOR", "NEAR", "ADJ"]
    ## Операторы синтаксиса Xapian QueryParser: распознаются только ЗАГЛАВНЫМИ.

func queryTerms*(raw: string; skipFields: openArray[string] = []): seq[string] =
  ## Слова пользовательского запроса в канонической форме (normalizeForSearch):
  ## без операторов AND OR NOT XOR NEAR ADJ (только заглавные — как в Xapian), без
  ## «+», «-», скобок, кавычек и символа-маски, без префиксов полей («title:»).
  ## Поля из skipFields («ext», «lang»…) отбрасываются вместе со значением.
  ## Нужна для подсветки и выбора фрагмента сниппета.
  ##
  ## ПРИМЕРЫ
  ##   queryTerms("Кошка") → @["кошка"]
  ##   queryTerms("title:\"Кошки, собаки\" AND (+ёлка -мышь) OR ext:txt not 12:30") → @["кошки", "собаки", "елка", "мышь", "txt", "not", "12", "30"]
  ##   queryTerms("кошки ext:txt lang:ru", ["ext", "lang"]) → @["кошки"]
  ##   len(queryTerms("   AND  ")) → 0
  ##   len(queryTerms("")) → 0
  for tok in splitWhitespace(raw):
    let t = strip(tok, chars = {'+', '-', '(', ')', '"', '\''})
    if t in QueryOperators: continue
    var body = t
    let colon = find(t, ':')
    if colon > 0 and colon < len(t) - 1 and allCharsInSet(substr(t, 0, colon - 1), Letters):
      if toLowerAscii(substr(t, 0, colon - 1)) in skipFields: continue
      body = substr(t, colon + 1)
    for w in words(body, true): add(result, w)

func wordMatchSpans*(text: string; terms: openArray[string];
                     prefix: bool = true): seq[tuple[a, b: int]] =
  ## Байтовые границы [a, b) слов text, совпадающих с одним из terms без учёта
  ## регистра, ё/е и ударений. prefix = true — достаточно, чтобы слово НАЧИНАЛОСЬ
  ## с терма (основа «кошк» находит «кошками»; основы русских слов — префиксы форм).
  ##
  ## ПРИМЕРЫ
  ##   wordMatchSpans("The Cats sat", ["cat"]) → @[(a: 4, b: 8)]
  ##   wordMatchSpans("The Cats sat", ["cats"], false) → @[(a: 4, b: 8)]
  ##   len(wordMatchSpans("The Cats sat", ["cat"], false)) → 0
  ##   wordMatchSpans("Ёлка", ["елка"]) → @[(a: 0, b: 8)]
  ##   len(wordMatchSpans("abc", newSeq[string]())) → 0
  var wanted: seq[string] = @[]
  for t in terms:
    for w in words(t, true): add(wanted, w)
  if len(wanted) == 0: return
  for (a, b) in wordSpans(text):
    let w = normalizeForSearch(substr(text, a, b - 1))
    for t in wanted:
      if w == t or (prefix and startsWith(w, t)):
        add(result, (a, b))
        break

func highlightSpans*(text: string; spans: openArray[tuple[a, b: int]];
                     openMark, closeMark: string): string =
  ## Оборачивает участки text в openMark … closeMark за один проход; пересекающиеся
  ## и соприкасающиеся участки сливаются в один; границы за пределами текста
  ## обрезаются. Вставленные метки (ANSI-коды, HTML-теги) повторно не искажаются.
  ##
  ## ПРИМЕРЫ
  ##   highlightSpans("abcdef", [(0, 3), (2, 5)], "[", "]") → "[abcde]f"
  ##   highlightSpans("abcdef", [(0, 2), (2, 4)], "[", "]") → "[abcd]ef"
  ##   highlightSpans("abc", [(1, 99)], "[", "]") → "a[bc]"
  ##   highlightSpans("abc", newSeq[tuple[a, b: int]](), "[", "]") → "abc"
  var sorted = @spans
  sort(sorted, proc(x, y: tuple[a, b: int]): int = cmp(x.a, y.a))
  var
    last = 0
    i = 0
  while i < len(sorted):
    var (a, b) = sorted[i]
    inc(i)
    while i < len(sorted) and sorted[i].a <= b:
      b = max(b, sorted[i].b)
      inc(i)
    a = clamp(a, last, len(text))
    b = clamp(b, a, len(text))
    if b == a: continue
    add(result, substr(text, last, a - 1))
    add(result, openMark)
    add(result, substr(text, a, b - 1))
    add(result, closeMark)
    last = b
  add(result, substr(text, last))

func highlightWords*(text: string; terms: openArray[string];
                     openMark, closeMark: string; prefix: bool = true): string =
  ## highlightSpans для слов, найденных wordMatchSpans: подсветка слов запроса с
  ## учётом регистра, ё/е и словоформ. Метки задаёт вызывающий (ANSI, <mark> и т.п.).
  ##
  ## ПРИМЕРЫ
  ##   highlightWords("Вчера кошки и парк", ["кошки", "парк"], "<b>", "</b>") → "Вчера <b>кошки</b> и <b>парк</b>"
  ##   highlightWords("ЁЖ", ["еж"], "[", "]") → "[ЁЖ]"
  ##   highlightWords("abc", ["x"], "[", "]") → "abc"
  result = highlightSpans(text, wordMatchSpans(text, terms, prefix), openMark, closeMark)

func makeSnippet*(text: string; terms: openArray[string]; maxRunes: int = 200;
                  before: int = 50; mark: string = "…"): string =
  ## Фрагмент text не длиннее maxRunes символов вокруг ПЕРВОГО найденного слова из
  ## terms (before символов контекста слева), в одну строку, начало и конец — по
  ## границам слов. Усечённые края помечаются mark. Нет совпадений — начало текста.
  ## Позиции считаются в исходном тексте, поэтому регистр, ё/е и смена длины при
  ## приведении к нижнему регистру не сбивают границы (в отличие от поиска по toLower-копии).
  ##
  ## ПРИМЕРЫ
  ##   makeSnippet("one two three four five six seven eight nine ten", ["six"], 20, 8) → "…five six seven…"
  ##   makeSnippet("one two three four five six seven eight nine ten", ["one"], 10, 8) → "one two…"
  ##   makeSnippet("one two three four five six seven eight nine ten", ["ten"], 12, 5) → "…nine ten"
  ##   makeSnippet("one two three four five six seven eight nine ten", ["xyz"], 12) → "one two…"
  ##   makeSnippet("Вчера кошки и собаки гуляли по парку", ["кошки"], 20, 3) → "…кошки и собаки…"
  ##   makeSnippet("один\n\nдва   три четыре", ["три"], 100) → "один два три четыре"
  ##   makeSnippet("", ["а"]) → ""
  if len(text) == 0 or maxRunes <= 0: return ""
  # Нужно только ПЕРВОЕ совпадение: обход прекращается на нём, а не собирает
  # все вхождения по всей книге (как wordMatchSpans).
  var wanted: seq[string] = @[]
  for t in terms:
    for w in words(t, true): add(wanted, w)
  var
    first: tuple[a, b: int] = (-1, -1)
    startByte = 0
    firstEnd = 0
  if len(wanted) > 0:
    for (a, b) in wordSpans(text):
      let w = normalizeForSearch(substr(text, a, b - 1))
      for t in wanted:
        if startsWith(w, t):
          first = (a, b)
          break
      if first.a >= 0: break
  if first.a >= 0:
    startByte = first.a
    firstEnd = first.b
    var back = 0
    while startByte > 0 and back < before:
      dec(startByte)
      while startByte > 0 and isContByte(text, startByte): dec(startByte)
      inc(back)
    while startByte > 0 and startByte < first.a and text[startByte - 1] notin Whitespace:
      inc(startByte)
    startByte = alignToRuneStart(text, startByte)
  var
    endByte = startByte
    count = 0
  while endByte < len(text) and count < maxRunes:
    discard nextRune(text, endByte)
    inc(count)
  if endByte < len(text):
    var e = endByte
    while e > startByte and text[e - 1] notin Whitespace: dec(e)
    if e > startByte and e >= firstEnd: endByte = e
  result = trimWhitespaces(substr(text, startByte, endByte - 1))
  if startByte > 0: result = mark & result
  if endByte < len(text): result = result & mark

# --- Отпечатки (поиск дубликатов среди сотен тысяч книг) ----------------------------

const
  Fnv64Offset = 0xCBF29CE484222325'u64
  Fnv64Prime = 0x00000100000001B3'u64

func fnv1a64*(data: string; seed: uint64 = Fnv64Offset): uint64 =
  ## Стабильный (не зависит от платформы и версии Nim) 64-битный хэш FNV-1a.
  ## seed позволяет продолжить хэширование (цепочка частей).
  ##
  ## ПРИМЕРЫ
  ##   fnv1a64("") → 0xCBF29CE484222325'u64
  ##   fnv1a64("a") → 0xAF63DC4C8601EC8C'u64
  ##   fnv1a64("b", fnv1a64("a")) == fnv1a64("ab") → true
  result = seed
  for ch in data: result = (result xor uint64(ord(ch))) * Fnv64Prime

func mix64(x: uint64): uint64 =
  ## Служебная: финализатор splitmix64 — «размазывает» биты FNV, чтобы близкие
  ## значения давали далёкие хэши.
  ##
  ## ПРИМЕРЫ
  ##   mix64(0'u64) → 0xE220A8397B1DCDAF'u64
  ##   mix64(1'u64) != mix64(2'u64) → true
  var z = x + 0x9E3779B97F4A7C15'u64
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  result = z xor (z shr 31)

func contentHash*(text: string): uint64 =
  ## Хэш нормализованного потока слов: не зависит от регистра, ё/е, пробелов,
  ## переносов строк и разметки. Совпадение = «тот же текст в другом формате».
  ##
  ## ПРИМЕРЫ
  ##   contentHash("Привет,   мир") == contentHash("привет\nМИР") → true
  ##   contentHash("мир привет") == contentHash("привет мир") → false
  ##   contentHash("") → 0xCBF29CE484222325'u64
  result = Fnv64Offset
  for w in words(text, true):
    result = fnv1a64(w, result)
    result = (result xor 0x20'u64) * Fnv64Prime

func voteBits(weights: var array[64, int]; h: uint64) =
  ## Служебная: голосование simHash — для каждого установленного бита h
  ## счётчик weights растёт на 1, для сброшенного — уменьшается на 1.
  ##
  ## ПРИМЕРЫ
  ##   (var w: array[64, int]; voteBits(w, 5'u64); (w[0], w[1], w[2], w[3])) → (1, -1, 1, -1)
  for bit in 0 ..< 64:
    if testBit(h, bit): inc(weights[bit])
    else: dec(weights[bit])

func simHash64*(text: string; shingle: int = 3; maxWords: int = 0): uint64 =
  ## SimHash по шинглам из shingle подряд идущих слов: близкие по содержанию тексты
  ## дают отпечатки с малым расстоянием Хэмминга. maxWords > 0 ограничивает анализ
  ## началом текста. Пустой текст → 0. Текст короче shingle слов считается одним
  ## шинглом (иначе все короткие тексты имели бы хэш 0). Для поиска дубликатов среди
  ## сотен тысяч книг используйте SimHashIndex.
  ##
  ## ПРИМЕРЫ
  ##   simHash64("") → 0'u64
  ##   simHash64("мама мыла раму") == simHash64("МАМА  мыла\nраму") → true
  ##   simHash64("а б") != simHash64("в г") → true
  ##   hammingDistance(simHash64("мама мыла раму каждый день"), simHash64("мама мыла раму каждый день")) → 0
  var
    weights: array[64, int]
    ring = newSeq[uint64](max(1, shingle))
    count = 0
  for w in words(text, true):
    ring[count mod len(ring)] = mix64(fnv1a64(w))
    inc(count)
    if count >= len(ring):
      var h = 0'u64
      for k in 0 ..< len(ring): h = mix64(h xor ring[(count + k) mod len(ring)])
      voteBits(weights, h)
    if maxWords > 0 and count >= maxWords: break
  if count == 0: return 0
  if count < len(ring):
    var h = 0'u64
    for k in 0 ..< count: h = mix64(h xor ring[k])
    voteBits(weights, h)
  for bit in 0 ..< 64:
    if weights[bit] > 0: result = result or (1'u64 shl uint64(bit))

func hammingDistance*(a, b: uint64): int =
  ## Число различающихся бит двух 64-битных отпечатков.
  ##
  ## ПРИМЕРЫ
  ##   hammingDistance(0'u64, 0'u64) → 0
  ##   hammingDistance(0b1011'u64, 0b0010'u64) → 2
  ##   hammingDistance(0'u64, high(uint64)) → 64
  result = countSetBits(a xor b)

func isNearDuplicate*(a, b: uint64; maxDistance: int = 3): bool =
  ## Для simHash64: расстояние ≤ maxDistance (по умолчанию 3 бита из 64) — практически
  ## один и тот же текст.
  ##
  ## ПРИМЕРЫ
  ##   isNearDuplicate(0'u64, 7'u64) → true
  ##   isNearDuplicate(0'u64, 15'u64) → false
  ##   isNearDuplicate(0'u64, 15'u64, 4) → true
  hammingDistance(a, b) <= maxDistance

func fingerprintHex*(h: uint64): string =
  ## Отпечаток в виде 16 hex-символов (заглавные, с ведущими нулями).
  ##
  ## ПРИМЕРЫ
  ##   fingerprintHex(0'u64) → "0000000000000000"
  ##   fingerprintHex(255'u64) → "00000000000000FF"
  ##   fingerprintHex(high(uint64)) → "FFFFFFFFFFFFFFFF"
  result = toHex(h, 16)

func hashHex*(data: string): string =
  ## 16 hex-символов FNV-1a хэша строки: ASCII-безопасный ключ для пути, названия и
  ## т.п. (терм Xapian «префикс + 16 байт» укладывается в лимит 245 байт).
  ##
  ## ПРИМЕРЫ
  ##   hashHex("") → "CBF29CE484222325"
  ##   hashHex("a") → "AF63DC4C8601EC8C"
  ##   len(hashHex("/любой/длинный/путь/к/книге.fb2")) → 16
  result = fingerprintHex(fnv1a64(data))

type
  SimHashIndex* = object
    ## Индекс для поиска почти-дубликатов среди сотен тысяч отпечатков simHash64
    ## без попарного сравнения. Хэш делится на bands полос; два хэша на расстоянии
    ## ≤ maxDistance < bands всегда совпадают хотя бы в одной полосе (принцип Дирихле).
    maxDistance: int
    bands, width: int
    ids: seq[int]
    hashes: seq[uint64]
    buckets: Table[uint64, seq[int32]]

func newSimHashIndex*(maxDistance: int = 3): SimHashIndex =
  ## Индекс для расстояний Хэмминга 0 .. maxDistance (0 ≤ maxDistance ≤ 15; вне
  ## диапазона значение приводится к границе). Число полос растёт с расстоянием:
  ## 0 → 1, 1–2 → 2, 3–6 → 4, 7–14 → 8, 15 → 16. Типично: newSimHashIndex(3).
  ##
  ## ПРИМЕРЫ
  ##   newSimHashIndex(3).bands → 4
  ##   newSimHashIndex(0).bands → 1
  ##   newSimHashIndex(7).bands → 8
  ##   newSimHashIndex(100).maxDistance → 15
  ##   len(newSimHashIndex()) → 0
  let d = clamp(maxDistance, 0, 15)
  result.maxDistance = d
  result.bands = (if d < 1: 1 elif d < 3: 2 elif d < 7: 4 elif d < 15: 8 else: 16)
  result.width = 64 div result.bands
  result.buckets = initTable[uint64, seq[int32]]()

func len*(ix: SimHashIndex): int =
  ## Число документов в индексе SimHashIndex.
  ##
  ## ПРИМЕРЫ
  ##   (var ix = newSimHashIndex(); addHash(ix, 1, 0'u64); addHash(ix, 2, 1'u64); len(ix)) → 2
  result = len(ix.ids)

func bandKey(ix: SimHashIndex; h: uint64; band: int): uint64 =
  ## Служебная: ключ полосы band отпечатка h — номер полосы в старшем байте, значение
  ## полосы (width бит) в младших.
  ##
  ## ПРИМЕРЫ
  ##   bandKey(newSimHashIndex(3), 0x0001000200030004'u64, 0) → 4'u64
  ##   bandKey(newSimHashIndex(3), 0x0001000200030004'u64, 3) → (3'u64 shl 56) or 1'u64
  let mask = (if ix.width >= 64: high(uint64) else: (1'u64 shl uint64(ix.width)) - 1)
  result = (uint64(band) shl 56) or ((h shr uint64(band * ix.width)) and mask)

func addHash*(ix: var SimHashIndex; id: int; h: uint64) =
  ## Добавляет документ id с отпечатком h. Один и тот же id можно добавлять
  ## несколько раз (например, по частям книги). Память — порядка 40 байт на документ.
  ##
  ## ПРИМЕРЫ
  ##   (var ix = newSimHashIndex(3); addHash(ix, 7, 1'u64); len(ix)) → 1
  let pos = int32(len(ix.ids))
  add(ix.ids, id)
  add(ix.hashes, h)
  for band in 0 ..< ix.bands:
    let key = bandKey(ix, h, band)
    if key in ix.buckets: add(ix.buckets[key], pos)
    else: ix.buckets[key] = @[pos]

func findNear*(ix: SimHashIndex; h: uint64; maxDistance: int = -1): seq[int] =
  ## id всех документов, отпечаток которых отличается от h не более чем на
  ## maxDistance бит (по умолчанию и не более — maxDistance индекса). Сам документ
  ## (если он уже добавлен) тоже попадает в результат — исключайте свой id. Время —
  ## порядка размера корзин, а не числа документов.
  ##
  ## ПРИМЕРЫ
  ##   (var ix = newSimHashIndex(3); addHash(ix, 7, 0x1234'u64); addHash(ix, 8, 0xFFFF0000'u64); findNear(ix, 0x1234'u64 xor 5'u64)) → @[7]
  ##   (var ix = newSimHashIndex(3); addHash(ix, 7, 0x1234'u64); findNear(ix, 0x1234'u64 xor 0xFF'u64)) → newSeq[int]()
  ##   (var ix = newSimHashIndex(3); addHash(ix, 7, 0x1234'u64); findNear(ix, 0x1234'u64 xor 7'u64, 2)) → newSeq[int]()
  ##   (var ix = newSimHashIndex(3); addHash(ix, 7, 0x1234'u64); findNear(ix, 0x1234'u64 xor 7'u64, 3)) → @[7]
  let limit = (if maxDistance < 0: ix.maxDistance else: min(maxDistance, ix.maxDistance))
  var seen = initHashSet[int32]()
  for band in 0 ..< ix.bands:
    let key = bandKey(ix, h, band)
    if key notin ix.buckets: continue
    for pos in ix.buckets[key]:
      if pos in seen: continue
      incl(seen, pos)
      if hammingDistance(h, ix.hashes[pos]) <= limit: add(result, ix.ids[pos])



# =============================================================================
# 5. ФАЙЛЫ, ТИП ФАЙЛА, CRITBIT-ДЕРЕВЬЯ
# =============================================================================

proc writeFileAtomic*(FN, data: string) =
  ## Записывает файл через временный файл (с номером процесса в имени) и
  ## переименование: при сбое оригинал остаётся целым, читатели никогда не видят
  ## наполовину записанный файл. Бросает IOError.
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_a.txt"; writeFileAtomic(fn, "данные"); let s = readFile(fn); removeFile(fn); s) → "данные"
  ##   (let fn = getTempDir() / "tp_doc_b.txt"; writeFile(fn, "старое"); writeFileAtomic(fn, ""); let s = readFile(fn); removeFile(fn); s) → ""
  ##   ⇒ writeFileAtomic("/нет/каталога/x.txt", "a")   бросает IOError
  let tmp = FN & "." & $getCurrentProcessId() & ".tmp"
  try:
    writeFile(tmp, data)
    moveFile(tmp, FN)
  except CatchableError:
    discard tryRemoveFile(tmp)
    raise newException(IOError,
      "writeFileAtomic: не удалось записать «" & FN & "»: " & getCurrentExceptionMsg())

proc write2File*(FN: string; flag: int; VARS: varargs[string, `$`]) =
  ## Записывает значения VARS (любых типов) в файл FN, каждое — отдельной строкой.
  ## flag = 0 — файл перезаписывается, flag = 1 — дозапись в конец. Иное значение
  ## flag — ValueError.
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_c.txt"; write2File(fn, 0, "a", 1, 2.5); write2File(fn, 1, "b"); let s = readFile(fn); removeFile(fn); s) → "a\n1\n2.5\nb\n"
  ##   (let fn = getTempDir() / "tp_doc_d.txt"; write2File(fn, 0, "x"); write2File(fn, 0, "y"); let s = readFile(fn); removeFile(fn); s) → "y\n"
  ##   ⇒ write2File("r.txt", 2, "x")   бросает ValueError
  var mode: FileMode
  case flag
  of 0: mode = fmWrite
  of 1: mode = fmAppend
  else: raise newException(ValueError, "write2File: flag должен быть 0 или 1")
  let F = open(FN, mode)
  defer: close(F)
  for v in VARS: writeLine(F, v)

func getFileExtension*(FN: string): string =
  ## Расширение в нижнем регистре без точки; для составных имён — последнее.
  ## Скрытые файлы («.bashrc») и имена без точки расширения не имеют.
  ##
  ## ПРИМЕРЫ
  ##   getFileExtension("A.TXT") → "txt"
  ##   getFileExtension("a.tar.gz") → "gz"
  ##   getFileExtension("книга.fb2.zip") → "zip"
  ##   getFileExtension("README") → ""
  ##   getFileExtension(".bashrc") → ""
  ##   getFileExtension("a.") → ""
  let ext = splitFile(FN).ext
  result = (if len(ext) > 1: toLowerAscii(ext[1 .. ^1]) else: "")

func isDocument*(FN: string; exts: seq[string] = CoreDocs): bool =
  ## true, если РАСШИРЕНИЕ имени файла входит в exts (по умолчанию CoreDocs: pdf, djv,
  ## djvu, fb2). Содержимое не читается; для надёжного определения — getFileType.
  ##
  ## ПРИМЕРЫ
  ##   isDocument("a.PDF") → true
  ##   isDocument("a.txt") → false
  ##   isDocument("a.txt", @["txt"]) → true
  ##   isDocument("README") → false
  getFileExtension(FN) in exts

func isBookFile*(FN: string): bool =
  ## Файл похож на книгу: расширение из BookExts (включая «.fb2.zip» — по «zip»).
  ##
  ## ПРИМЕРЫ
  ##   isBookFile("x.FB2") → true
  ##   isBookFile("книга.fb2.zip") → true
  ##   isBookFile("x.exe") → false
  ##   isBookFile("README") → false
  getFileExtension(FN) in BookExts

func titleFromFileName*(FN: string): string =
  ## Название книги по имени файла: без каталога, без расширений-форматов (в т.ч.
  ## двойных «.fb2.zip»), «_» → пробел, пробелы сжаты. Точки внутри названия
  ## («Л.Н.») сохраняются.
  ##
  ## ПРИМЕРЫ
  ##   titleFromFileName("/lib/Толстой_Л.Н._-_Война_и_мир.FB2.zip") → "Толстой Л.Н. - Война и мир"
  ##   titleFromFileName("book.fb2.zip") → "book"
  ##   titleFromFileName("a.b.txt") → "a.b"
  ##   titleFromFileName("a__b.pdf") → "a b"
  ##   titleFromFileName("") → ""
  var name = extractFilename(FN)
  while true:
    let (_, base, ext) = splitFile(name)
    if len(ext) > 1 and (toLowerAscii(substr(ext, 1)) in BookExts): name = base
    else: break
  result = trimWhitespaces(replace(name, '_', ' '))
  if len(result) == 0: result = extractFilename(FN)

func bytesToString*(buf: openArray[byte]): string =
  ## Копия байтов буфера в виде строки.
  ##
  ## ПРИМЕРЫ
  ##   bytesToString([byte(72), 105]) → "Hi"
  ##   bytesToString(newSeq[byte]()) → ""
  result = newString(len(buf))
  for i, el in buf: result[i] = char(el)

func isThisInArray*(str: string; A: openArray[byte]): bool =
  ## true, если str встречается как последовательность байт в A. Пустая str входит
  ## в любой массив. Без копирования массива.
  ##
  ## ПРИМЕРЫ
  ##   isThisInArray("bc", [byte(97), 98, 99]) → true
  ##   isThisInArray("abc", [byte(97), 98]) → false
  ##   isThisInArray("", [byte(1)]) → true
  ##   isThisInArray("a", newSeq[byte]()) → false
  if len(str) == 0: return true
  for i in 0 .. len(A) - len(str):
    var same = true
    for k in 0 ..< len(str):
      if A[i + k] != byte(ord(str[k])):
        same = false
        break
    if same: return true

proc readHead*(FN: string; maxBytes: int): string =
  ## Первые не более maxBytes байт файла (может оборвать символ UTF-8). Бросает
  ## IOError, если файл не открылся. maxBytes ≤ 0 → "".
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_e.txt"; writeFile(fn, "абвгд"); let h = readHead(fn, 5); removeFile(fn); len(h)) → 5
  ##   (let fn = getTempDir() / "tp_doc_f.txt"; writeFile(fn, "abc"); let h = readHead(fn, 100); removeFile(fn); h) → "abc"
  ##   (let fn = getTempDir() / "tp_doc_g.txt"; writeFile(fn, "abc"); let h = readHead(fn, 0); removeFile(fn); h) → ""
  let F = open(FN, fmRead)
  defer: close(F)
  if maxBytes <= 0: return ""
  result = newString(maxBytes)
  let got = readBuffer(F, addr result[0], maxBytes)
  setLen(result, got)

proc zipIsSane(FN: string): bool =
  ## Служебная: все смещения оглавления ZIP лежат внутри файла. zippy этого не
  ## проверяет и на повреждённом архиве читает за границей отображённой памяти:
  ## такое падение перехватить нельзя. ZIP64 не проверяется (пропускается).
  var f: File
  if not open(f, FN): return false
  defer: close(f)
  let size = getFileSize(f)
  if size < 22: return false
  proc read(at: int64; n: int): string =
    if at < 0 or n <= 0 or at + n > size: return ""
    result = newString(n)
    setFilePos(f, at)
    if readBuffer(f, addr result[0], n) != n: result = ""
  proc num(s: string; at, n: int): int64 =
    for k in countdown(n - 1, 0):
      result = (result shl 8) or ord(s[at + k])
  # zippy ищет последнюю подпись конца оглавления, начиная с конца файла.
  let
    tailLen = int(min(size, 65536 + 22))
    tail = read(size - tailLen, tailLen)
  var at = len(tail) - 22
  while at >= 0 and substr(tail, at, at + 3) != "PK\x05\x06": dec(at)
  if at < 0: return false
  let eocd = size - tailLen + at
  if read(eocd - 20, 4) == "PK\x06\x07": return true
  let
    entries = int(num(tail, at + 10, 2))
    cdSize = num(tail, at + 12, 4)
    start = eocd - cdSize
    shift = start - num(tail, at + 16, 4)   # данные перед архивом
  if entries == 0: return cdSize == 0
  if start < 0 or shift < 0 or cdSize > 64 shl 20: return false
  let dir = read(start, int(cdSize))
  if len(dir) == 0 or count(dir, "PK\x01\x02") != entries: return false
  var p = 0
  for _ in 1 .. entries:
    if p + 46 > len(dir) or substr(dir, p, p + 3) != "PK\x01\x02": return false
    let
      packed = num(dir, p + 20, 4)
      offset = num(dir, p + 42, 4) + shift
      local = read(offset, 30)
    if len(local) == 0 or substr(local, 0, 3) != "PK\x03\x04": return false
    if offset + 30 + num(local, 26, 2) + num(local, 28, 2) + packed > size:
      return false
    inc(p, 46 + int(num(dir, p + 28, 2) + num(dir, p + 30, 2) + num(dir, p + 32, 2)))
  result = p == len(dir)

proc openCheckedZip(FN: string): ZipArchiveReader =
  ## Служебная: openZipArchive с предварительной проверкой структуры.
  if not zipIsSane(FN):
    raise newException(TextError, "повреждённый ZIP-архив: «" & FN & "»")
  result = openZipArchive(FN)

proc classifyZip(FN: string): string =
  ## Служебная: уточняет тип ZIP-контейнера по именам записей: "docx" (word/document.xml),
  ## "epub" (META-INF/container.xml), "odt" (content.xml + mimetype
  ## opendocument.text), иначе "zip". Нечитаемый архив — тоже "zip".
  ##
  ## ПРИМЕРЫ
  ##   ⇒ classifyZip("отчёт.docx")        "docx"
  ##   ⇒ classifyZip("книга.epub")        "epub"
  ##   ⇒ classifyZip("книга.fb2.zip")     "zip"
  var reader: ZipArchiveReader
  try:
    reader = openCheckedZip(FN)
  except CatchableError:
    return "zip"
  defer: close(reader)
  var
    names = initHashSet[string]()
    count = 0
  for p in walkFiles(reader):
    incl(names, toLowerAscii(p))
    inc(count)
    if count > 5000: break
  if "word/document.xml" in names: return "docx"
  if "xl/workbook.xml" in names: return "xlsx"
  if "ppt/presentation.xml" in names: return "pptx"
  if "meta-inf/container.xml" in names: return "epub"
  if "content.xml" in names and "mimetype" in names:
    try:
      let mime = extractFile(reader, "mimetype")
      if "opendocument.text" in mime: return "odt"
      if "opendocument.spreadsheet" in mime: return "ods"
      if "opendocument.presentation" in mime: return "odp"
    except CatchableError:
      discard
  result = "zip"

# --- Контейнер OLE2 (основа DOC, XLS, PPT) -------------------------------------------
#
# OLE2 (Compound File Binary) — «файловая система в файле»:
#   • файл поделён на секторы (512 или 4096 байт); сектор n лежит по смещению
#     (n + 1) * размер_сектора;
#   • FAT — массив «следующий сектор»: fat[n] продолжает цепочку после сектора n;
#   • каталог — цепочка секторов из записей по 128 байт: хранилища (папки) и потоки
#     (файлы); соседи по папке связаны в двоичное дерево (left / right);
#   • короткие потоки (меньше cutoff байт) лежат в «мини-потоке» корня секторами
#     по 64 байта со своей таблицей miniFAT.
# Сектора читаются с диска по требованию: определение типа не грузит файл целиком.

type
  OleEntry = object
    ## Запись каталога OLE2.
    name: string               ## имя (из UTF-16LE берутся только ASCII-символы)
    kind: int                  ## 1 — хранилище, 2 — поток, 5 — корень
    left, right, child: int    ## номера записей: соседи в дереве и первый потомок
    start, size: int           ## первый сектор и длина потока в байтах

  OleFile = object
    ## Открытый контейнер OLE2. Закрывается close.
    f: File
    size: int                  ## размер файла
    sector: int                ## размер сектора
    cutoff: int                ## потоки короче лежат в мини-потоке
    fat, miniFat: seq[int]     ## таблицы цепочек секторов
    entries: seq[OleEntry]     ## весь каталог; entries[0] — корень
    top: seq[int]              ## записи верхнего уровня (не вложенные объекты)

proc le(s: string; at, n: int): int =
  ## Служебная: целое little-endian из n байтов; выход за границу — 0.
  ##
  ## ПРИМЕРЫ
  ##   le("\x01\x02\x03", 0, 2) → 513
  ##   le("\x01\x02\x03", 2, 2) → 0
  if at < 0 or at + n > len(s): return 0
  for k in countdown(n - 1, 0):
    result = (result shl 8) or ord(s[at + k])

proc close(o: var OleFile) =
  ## Служебная: закрывает файл контейнера.
  if o.f != nil:
    close(o.f)
    o.f = nil

proc oleSector(o: OleFile; n: int): string =
  ## Служебная: содержимое сектора n ("" — за пределами файла).
  if n < 0 or n >= o.size div o.sector: return ""
  let at = (n + 1) * o.sector
  if at >= o.size: return ""
  result = newString(min(o.sector, o.size - at))
  setFilePos(o.f, at)
  if readBuffer(o.f, addr result[0], len(result)) != len(result): result = ""

proc oleChain(o: OleFile; start: int; limit: int = high(int)): string =
  ## Служебная: склеивает цепочку секторов, начиная с start, не длиннее примерно
  ## limit байт. Число шагов ограничено — зацикленная FAT не вешает разбор.
  let total = o.size div o.sector + 1
  var
    n = start
    steps = 0
  while n >= 0 and n < len(o.fat) and steps <= total and len(result) < limit:
    add(result, oleSector(o, n))
    n = o.fat[n]
    inc(steps)

func oleChildren(o: OleFile; parent: int): seq[int] =
  ## Служебная: записи, лежащие прямо в хранилище parent (обход дерева соседей;
  ## повторные посещения отсекаются — зацикленный каталог безопасен).
  var
    stack = @[o.entries[parent].child]
    seen = initHashSet[int]()
  while len(stack) > 0:
    let id = pop(stack)
    if id <= 0 or id >= len(o.entries) or id in seen: continue
    incl(seen, id)
    add(result, id)
    add(stack, o.entries[id].left)
    add(stack, o.entries[id].right)

proc openOle(FN: string): OleFile =
  ## Служебная: открывает контейнер и читает FAT и каталог. Бросает TextError.
  if not open(result.f, FN):
    raise newException(TextError, "не удалось открыть «" & FN & "»")
  result.size = int(getFileSize(result.f))
  var head = newString(512)
  if result.size < 512 or readBuffer(result.f, addr head[0], 512) != 512 or
      not startsWith(head, "\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1"):
    close(result)
    raise newException(TextError, "не контейнер OLE2: «" & FN & "»")
  result.sector = 1 shl clamp(le(head, 30, 2), 9, 12)
  result.cutoff = le(head, 56, 4)
  let total = result.size div result.sector + 1
  # Номера секторов самой FAT: 109 — в заголовке, остальные — в цепочке DIFAT.
  var
    fatSectors: seq[int] = @[]
    difat = le(head, 68, 4)
  for i in 0 ..< 109: add(fatSectors, le(head, 76 + i * 4, 4))
  for _ in 0 ..< min(le(head, 72, 4), total):
    let s = oleSector(result, difat)
    if len(s) < result.sector: break
    for i in 0 ..< result.sector div 4 - 1: add(fatSectors, le(s, i * 4, 4))
    difat = le(s, result.sector - 4, 4)
  for i in 0 ..< min(min(le(head, 44, 4), len(fatSectors)), total):
    let s = oleSector(result, fatSectors[i])
    for k in 0 ..< result.sector div 4: add(result.fat, le(s, k * 4, 4))
  let mf = oleChain(result, le(head, 60, 4))
  for k in 0 ..< len(mf) div 4: add(result.miniFat, le(mf, k * 4, 4))
  let dir = oleChain(result, le(head, 48, 4))
  var at = 0
  while at + 128 <= len(dir):
    var e = OleEntry(kind: le(dir, at + 66, 1), left: le(dir, at + 68, 4),
                     right: le(dir, at + 72, 4), child: le(dir, at + 76, 4),
                     start: le(dir, at + 116, 4), size: le(dir, at + 120, 4))
    for k in 0 ..< clamp(le(dir, at + 64, 2) div 2 - 1, 0, 31):
      add(e.name, dir[at + k * 2])
    add(result.entries, e)
    inc(at, 128)
  if len(result.entries) > 0: result.top = oleChildren(result, 0)

proc oleFind(o: OleFile; name: string): int =
  ## Служебная: номер потока name или -1. Сначала ищется в корне (чтобы не принять
  ## вложенный объект за сам документ); если дерево каталога испорчено — где угодно.
  ## Регистр не важен: так сравнивает имена и сам формат OLE2.
  for id in o.top:
    if o.entries[id].kind == 2 and cmpIgnoreCase(o.entries[id].name, name) == 0: return id
  if len(o.top) == 0:
    for id in 1 ..< len(o.entries):
      if o.entries[id].kind == 2 and cmpIgnoreCase(o.entries[id].name, name) == 0: return id
  result = -1

proc oleData(o: OleFile; id: int): string =
  ## Служебная: содержимое потока по номеру записи каталога ("" при id < 0).
  if id < 0: return
  let
    e = o.entries[id]
    length = min(e.size, o.size)
  if length >= o.cutoff:
    result = oleChain(o, e.start, length)
  else:
    let mini = oleChain(o, o.entries[0].start)
    var
      n = e.start
      steps = 0
    while n >= 0 and n < len(o.miniFat) and steps <= len(mini) div 64 and
        len(result) < length:
      add(result, substr(mini, n * 64, n * 64 + 63))
      n = o.miniFat[n]
      inc(steps)
  setLen(result, min(len(result), length))

proc oleStream(o: OleFile; name: string): string =
  ## Служебная: содержимое потока name или "", если его нет.
  oleData(o, oleFind(o, name))

proc oleSubStream(o: OleFile; storage, name: string): string =
  ## Служебная: поток name из хранилища storage, лежащего в корне, или "".
  for id in o.top:
    if o.entries[id].kind != 1 or cmpIgnoreCase(o.entries[id].name, storage) != 0: continue
    for sub in oleChildren(o, id):
      if o.entries[sub].kind == 2 and cmpIgnoreCase(o.entries[sub].name, name) == 0:
        return oleData(o, sub)

proc classifyOle(FN: string): string =
  ## Служебная: уточняет тип контейнера OLE2 по потокам ВЕРХНЕГО уровня: "doc",
  ## "ppt" или "xls"; неизвестное или повреждённое содержимое — "doc", как и прежде.
  ##
  ## ПРИМЕРЫ
  ##   classifyOle("/нет/такого.doc") → "doc"
  var o: OleFile
  try:
    o = openOle(FN)
  except CatchableError:
    return "doc"
  defer: close(o)
  if oleFind(o, "WordDocument") >= 0: return "doc"
  if oleFind(o, "PowerPoint Document") >= 0: return "ppt"
  if oleFind(o, "Workbook") >= 0 or oleFind(o, "Book") >= 0: return "xls"
  result = "doc"

func sniffTextKind*(head: string): string =
  ## Тип по началу данных: "fb2" "html" "xml" "txt"; "unknown" — если есть NUL-байты
  ## (бинарные данные). UTF-16 (с BOM или без) — "txt".
  ##
  ## ПРИМЕРЫ
  ##   sniffTextKind("<?xml version=\"1.0\"?><FictionBook>") → "fb2"
  ##   sniffTextKind("<!DOCTYPE html><p>") → "html"
  ##   sniffTextKind("\xEF\xBB\xBF<html>") → "html"
  ##   sniffTextKind("<?xml version=\"1.0\"?><a/>") → "xml"
  ##   sniffTextKind("Просто текст") → "txt"
  ##   sniffTextKind("\xFF\xFEa\x00") → "txt"
  ##   sniffTextKind("a\x00b\x00c\x00d\x00") → "txt"
  ##   sniffTextKind("a\x00\x01") → "unknown"
  ##   sniffTextKind("") → "txt"
  var text = head
  if startsWith(text, "\xFF\xFE") or startsWith(text, "\xFE\xFF"): return "txt"
  if startsWith(text, "\xEF\xBB\xBF"): text = text[3 .. ^1]
  if looksLikeUtf16(text) != 0: return "txt"
  if find(text, '\0') >= 0: return "unknown"
  let lo = toLowerAscii(text)
  if find(lo, "<fictionbook") >= 0: return "fb2"
  if find(lo, "<html") >= 0 or find(lo, "<!doctype html") >= 0: return "html"
  if startsWith(strip(lo, trailing = false), "<?xml"): return "xml"
  result = "txt"

proc getFileType*(FN: string): string =
  ## Определяет тип файла ПО СОДЕРЖИМОМУ (расширение игнорируется). Результат: "pdf"
  ## "djvu" "doc" "docx" "odt" "xls" "xlsx" "ods" "ppt" "pptx" "odp" "epub" "zip"
  ## "gzip" "rtf" "fb2" "html" "xml" "txt"
  ## "unknown". ZIP-контейнеры уточняются по именам внутренних файлов; "txt" — текст
  ## без NUL-байтов (или UTF-16); "unknown" — бинарные данные, пустой или нечитаемый файл.
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_h.bin"; writeFile(fn, "%PDF-1.4\nxx"); let t = getFileType(fn); removeFile(fn); t) → "pdf"
  ##   (let fn = getTempDir() / "tp_doc_i.bin"; writeFile(fn, "AT&TFORM\x00\x00"); let t = getFileType(fn); removeFile(fn); t) → "djvu"
  ##   (let fn = getTempDir() / "tp_doc_j.bin"; writeFile(fn, "{\\rtf1\\ansi"); let t = getFileType(fn); removeFile(fn); t) → "rtf"
  ##   (let fn = getTempDir() / "tp_doc_k.bin"; writeFile(fn, "<FictionBook>"); let t = getFileType(fn); removeFile(fn); t) → "fb2"
  ##   (let fn = getTempDir() / "tp_doc_l.fb2"; writeFile(fn, "Привет"); let t = getFileType(fn); removeFile(fn); t) → "txt"
  ##   (let fn = getTempDir() / "tp_doc_m.txt"; writeFile(fn, "\x00\x01\x02"); let t = getFileType(fn); removeFile(fn); t) → "unknown"
  ##   (let fn = getTempDir() / "tp_doc_n.txt"; writeFile(fn, ""); let t = getFileType(fn); removeFile(fn); t) → "unknown"
  ##   getFileType("/нет/такого/файла") → "unknown"
  var head: string
  try:
    head = readHead(FN, 4096)
  except CatchableError:
    return "unknown"
  if len(head) == 0: return "unknown"
  if find(head, "%PDF-", 0, min(len(head), 1024) - 1) >= 0: return "pdf"
  if startsWith(head, "AT&TFORM"): return "djvu"
  if startsWith(head, "\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1"): return classifyOle(FN)
  if startsWith(head, "PK\x03\x04") or startsWith(head, "PK\x05\x06"): return classifyZip(FN)
  if startsWith(head, "\x1F\x8B"): return "gzip"
  if startsWith(head, "{\\rtf"): return "rtf"
  if startsWith(head, "\xFF\xFE") or startsWith(head, "\xFE\xFF"): return "txt"
  result = sniffTextKind(head)



# --- CritBit-деревья -------------------------------------------------------------------

func flatField(s: string): string =
  ## Служебная: заменяет TAB, CR и LF на пробел — иначе строка файла «ключ TAB значение» ломается.
  ##
  ## ПРИМЕРЫ
  ##   flatField("a\tb\nc\r") → "a b c "
  ##   flatField("без изменений") → "без изменений"
  ##   flatField("") → ""
  result = s
  for ch in mitems(result):
    if ch in {'\t', '\r', '\n'}: ch = ' '

proc saveCBTtoFile*[T](dict: CritBitTree[T]; FN: string) =
  ## Сохраняет CritBit-дерево в текстовый файл: строка = «ключ TAB значение» (ключи по
  ## возрастанию). Значения: string, числа (через $), seq (через ", "). TAB и переводы
  ## строк внутри ключей и значений заменяются пробелом. Пустое дерево даёт пустой
  ## файл. Запись атомарная. Чтение — loadCBTfromFile.
  ##
  ## ПРИМЕРЫ
  ##   (var t: CritBitTree[int]; t["б"] = 2; t["а"] = 1; let fn = getTempDir() / "tp_doc_o.tsv"; saveCBTtoFile(t, fn); let s = readFile(fn); removeFile(fn); s) → "а\t1\nб\t2\n"
  ##   (var t: CritBitTree[seq[int]]; t["k"] = @[1, 2]; let fn = getTempDir() / "tp_doc_p.tsv"; saveCBTtoFile(t, fn); let s = readFile(fn); removeFile(fn); s) → "k\t1, 2\n"
  ##   (var t: CritBitTree[string]; t["a\tb"] = "x\ny"; let fn = getTempDir() / "tp_doc_q.tsv"; saveCBTtoFile(t, fn); let s = readFile(fn); removeFile(fn); s) → "a b\tx y\n"
  ##   (var t: CritBitTree[int]; let fn = getTempDir() / "tp_doc_r.tsv"; saveCBTtoFile(t, fn); let s = readFile(fn); removeFile(fn); s) → ""
  var buf = newStringOfCap(len(dict) * 24)
  for key, val in pairs(dict):
    add(buf, flatField(key))
    add(buf, '\t')
    when T is seq:
      add(buf, flatField(join(mapIt(val, $it), ", ")))
    else:
      add(buf, flatField($val))
    add(buf, '\n')
  writeFileAtomic(FN, buf)

proc loadCBTfromFile*[T: SomeNumber | string](FN: string): CritBitTree[T] =
  ## Загружает дерево из файла saveCBTtoFile (значения string или числа; seq не
  ## поддерживается). Ключ отделяется от значения первым TAB, а при его отсутствии —
  ## первым пробелом (старый формат; тогда ключ не может содержать пробелов).
  ## Пустые, битые и непреобразуемые строки пропускаются; повтор ключа — последнее значение.
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_s.tsv"; writeFile(fn, "а\t1\nб\t2\nбитая\tx\n\nбез_значения\n"); let t = loadCBTfromFile[int](fn); removeFile(fn); (len(t), t["б"])) → (2, 2)
  ##   (let fn = getTempDir() / "tp_doc_t.tsv"; writeFile(fn, "старый 5\n"); let t = loadCBTfromFile[int](fn); removeFile(fn); (len(t), t["старый"])) → (1, 5)
  ##   (let fn = getTempDir() / "tp_doc_u.tsv"; writeFile(fn, "k\t1.5\n"); let t = loadCBTfromFile[float](fn); removeFile(fn); t["k"]) → 1.5
  ##   (let fn = getTempDir() / "tp_doc_v.tsv"; writeFile(fn, "k\tтекст с пробелами\n"); let t = loadCBTfromFile[string](fn); removeFile(fn); t["k"]) → "текст с пробелами"
  for line in lines(FN):
    if len(strip(line)) == 0: continue
    var sep = find(line, '\t')
    if sep < 0: sep = find(line, ' ')
    if sep <= 0: continue
    let
      key = line[0 ..< sep]
      valStr = strip(line[sep + 1 .. ^1])
    if len(valStr) == 0: continue
    try:
      when T is SomeFloat: result[key] = T(parseFloat(valStr))
      elif T is SomeInteger: result[key] = T(parseInt(valStr))
      else: result[key] = valStr
    except ValueError:
      discard

func getNumsAtStringEnd*[T: SomeNumber](S: string): seq[T] =
  ## Числа из хвоста строки (разделитель — пробелы); поиск идёт справа налево до
  ## первого не-числа. Тип T — целый или вещественный.
  ##
  ## ПРИМЕРЫ
  ##   getNumsAtStringEnd[int]("Book_1 42 17") → @[42, 17]
  ##   getNumsAtStringEnd[float]("item 3.14") → @[3.14]
  ##   getNumsAtStringEnd[int]("1 2 3") → @[1, 2, 3]
  ##   len(getNumsAtStringEnd[int]("nodigits")) → 0
  ##   len(getNumsAtStringEnd[int]("")) → 0
  let tokens = split(S)
  var i = high(tokens)
  while i >= 0:
    if len(tokens[i]) > 0:
      try:
        when T is SomeFloat: add(result, T(parseFloat(tokens[i])))
        else: add(result, T(parseInt(tokens[i])))
      except ValueError:
        break
    dec(i)
  reverse(result)

# --- Таблицы частот на диске ---------------------------------------------------------

proc saveFreqs*(freq: WordFreq; FN: string; minCount: int = 1) =
  ## Сохраняет частоты в TSV «слово TAB число» (по убыванию частоты, при равенстве —
  ## по алфавиту); слова с частотой < minCount не пишутся. Запись атомарная.
  ##
  ## ПРИМЕРЫ
  ##   (var f: WordFreq; countWordFreqs(f, "б а б"); let fn = getTempDir() / "tp_doc_w.tsv"; saveFreqs(f, fn); let s = readFile(fn); removeFile(fn); s) → "б\t2\nа\t1\n"
  ##   (var f: WordFreq; countWordFreqs(f, "б а б"); let fn = getTempDir() / "tp_doc_x.tsv"; saveFreqs(f, fn, 2); let s = readFile(fn); removeFile(fn); s) → "б\t2\n"
  var buf = newStringOfCap(len(freq) * 16)
  for (w, c) in topWords(freq, -1):
    if c < minCount: break
    add(buf, w)
    add(buf, '\t')
    add(buf, $c)
    add(buf, '\n')
  writeFileAtomic(FN, buf)

proc loadFreqs*(FN: string): WordFreq =
  ## Читает файл saveFreqs; повторяющиеся слова суммируются, битые строки пропускаются.
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_y.tsv"; writeFile(fn, "а\t1\nа\t2\nбез табуляции\nб\tx\n"); let f = loadFreqs(fn); removeFile(fn); (len(f), f["а"])) → (1, 3)
  result = initCountTable[string]()
  for line in lines(FN):
    let sep = find(line, '\t')
    if sep <= 0: continue
    try:
      inc(result, line[0 ..< sep], parseInt(strip(line[sep + 1 .. ^1])))
    except ValueError:
      discard



# =============================================================================
# 6. ЧТЕНИЕ ДОКУМЕНТОВ
# =============================================================================
# Общие правила читателей:
#   • результат — UTF-8, абзацы разделены пустой строкой (normalizeParagraphs);
#   • картинки, скрипты, стили, колонтитулы и метаданные в текст не попадают;
#   • ошибки — TextError / UnsupportedFormatError.

func localName(tagName: string): string =
  ## Служебная: имя тега без префикса пространства имён.
  ##
  ## ПРИМЕРЫ
  ##   localName("dc:title") → "title"
  ##   localName("p") → "p"
  ##   localName("a:b:c") → "c"
  ##   localName("") → ""
  let k = rfind(tagName, ':')
  result = (if k >= 0: tagName[k + 1 .. ^1] else: tagName)

proc findByLocal(node: XmlNode; name: string; acc: var seq[XmlNode]) =
  ## Служебная: рекурсивный поиск элементов по локальному имени (префикс не важен);
  ## найденные дописываются в acc. nil-узел допустим.
  ##
  ## ПРИМЕРЫ
  ##   (var acc: seq[XmlNode] = @[]; findByLocal(parseXml("<a><dc:title>X</dc:title><b><title>Y</title></b></a>"), "title", acc); len(acc)) → 2
  ##   (var acc: seq[XmlNode] = @[]; findByLocal(XmlNode(nil), "title", acc); len(acc)) → 0
  if node == nil: return
  for ch in items(node):
    if kind(ch) != xnElement: continue
    if localName(tag(ch)) == name: add(acc, ch)
    findByLocal(ch, name, acc)

func directChildren(node: XmlNode; tagName: string): seq[XmlNode] =
  ## Служебная: прямые потомки-элементы node с тегом tagName (без рекурсии).
  ##
  ## ПРИМЕРЫ
  ##   len(directChildren(parseXml("<a><b/><b/><c><b/></c></a>"), "b")) → 2
  ##   len(directChildren(XmlNode(nil), "b")) → 0
  if node == nil: return
  for ch in items(node):
    if kind(ch) == xnElement and tag(ch) == tagName: add(result, ch)

func attrOf(node: XmlNode; name: string): string =
  ## Служебная: значение атрибута, безопасное для nil-узла и отсутствующего атрибута ("").
  ##
  ## ПРИМЕРЫ
  ##   attrOf(parseXml("<a x=\"1\"/>"), "x") → "1"
  ##   attrOf(parseXml("<a x=\"1\"/>"), "y") → ""
  ##   attrOf(XmlNode(nil), "x") → ""
  if node == nil: return ""
  result = attr(node, name)

func firstChild(node: XmlNode; tagName: string): XmlNode =
  ## Служебная: первый прямой потомок-элемент с тегом tagName либо nil.
  ##
  ## ПРИМЕРЫ
  ##   innerText(firstChild(parseXml("<a><b>1</b><b>2</b></a>"), "b")) → "1"
  ##   firstChild(parseXml("<a/>"), "b") == nil → true
  ##   firstChild(XmlNode(nil), "b") == nil → true
  if node == nil: return nil
  for ch in items(node):
    if kind(ch) == xnElement and tag(ch) == tagName: return ch
  result = nil

proc openZip(FN, who: string): ZipArchiveReader =
  ## Служебная: открывает ZIP; любая ошибка превращается в TextError с именем
  ## вызывающей функции (who) и файла.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ openZip("книга.epub", "readEpub")    ZipArchiveReader
  ##   ⇒ openZip("не_архив.txt", "readEpub")  бросает TextError: «readEpub: не удалось открыть…»
  try:
    result = openCheckedZip(FN)
  except CatchableError:
    raise newException(TextError,
      who & ": не удалось открыть «" & FN & "»: " & getCurrentExceptionMsg())

proc zipPaths(reader: ZipArchiveReader): seq[string] =
  ## Служебная: пути всех файлов архива в порядке записи.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ zipPaths(reader)    @["mimetype", "META-INF/container.xml", "OEBPS/content.opf"]
  for p in walkFiles(reader): add(result, p)

proc zipEntry(reader: ZipArchiveReader; path: string): string =
  ## Служебная: распакованная запись архива. Ошибки zippy (повреждённые сжатые
  ## данные) превращаются в TextError — как обещают все читатели.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ zipEntry(reader, "word/document.xml")    "<?xml …"
  try:
    result = extractFile(reader, path)
  except ZippyError:
    raise newException(TextError,
      "повреждённая запись «" & path & "» в архиве: " & getCurrentExceptionMsg())

proc zipFind(reader: ZipArchiveReader; paths: seq[string]; name: string): string =
  ## Служебная: путь записи архива без учёта регистра либо "" (имена в EPUB/DOCX
  ## в реальных файлах нередко отличаются регистром от стандарта).
  ##
  ## ПРИМЕРЫ
  ##   ⇒ zipFind(reader, paths, "word/document.xml")    "Word/Document.xml"
  ##   ⇒ zipFind(reader, paths, "нет/такого")           ""
  let low = toLowerAscii(name)
  for p in paths:
    if toLowerAscii(p) == low: return p
  result = ""

# --- HTML / XHTML ------------------------------------------------------------------------

const
  BlockTags = ["address", "article", "aside", "blockquote", "caption", "dd", "details",
               "div", "dl", "dt", "figcaption", "figure", "footer", "h1", "h2", "h3",
               "h4", "h5", "h6", "header", "li", "main", "ol", "p", "pre", "section",
               "summary", "table", "tbody", "td", "tfoot", "th", "thead", "tr", "ul"]
    ## Блочные теги: текст до и после них начинается с новой строки.

  HtmlSkipTags = ["img", "image", "svg", "video", "audio", "canvas", "picture",
                  "source", "script", "style", "head", "meta", "link", "noscript"]

func collapseHtmlWs(s: string): string =
  ## Служебная: как браузер — любая серия пробельных символов (включая переводы строк
  ## внутри исходного кода страницы) → один пробел.
  ##
  ## ПРИМЕРЫ
  ##   collapseHtmlWs("a \n\t b") → "a b"
  ##   collapseHtmlWs("  a") → " a"
  ##   collapseHtmlWs("") → ""
  result = newStringOfCap(len(s))
  var prevWs = false
  for c in s:
    if c in Whitespace:
      if not prevWs: add(result, ' ')
      prevWs = true
    else:
      add(result, c)
      prevWs = false

proc collectHtmlText(node: XmlNode; buf: var string; inPre: bool = false) =
  ## Служебная: собирает текст поддерева в buf: блочные теги — с новой строки (в начале буфера
  ## переноса нет),
  ## <br> → перенос, <hr> → пустая строка, <pre> сохраняет пробелы, картинки,
  ## скрипты и стили пропускаются.
  ##
  ## ПРИМЕРЫ
  ##   (var b = ""; collectHtmlText(parseXml("<p>A  B<br/>C</p>"), b); b) → "A B\nC\n"
  ##   (var b = ""; collectHtmlText(parseXml("<p>x<script>y()</script>z</p>"), b); b) → "xz\n"
  ##   (var b = ""; collectHtmlText(parseXml("<pre>a\n  b</pre>"), b); b) → "a\n  b\n"
  if node == nil: return
  case kind(node)
  of xnText:
    add(buf, (if inPre: text(node) else: collapseHtmlWs(text(node))))
  of xnElement:
    let name = toLowerAscii(tag(node))
    if name == "br":
      add(buf, '\n')
      return
    if name == "hr":
      add(buf, "\n\n")
      return
    if name in HtmlSkipTags: return
    let isBlock = name in BlockTags
    if isBlock and len(buf) > 0 and buf[^1] != '\n': add(buf, '\n')
    for ch in items(node): collectHtmlText(ch, buf, inPre or name == "pre")
    if isBlock: add(buf, '\n')
  of xnCData:
    add(buf, text(node))
  else:
    # xnComment, xnEntity и пр.: потомков нет, а items() на них — AssertionDefect.
    discard

proc htmlToText*(html: string): string =
  ## Текст из HTML/XHTML-страницы (толерантный разбор с учётом кодировки страницы):
  ## блочные теги → абзацы, <br> → перенос, скрипты/стили/картинки отбрасываются,
  ## сущности декодируются. Для быстрого удаления разметки без построения дерева
  ## есть stripTags.
  ##
  ## ПРИМЕРЫ
  ##   htmlToText("<html><head><title>T</title><style>p{}</style></head><body><p>Привет<br/>мир</p><script>x()</script><p>a&nbsp;&amp;&#1078;</p></body></html>") → "Привет\n\nмир\n\na &ж"
  ##   htmlToText("просто текст") → "просто текст"
  ##   htmlToText("a&nbsp;b c") → "a b c"
  ##   htmlToText("<ul><li>один</li><li>два</li></ul>") → "один\n\nдва"
  ##   htmlToText("") → ""
  var root: XmlNode
  let src = decodeXmlBytes(html)
  try:
    root = parseHtml(src)
  except CatchableError:
    try:
      root = parseXml(src)
    except CatchableError:
      return ""
  let bodies = (if root.kind == xnElement: findAll(root, "body") else: @[])
  var buf = newStringOfCap(max(len(src) div 2, 256))
  collectHtmlText((if len(bodies) > 0: bodies[0] else: root), buf)
  result = normalizeParagraphs(replace(buf, "\xC2\xA0", " "))

func stripTags*(html: string): string =
  ## Быстрое удаление разметки без построения дерева (в отличие от htmlToText):
  ## комментарии, <script>, <style>, <!DOCTYPE>, <?xml?> отбрасываются; блочные теги
  ## и <br> дают перевод строки, строчные (<b>, <i>, <a>) — ничего, поэтому
  ## «сло<b>во</b>» остаётся словом. Сущности декодируются (unescapeHtml); одиночный
  ## «<» вне тега сохраняется; «>» внутри кавычек атрибута не закрывает тег.
  ## Результат — normalizeParagraphs.
  ##
  ## ПРИМЕРЫ
  ##   stripTags("<p>Сло<b>во</b> раз</p><p>два &amp; три</p>") → "Слово раз\n\nдва & три"
  ##   stripTags("a<script>if (x<1) y();</script>b<!-- c -->d") → "abd"
  ##   stripTags("a < b<br>конец") → "a < b\n\nконец"
  ##   stripTags("<a href=\"x>y\">ссылка</a>") → "ссылка"
  ##   stripTags("<!DOCTYPE html><title>T</title>") → "T"
  ##   stripTags("") → ""
  let
    n = len(html)
    lo = toLowerAscii(html)
  var
    buf = newStringOfCap(n)
    i = 0
  while i < n:
    if html[i] != '<':
      add(buf, html[i])
      inc(i)
      continue
    if isAt(lo, "<!--", i):
      let e = find(lo, "-->", i + 4)
      i = (if e < 0: n else: e + 3)
      continue
    if i + 1 < n and html[i + 1] in {'!', '?'}:
      let e = find(html, '>', i)
      i = (if e < 0: n else: e + 1)
      continue
    var j = i + 1
    let closing = j < n and html[j] == '/'
    if closing: inc(j)
    let a = j
    while j < n and html[j] in {'a' .. 'z', 'A' .. 'Z', '0' .. '9'}: inc(j)
    if j == a:
      add(buf, '<')
      inc(i)
      continue
    let name = substr(lo, a, j - 1)
    var
      q = j
      quote = '\0'
    while q < n:
      let c = html[q]
      if quote != '\0':
        if c == quote: quote = '\0'
      elif c in {'"', '\''}: quote = c
      elif c == '>': break
      inc(q)
    i = min(n, q + 1)
    if not closing and (name == "script" or name == "style"):
      let
        e = find(lo, "</" & name, i)
        g = (if e < 0: -1 else: find(html, '>', e))
      i = (if g < 0: n else: g + 1)
    elif name == "br" or name == "hr" or name in BlockTags:
      add(buf, '\n')
  result = normalizeParagraphs(unescapeHtml(buf))

# --- EPUB ---------------------------------------------------------------------------------

type
  ArchiveIndex = object
    ## Поиск файла архива по href из манифеста: точно → без регистра →
    ## по имени файла → по имени без регистра (EPUB часто нестандартны).
    exact: HashSet[string]
    lower, tail, tailLower: Table[string, string]

func baseDir(path: string): string =
  ## Служебная: каталог пути внутри ZIP вместе с завершающим «/» ("" — корень).
  ##
  ## ПРИМЕРЫ
  ##   baseDir("OEBPS/text/ch1.xhtml") → "OEBPS/text/"
  ##   baseDir("content.opf") → ""
  ##   baseDir("") → ""
  let idx = rfind(path, '/')
  result = (if idx < 0: "" else: path[0 .. idx])

func percentDecode(s: string): string =
  ## Служебная: раскодирует %XX (UTF-8 байты); некорректные последовательности
  ## остаются как есть.
  ##
  ## ПРИМЕРЫ
  ##   percentDecode("ch%202.xhtml") → "ch 2.xhtml"
  ##   percentDecode("%D0%B0") → "а"
  ##   percentDecode("100%") → "100%"
  ##   percentDecode("%zz") → "%zz"
  result = newStringOfCap(len(s))
  var i = 0
  while i < len(s):
    if s[i] == '%' and i + 2 < len(s) and s[i + 1] in HexDigits and s[i + 2] in HexDigits:
      add(result, chr(parseHexInt(s[i + 1 .. i + 2])))
      inc(i, 3)
    else:
      add(result, s[i])
      inc(i)

func resolveHref(base, href: string): string =
  ## Служебная: относительный href из OPF → полный путь внутри ZIP: без #фрагмента,
  ## с нормализацией «.» и «..» (выше корня не выходит) и раскодированием %XX.
  ## Начальный «/» означает корень архива.
  ##
  ## ПРИМЕРЫ
  ##   resolveHref("OEBPS/", "text/ch1.xhtml#p1") → "OEBPS/text/ch1.xhtml"
  ##   resolveHref("OEBPS/text/", "../img/a.png") → "OEBPS/img/a.png"
  ##   resolveHref("OEBPS/", "/abs/x.html") → "abs/x.html"
  ##   resolveHref("", "a%20b.html") → "a b.html"
  ##   resolveHref("a/", "../../x") → "x"
  let
    frag = find(href, '#')
    clean = (if frag >= 0: href[0 ..< frag] else: href)
    raw = (if startsWith(clean, "/"): clean[1 .. ^1] else: base & clean)
  var parts: seq[string] = @[]
  for part in split(raw, '/'):
    case part
    of "", ".": discard
    of "..":
      if len(parts) > 0: setLen(parts, len(parts) - 1)
    else: add(parts, part)
  result = percentDecode(join(parts, "/"))

func tailOf(path: string): string =
  ## Служебная: последний компонент пути («/» — разделитель).
  ##
  ## ПРИМЕРЫ
  ##   tailOf("a/b/c.txt") → "c.txt"
  ##   tailOf("c.txt") → "c.txt"
  ##   tailOf("a/") → ""
  result = split(path, '/')[^1]

func buildIndex(paths: seq[string]): ArchiveIndex =
  ## Служебная: индекс путей архива для lookup — точное имя, имя без учёта регистра,
  ## имя файла без каталога, оно же без учёта регистра (при совпадениях побеждает
  ## первая запись).
  ##
  ## ПРИМЕРЫ
  ##   len(buildIndex(@["a/B.xhtml", "c/d.xhtml"]).exact) → 2
  ##   len(buildIndex(newSeq[string]()).exact) → 0
  for zp in paths:
    incl(result.exact, zp)
    discard hasKeyOrPut(result.lower, toLowerAscii(zp), zp)
    discard hasKeyOrPut(result.tail, tailOf(zp), zp)
    discard hasKeyOrPut(result.tailLower, toLowerAscii(tailOf(zp)), zp)

func lookup(ix: ArchiveIndex; href: string): string =
  ## Служебная: настоящий путь в архиве по href из манифеста: точно → без регистра →
  ## по имени файла → по имени файла без регистра; "" — не найдено. EPUB нередко
  ## нарушают регистр и каталоги в ссылках.
  ##
  ## ПРИМЕРЫ
  ##   lookup(buildIndex(@["OEBPS/Text/Ch1.xhtml"]), "OEBPS/Text/Ch1.xhtml") → "OEBPS/Text/Ch1.xhtml"
  ##   lookup(buildIndex(@["OEBPS/Text/Ch1.xhtml"]), "oebps/text/ch1.xhtml") → "OEBPS/Text/Ch1.xhtml"
  ##   lookup(buildIndex(@["OEBPS/Text/Ch1.xhtml"]), "x/y/Ch1.xhtml") → "OEBPS/Text/Ch1.xhtml"
  ##   lookup(buildIndex(@["OEBPS/Text/Ch1.xhtml"]), "x/y/ch1.XHTML") → "OEBPS/Text/Ch1.xhtml"
  ##   lookup(buildIndex(@["OEBPS/Text/Ch1.xhtml"]), "нет.xhtml") → ""
  if href in ix.exact: return href
  for (tbl, key) in [(ix.lower, toLowerAscii(href)), (ix.tail, tailOf(href)),
                     (ix.tailLower, toLowerAscii(tailOf(href)))]:
    if key in tbl: return tbl[key]
  result = ""

proc opfPathFromContainer(containerXml: string): string =
  ## Служебная: путь к OPF-файлу из META-INF/container.xml (предпочитается rootfile
  ## с типом application/oebps-package+xml); "" — если не найден или XML битый.
  ##
  ## ПРИМЕРЫ
  ##   opfPathFromContainer("<container><rootfiles><rootfile full-path=\"OEBPS/content.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>") → "OEBPS/content.opf"
  ##   opfPathFromContainer("<container><rootfiles><rootfile full-path=\"x.opf\"/></rootfiles></container>") → "x.opf"
  ##   opfPathFromContainer("мусор") → ""
  try:
    let root = parseXml(containerXml)
    var rootfiles: seq[XmlNode] = @[]
    findByLocal(root, "rootfile", rootfiles)
    for rf in rootfiles:
      if attr(rf, "media-type") == "application/oebps-package+xml" and len(attr(rf, "full-path")) > 0:
        return attr(rf, "full-path")
    for rf in rootfiles:
      if len(attr(rf, "full-path")) > 0: return attr(rf, "full-path")
  except CatchableError:
    discard
  result = ""

func findOpfFallback(paths: seq[string]): string =
  ## Служебная: запасной поиск OPF — самый короткий путь на «.opf» среди записей архива
  ## (сломанный container.xml у массовых EPUB — обычное дело); "" — нет.
  ##
  ## ПРИМЕРЫ
  ##   findOpfFallback(@["a/b/x.opf", "c.OPF", "d.txt"]) → "c.OPF"
  ##   findOpfFallback(@["d.txt"]) → ""
  ##   findOpfFallback(newSeq[string]()) → ""
  var cands = filterIt(paths, endsWith(toLowerAscii(it), ".opf"))
  if len(cands) == 0: return ""
  sort(cands, proc(a, b: string): int = cmp(len(a), len(b)))
  result = cands[0]

proc parseOpf(opfXml, opfBase: string): seq[string] =
  ## Служебная: страницы EPUB в порядке чтения (spine) с полными путями относительно
  ## opfBase; элементы с linear="no" и не-HTML ресурсы пропускаются; битый XML — пусто.
  ##
  ## ПРИМЕРЫ
  ##   parseOpf("<package><manifest><item id=\"a\" href=\"p1.xhtml\" media-type=\"application/xhtml+xml\"/><item id=\"b\" href=\"p2.xhtml\" media-type=\"application/xhtml+xml\"/></manifest><spine><itemref idref=\"b\"/><itemref idref=\"a\" linear=\"no\"/></spine></package>", "OEBPS/") → @["OEBPS/p2.xhtml"]
  ##   len(parseOpf("мусор", "")) → 0
  try:
    let root = parseXml(opfXml)
    var
      items: seq[XmlNode] = @[]
      refs: seq[XmlNode] = @[]
      idToHref = initTable[string, string]()
    findByLocal(root, "item", items)
    findByLocal(root, "itemref", refs)
    for it in items:
      let mt = toLowerAscii(attr(it, "media-type"))
      if len(attr(it, "id")) > 0 and len(attr(it, "href")) > 0 and ("html" in mt or mt == ""):
        idToHref[attr(it, "id")] = resolveHref(opfBase, attr(it, "href"))
    for ir in refs:
      if toLowerAscii(attr(ir, "linear")) == "no": continue
      let id = attr(ir, "idref")
      if id in idToHref: add(result, idToHref[id])
  except CatchableError:
    discard

func scanFallbackPages(paths: seq[string]): seq[string] =
  ## Служебная: запасной вариант списка страниц — все .xhtml/.html/.htm по алфавиту,
  ## кроме служебных (имя начинается с nav, toc, cover, ncx, copyright, title, colophon).
  ##
  ## ПРИМЕРЫ
  ##   scanFallbackPages(@["b.xhtml", "a.html", "nav.xhtml", "toc.html", "c.txt", "Cover.xhtml"]) → @["a.html", "b.xhtml"]
  ##   len(scanFallbackPages(@["x.css"])) → 0
  const SkipPrefixes = ["nav", "toc", "cover", "ncx", "copyright", "title", "colophon"]
  for zp in paths:
    let zl = toLowerAscii(zp)
    if not (endsWith(zl, ".xhtml") or endsWith(zl, ".html") or endsWith(zl, ".htm")): continue
    let name = tailOf(zl)
    if anyIt(SkipPrefixes, startsWith(name, it)): continue
    add(result, zp)
  sort(result)

proc epubOpf(reader: ZipArchiveReader; paths: seq[string]; FN: string): string =
  ## Служебная: путь к OPF внутри EPUB — через container.xml, иначе поиском *.opf.
  ## Бросает TextError, если OPF нет (значит, это не EPUB).
  ##
  ## ПРИМЕРЫ
  ##   ⇒ epubOpf(reader, paths, "книга.epub")    "OEBPS/content.opf"
  var opf = ""
  let cp = zipFind(reader, paths, "META-INF/container.xml")
  if len(cp) > 0: opf = opfPathFromContainer(zipEntry(reader, cp))
  if len(opf) == 0: opf = findOpfFallback(paths)
  if len(opf) == 0:
    raise newException(TextError,
      "readEpub: OPF не найден в «" & FN & "» — это не EPUB")
  result = opf

proc readEpub*(FN: string): string =
  ## Полный текст EPUB 2/3 в порядке чтения (spine); при испорченном OPF —
  ## резервное сканирование страниц. Ссылки в манифесте сопоставляются с архивом
  ## терпимо к регистру и каталогам. Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readEpub("книга.epub")    "Глава 1\n\nПервая страница\n\nс переносом.\n\nВторая страница."
  ##   ⇒ readEpub("не_epub.zip")   бросает TextError: «readEpub: OPF не найден…»
  let reader = openZip(FN, "readEpub")
  defer: close(reader)
  let
    paths = zipPaths(reader)
    opf = epubOpf(reader, paths, FN)
    ix = buildIndex(paths)
  var pages = parseOpf(zipEntry(reader, opf), baseDir(opf))
  if len(pages) == 0: pages = scanFallbackPages(paths)
  if len(pages) == 0:
    raise newException(TextError, "readEpub: нет читаемых страниц в «" & FN & "»")
  var buf = newStringOfCap(512 * 1024)
  for href in pages:
    let real = lookup(ix, href)
    if len(real) == 0: continue
    let pageText = htmlToText(zipEntry(reader, real))
    if len(pageText) > 0:
      add(buf, pageText)
      add(buf, "\n\n")
  result = normalizeParagraphs(buf)

proc readEpubMeta*(FN: string): BookMeta =
  ## Название, авторы, язык (первые 2 буквы, нижний регистр), дата, темы и аннотация
  ## из OPF (теги Dublin Core, dc:title и т.п.). Бросает TextError, если файл не открылся как ZIP.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readEpubMeta("книга.epub")    (title: "Книга EPUB", authors: @["Автор Первый"], lang: "ru", date: "2001", genres: @["Тема"])
  let reader = openZip(FN, "readEpubMeta")
  defer: close(reader)
  let
    paths = zipPaths(reader)
    root = parseXml(zipEntry(reader, epubOpf(reader, paths, FN)))
  var meta: seq[XmlNode] = @[]
  findByLocal(root, "metadata", meta)
  if len(meta) == 0: return
  for ch in items(meta[0]):
    if kind(ch) != xnElement: continue
    let v = strip(innerText(ch))
    if len(v) == 0: continue
    case localName(tag(ch))
    of "title": (if len(result.title) == 0: result.title = v)
    of "creator": add(result.authors, v)
    of "language": (if len(result.lang) == 0: result.lang = toLowerAscii(v[0 ..< min(len(v), 2)]))
    of "date": (if len(result.date) == 0: result.date = v)
    of "subject": add(result.genres, v)
    of "description": (if len(result.annotation) == 0: result.annotation = v)
    else: discard

# --- DOCX ---------------------------------------------------------------------------------

const
  HeadingStyles = ["Heading1", "Heading2", "Heading3", "Heading4", "Heading5",
                   "Heading6", "Heading7", "Heading8", "Heading9",
                   "1", "2", "3", "4", "5", "6", "7", "8", "9"]

type
  ListLevel = object
    numFmt, lvlText: string

  AbstractNumTable = Table[string, seq[ListLevel]]
  NumIdTable = Table[string, string]

func toRoman(n: int): string =
  ## Служебная: римская запись числа (для нумерации списков DOCX); 0 и меньше — "".
  ##
  ## ПРИМЕРЫ
  ##   toRoman(4) → "IV"
  ##   toRoman(1994) → "MCMXCIV"
  ##   toRoman(0) → ""
  const
    vals = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1]
    syms = ["M", "CM", "D", "CD", "C", "XC", "L", "XL", "X", "IX", "V", "IV", "I"]
  var rest = n
  for i in 0 ..< len(vals):
    while rest >= vals[i]:
      add(result, syms[i])
      dec(rest, vals[i])

func toLetters(n: int): string =
  ## Служебная: буквенная нумерация списков: 1→a, 26→z, 27→aa; 0 и меньше — "".
  ##
  ## ПРИМЕРЫ
  ##   toLetters(1) → "a"
  ##   toLetters(26) → "z"
  ##   toLetters(27) → "aa"
  ##   toLetters(0) → ""
  var k = n
  while k > 0:
    dec(k)
    result = $char(ord('a') + k mod 26) & result
    k = k div 26

proc parseNumbering(xml: string): tuple[abstract: AbstractNumTable, numIds: NumIdTable] =
  ## Служебная: word/numbering.xml → шаблоны списков (abstract: abstractNumId → уровни
  ## с numFmt и lvlText) и связь numIds: numId → abstractNumId. Битый XML — пустые таблицы.
  ##
  ## ПРИМЕРЫ
  ##   parseNumbering("<w:numbering><w:abstractNum w:abstractNumId=\"0\"><w:lvl w:ilvl=\"0\"><w:numFmt w:val=\"decimal\"/><w:lvlText w:val=\"%1.\"/></w:lvl></w:abstractNum><w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num></w:numbering>").numIds["1"] → "0"
  ##   parseNumbering("<w:numbering><w:abstractNum w:abstractNumId=\"0\"><w:lvl w:ilvl=\"0\"><w:numFmt w:val=\"decimal\"/></w:lvl></w:abstractNum></w:numbering>").abstract["0"][0].numFmt → "decimal"
  ##   len(parseNumbering("мусор").numIds) → 0
  result.abstract = initTable[string, seq[ListLevel]]()
  result.numIds = initTable[string, string]()
  var root: XmlNode
  try:
    root = parseXml(xml)
  except CatchableError:
    return
  for an in directChildren(root, "w:abstractNum"):
    var levels = newSeq[ListLevel](9)
    for lvl in directChildren(an, "w:lvl"):
      let ilvl = try: parseInt(attr(lvl, "w:ilvl")) except ValueError: -1
      if ilvl notin 0 .. 8: continue
      levels[ilvl].numFmt = attrOf(firstChild(lvl, "w:numFmt"), "w:val")
      levels[ilvl].lvlText = attrOf(firstChild(lvl, "w:lvlText"), "w:val")
    result.abstract[attr(an, "w:abstractNumId")] = levels
  for num in directChildren(root, "w:num"):
    let ref0 = firstChild(num, "w:abstractNumId")
    if ref0 != nil: result.numIds[attr(num, "w:numId")] = attr(ref0, "w:val")

proc listMarker(numId, ilvlStr: string; abstract: AbstractNumTable;
                numIds: NumIdTable; counters: var Table[string, int]): string =
  ## Служебная: маркер элемента списка: «• », «1. », «a. », «iv. »; вложенность — отступом
  ## в два пробела на уровень. Счётчики хранятся в counters (по паре numId:уровень),
  ## счётчики более глубоких уровней сбрасываются.
  ##
  ## ПРИМЕРЫ
  ##   (var c = initTable[string, int](); listMarker("5", "0", initTable[string, seq[ListLevel]](), initTable[string, string](), c)) → "• "
  ##   (var c = initTable[string, int](); listMarker("5", "2", initTable[string, seq[ListLevel]](), initTable[string, string](), c)) → "    • "
  ##   (var c = initTable[string, int](); let (a, n) = parseNumbering("<w:numbering><w:abstractNum w:abstractNumId=\"0\"><w:lvl w:ilvl=\"0\"><w:numFmt w:val=\"decimal\"/></w:lvl></w:abstractNum><w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num></w:numbering>"); (listMarker("1", "0", a, n, c), listMarker("1", "0", a, n, c))) → ("1. ", "2. ")
  let
    ilvl = try: parseInt(ilvlStr) except ValueError: 0
    aId = getOrDefault(numIds, numId, "")
    levels = getOrDefault(abstract, aId, @[])
    indent = repeat("  ", clamp(ilvl, 0, 8))
  if ilvl notin 0 ..< len(levels): return indent & "• "
  let ll = levels[ilvl]
  if ll.numFmt in ["bullet", "none", ""]: return indent & "• "
  let key = numId & ":" & $ilvl
  counters[key] = getOrDefault(counters, key, 0) + 1
  for deeper in ilvl + 1 .. 8: del(counters, numId & ":" & $deeper)
  let n = counters[key]
  case ll.numFmt
  of "decimal": result = indent & $n & ". "
  of "lowerLetter": result = indent & toLetters(n) & ". "
  of "upperLetter": result = indent & toUpperAscii(toLetters(n)) & ". "
  of "lowerRoman": result = indent & toLowerAscii(toRoman(n)) & ". "
  of "upperRoman": result = indent & toRoman(n) & ". "
  else: result = indent & "• "

proc docxRunText(run: XmlNode; includeDeleted: bool): string =
  ## Служебная: текст одного run'а (w:r): w:t, табуляция → пробел, w:br → перенос
  ## (разрыв страницы → пустая строка); удалённый текст w:delText — только при includeDeleted.
  ##
  ## ПРИМЕРЫ
  ##   docxRunText(parseXml("<w:r><w:t>a</w:t><w:tab/><w:t>b</w:t><w:br/></w:r>"), false) → "a b\n"
  ##   docxRunText(parseXml("<w:r><w:delText>x</w:delText></w:r>"), false) → ""
  ##   docxRunText(parseXml("<w:r><w:delText>x</w:delText></w:r>"), true) → "x"
  for ch in items(run):
    if kind(ch) != xnElement: continue
    case tag(ch)
    of "w:t": add(result, innerText(ch))
    of "w:delText":
      if includeDeleted: add(result, innerText(ch))
    of "w:tab": add(result, ' ')
    of "w:br": add(result, (if attr(ch, "w:type") == "page": "\n\n" else: "\n"))
    else: discard

proc docxInlineText(node: XmlNode; includeDeleted: bool): string =
  ## Служебная: текст run'ов абзаца с учётом гиперссылок, вставок (w:ins), удалений
  ## (w:del — только при includeDeleted), смарт-тегов и content controls.
  ##
  ## ПРИМЕРЫ
  ##   docxInlineText(parseXml("<w:p><w:r><w:t>A</w:t></w:r><w:del><w:r><w:delText>B</w:delText></w:r></w:del><w:ins><w:r><w:t>C</w:t></w:r></w:ins></w:p>"), false) → "AC"
  ##   docxInlineText(parseXml("<w:p><w:r><w:t>A</w:t></w:r><w:del><w:r><w:delText>B</w:delText></w:r></w:del><w:ins><w:r><w:t>C</w:t></w:r></w:ins></w:p>"), true) → "ABC"
  ##   docxInlineText(parseXml("<w:p><w:hyperlink><w:r><w:t>ссылка</w:t></w:r></w:hyperlink></w:p>"), false) → "ссылка"
  for ch in items(node):
    if kind(ch) != xnElement: continue
    case tag(ch)
    of "w:r": add(result, docxRunText(ch, includeDeleted))
    of "w:hyperlink", "w:ins", "w:smartTag":
      add(result, docxInlineText(ch, includeDeleted))
    of "w:del":
      if includeDeleted: add(result, docxInlineText(ch, includeDeleted))
    of "w:sdt":
      let content = firstChild(ch, "w:sdtContent")
      if content != nil: add(result, docxInlineText(content, includeDeleted))
    else: discard

proc docxBlocks(node: XmlNode; abstract: AbstractNumTable; numIds: NumIdTable;
                counters: var Table[string, int]; includeDeleted: bool): string {.gcsafe.}

proc docxParagraph(para: XmlNode; abstract: AbstractNumTable; numIds: NumIdTable;
                   counters: var Table[string, int]; includeDeleted: bool): string =
  ## Служебная: абзац DOCX → строка с «\n» на конце; заголовки (Heading1…9) отделяются
  ## пустой строкой сверху, элементы списков получают маркер (listMarker), пустой
  ## абзац — просто «\n».
  ##
  ## ПРИМЕРЫ
  ##   (var c = initTable[string, int](); docxParagraph(parseXml("<w:p><w:r><w:t>Текст</w:t></w:r></w:p>"), initTable[string, seq[ListLevel]](), initTable[string, string](), c, false)) → "Текст\n"
  ##   (var c = initTable[string, int](); docxParagraph(parseXml("<w:p><w:pPr><w:pStyle w:val=\"Heading1\"/></w:pPr><w:r><w:t>Глава</w:t></w:r></w:p>"), initTable[string, seq[ListLevel]](), initTable[string, string](), c, false)) → "\nГлава\n"
  ##   (var c = initTable[string, int](); docxParagraph(parseXml("<w:p/>"), initTable[string, seq[ListLevel]](), initTable[string, string](), c, false)) → "\n"
  let
    pPr = firstChild(para, "w:pPr")
    style = attrOf(firstChild(pPr, "w:pStyle"), "w:val")
    numPr = firstChild(pPr, "w:numPr")
    numId = attrOf(firstChild(numPr, "w:numId"), "w:val")
    ilvl = attrOf(firstChild(numPr, "w:ilvl"), "w:val")
    body = strip(docxInlineText(para, includeDeleted))
  if len(body) == 0: return "\n"
  let marker = (if len(numId) > 0 and numId != "0":
                  listMarker(numId, (if len(ilvl) == 0: "0" else: ilvl), abstract, numIds, counters)
                else: "")
  result = (if style in HeadingStyles: "\n" else: "") & marker & body & "\n"

proc docxTable(tbl: XmlNode; abstract: AbstractNumTable; numIds: NumIdTable;
               counters: var Table[string, int]; includeDeleted: bool): string =
  ## Служебная: таблица DOCX → TSV: ячейки через TAB, строки через перевод строки;
  ## переводы строк внутри ячейки заменяются пробелом.
  ##
  ## ПРИМЕРЫ
  ##   (var c = initTable[string, int](); docxTable(parseXml("<w:tbl><w:tr><w:tc><w:p><w:r><w:t>A</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>B</w:t></w:r></w:p></w:tc></w:tr><w:tr><w:tc><w:p><w:r><w:t>C</w:t></w:r></w:p></w:tc></w:tr></w:tbl>"), initTable[string, seq[ListLevel]](), initTable[string, string](), c, false)) → "A\tB\nC\n"
  var rows: seq[string] = @[]
  for tr in directChildren(tbl, "w:tr"):
    var cells: seq[string] = @[]
    for tc in directChildren(tr, "w:tc"):
      add(cells, replace(strip(docxBlocks(tc, abstract, numIds, counters, includeDeleted)), "\n", " "))
    add(rows, join(cells, "\t"))
  result = join(rows, "\n") & "\n"

proc docxBlocks(node: XmlNode; abstract: AbstractNumTable; numIds: NumIdTable;
                counters: var Table[string, int]; includeDeleted: bool): string =
  ## Служебная: абзацы, таблицы и content controls — прямые потомки node (w:body,
  ## w:tc, w:footnote…), одним текстом. Взаимно рекурсивна с docxTable.
  ##
  ## ПРИМЕРЫ
  ##   (var c = initTable[string, int](); docxBlocks(parseXml("<w:body><w:p><w:r><w:t>Раз</w:t></w:r></w:p><w:p><w:r><w:t>Два</w:t></w:r></w:p></w:body>"), initTable[string, seq[ListLevel]](), initTable[string, string](), c, false)) → "Раз\nДва\n"
  ##   (var c = initTable[string, int](); docxBlocks(XmlNode(nil), initTable[string, seq[ListLevel]](), initTable[string, string](), c, false)) → ""
  if node == nil: return ""
  for ch in items(node):
    if kind(ch) != xnElement: continue
    case tag(ch)
    of "w:p": add(result, docxParagraph(ch, abstract, numIds, counters, includeDeleted))
    of "w:tbl": add(result, docxTable(ch, abstract, numIds, counters, includeDeleted))
    of "w:sdt":
      let content = firstChild(ch, "w:sdtContent")
      if content != nil: add(result, docxBlocks(content, abstract, numIds, counters, includeDeleted))
    else: discard

proc readDocx*(FN: string; includeDeleted: bool = false): string =
  ## Текст DOCX: абзацы, заголовки, списки (с настоящей нумерацией), таблицы (TSV),
  ## сноски и концевые сноски. Колонтитулы, комментарии и рисунки не извлекаются.
  ## includeDeleted — включать текст, удалённый в режиме правки. Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readDocx("отчёт.docx")                 "Заголовок\n\nОбычный абзац\n\n1. Пункт\n\n2. Пункт два\n\nЯч1\tЯч2\n\nТекст сноски"
  ##   ⇒ readDocx("отчёт.docx", true)           то же + текст, удалённый правками
  ##   ⇒ readDocx("не_docx.zip")                бросает TextError: «readDocx: нет word/document.xml…»
  let reader = openZip(FN, "readDocx")
  defer: close(reader)
  let
    paths = zipPaths(reader)
    docPath = zipFind(reader, paths, "word/document.xml")
  if len(docPath) == 0:
    raise newException(TextError, "readDocx: нет word/document.xml в «" & FN & "»")
  var
    abstract = initTable[string, seq[ListLevel]]()
    numIds = initTable[string, string]()
    counters = initTable[string, int]()
    buf = newStringOfCap(128 * 1024)
  let numPath = zipFind(reader, paths, "word/numbering.xml")
  if len(numPath) > 0:
    (abstract, numIds) = parseNumbering(zipEntry(reader, numPath))
  var root: XmlNode
  try:
    root = parseXml(zipEntry(reader, docPath))
  except CatchableError:
    raise newException(TextError, "readDocx: не удалось разобрать document.xml в «" & FN & "»")
  add(buf, docxBlocks(firstChild(root, "w:body"), abstract, numIds, counters, includeDeleted))
  for (part, itemTag) in [("word/footnotes.xml", "w:footnote"), ("word/endnotes.xml", "w:endnote")]:
    let p = zipFind(reader, paths, part)
    if len(p) == 0: continue
    var notes = ""
    try:
      for note in directChildren(parseXml(zipEntry(reader, p)), itemTag):
        if (try: parseInt(attr(note, "w:id")) except ValueError: -1) <= 0: continue  # служебные
        add(notes, docxBlocks(note, abstract, numIds, counters, includeDeleted))
    except CatchableError:
      continue
    if len(strip(notes)) > 0: add(buf, "\n\n" & notes)
  result = normalizeParagraphs(buf)

# --- ODT ----------------------------------------------------------------------------------

proc collectOdt(node: XmlNode; buf: var string) =
  ## Служебная: собирает текст поддерева ODT в buf: абзацы и заголовки — строками,
  ## text:s — пробелами (text:c штук), text:tab → TAB, text:line-break → перенос,
  ## строки таблиц — TSV; комментарии рецензентов и объекты пропускаются.
  ##
  ## ПРИМЕРЫ
  ##   (var b = ""; collectOdt(parseXml("<text:p>Слово<text:s text:c=\"3\"/>после<text:tab/>таба</text:p>"), b); b) → "Слово   после\tтаба\n"
  ##   (var b = ""; collectOdt(parseXml("<table:table-row><table:table-cell><text:p>А</text:p></table:table-cell><table:table-cell><text:p>Б</text:p></table:table-cell></table:table-row>"), b); b) → "А\tБ\n"
  ##   (var b = ""; collectOdt(parseXml("<text:p>a<office:annotation>скрыто</office:annotation>b</text:p>"), b); b) → "ab\n"
  if node == nil: return
  case kind(node)
  of xnText:
    add(buf, text(node))
  of xnElement:
    let name = tag(node)
    if name == "office:annotation" or startsWith(name, "draw:image") or
        startsWith(name, "draw:object"): return
    case name
    of "text:p", "text:h":
      var inner = newStringOfCap(128)
      for ch in items(node): collectOdt(ch, inner)
      if len(strip(inner)) > 0:
        add(buf, inner)
        add(buf, '\n')
    of "text:s":
      let cnt = try: parseInt(attr(node, "text:c")) except ValueError: 1
      add(buf, repeat(' ', max(1, cnt)))
    of "text:tab": add(buf, '\t')
    of "text:line-break": add(buf, '\n')
    of "table:table-row":
      var cells: seq[string] = @[]
      for cell in directChildren(node, "table:table-cell"):
        var cb = newStringOfCap(64)
        for ch in items(cell): collectOdt(ch, cb)
        add(cells, replace(strip(cb), "\n", " "))
      if len(cells) > 0: add(buf, join(cells, "\t") & "\n")
    else:
      for ch in items(node): collectOdt(ch, buf)
  else: discard

proc readOdt*(FN: string): string =
  ## Текст ODT из content.xml: абзацы, заголовки, списки, таблицы (TSV), фреймы.
  ## Метаданные, стили, рисунки и комментарии рецензентов не извлекаются. Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readOdt("письмо.odt")    "Заголовок ODT\n\nСлово после\tтаба\n\nстрока\n\nА\tБ"
  let reader = openZip(FN, "readOdt")
  defer: close(reader)
  let
    paths = zipPaths(reader)
    cp = zipFind(reader, paths, "content.xml")
  if len(cp) == 0:
    raise newException(TextError, "readOdt: нет content.xml в «" & FN & "»")
  var root: XmlNode
  try:
    root = parseXml(zipEntry(reader, cp))
  except CatchableError:
    raise newException(TextError,
      "readOdt: не удалось разобрать content.xml в «" & FN & "»: " & getCurrentExceptionMsg())
  var
    body: seq[XmlNode] = @[]
    buf = newStringOfCap(128 * 1024)
  findByLocal(root, "text", body)
  collectOdt((if len(body) > 0: body[0] else: root), buf)
  result = normalizeParagraphs(buf)

func xmlEntityText(name: string): string

# --- Таблицы и презентации (XLSX, PPTX, ODS, ODP) ----------------------------------------
#
# Разбор потоковый (parsexml): листы таблиц бывают очень большими. Пробелы между
# «кусками» текста значимы, поэтому включён reportWhitespace.

const
  MaxOfficeTextBytes = 64 shl 20
    ## Предел извлекаемого текста одной таблицы или презентации.

type
  XmlPart = enum
    xpOpen, xpClose, xpText

  XmlAttrs = seq[tuple[key, val: string]]

iterator xmlEvents(data: string): tuple[part: XmlPart, name: string, attrs: XmlAttrs] =
  ## Служебная: XML как поток «открытие тега (с атрибутами) / текст / закрытие».
  ## Для xpText текст лежит в name.
  var
    x: XmlParser
    tagName = ""
    attrs: XmlAttrs = @[]
  open(x, newStringStream(data), "", {reportWhitespace})
  defer: close(x)
  while true:
    next(x)
    case kind(x)
    of xmlElementStart: yield (xpOpen, elementName(x), XmlAttrs(@[]))
    of xmlElementOpen:
      tagName = elementName(x)
      attrs = @[]
    of xmlAttribute: add(attrs, (attrKey(x), attrValue(x)))
    of xmlElementClose: yield (xpOpen, tagName, attrs)
    of xmlElementEnd: yield (xpClose, elementName(x), XmlAttrs(@[]))
    of xmlCharData, xmlWhitespace, xmlCData: yield (xpText, charData(x), XmlAttrs(@[]))
    of xmlEntity: yield (xpText, xmlEntityText(entityName(x)), XmlAttrs(@[]))
    of xmlEof: break
    else: discard

func attrValueOf(attrs: XmlAttrs; key: string): string =
  for a in attrs:
    if a.key == key: return a.val

func relIdOf(attrs: XmlAttrs): string =
  ## Служебная: атрибут связи «r:id» (не путать с простым «id»).
  for a in attrs:
    if a.key != "id" and localName(a.key) == "id": return a.val

proc zipText(reader: ZipArchiveReader; paths: seq[string]; name: string): string =
  ## Служебная: содержимое записи архива или "", если её нет.
  let p = zipFind(reader, paths, name)
  if len(p) > 0: result = zipEntry(reader, p)

proc relTargets(data, baseDir: string): Table[string, tuple[path, kind: string]] =
  ## Служебная: связи из *.rels — Id → (путь внутри архива, тип).
  for ev in xmlEvents(data):
    if ev.part != xpOpen or localName(ev.name) != "Relationship": continue
    var target = attrValueOf(ev.attrs, "Target")
    if startsWith(target, "/"):
      target = substr(target, 1)
    else:
      var
        dir = baseDir
      while startsWith(target, "../"):
        target = substr(target, 3)
        dir = substr(dir, 0, rfind(dir, '/') - 1)
      if len(dir) > 0: target = dir & "/" & target
    result[attrValueOf(ev.attrs, "Id")] = (target, attrValueOf(ev.attrs, "Type"))

func isDateFormat(id: int; code: string): bool =
  ## Служебная: числовой формат ячейки XLSX означает дату или время.
  if id in 14 .. 22 or id in 45 .. 47: return true
  var
    quoted = false
    bracket = false
  for c in code:
    case c
    of '"': quoted = not quoted
    of '[': bracket = true
    of ']': bracket = false
    of 'y', 'Y', 'd', 'D', 'h', 'H':
      if not quoted and not bracket: return true
    else: discard

proc dateStyles(data: string): seq[bool] =
  ## Служебная: для каждого стиля ячейки (cellXfs) — дата это или нет.
  var
    codes = initTable[int, string]()
    inXfs = false
  for ev in xmlEvents(data):
    let name = localName(ev.name)
    if ev.part == xpOpen:
      if name == "numFmt":
        let id = try: parseInt(attrValueOf(ev.attrs, "numFmtId")) except ValueError: -1
        codes[id] = attrValueOf(ev.attrs, "formatCode")
      elif name == "cellXfs": inXfs = true
      elif name == "xf" and inXfs:
        let id = try: parseInt(attrValueOf(ev.attrs, "numFmtId")) except ValueError: 0
        add(result, isDateFormat(id, getOrDefault(codes, id)))
    elif ev.part == xpClose and name == "cellXfs": inXfs = false

proc serialDate(raw: string; date1904: bool): string =
  ## Служебная: порядковый номер даты Excel → «гггг-мм-дд» (или «чч:мм» для
  ## времени без даты). Не число — возвращается как есть.
  var v: float
  try:
    v = parseFloat(raw)
  except ValueError:
    return raw
  if not (v >= 0 and v <= 2_958_465): return raw     # так отсекается и NaN
  let minutes = int(v * 1440 + 0.5)
  if minutes < 1440:
    return intToStr(minutes div 60, 2) & ":" & intToStr(minutes mod 60, 2)
  let
    shift = if date1904: 1462 else: 0
    moment = dateTime(1899, mDec, 30, zone = utc()) +
             initDuration(days = minutes div 1440 + shift)
  result = format(moment, "yyyy-MM-dd")

func decodeOoxmlEscapes(s: string): string =
  ## Служебная: OOXML записывает управляющие символы как _xHHHH_ (например,
  ## _x000D_ — возврат каретки).
  ##
  ## ПРИМЕРЫ
  ##   decodeOoxmlEscapes("a_x000D_b") → "a\rb"
  ##   decodeOoxmlEscapes("_x005F_x0041_") → "_x0041_"
  ##   decodeOoxmlEscapes("имя_x1") → "имя_x1"
  result = newStringOfCap(len(s))
  var i = 0
  while i < len(s):
    if s[i] == '_' and i + 6 < len(s) and s[i + 1] == 'x' and s[i + 6] == '_' and
        allCharsInSet(substr(s, i + 2, i + 5), HexDigits):
      putRune(result, parseHexInt(substr(s, i + 2, i + 5)))
      inc(i, 7)
    else:
      add(result, s[i])
      inc(i)

proc sharedStrings(data: string): seq[string] =
  ## Служебная: общие строки XLSX (фонетические подсказки rPh пропускаются).
  var
    cur = ""
    inText = false
    skip = 0
  for ev in xmlEvents(data):
    case ev.part
    of xpOpen:
      case localName(ev.name)
      of "si": cur = ""
      of "rPh": inc(skip)
      of "t": inText = true
      else: discard
    of xpClose:
      case localName(ev.name)
      of "si": add(result, cur)
      of "rPh": dec(skip)
      of "t": inText = false
      else: discard
    of xpText:
      if inText and skip == 0: add(cur, ev.name)

proc readXlsx*(FN: string): string =
  ## Текст XLSX/XLSM: для каждого листа — его название и строки (TSV, только
  ## непустые ячейки). У формул берётся сохранённый результат, даты — «гггг-мм-дд».
  ## Примечания и диаграммы не извлекаются. Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readXlsx("смета.xlsx")    "Смета\nРабота\tСрок\nБетон\t2026-12-22"
  let reader = openZip(FN, "readXlsx")
  defer: close(reader)
  let
    paths = zipPaths(reader)
    book = zipText(reader, paths, "xl/workbook.xml")
  if len(book) == 0:
    raise newException(TextError, "readXlsx: нет xl/workbook.xml в «" & FN & "»")
  let
    rels = relTargets(zipText(reader, paths, "xl/_rels/workbook.xml.rels"), "xl")
    shared = sharedStrings(zipText(reader, paths, "xl/sharedStrings.xml"))
    isDate = dateStyles(zipText(reader, paths, "xl/styles.xml"))
  var
    sheets: seq[tuple[name, id: string]] = @[]
    date1904 = false
    buf = newStringOfCap(128 * 1024)
  for ev in xmlEvents(book):
    if ev.part != xpOpen: continue
    case localName(ev.name)
    of "workbookPr": date1904 = attrValueOf(ev.attrs, "date1904") in ["1", "true"]
    of "sheet": add(sheets, (attrValueOf(ev.attrs, "name"), relIdOf(ev.attrs)))
    else: discard
  for sheet in sheets:
    if len(buf) >= MaxOfficeTextBytes: break
    let data = zipText(reader, paths, getOrDefault(rels, sheet.id).path)
    add(buf, sheet.name & "\n")
    var
      cells: seq[string] = @[]
      value = ""
      cellType = ""
      style = 0
      inValue = false
      phonetic = 0              # внутри rPh — фонетическая подсказка, не текст
    for ev in xmlEvents(data):
      case ev.part
      of xpOpen:
        case localName(ev.name)
        of "c":
          cellType = attrValueOf(ev.attrs, "t")
          style = try: parseInt(attrValueOf(ev.attrs, "s")) except ValueError: 0
          value = ""
        of "v", "t": inValue = true
        of "rPh": inc(phonetic)
        else: discard
      of xpText:
        if inValue and phonetic == 0: add(value, ev.name)
      of xpClose:
        case localName(ev.name)
        of "v", "t": inValue = false
        of "rPh": dec(phonetic)
        of "c":
          if len(value) == 0: continue
          if cellType == "s":
            let k = try: parseInt(value) except ValueError: -1
            value = if k >= 0 and k < len(shared): shared[k] else: ""
          elif cellType == "b":
            value = if value == "1": "TRUE" else: "FALSE"
          elif cellType in ["", "n"] and style >= 0 and style < len(isDate) and isDate[style]:
            value = serialDate(value, date1904)
          value = multiReplace(decodeOoxmlEscapes(value),
                               ("\r", ""), ("\n", " "), ("\t", " "))
          if len(value) > 0: add(cells, value)
        of "row":
          if len(cells) > 0:
            add(buf, join(cells, "\t") & "\n")
            cells = @[]
          if len(buf) >= MaxOfficeTextBytes: break
        else: discard
    add(buf, '\n')
  result = strip(buf)

proc drawingText(data: string; buf: var string) =
  ## Служебная: текст слайда или заметок PPTX (DrawingML). Поля (номер слайда,
  ## дата) и запасная копия mc:Fallback пропускаются.
  var
    line = ""
    skip = 0
    cell = 0
    inText = false
  for ev in xmlEvents(data):
    let name = localName(ev.name)
    case ev.part
    of xpOpen:
      case name
      of "fld", "Fallback", "tabLst": inc(skip)
      of "t": inText = true
      of "tc": inc(cell)
      of "tab":
        if skip == 0: add(line, '\t')
      of "br":
        if skip == 0: add(line, (if cell > 0: ' ' else: '\n'))
      else: discard
    of xpText:
      if inText and skip == 0: add(line, ev.name)
    of xpClose:
      case name
      of "fld", "Fallback", "tabLst": dec(skip)
      of "t": inText = false
      of "p":
        if cell > 0:
          add(line, ' ')
        else:
          if len(strip(line)) > 0: add(buf, line & "\n")
          line = ""
      of "tc":
        dec(cell)
        line = strip(line, leading = false, chars = {' '}) & "\t"
      of "tr":
        if len(strip(line)) > 0: add(buf, strip(line) & "\n")
        line = ""
      else: discard

proc readPptx*(FN: string): string =
  ## Текст PPTX/PPTM/PPSX по слайдам в порядке показа, вместе с заметками
  ## докладчика. Таблицы — TSV. Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readPptx("доклад.pptx")    "Заголовок\nПункт\n\nЗаметка докладчика"
  let reader = openZip(FN, "readPptx")
  defer: close(reader)
  let
    paths = zipPaths(reader)
    pres = zipText(reader, paths, "ppt/presentation.xml")
  if len(pres) == 0:
    raise newException(TextError, "readPptx: нет ppt/presentation.xml в «" & FN & "»")
  let rels = relTargets(zipText(reader, paths, "ppt/_rels/presentation.xml.rels"), "ppt")
  var buf = newStringOfCap(64 * 1024)
  for ev in xmlEvents(pres):
    if ev.part != xpOpen or localName(ev.name) != "sldId": continue
    if len(buf) >= MaxOfficeTextBytes: break
    let slide = getOrDefault(rels, relIdOf(ev.attrs)).path
    if len(slide) == 0: continue
    drawingText(zipText(reader, paths, slide), buf)
    let
      cut = rfind(slide, '/')
      dir = substr(slide, 0, cut - 1)
      own = zipText(reader, paths, dir & "/_rels/" & substr(slide, cut + 1) & ".rels")
    for rel in values(relTargets(own, dir)):
      if endsWith(rel.kind, "/notesSlide"):
        drawingText(zipText(reader, paths, rel.path), buf)
    add(buf, '\n')
  result = normalizeParagraphs(buf)

# --- Кодовые страницы старых форматов (RTF, DOC, XLS) --------------------------------

const
  Cp1252High: array[32, int] = [
    # 0x80..0x9F; остальные байты cp1252 совпадают с кодовыми точками Unicode
    0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
    0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
    0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178]

proc decodeCodepage(raw: string; cp: int): string =
  ## Служебная: байты в кодовой странице Windows cp → UTF-8. Частые страницы
  ## декодируются своими таблицами, прочие (1250, 932…) — через std/encodings;
  ## если система такой страницы не знает, берётся cp1252.
  ##
  ## ПРИМЕРЫ
  ##   decodeCodepage("\xCF\xF0", 1251) → "Пр"
  ##   decodeCodepage("\x93a\x94 \xE9", 1252) → "“a” é"
  case cp
  of 1251: return cp1251ToUtf8(raw)
  of 866: return cp866ToUtf8(raw)
  of 20866, 21866: return koi8rToUtf8(raw)
  of 65001: return sanitizeUtf8(raw)
  of 0, 1252: discard
  else:
    try:
      return convert(raw, "UTF-8", "CP" & $cp)
    except CatchableError:
      discard
  result = newStringOfCap(len(raw))
  for ch in raw:
    let b = ord(ch)
    if b in 0x80 .. 0x9F: putRune(result, Cp1252High[b - 0x80])
    else: putRune(result, b)

proc byteTable(cp: int): array[256, int] =
  ## Служебная: таблица «байт → кодовая точка» однобайтовой страницы.
  for b in 0 .. 255:
    let s = decodeCodepage($chr(b), cp)
    result[b] = if len(s) > 0: int(runeAt(s, 0)) else: 0x20

func looksCp1251Bytes(s: string): bool =
  ## Служебная: однобайтовый текст на самом деле кириллический (cp1251). Русские
  ## Word 6/95 нередко пишут «английский» язык при байтах cp1251. В кириллических
  ## словах байты ≥ 0xC0 идут подряд, а акцентированные буквы западных языков
  ## стоят поодиночке среди ASCII.
  ##
  ## ПРИМЕРЫ
  ##   looksCp1251Bytes("Setup \xD3\xF1\xF2\xE0\xED\xEE\xE2\xEA\xE0 Microsoft Word") → true
  ##   looksCp1251Bytes("d\xE9j\xE0 cr\xE9\xE9, \xE9l\xE8ve fran\xE7ais") → false
  var high, paired = 0
  for i in 0 ..< len(s):
    if ord(s[i]) < 0xC0: continue
    inc(high)
    if (i > 0 and ord(s[i - 1]) >= 0xC0) or (i + 1 < len(s) and ord(s[i + 1]) >= 0xC0):
      inc(paired)
  result = paired >= 6 and paired * 2 > high

# --- PPT (PowerPoint 97–2003): записи слайдов в контейнере OLE2 --------------------------

proc readPpt*(FN: string): string =
  ## Текст презентации PowerPoint 95–2003 (.ppt, .pps) без внешних программ: слайды
  ## и заметки; образцы слайдов пропускаются. Зашифрованные файлы не читаются.
  ## Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readPpt("старый.ppt")    "Заголовок\nПункт"
  var doc, user, plain: string
  block:
    var o = openOle(FN)
    defer: close(o)
    # Файл «двойного формата» (95 + 97): полная копия в Unicode — во вложенном
    # хранилище. У чистого PowerPoint 95 текст лежит в потоке Text_Content.
    doc = oleSubStream(o, "PP97_DUALSTORAGE", "PowerPoint Document")
    if len(doc) == 0: doc = oleStream(o, "PowerPoint Document")
    user = oleStream(o, "Current User")
    plain = oleStream(o, "Text_Content")
  if len(doc) == 0:
    raise newException(TextError, "readPpt: нет потока PowerPoint Document в «" & FN & "»")
  # headerToken атома CurrentUserAtom: такой признак имеют зашифрованные файлы.
  if le(user, 12, 4) == 0xF3D1C4DF:
    raise newException(UnsupportedFormatError, "readPpt: файл зашифрован: «" & FN & "»")
  var
    at = 0
    buf = newStringOfCap(64 * 1024)
  while at + 8 <= len(doc) and len(buf) < MaxOfficeTextBytes:
    let
      version = le(doc, at, 2) and 0xF
      recType = le(doc, at + 2, 2)
      length = le(doc, at + 4, 4)
    inc(at, 8)
    # 0x03F8 — образец слайдов, 0x0FC9 — образец выдач.
    if version == 0xF and recType notin [0x03F8, 0x0FC9]:
      continue                # контейнер: его записи идут следом
    if recType in [0x0FA0, 0x0FA8]:
      let
        step = if recType == 0x0FA0: 2 else: 1
        last = min(at + length, len(doc))
      var
        i = at
        line = ""
      while i + step <= last:
        var code = le(doc, i, step)
        inc(i, step)
        if code in 0xD800 .. 0xDBFF and step == 2 and i + 2 <= last:
          code = 0x10000 + (code - 0xD800) * 0x400 + (le(doc, i, 2) - 0xDC00)
          inc(i, 2)
        if code in [0x0B, 0x0D]: add(line, '\n')
        elif code >= 0x20 or code == 0x09: putRune(line, code)   # одиночный суррогат → U+FFFD
      # «*» — пустые поля номера слайда и даты.
      if len(strip(line)) > 0 and strip(line) != "*":
        add(buf, line & "\n")
    inc(at, length)
  if len(buf) == 0 and len(plain) > 0:
    let page = if looksCp1251Bytes(plain): 1251 else: 1252
    buf = replace(replace(decodeCodepage(plain, page), "\r", "\n"), "\0", "")
  result = normalizeParagraphs(buf)

# --- RTF -----------------------------------------------------------------------------
#
# RTF — это текст из групп {…} и управляющих слов \имяЧИСЛО. Состояние (шрифт,
# скрытость, «пропускать группу») наследуется вложенными группами и
# восстанавливается по «}», поэтому хранится в стеке. Буквы вне ASCII записаны либо
# байтами \'hh в кодовой странице шрифта, либо как \uN с «запасными» символами.

const
  RtfSkipGroups = ["fonttbl", "colortbl", "stylesheet", "info", "pict", "objdata",
    "header", "headerl", "headerr", "headerf", "footer", "footerl", "footerr",
    "footerf", "listtable", "listoverridetable", "rsidtbl", "generator", "filetbl",
    "revtbl", "xmlnstbl", "themedata", "datastore", "fldinst", "sn", "sv", "xe", "tc",
    "ftnsep", "ftnsepc", "aftnsep", "aftnsepc", "atnid", "atnauthor", "annotation"]
    ## Группы, содержимое которых не является текстом документа.

  RtfKeepStarred = ["shpinst", "shptxt", "fldrslt", "footnote"]
    ## Группы с пометкой \* (необязательные), в которых всё же есть текст.

type
  RtfState = object
    ## Состояние одной группы RTF.
    skip: bool        ## группа не выводится
    deleted: bool     ## \deleted — удалено в режиме правки
    note: bool        ## внутри сноски: текст идёт в отдельный буфер
    fontDef: bool     ## внутри \fonttbl: \fN объявляет шрифт
    cp: int           ## кодовая страница текущего шрифта
    uc: int           ## сколько запасных символов следует за \uN

func rtfCharsetPage(charset, fallback: int): int =
  ## Служебная: \fcharsetN → кодовая страница Windows.
  ##
  ## ПРИМЕРЫ
  ##   rtfCharsetPage(204, 1252) → 1251
  ##   rtfCharsetPage(1, 1251) → 1251
  case charset
  of 0: 1252
  of 128: 932
  of 129: 949
  of 134: 936
  of 136: 950
  of 161: 1253
  of 162: 1254
  of 163: 1258
  of 177: 1255
  of 178: 1256
  of 186: 1257
  of 204: 1251
  of 222: 874
  of 238: 1250
  else: fallback

func replaceSymbolBullets(s: string): string =
  ## Служебная: маркеры списков шрифтом Symbol/Wingdings записаны кодами из
  ## области частного использования (U+F000…U+F0FF) — заменяются на «•».
  ##
  ## ПРИМЕРЫ
  ##   replaceSymbolBullets("\xEF\x82\xB7 пункт") → "• пункт"
  ##   replaceSymbolBullets("текст") → "текст"
  if find(s, '\xEF') < 0: return s
  result = newStringOfCap(len(s))
  var i = 0
  while i < len(s):
    if i + 2 < len(s) and s[i] == '\xEF' and s[i + 1] in {'\x80' .. '\x83'}:
      add(result, "•")
      inc(i, 3)
    else:
      add(result, s[i])
      inc(i)

proc readRtfBytes*(data: string; includeDeleted: bool = false): string =
  ## Текст RTF из памяти: абзацы, списки (с номерами, записанными редактором),
  ## таблицы (ячейки через TAB), текстовые рамки, сноски (в конце). Колонтитулы,
  ## комментарии и рисунки не извлекаются. includeDeleted — включать удалённое в
  ## режиме правки. Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   readRtfBytes("{\\rtf1\\ansi\\ansicpg1251 \\'cf\\'f0\\'e8\\par \\b Two\\b0}") → "При\n\nTwo"
  ##   readRtfBytes("{\\rtf1\\uc1 \\u1071?\\u-10179?\\u-8704?}") → "Я😀"
  ##   readRtfBytes("{\\rtf1{\\fonttbl{\\f0\\fcharset204 A;}}{\\info{\\title X}}\\f0 \\'ff}") → "я"
  ##   readRtfBytes("{\\rtf1 A\\cell B\\cell\\row C{\\footnote note} D{\\deleted old}{\\*\\zz no}}") → "A\tB\n\nC D\n\nnote"
  if not startsWith(data, "{\\rtf"):
    raise newException(TextError, "readRtfBytes: это не RTF")
  var
    stack: seq[RtfState] = @[]
    st = RtfState(cp: 1252, uc: 1)
    fonts = initTable[int, int]()   # номер шрифта → кодовая страница
    ansi = 1252                     # страница документа (\ansicpg)
    curFont = -1                    # объявляемый в fonttbl шрифт
    body = newStringOfCap(len(data) div 4)
    notes = ""
    bytes = ""                      # ещё не раскодированные байты \'hh
    fallback = 0                    # сколько запасных символов пропустить
    lead = 0                        # первая половина суррогатной пары
    i = 0
  let n = len(data)

  template emit(s: string) =
    if not (st.skip or (st.deleted and not includeDeleted)):
      if st.note: add(notes, s)
      else: add(body, s)

  template flush() =
    # Байты копятся, чтобы двухбайтовые кодировки декодировались целиком.
    if len(bytes) > 0:
      emit(decodeCodepage(bytes, st.cp))
      setLen(bytes, 0)

  while i < n and len(body) < MaxOfficeTextBytes:
    let c = data[i]
    case c
    of '{':
      flush()
      add(stack, st)
      fallback = 0
      inc(i)
    of '}':
      flush()
      fallback = 0
      if len(stack) > 0:
        let wasNote = st.note
        st = pop(stack)
        if wasNote and not st.note: add(notes, '\n')
      inc(i)
    of '\r', '\n':
      inc(i)
    of '\\':
      inc(i)
      if i >= n: break
      let d = data[i]
      if d == '\'':
        if i + 2 < n and data[i + 1] in HexDigits and data[i + 2] in HexDigits:
          if fallback > 0: dec(fallback)
          elif not st.skip:
            add(bytes, chr(parseHexInt(substr(data, i + 1, i + 2))))
        inc(i, 3)
        continue
      flush()
      if d notin Letters:
        # Управляющий символ: \\ \{ \} \~ \- \_ \* или перевод строки (= \par).
        inc(i)
        if fallback > 0:
          dec(fallback)
          continue
        case d
        of '\\', '{', '}': emit($d)
        of '~': emit(" ")
        of '_': emit("-")
        of '\r', '\n': emit("\n")
        of '*':
          # \*\слово: неизвестную «необязательную» группу полагается пропускать.
          var j = i
          while j < n and data[j] in {'\r', '\n', ' '}: inc(j)
          if j < n and data[j] == '\\':
            var k = j + 1
            while k < n and data[k] in Letters: inc(k)
            if substr(data, j + 1, k - 1) notin RtfKeepStarred: st.skip = true
        else: discard
        continue
      var j = i
      while j < n and data[j] in Letters and j - i < 32: inc(j)
      let word = substr(data, i, j - 1)
      var
        num = 0
        hasNum = false
        neg = false
      if j + 1 < n and data[j] == '-' and data[j + 1] in Digits:
        neg = true
        inc(j)
      while j < n and data[j] in Digits:
        if num < 1_000_000_000: num = num * 10 + ord(data[j]) - ord('0')
        hasNum = true
        inc(j)
      if neg: num = -num
      if j < n and data[j] == ' ': inc(j)
      i = j
      if word == "bin":
        # Двоичные данные: их нельзя разбирать как RTF.
        inc(i, clamp(num, 0, n - i))
        continue
      if fallback > 0:
        dec(fallback)
        continue
      case word
      of "ansicpg":
        ansi = num
        st.cp = num
      of "mac": ansi = 10000; st.cp = ansi
      of "pc": ansi = 437; st.cp = ansi
      of "pca": ansi = 850; st.cp = ansi
      of "uc": st.uc = clamp(num, 0, 8)
      of "u":
        var code = if num < 0: num + 65536 else: num
        fallback = st.uc
        if code in 0xD800 .. 0xDBFF:
          lead = code
        else:
          if code in 0xDC00 .. 0xDFFF and lead != 0:
            code = 0x10000 + ((lead - 0xD800) shl 10) + (code - 0xDC00)
          lead = 0
          var s = ""
          putRune(s, code)
          emit(s)
      of "f":
        if st.fontDef: curFont = num
        else: st.cp = getOrDefault(fonts, num, ansi)
      of "fcharset":
        if st.fontDef and curFont >= 0: fonts[curFont] = rtfCharsetPage(num, ansi)
      of "par", "line", "sect", "page", "row", "nestrow", "softline": emit("\n")
      of "cell", "nestcell", "tab": emit("\t")
      of "emdash": emit("—")
      of "endash": emit("–")
      of "bullet": emit("•")
      of "lquote": emit("‘")
      of "rquote": emit("’")
      of "ldblquote": emit("“")
      of "rdblquote": emit("”")
      of "emspace", "enspace", "qmspace": emit(" ")
      of "deleted": st.deleted = not (hasNum and num == 0)
      of "plain": st.deleted = false
      of "footnote":
        st.note = true
      else:
        if word in RtfSkipGroups:
          st.skip = true
          if word == "fonttbl": st.fontDef = true
    else:
      if fallback > 0: dec(fallback)
      elif not st.skip:
        # Обычный символ; байты ≥ 0x80 (вне стандарта) — в кодировке шрифта.
        if ord(c) >= 0x80: add(bytes, c)
        else:
          flush()
          emit($c)
      inc(i)
  flush()
  if len(strip(notes)) > 0: add(body, "\n\n" & notes)
  result = normalizeParagraphs(replaceSymbolBullets(body))

proc readRtf*(FN: string; includeDeleted: bool = false): string =
  ## Текст файла RTF без внешних программ (см. readRtfBytes). Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readRtf("письмо.rtf")    "Уважаемый…"
  var data: string
  try:
    data = readFile(FN)
  except CatchableError:
    raise newException(TextError, "readRtf: не удалось прочитать «" & FN & "»")
  result = readRtfBytes(data, includeDeleted)

# --- DOC (Word 6/95 и Word 97–2003) --------------------------------------------------
#
# Поток WordDocument начинается с FIB — «оглавления» файла. Символы документа
# пронумерованы подряд (CP): основной текст, затем сноски, колонтитулы,
# комментарии, концевые сноски и надписи. Где лежит каждый отрезок CP, говорит
# таблица кусков (piece table): в Word 97+ она в потоке 0Table или 1Table, в
# Word 6/95 — в самом WordDocument (а без «быстрого сохранения» её нет: текст идёт
# одним куском). Кусок записан однобайтово либо в UTF-16LE.

type
  DocPiece = object
    ## Кусок текста: символы [first, last) лежат в WordDocument с байта at.
    first, last, at: int
    wide: bool            ## true — UTF-16LE, false — по байту на символ

  DocText = object
    ## Накопитель текста: результат и стек вложенных полей (оглавление,
    ## гиперссылки, номера страниц). У поля есть команда (не выводится) и результат.
    buf: string
    fields: seq[bool]     ## true — сейчас внутри команды этого поля
    commands: int         ## сколько элементов fields равны true
    lead: int             ## первая половина суррогатной пары
    cellMark: bool        ## предыдущим символом был конец ячейки таблицы

func docCodepage(lid: int): int =
  ## Служебная: язык документа (LCID) → кодовая страница для Word 6/95.
  ##
  ## ПРИМЕРЫ
  ##   docCodepage(0x0419) → 1251
  ##   docCodepage(0x040C) → 1252
  case lid and 0x3FF
  of 0x19, 0x22, 0x23, 0x02, 0x2F: 1251
  of 0x05, 0x0E, 0x15, 0x18, 0x1A, 0x1B, 0x24: 1250
  of 0x08: 1253
  of 0x1F: 1254
  of 0x0D: 1255
  of 0x01: 1256
  of 0x25, 0x26, 0x27: 1257
  of 0x11: 932
  of 0x12: 949
  else: 1252

proc docSymbol(t: var DocText; code: int; rowEnd: bool) =
  ## Служебная: один символ DOC → текст. Коды меньше 0x20 у Word служебные.
  ## rowEnd — по разметке абзацев известно, что это конец строки таблицы.
  case code
  of 0x13:                               # начало поля
    add(t.fields, true)
    inc(t.commands)
  of 0x14:                               # дальше — результат поля
    if len(t.fields) > 0 and t.fields[^1]:
      t.fields[^1] = false
      dec(t.commands)
  of 0x15:                               # конец поля
    if len(t.fields) > 0 and pop(t.fields): dec(t.commands)
  elif t.commands == 0:
    t.cellMark = false
    case code
    of 0x07:
      # Ячейка — TAB; метка конца строки (или вторая подряд) — новая строка.
      if rowEnd: add(t.buf, '\n')
      else:
        add(t.buf, '\t')
        t.cellMark = true
    of 0x0D, 0x0B, 0x0E, 0x0A: add(t.buf, '\n')
    of 0x0C: add(t.buf, "\n\n")
    of 0x09: add(t.buf, '\t')
    of 0x1E: add(t.buf, '-')             # неразрывный дефис
    of 0x00 .. 0x06, 0x08, 0x0F .. 0x1D, 0x1F: discard
    else:
      if code in 0xD800 .. 0xDBFF:
        t.lead = code
      elif code in 0xDC00 .. 0xDFFF and t.lead != 0:
        putRune(t.buf, 0x10000 + ((t.lead - 0xD800) shl 10) + (code - 0xDC00))
        t.lead = 0
      else:
        putRune(t.buf, code)

func sprmLength(data: string; at, code: int): int =
  ## Служебная: длина операнда sprm (поле spra кода задаёт его тип).
  case code shr 13
  of 0, 1: 1
  of 2, 4, 5: 2
  of 3: 4
  of 7: 3
  else:
    if code == 0xD608: le(data, at, 2) + 1        # определение таблицы
    else: le(data, at, 1) + 1

proc docRowEnds(main, table: string): HashSet[int] =
  ## Служебная: смещения (в WordDocument) концов абзацев, которые закрывают строку
  ## таблицы (sprmPFTtp). Без этого пустую ячейку не отличить от конца строки.
  ## Разметка: PlcBtePapx → страницы FKP по 512 байт → свойства абзацев.
  let
    at = le(main, 0x102, 4)                       # fcPlcfBtePapx
    size = le(main, 0x106, 4)                     # lcbPlcfBtePapx
  if size < 12 or at + size > len(table): return
  let count = (size - 4) div 8
  for k in 0 ..< count:
    let page = (le(table, at + (count + 1) * 4 + k * 4, 4) and 0x3FFFFF) * 512
    if page + 512 > len(main): continue
    let runs = le(main, page + 511, 1)
    if (runs + 1) * 4 + runs * 13 > 511: continue
    for r in 0 ..< runs:
      let offset = le(main, page + (runs + 1) * 4 + r * 13, 1) * 2
      if offset == 0: continue
      var
        p = page + offset
        length = le(main, p, 1) * 2 - 1
      if length < 0:                              # длинная запись: cb = 0
        inc(p)
        length = le(main, p, 1) * 2
      inc(p)
      let stop = min(p + length, page + 512)
      inc(p, 2)                                   # istd — номер стиля
      while p + 2 < stop:
        let code = le(main, p, 2)
        inc(p, 2)
        if code == 0x2417 and le(main, p, 1) == 1:
          incl(result, le(main, page + (r + 1) * 4, 4))
          break
        inc(p, sprmLength(main, p, code))

proc docDeletedRuns(main, table: string): seq[tuple[a, b: int]] =
  ## Служебная: отрезки смещений WordDocument [a, b) с текстом, удалённым в режиме
  ## правки (sprmCFRMarkDel). Разметка: PlcBteChpx → страницы FKP по 512 байт
  ## → свойства участков символов. Отрезки идут по возрастанию.
  let
    at = le(main, 0xFA, 4)                        # fcPlcfBteChpx
    size = le(main, 0xFE, 4)                      # lcbPlcfBteChpx
  if size < 12 or at + size > len(table): return
  let count = (size - 4) div 8
  for k in 0 ..< count:
    let page = (le(table, at + (count + 1) * 4 + k * 4, 4) and 0x3FFFFF) * 512
    if page + 512 > len(main): continue
    let runs = le(main, page + 511, 1)
    if (runs + 1) * 4 + runs > 511: continue
    for r in 0 ..< runs:
      let offset = le(main, page + (runs + 1) * 4 + r, 1) * 2
      if offset == 0: continue
      var p = page + offset + 1
      let stop = min(p + le(main, page + offset, 1), page + 512)
      while p + 2 < stop:
        let code = le(main, p, 2)
        inc(p, 2)
        if code == 0x0800 and le(main, p, 1) in [1, 0x81]:     # 0x81 — «не как в стиле»
          add(result, (le(main, page + r * 4, 4), le(main, page + (r + 1) * 4, 4)))
          break
        inc(p, sprmLength(main, p, code))
  sort(result)

func insideRuns(runs: seq[tuple[a, b: int]]; at: int): bool =
  ## Служебная: лежит ли смещение at в одном из отрезков (двоичный поиск).
  ##
  ## ПРИМЕРЫ
  ##   insideRuns(@[(2, 4), (8, 9)], 3) → true
  ##   insideRuns(@[(2, 4), (8, 9)], 4) → false
  var
    lo = 0
    hi = len(runs)
  while lo < hi:
    let mid = (lo + hi) div 2
    if runs[mid].b <= at: lo = mid + 1
    else: hi = mid
  result = lo < len(runs) and runs[lo].a <= at

proc docPieces(table: string; at, size: int; wide: bool): seq[DocPiece] =
  ## Служебная: таблица кусков из структуры Clx. wide = false (Word 6/95) — все
  ## куски однобайтовые; иначе однобайтовость помечена битом 30 смещения.
  var p = at
  let stop = min(len(table), at + size)
  while p < stop and table[p] == '\1':            # пропуск Prc (форматирование)
    inc(p, 3 + le(table, p + 1, 2))
  if p + 5 > stop or table[p] != '\2': return
  let
    length = le(table, p + 1, 4)
    count = max(0, length - 4) div 12
    cps = p + 5
    pcds = cps + (count + 1) * 4
  if pcds + count * 8 > len(table): return
  for k in 0 ..< count:
    var piece = DocPiece(first: le(table, cps + k * 4, 4),
                         last: le(table, cps + k * 4 + 4, 4),
                         at: le(table, pcds + k * 8 + 2, 4), wide: wide)
    if wide and (piece.at and 0x40000000) != 0:
      piece.at = (piece.at and 0x3FFFFFFF) div 2
      piece.wide = false
    add(result, piece)

proc readDoc*(FN: string; includeDeleted: bool = false): string =
  ## Текст DOC (Word 6, 95, 97–2003) без внешних программ: абзацы, таблицы (ячейки
  ## через TAB), сноски, концевые сноски и надписи. Колонтитулы, комментарии,
  ## рисунки и команды полей не извлекаются; автоматические номера списков не
  ## восстанавливаются. includeDeleted — включать текст, удалённый в режиме правки
  ## (как в readDocx; для Word 6/95 он не отделяется и остаётся). Зашифрованный файл — UnsupportedFormatError. Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readDoc("старый.doc")    "Заголовок\n\nАбзац\n\nА\tБ"
  var
    main, table: string
    modern = false
  block:
    var o = openOle(FN)
    defer: close(o)
    main = oleStream(o, "WordDocument")
    if len(main) < 0x60:
      if oleFind(o, "EncryptedPackage") >= 0:
        raise newException(UnsupportedFormatError, "readDoc: файл зашифрован: «" & FN & "»")
      raise newException(UnsupportedFormatError,
        "readDoc: нет потока WordDocument в «" & FN & "»")
    modern = le(main, 2, 2) >= 0xC1               # nFib: Word 97 и новее
    if modern:
      table = oleStream(o, if (le(main, 0x0A, 2) and 0x0200) != 0: "1Table" else: "0Table")
  if le(main, 0, 2) notin [0xA5EC, 0xA5DC]:
    raise newException(UnsupportedFormatError, "readDoc: неизвестная версия Word: «" & FN & "»")
  let flags = le(main, 0x0A, 2)
  if (flags and 0x0100) != 0:
    raise newException(UnsupportedFormatError, "readDoc: файл зашифрован: «" & FN & "»")

  # Длины частей документа (в символах) и таблица кусков.
  var
    parts: array[8, int]  # основной, сноски, колонтит., макросы, коммент., конц., надписи, надписи колонт.
    pieces: seq[DocPiece] = @[]
    rowEnds = initHashSet[int]()
    deleted: seq[tuple[a, b: int]] = @[]
  if modern:
    # FIB: 32 байта, затем массивы с длинами: csw × 2 байта и cslw × 4 байта.
    let
      lw = 34 + le(main, 32, 2) * 2 + 2           # начало fibRgLw
      fc = lw + le(main, lw - 2, 2) * 4 + 2       # начало fibRgFcLcb
    for k in 0 .. 7: parts[k] = le(main, lw + (3 + k) * 4, 4)
    pieces = docPieces(table, le(main, fc + 33 * 8, 4), le(main, fc + 33 * 8 + 4, 4), true)
    rowEnds = docRowEnds(main, table)
    if not includeDeleted: deleted = docDeletedRuns(main, table)
  else:
    for k in 0 .. 7: parts[k] = le(main, 0x34 + k * 4, 4)
    if (flags and 0x0004) != 0:                   # «быстрое сохранение»
      pieces = docPieces(main, le(main, 0x160, 4), le(main, 0x164, 4), false)
    if len(pieces) == 0:
      let
        start = le(main, 0x18, 4)                 # fcMin
        stop = le(main, 0x1C, 4)                  # fcMac
      add(pieces, DocPiece(first: 0, last: max(0, stop - start), at: start))

  # Кодировка однобайтовых кусков.
  var cp = 1252
  if not modern:
    cp = docCodepage(le(main, 6, 2))
    if cp == 1252 and
        looksCp1251Bytes(substr(main, le(main, 0x18, 4), le(main, 0x1C, 4) - 1)):
      cp = 1251
  let codes = byteTable(cp)

  # Нужные части: основной текст, сноски, концевые сноски, надписи.
  var
    t = DocText(buf: newStringOfCap(64 * 1024))
    first = 0
  for part in 0 .. 7:
    let last = first + min(parts[part], len(main))
    if part in [0, 1, 5, 6]:
      for piece in pieces:
        let
          a = max(first, piece.first)
          b = min(last, piece.last)
          width = if piece.wide: 2 else: 1
        for k in a ..< b:
          let at = piece.at + (k - piece.first) * width
          if at + width > len(main) or len(t.buf) >= MaxOfficeTextBytes: break
          if len(deleted) > 0 and insideRuns(deleted, at): continue
          let
            code = if piece.wide: le(main, at, 2) else: codes[ord(main[at])]
            rowEnd = code == 0x07 and
                     (if len(rowEnds) > 0: at + width in rowEnds else: t.cellMark)
          docSymbol(t, code, rowEnd)
      add(t.buf, '\n')
      t.fields = @[]
      t.commands = 0
    first = last
  result = normalizeParagraphs(replaceSymbolBullets(replace(t.buf, "\t\n", "\n")))

# --- XLS (Excel 5/95 и 97–2003, формат BIFF) -----------------------------------------
#
# Поток Workbook (Book) — цепочка записей «код (2 байта), длина (2), данные».
# Сначала идут общие сведения книги (кодировка, форматы, список листов, таблица
# общих строк SST), затем листы, каждый между BOF и EOF. Запись длиннее 8224 байт
# продолжается записями CONTINUE.

type
  BiffData = object
    ## Данные записи вместе с продолжениями CONTINUE и позиция чтения в них.
    parts: seq[string]
    part, at: int

  XlsCell = tuple[row, col: int, value: string]

  XlsBook = object
    ## Общие сведения книги, нужные для разбора ячеек.
    biff8: bool                    ## BIFF8 (Excel 97+) или BIFF5 (Excel 5/95)
    cp: int                        ## кодовая страница строк BIFF5
    date1904: bool                 ## даты отсчитываются от 1904 года
    formats: Table[int, string]    ## номер формата → строка формата
    xf: seq[int]                   ## стиль ячейки → номер формата
    dates: seq[bool]               ## стиль ячейки → это дата?
    shared: seq[string]            ## общие строки (SST)

proc biffByte(d: var BiffData): int =
  ## Служебная: очередной байт, с переходом в следующую часть; конец — 0.
  while d.part < len(d.parts) and d.at >= len(d.parts[d.part]):
    inc(d.part)
    d.at = 0
  if d.part >= len(d.parts): return 0
  result = ord(d.parts[d.part][d.at])
  inc(d.at)

proc biffNum(d: var BiffData; n: int): int =
  ## Служебная: целое little-endian из n байтов.
  for k in 0 ..< n: result = result or (biffByte(d) shl (8 * k))

proc biffString(d: var BiffData; lenBytes: int; book: XlsBook): string =
  ## Служебная: строка BIFF. BIFF8: длина, флаги, символы (по байту или UTF-16LE);
  ## если символы переходят в CONTINUE, там им предшествует новый байт флагов.
  ## BIFF5: длина и байты в кодовой странице книги.
  let count = biffNum(d, lenBytes)
  if not book.biff8:
    var raw = ""
    for _ in 1 .. count: add(raw, chr(biffByte(d)))
    return decodeCodepage(raw, book.cp)
  let flags = biffByte(d)
  var
    wide = (flags and 1) != 0
    runs = 0
    ext = 0
    lead = 0
  if (flags and 8) != 0: runs = biffNum(d, 2)     # участки форматирования
  if (flags and 4) != 0: ext = biffNum(d, 4)      # фонетика и пр.
  for _ in 1 .. count:
    if d.part >= len(d.parts): break
    if d.at >= len(d.parts[d.part]):
      inc(d.part)
      d.at = 0
      wide = (biffByte(d) and 1) != 0
    var code = biffNum(d, if wide: 2 else: 1)
    if code in 0xD800 .. 0xDBFF:
      lead = code
      continue
    if code in 0xDC00 .. 0xDFFF and lead != 0:
      code = 0x10000 + ((lead - 0xD800) shl 10) + (code - 0xDC00)
    lead = 0
    putRune(result, code)
  for _ in 1 .. min(runs * 4 + ext, 1 shl 20): discard biffByte(d)

proc biffRecord(data: string; at: var int; d: var BiffData): int =
  ## Служебная: читает запись с позиции at (вместе с CONTINUE), сдвигает at и
  ## возвращает код записи; -1 — поток кончился.
  if at + 4 > len(data): return -1
  result = le(data, at, 2)
  var length = le(data, at + 2, 2)
  d = BiffData(parts: @[substr(data, at + 4, at + 3 + length)])
  inc(at, 4 + length)
  while at + 4 <= len(data) and le(data, at, 2) == 0x003C:
    length = le(data, at + 2, 2)
    add(d.parts, substr(data, at + 4, at + 3 + length))
    inc(at, 4 + length)

proc xlsNumber(v: float; style: int; book: XlsBook): string =
  ## Служебная: число ячейки → текст с учётом формата даты. Не-число (так
  ## выглядят повреждённые данные) → "#NUM!".
  if v != v: return "#NUM!"
  var s = $v
  if endsWith(s, ".0"): setLen(s, len(s) - 2)
  if style >= 0 and style < len(book.dates) and book.dates[style]:
    return serialDate(s, book.date1904)
  result = s

func rkValue(rk: int): float =
  ## Служебная: сжатое число RK (бит 0 — «делить на 100», бит 1 — целое).
  ##
  ## ПРИМЕРЫ
  ##   rkValue(0x0000000A) → 2.0
  ##   rkValue(0x3FF00000) → 1.0
  if (rk and 2) != 0:
    result = float(ashr(cast[int32](uint32(rk)), 2))
  else:
    result = cast[float64](uint64(rk and 0xFFFF_FFFC) shl 32)
  if (rk and 1) != 0 and result == result: result = result / 100

func xlsError(code: int): string =
  ## Служебная: код ошибки ячейки → запись Excel (как в readXlsx).
  ##
  ## ПРИМЕРЫ
  ##   xlsError(0x07) → "#DIV/0!"
  ##   xlsError(0x2A) → "#N/A"
  case code
  of 0x00: "#NULL!"
  of 0x07: "#DIV/0!"
  of 0x0F: "#VALUE!"
  of 0x17: "#REF!"
  of 0x1D: "#NAME?"
  of 0x24: "#NUM!"
  of 0x2A: "#N/A"
  else: ""

proc xlsSheet(data: string; start: int; book: XlsBook; buf: var string) =
  ## Служебная: ячейки одного листа → строки TSV (только непустые ячейки).
  var
    at = start
    d: BiffData
    depth = 0                        # вложенные BOF — диаграммы внутри листа
    cells: seq[XlsCell] = @[]
    pending: tuple[row, col: int] = (-1, -1)   # формула, ждущая запись STRING
    total = 0

  template put(r, c: int; text: string) =
    let v = text
    if len(v) > 0 and total < MaxOfficeTextBytes:
      add(cells, (r, c, multiReplace(v, ("\r", ""), ("\n", " "), ("\t", " "))))
      inc(total, len(v))

  while true:
    let code = biffRecord(data, at, d)
    if code < 0: break
    if code in [0x0809, 0x0009, 0x0209, 0x0409]:
      inc(depth)
      continue
    if code == 0x000A:
      dec(depth)
      if depth <= 0: break
      continue
    if depth != 1: continue
    case code
    of 0x00FD, 0x0203, 0x027E, 0x0204, 0x00D6, 0x0205, 0x0006:
      let
        row = biffNum(d, 2)
        col = biffNum(d, 2)
        style = biffNum(d, 2)
      case code
      of 0x00FD:                                      # LABELSST
        let k = biffNum(d, 4)
        if k >= 0 and k < len(book.shared): put(row, col, book.shared[k])
      of 0x0203:                                      # NUMBER
        let bits = uint64(biffNum(d, 4)) or (uint64(biffNum(d, 4)) shl 32)
        put(row, col, xlsNumber(cast[float64](bits), style, book))
      of 0x027E:                                      # RK
        put(row, col, xlsNumber(rkValue(biffNum(d, 4)), style, book))
      of 0x0204, 0x00D6:                              # LABEL, RSTRING
        put(row, col, biffString(d, 2, book))
      of 0x0205:                                      # BOOLERR: логическое или ошибка
        let v = biffByte(d)
        if biffByte(d) == 0: put(row, col, if v != 0: "TRUE" else: "FALSE")
        else: put(row, col, xlsError(v))
      else:                                           # FORMULA: сохранённый результат
        let
          lo = biffNum(d, 4)
          hi = biffNum(d, 4)
        if (hi shr 16) == 0xFFFF:
          case lo and 0xFF
          of 0: pending = (row, col)
          of 1: put(row, col, if ((lo shr 16) and 0xFF) != 0: "TRUE" else: "FALSE")
          of 2: put(row, col, xlsError((lo shr 16) and 0xFF))
          else: discard
        else:
          put(row, col, xlsNumber(cast[float64](uint64(lo) or (uint64(hi) shl 32)),
                                  style, book))
    of 0x00BD:                                        # MULRK: ряд чисел в строке
      let
        row = biffNum(d, 2)
        col = biffNum(d, 2)
      for k in 0 ..< max(0, len(d.parts[0]) - 6) div 6:
        let style = biffNum(d, 2)
        put(row, col + k, xlsNumber(rkValue(biffNum(d, 4)), style, book))
    of 0x0207:                                        # STRING — результат формулы
      if pending.row >= 0: put(pending.row, pending.col, biffString(d, 2, book))
      pending = (-1, -1)
    else: discard

  sort(cells, proc(x, y: XlsCell): int =
    if x.row != y.row: cmp(x.row, y.row) else: cmp(x.col, y.col))
  for k in 0 ..< len(cells):
    if k > 0: add(buf, if cells[k].row == cells[k - 1].row: '\t' else: '\n')
    add(buf, cells[k].value)
  if len(cells) > 0: add(buf, '\n')

proc readXls*(FN: string): string =
  ## Текст XLS (Excel 5, 95, 97–2003) без внешних программ, в том же виде, что и
  ## readXlsx: для каждого листа — название и строки (TSV, только непустые ячейки).
  ## У формул берётся сохранённый результат, даты — «гггг-мм-дд». Примечания и
  ## диаграммы не извлекаются. Зашифрованный файл — UnsupportedFormatError.
  ## Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readXls("смета.xls")    "Смета\nРабота\tСрок\nБетон\t2026-12-22"
  var data: string
  block:
    var o = openOle(FN)
    defer: close(o)
    data = oleStream(o, "Workbook")
    if len(data) == 0: data = oleStream(o, "Book")
  if len(data) < 8:
    raise newException(UnsupportedFormatError, "readXls: нет потока Workbook в «" & FN & "»")
  var
    book = XlsBook(cp: 1252, formats: initTable[int, string]())
    sheets: seq[tuple[name: string, at: int]] = @[]
    at = 0
    d: BiffData
  if biffRecord(data, at, d) != 0x0809:
    raise newException(UnsupportedFormatError, "readXls: неподдерживаемая версия BIFF: «" & FN & "»")
  book.biff8 = biffNum(d, 2) >= 0x0600
  while true:
    let code = biffRecord(data, at, d)
    if code < 0 or code == 0x000A: break              # конец общих сведений
    case code
    of 0x002F:                                        # FILEPASS
      raise newException(UnsupportedFormatError, "readXls: файл зашифрован: «" & FN & "»")
    of 0x0042:                                        # CODEPAGE
      let cp = biffNum(d, 2)
      if cp != 1200:
        book.cp = if cp == 32769: 1252 elif cp == 32768: 10000 else: cp
    of 0x0022: book.date1904 = biffNum(d, 2) == 1     # DATEMODE
    of 0x041E:                                        # FORMAT
      let id = biffNum(d, 2)
      book.formats[id] = biffString(d, (if book.biff8: 2 else: 1), book)
    of 0x00E0:                                        # XF — стиль ячейки
      discard biffNum(d, 2)
      add(book.xf, biffNum(d, 2))
    of 0x0085:                                        # BOUNDSHEET
      let
        start = biffNum(d, 4)
        kind = biffNum(d, 2) shr 8
        name = biffString(d, 1, book)
      if kind == 0: add(sheets, (name, start))        # только обычные листы
    of 0x00FC:                                        # SST
      discard biffNum(d, 4)
      let count = biffNum(d, 4)
      for _ in 1 .. count:
        if d.part >= len(d.parts) or
            (d.part == high(d.parts) and d.at >= len(d.parts[d.part])): break
        add(book.shared, biffString(d, 2, book))
    else: discard
  for id in book.xf:
    add(book.dates, isDateFormat(id, getOrDefault(book.formats, id)))
  var buf = newStringOfCap(128 * 1024)
  for sheet in sheets:
    if len(buf) >= MaxOfficeTextBytes: break
    add(buf, sheet.name & "\n")
    xlsSheet(data, sheet.at, book, buf)
    add(buf, '\n')
  result = strip(buf)

# --- ODS и ODP ---------------------------------------------------------------------------

proc readOdfTables(FN, who: string): string =
  ## Служебная: общий разбор content.xml для ODS и ODP.
  let reader = openZip(FN, who)
  defer: close(reader)
  let data = zipText(reader, zipPaths(reader), "content.xml")
  if len(data) == 0:
    raise newException(TextError, who & ": нет content.xml в «" & FN & "»")
  var
    buf = newStringOfCap(128 * 1024)
    line = ""
    cells: seq[string] = @[]
    body = false
    skip = 0
    para = 0
    cell = 0
    repeats = 1
    table = false
  for ev in xmlEvents(data):
    case ev.part
    of xpOpen:
      case ev.name
      of "office:body": body = true
      of "office:annotation", "text:page-number", "text:date", "text:time": inc(skip)
      of "table:table":
        let title = attrValueOf(ev.attrs, "table:name")
        if body and len(title) > 0: add(buf, title & "\n")
      of "table:table-cell":
        inc(cell)
        let n = try: parseInt(attrValueOf(ev.attrs, "table:number-columns-repeated"))
                except ValueError: 1
        repeats = clamp(n, 1, 64)
        table = true
      of "text:p", "text:h": inc(para)
      of "text:s":
        let n = try: parseInt(attrValueOf(ev.attrs, "text:c")) except ValueError: 1
        if skip == 0: add(line, repeat(' ', clamp(n, 1, 64)))
      of "text:tab":
        if skip == 0 and para > 0: add(line, '\t')
      of "text:line-break":
        if skip == 0: add(line, ' ')
      else: discard
    of xpText:
      if body and para > 0 and skip == 0: add(line, ev.name)
    of xpClose:
      case ev.name
      of "office:annotation", "text:page-number", "text:date", "text:time": dec(skip)
      of "text:p", "text:h":
        dec(para)
        if cell > 0:
          add(line, ' ')
        elif para == 0:
          if len(strip(line)) > 0: add(buf, line & "\n")
          line = ""
      of "table:table-cell":
        dec(cell)
        if len(strip(line)) > 0:
          for _ in 1 .. repeats: add(cells, strip(line))
        line = ""
      of "table:table-row":
        if len(cells) > 0: add(buf, join(cells, "\t") & "\n")
        cells = @[]
        if len(buf) >= MaxOfficeTextBytes: break
      of "table:table", "draw:page": add(buf, '\n')
      else: discard
  # Таблицы ODS остаются построчными; абзацы презентации разделяются, как в ODT.
  result = if who == "readOds" and table: strip(buf) else: normalizeParagraphs(buf)

proc readOds*(FN: string): string =
  ## Текст ODS (LibreOffice Calc): названия листов и строки (TSV) в том виде, как
  ## они показаны в таблице. Повторяющиеся ячейки берутся один раз. Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readOds("смета.ods")    "Лист1\nБетон\t12"
  result = readOdfTables(FN, "readOds")

proc readOdp*(FN: string): string =
  ## Текст ODP (LibreOffice Impress): слайды и заметки докладчика. Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readOdp("доклад.odp")    "Заголовок\nПункт"
  result = readOdfTables(FN, "readOdp")

# --- FB2 (потоковый разбор: память не зависит от размера книги) ---------------------------

const
  Fb2LineTags = ["p", "v", "subtitle", "text-author", "th", "td"]
    ## Элементы, содержимое которых — одна строка текста.

  Fb2BlockTags = ["title", "section", "poem", "stanza", "epigraph", "cite", "table"]
    ## Структурные элементы: отделяются пустой строкой.

  Fb2SkipTags = ["description", "binary", "stylesheet", "image"]

func xmlEntityText(name: string): string =
  ## Служебная: замена сущности в потоковом разборе XML для имён, не определённых
  ## в XML (nbsp, mdash, ndash, hellip, laquo, raquo, shy). Неизвестные — "".
  ##
  ## ПРИМЕРЫ
  ##   xmlEntityText("nbsp") → " "
  ##   xmlEntityText("mdash") → "—"
  ##   xmlEntityText("shy") → ""
  ##   xmlEntityText("zzz") → ""
  case name
  of "nbsp": " "
  of "mdash": "—"
  of "ndash": "–"
  of "hellip": "…"
  of "laquo": "«"
  of "raquo": "»"
  of "shy": ""
  else: ""

proc fb2Text(data: string; includeNotes: bool): string =
  ## Служебная: текст FB2 из UTF-8 данных потоковым (событийным) разбором: память не
  ## зависит от размера книги. Первый <body> — текст книги, остальные — сноски
  ## (по includeNotes). Строка — p, v, subtitle, text-author («— автор»), ячейки таблиц;
  ## section, poem, stanza, epigraph, cite и т.п. отделяются пустой строкой.
  ## Описание, обложка и бинарные вложения пропускаются. Битый XML не фатален, если
  ## хоть что-то прочитано.
  ##
  ## ПРИМЕРЫ
  ##   fb2Text("<FictionBook><body><section><p>Раз</p><p>Два</p></section></body><body name=\"notes\"><section><p>Сноска</p></section></body></FictionBook>", false) → "Раз\n\nДва"
  ##   fb2Text("<FictionBook><body><section><p>Раз</p></section></body><body name=\"notes\"><section><p>Сноска</p></section></body></FictionBook>", true) → "Раз\n\nСноска"
  ##   fb2Text("<FictionBook><description><book-title>X</book-title></description><body><p>a<emphasis>б</emphasis>в</p></body></FictionBook>", false) → "aбв"
  ##   fb2Text("<FictionBook><body><epigraph><p>Текст</p><text-author>Автор</text-author></epigraph></body></FictionBook>", false) → "Текст\n\n— Автор"
  var
    x: XmlParser
    st = newStringStream(data)
    buf = newStringOfCap(len(data) div 2)
    cur = ""
    stack: seq[string] = @[]
    skipAt = -1
    bodies = 0
    inLine = false
    failed = ""
  open(x, st, "fb2", {reportWhitespace})
  defer: close(x)
  while true:
    next(x)
    case kind(x)
    of xmlEof: break
    of xmlError:
      failed = errorMsg(x)
      break
    of xmlElementStart, xmlElementOpen:
      let name = toLowerAscii(elementName(x))
      add(stack, name)
      if skipAt >= 0: continue
      if name in Fb2SkipTags: skipAt = len(stack)
      elif name == "body":
        inc(bodies)
        if bodies > 1 and not includeNotes: skipAt = len(stack)
        elif bodies > 1: add(buf, "\n\n")
      elif name in Fb2LineTags:
        cur = (if name == "text-author": "— " else: "")
        inLine = true
      elif name in Fb2BlockTags or name == "empty-line": add(buf, "\n")
    of xmlElementEnd:
      let name = toLowerAscii(elementName(x))
      if skipAt >= 0:
        if len(stack) <= skipAt: skipAt = -1
      elif name in Fb2LineTags:
        let line = strip(cur)
        if len(line) > 0:
          add(buf, line)
          add(buf, '\n')
        cur = ""
        inLine = false
      elif name in Fb2BlockTags: add(buf, "\n")
      if len(stack) > 0: setLen(stack, len(stack) - 1)
    of xmlCharData, xmlCData:
      if skipAt < 0 and inLine: add(cur, charData(x))
    of xmlWhitespace:
      if skipAt < 0 and inLine and len(cur) > 0: add(cur, ' ')
    of xmlEntity:
      if skipAt < 0 and inLine: add(cur, xmlEntityText(entityName(x)))
    else: discard
  if len(failed) > 0 and len(buf) == 0:
    raise newException(TextError, "readFb2: ошибка XML: " & failed)
  result = normalizeParagraphs(buf)

proc readFb2Bytes*(data: string; includeNotes: bool = true): string =
  ## Текст FB2 из памяти. Кодировка берётся из XML-декларации (windows-1251, koi8-r
  ## и т.д.) либо определяется автоматически. Обрыв файла не фатален: возвращается
  ## прочитанная часть (последний незавершённый абзац отбрасывается). includeNotes — добавить сноски.
  ##
  ## ПРИМЕРЫ
  ##   readFb2Bytes("<?xml version=\"1.0\" encoding=\"windows-1251\"?><FictionBook><body><section><p>\xCF\xF0\xE8\xE2\xE5\xF2</p></section></body></FictionBook>") → "Привет"
  ##   readFb2Bytes("<FictionBook><body><section><p>Раз</p><p>Дв") → "Раз"
  ##   readFb2Bytes("<FictionBook><body><p>a</p></body><body name=\"notes\"><p>n</p></body></FictionBook>", false) → "a"
  result = fb2Text(decodeXmlBytes(data), includeNotes)

proc readFb2*(FN: string; includeNotes: bool = true): string =
  ## Текст FB2-файла: заголовки, абзацы, эпиграфы, стихи, цитаты, таблицы (каждая
  ## строка — отдельный абзац), вложенные разделы. Без метаданных, картинок и обложки.
  ## includeNotes — добавить сноски (<body name="notes">). Бросает TextError.
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_z.fb2"; writeFile(fn, "<FictionBook><body><title><p>Глава 1</p></title><section><p>Текст.</p></section></body></FictionBook>"); let s = readFb2(fn); removeFile(fn); s) → "Глава 1\n\nТекст."
  ##   ⇒ readFb2("/нет/такого.fb2")    бросает TextError: «readFb2: не удалось прочитать…»
  var data: string
  try:
    data = readFile(FN)
  except CatchableError:
    raise newException(TextError,
      "readFb2: не удалось прочитать «" & FN & "»: " & getCurrentExceptionMsg())
  result = readFb2Bytes(data, includeNotes)

proc readFb2MetaBytes*(data: string): BookMeta =
  ## Метаданные из <description><title-info>: название, авторы («Фамилия Имя
  ## Отчество», либо ник), язык (нижний регистр), жанры, дата, серия, аннотация (абзацы
  ## через «\n»). Разбор останавливается на </description> — достаточно начала файла.
  ##
  ## ПРИМЕРЫ
  ##   readFb2MetaBytes("<FictionBook><description><title-info><genre>sf</genre><author><first-name>Иван</first-name><last-name>Ёжиков</last-name></author><book-title>Ёлки</book-title><lang>RU</lang></title-info></description></FictionBook>").title → "Ёлки"
  ##   readFb2MetaBytes("<FictionBook><description><title-info><author><first-name>Иван</first-name><middle-name>Петрович</middle-name><last-name>Ёжиков</last-name></author></title-info></description></FictionBook>").authors → @["Ёжиков Иван Петрович"]
  ##   readFb2MetaBytes("<FictionBook><description><title-info><lang>RU</lang><genre>sf</genre><genre>prose</genre></title-info></description></FictionBook>").lang → "ru"
  ##   readFb2MetaBytes("<FictionBook><description><title-info><sequence name=\"Серия\" number=\"1\"/></title-info></description></FictionBook>").series → "Серия"
  ##   readFb2MetaBytes("<FictionBook><description><title-info><annotation><p>Раз.</p><p>Два.</p></annotation></title-info></description></FictionBook>").annotation → "Раз.\nДва."
  ##   readFb2MetaBytes("мусор").title → ""
  var
    x: XmlParser
    src = decodeXmlBytes(data)
    st = newStringStream(src)
    stack: seq[string] = @[]
    cur = ""
    openName = ""
    first, middle, last, nick = ""
  open(x, st, "fb2meta", {reportWhitespace})
  defer: close(x)
  while true:
    next(x)
    case kind(x)
    of xmlEof, xmlError: break
    of xmlElementStart, xmlElementOpen:
      let name = toLowerAscii(elementName(x))
      add(stack, name)
      cur = ""
      openName = (if kind(x) == xmlElementOpen: name else: "")
      if name == "author":
        first = ""
        middle = ""
        last = ""
        nick = ""
    of xmlAttribute:
      if openName == "sequence" and attrKey(x) == "name" and len(result.series) == 0 and
          "title-info" in stack:
        result.series = attrValue(x)
    of xmlElementClose:
      openName = ""
    of xmlCharData, xmlCData:
      add(cur, charData(x))
    of xmlWhitespace:
      add(cur, ' ')
    of xmlEntity:
      add(cur, xmlEntityText(entityName(x)))
    of xmlElementEnd:
      let
        name = toLowerAscii(elementName(x))
        v = strip(cur)
      if "title-info" in stack:
        case name
        of "book-title": result.title = v
        of "lang": result.lang = toLowerAscii(v)
        of "genre": (if len(v) > 0: add(result.genres, v))
        of "date": (if len(result.date) == 0: result.date = v)
        of "first-name": first = v
        of "middle-name": middle = v
        of "last-name": last = v
        of "nickname": nick = v
        of "author":
          let full = join(filterIt([last, first, middle], len(it) > 0), " ")
          add(result.authors, (if len(full) > 0: full else: nick))
        of "p":
          if "annotation" in stack and len(v) > 0:
            result.annotation &= (if len(result.annotation) > 0: "\n" else: "") & v
        else: discard
      if name == "description": break
      if len(stack) > 0: setLen(stack, len(stack) - 1)
      cur = ""
    else: discard

# --- Прочие форматы и маршрутизация --------------------------------------------------

const
  ToolTimeoutMs* = 120_000
    ## Предел времени работы pdftotext/djvutxt на одну книгу (мс).

proc runTool(exe: string; args: openArray[string]; what: string;
             timeoutMs: int): string =
  ## Служебная: запускает внешнюю утилиту БЕЗ оболочки для аргументов. Текст утилита
  ## пишет во временный файл (он добавляется последним аргументом), stdout и stderr
  ## отбрасываются — так переполнение канала (взаимная блокировка) невозможно.
  ## По истечении timeoutMs процесс убивается и бросается TextError; нет утилиты в
  ## PATH — UnsupportedFormatError; код возврата ≠ 0 — TextError.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ runTool("pdftotext", ["-enc", "UTF-8", "a.pdf"], "readPdf", 120_000)   "Текст PDF…"
  ##   ⇒ runTool("нет_такой_утилиты", [], "readPdf", 1000)                      бросает UnsupportedFormatError
  let path = findExe(exe)
  if len(path) == 0:
    raise newException(UnsupportedFormatError,
      what & ": нужна утилита «" & exe & "» (не найдена в PATH)")
  let outFile = genTempPath("tp_", ".txt")
  defer: discard tryRemoveFile(outFile)
  var
    p: Process
    code = -1
  try:
    when defined(posix):
      p = startProcess("/bin/sh",
        args = concat(@["-c", "exec \"$0\" \"$@\" >/dev/null 2>&1", path], @args, @[outFile]),
        options = {})
    else:
      p = startProcess(path, args = concat(@args, @[outFile]), options = {poStdErrToStdOut})
  except CatchableError:
    raise newException(TextError, what & ": не удалось запустить «" & exe & "»")
  defer: close(p)
  let started = epochTime()
  code = waitForExit(p, timeoutMs)
  if running(p):
    kill(p)
    discard waitForExit(p)
    code = -1
  if code != 0 and (epochTime() - started) * 1000 >= float(timeoutMs) - 50:
    raise newException(TextError,
      what & ": «" & exe & "» не уложилась в " & $timeoutMs & " мс")
  if code != 0:
    raise newException(TextError, what & ": «" & exe & "» завершилась с кодом " & $code)
  try:
    result = readFile(outFile)
  except CatchableError:
    raise newException(TextError, what & ": «" & exe & "» не создала результат")

proc readPdf*(FN: string; timeoutMs: int = ToolTimeoutMs): string =
  ## Текст PDF через pdftotext (poppler-utils); нужна утилита в PATH. Перенос слов и
  ## жёсткое разбиение строк убираются. Не более timeoutMs мс на книгу (ToolTimeoutMs).
  ## PDF без текстового слоя (скан) даёт пустую строку — OCR здесь не выполняется.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readPdf("книга.pdf")          "Текст книги без переносов…"
  ##   ⇒ readPdf("книга.pdf", 5000)    бросает TextError, если pdftotext не уложилась в 5 с
  let raw = runTool("pdftotext", ["-enc", "UTF-8", "-nopgbrk", absolutePath(FN)],
                    "readPdf", timeoutMs)
  result = cleanText(raw, {cfDehyphenate, cfUnwrap, cfCollapse})

proc readDjvu*(FN: string; timeoutMs: int = ToolTimeoutMs): string =
  ## Текст DjVu через djvutxt (djvulibre); нужна утилита в PATH. Не более timeoutMs
  ## мс на книгу. DjVu без текстового слоя даёт пустую строку.
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readDjvu("книга.djvu")    "Текст книги…"
  let raw = runTool("djvutxt", [absolutePath(FN)], "readDjvu", timeoutMs)
  result = cleanText(raw, {cfDehyphenate, cfUnwrap, cfCollapse})

const
  MaxUnpackedBytes* = 1 shl 30
    ## Предел размера распакованного gzip (1 ГиБ): защита от «бомб» в массовой обработке.

func gzipDeclaredSize(data: string): int =
  ## Служебная: размер данных до сжатия из трейлера gzip (ISIZE, младшие 32 бита);
  ## 0 — слишком короткие данные. Позволяет отвергнуть «бомбу» до распаковки.
  ##
  ## ПРИМЕРЫ
  ##   gzipDeclaredSize("x".repeat(14) & "\x05\x00\x00\x00") → 5
  ##   gzipDeclaredSize("x".repeat(14) & "\x00\x00\x00\x01") → 16777216
  ##   gzipDeclaredSize("short") → 0
  if len(data) < 18: return 0
  let n = len(data)
  result = ord(data[n - 4]) or (ord(data[n - 3]) shl 8) or
           (ord(data[n - 2]) shl 16) or (ord(data[n - 1]) shl 24)

proc readTextFromBytes*(data: string; clean: CleanPref = {}; depth: int = 0): string =
  ## Текст из содержимого, находящегося в памяти: FB2, RTF, HTML/XML, обычный текст в
  ## любой кодировке, GZIP (рекурсивно, не глубже 3 уровней; распаковка > MaxUnpackedBytes
  ## отвергается). Для бинарных данных — UnsupportedFormatError. clean применяется к
  ## обычному тексту (см. cleanText).
  ##
  ## ПРИМЕРЫ
  ##   readTextFromBytes("Привет") → "Привет"
  ##   readTextFromBytes("\xCF\xF0\xE8\xE2\xE5\xF2, \xEC\xE8\xF0! \xDD\xF2\xEE \xF2\xE5\xF1\xF2") → "Привет, мир! Это тест"
  ##   readTextFromBytes("<html><body><p>Раз</p><p>Два</p></body></html>") → "Раз\n\nДва"
  ##   readTextFromBytes("<FictionBook><body><p>Текст</p></body></FictionBook>") → "Текст"
  ##   readTextFromBytes(compress("Сжатый текст", dataFormat = dfGzip)) → "Сжатый текст"
  ##   readTextFromBytes("a  b\n\n\n\nc", {cfCollapse}) → "a b\n\nc"
  ##   ⇒ readTextFromBytes("\x00\x01\x02")    бросает UnsupportedFormatError
  if startsWith(data, "\x1F\x8B"):
    if depth > 2: raise newException(TextError, "readTextFromBytes: слишком глубокая вложенность gzip")
    if gzipDeclaredSize(data) > MaxUnpackedBytes:
      raise newException(TextError, "readTextFromBytes: gzip распаковывается в > 1 ГиБ")
    try:
      return readTextFromBytes(uncompress(data), clean, depth + 1)
    except ZippyError:
      raise newException(TextError, "readTextFromBytes: повреждённый gzip: " & getCurrentExceptionMsg())
  if startsWith(data, "{\\rtf"): return readRtfBytes(data)
  case sniffTextKind(data[0 ..< min(len(data), 4096)])
  of "fb2": result = readFb2Bytes(data)
  of "html", "xml": result = htmlToText(data)
  of "txt": result = cleanText(decodeToUtf8(data), clean)
  else: raise newException(UnsupportedFormatError, "readTextFromBytes: бинарные данные")

proc readZipText(FN: string; clean: CleanPref): string =
  ## Служебная: обычный ZIP (в т.ч. «книга.fb2.zip»): читается лучший текстовый файл
  ## внутри — по приоритету расширений fb2, txt, html, htm, xhtml, xml. Нет такого —
  ## UnsupportedFormatError. Размер записи до распаковки не проверяется (библиотека
  ## zippy его не отдаёт) — для недоверенных архивов ограничивайте размер файла
  ## через tryReadText(maxFileBytes).
  ##
  ## ПРИМЕРЫ
  ##   ⇒ readZipText("книга.fb2.zip", {})     текст FB2 внутри архива
  ##   ⇒ readZipText("картинки.zip", {})      бросает UnsupportedFormatError: «нет читаемого текста»
  let reader = openZip(FN, "readText")
  defer: close(reader)
  var
    best = ""
    bestRank = high(int)
  for p in zipPaths(reader):
    let rank = find(["fb2", "txt", "html", "htm", "xhtml", "xml"], getFileExtension(p))
    if rank >= 0 and rank < bestRank:
      best = p
      bestRank = rank
  if len(best) == 0:
    raise newException(UnsupportedFormatError, "readText: в «" & FN & "» нет читаемого текста")
  result = readTextFromBytes(zipEntry(reader, best), clean)

proc readText*(FN: string; clean: CleanPref = {}): string =
  ## Универсальное чтение текста из файла. Формат определяется по СОДЕРЖИМОМУ, а не
  ## расширению: fb2, epub, doc, docx, rtf, xls, xlsx, ppt, pptx, odt, ods, odp,
  ## html/xml, txt (любая кодировка, в т.ч. UTF-16),
  ## gzip, zip (в т.ч. fb2.zip), pdf (pdftotext), djvu (djvutxt). clean — правила
  ## cleanText для обычного текста (например {cfUnwrap}). Бросает TextError;
  ## UnsupportedFormatError — для зашифрованных файлов, бинарных данных и при
  ## отсутствии внешней утилиты.
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_1.txt"; writeFile(fn, "\xCF\xF0\xE8\xE2\xE5\xF2, \xEC\xE8\xF0! \xDD\xF2\xEE \xF2\xE5\xF1\xF2"); let s = readText(fn); removeFile(fn); s) → "Привет, мир! Это тест"
  ##   (let fn = getTempDir() / "tp_doc_2.dat"; writeFile(fn, "<FictionBook><body><section><p>Раз</p></section></body></FictionBook>"); let s = readText(fn); removeFile(fn); s) → "Раз"
  ##   (let fn = getTempDir() / "tp_doc_3.txt"; writeFile(fn, "строка один\nстрока два"); let s = readText(fn, {cfCollapse}); removeFile(fn); s) → "строка один\nстрока два"
  ##   ⇒ readText("пустой.txt")       бросает TextError: «пустой файл»
  ##   ⇒ readText("нет.txt")          бросает TextError: «файл не найден»
  ##   (let fn = getTempDir() / "tp_doc_20.doc"; writeFile(fn, "{\\rtf1\\ansi\\ansicpg1251 \\'cf\\'f0}"); let s = readText(fn); removeFile(fn); s) → "Пр"
  case getFileType(FN)
  of "fb2": result = readFb2(FN)
  of "epub": result = readEpub(FN)
  of "docx": result = readDocx(FN)
  of "odt": result = readOdt(FN)
  of "xlsx": result = readXlsx(FN)
  of "pptx": result = readPptx(FN)
  of "ppt": result = readPpt(FN)
  of "ods": result = readOds(FN)
  of "odp": result = readOdp(FN)
  of "zip": result = readZipText(FN, clean)
  of "pdf": result = readPdf(FN)
  of "djvu": result = readDjvu(FN)
  of "doc": result = readDoc(FN)
  of "xls": result = readXls(FN)
  of "rtf": result = readRtf(FN)
  of "gzip", "html", "xml", "txt":
    var data: string
    try:
      data = readFile(FN)
    except CatchableError:
      raise newException(TextError,
        "readText: не удалось прочитать «" & FN & "»: " & getCurrentExceptionMsg())
    result = readTextFromBytes(data, clean)
  else:
    if not fileExists(FN):
      raise newException(TextError, "readText: файл не найден: «" & FN & "»")
    if getFileSize(FN) == 0:
      raise newException(TextError, "readText: пустой файл: «" & FN & "»")
    raise newException(UnsupportedFormatError, "readText: неизвестный формат: «" & FN & "»")

proc readBookMeta*(FN: string): BookMeta =
  ## Метаданные книги: FB2 и FB2.ZIP — из <description>, EPUB — из OPF; для прочих
  ## форматов — только название по имени файла (titleFromFileName). Пустое название
  ## всегда заменяется именем файла; ошибки чтения не бросаются.
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_Автор_-_Книга.txt"; writeFile(fn, "текст"); let t = readBookMeta(fn).title; removeFile(fn); t) → "tp doc Автор - Книга"
  ##   (let fn = getTempDir() / "tp_doc_4.fb2"; writeFile(fn, "<FictionBook><description><title-info><book-title>Ёлки</book-title><lang>ru</lang></title-info></description><body><p>x</p></body></FictionBook>"); let m = readBookMeta(fn); removeFile(fn); (m.title, m.lang)) → ("Ёлки", "ru")
  ##   readBookMeta("/нет/такой/книги.fb2.zip").title → "книги"
  try:
    case getFileType(FN)
    of "fb2": result = readFb2MetaBytes(readHead(FN, 512 * 1024))
    of "epub": result = readEpubMeta(FN)
    of "zip":
      let reader = openZip(FN, "readBookMeta")
      defer: close(reader)
      for p in zipPaths(reader):
        if getFileExtension(p) == "fb2":
          let data = zipEntry(reader, p)
          result = readFb2MetaBytes(truncateUtf8(data, 512 * 1024))
          break
    else: discard
  except CatchableError:
    discard
  if len(result.title) == 0: result.title = titleFromFileName(FN)

# --- Кодировки файлов и XML-узлы ------------------------------------------------------

proc getCpFromFb2Header*(FN: string): string =
  ## Кодировка из XML-декларации файла (FB2 и любой XML) в нижнем регистре; "utf-8"
  ## при отсутствии декларации. Бросает IOError, если файл не открылся.
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_5.fb2"; writeFile(fn, "<?xml version=\"1.0\" encoding=\"Windows-1251\"?><a/>"); let c = getCpFromFb2Header(fn); removeFile(fn); c) → "windows-1251"
  ##   (let fn = getTempDir() / "tp_doc_6.fb2"; writeFile(fn, "<a/>"); let c = getCpFromFb2Header(fn); removeFile(fn); c) → "utf-8"
  result = xmlDeclaredEncoding(readHead(FN, 512))

proc convertToUtf8*(FN: string; CP: string = "windows-1251") =
  ## Перекодирует файл FN из CP в UTF-8 на месте (атомарно, без BOM). CP = "" или
  ## "auto" — кодировка определяется автоматически. Для XML заменяет encoding="…" в
  ## декларации на "UTF-8". Если файл уже UTF-8 (или CP — UTF-8) — не изменяется.
  ## Бросает IOError.
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_7.txt"; writeFile(fn, "\xCF\xF0\xE8\xE2\xE5\xF2"); convertToUtf8(fn); let s = readFile(fn); removeFile(fn); s) → "Привет"
  ##   (let fn = getTempDir() / "tp_doc_8.txt"; writeFile(fn, "\xD0\xD2\xC9\xD7\xC5\xD4"); convertToUtf8(fn, "koi8-r"); let s = readFile(fn); removeFile(fn); s) → "привет"
  ##   (let fn = getTempDir() / "tp_doc_9.txt"; writeFile(fn, "Привет"); convertToUtf8(fn, "auto"); let s = readFile(fn); removeFile(fn); s) → "Привет"
  ##   (let fn = getTempDir() / "tp_doc_10.xml"; writeFile(fn, "<?xml version=\"1.0\" encoding=\"windows-1251\"?><a>\xCF\xF0</a>"); convertToUtf8(fn); let s = readFile(fn); removeFile(fn); s) → "<?xml version=\"1.0\" encoding=\"UTF-8\"?><a>Пр</a>"
  var raw: string
  try:
    raw = readFile(FN)
  except CatchableError:
    raise newException(IOError,
      "convertToUtf8: не удалось прочитать «" & FN & "»: " & getCurrentExceptionMsg())
  let auto = normEncodingName(CP) in ["", "auto"]
  if not auto and normEncodingName(CP) in ["utf8", "utf8bom"]: return
  var converted: string
  try:
    converted = (if auto: decodeToUtf8(raw) else: decodeFrom(raw, CP))
  except CatchableError:
    raise newException(IOError,
      "convertToUtf8: не удалось перекодировать «" & FN & "»: " & getCurrentExceptionMsg())
  converted = forceXmlUtf8Decl(converted)
  if converted != raw: writeFileAtomic(FN, converted)

proc extractText*(node: XmlNode; RES: var string) =
  ## Дописывает в RES весь текст узла XML и его потомков; между текстовыми узлами
  ## ставится пробел (innerText из xmltree склеил бы «Слово»+«другое»).
  ##
  ## ПРИМЕРЫ
  ##   (var s = ""; extractText(parseXml("<a><b>Слово</b><c>другое</c></a>"), s); s) → "Слово другое "
  ##   (var s = "x"; extractText(parseXml("<a/>"), s); s) → "x"
  case kind(node)
  of xnText, xnCData:
    add(RES, text(node))
    add(RES, ' ')
  of xnElement:
    for sub in items(node): extractText(sub, RES)
  else: discard



# =============================================================================
# 7. ПАКЕТНАЯ ОБРАБОТКА БОЛЬШИХ КОЛЛЕКЦИЙ
# =============================================================================

proc tryReadText*(FN: string; text: var string; err: var string;
                  maxBytes: int = 0; clean: CleanPref = {};
                  maxFileBytes: int64 = 0): bool =
  ## Безопасное чтение для массовых циклов: не бросает исключений. true — text
  ## заполнен (при maxBytes > 0 обрезан по границе символа); false — err содержит
  ## причину, text пуст. maxFileBytes > 0 отвергает файлы больше этого размера до
  ## чтения (защита памяти от гигантских файлов и архивов).
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_11.txt"; writeFile(fn, "Привет мир"); var t, e: string; let ok = tryReadText(fn, t, e); removeFile(fn); (ok, t, e)) → (true, "Привет мир", "")
  ##   (let fn = getTempDir() / "tp_doc_12.txt"; writeFile(fn, "абвгд"); var t, e: string; let ok = tryReadText(fn, t, e, maxBytes = 5); removeFile(fn); (ok, t)) → (true, "аб")
  ##   (let fn = getTempDir() / "tp_doc_13.txt"; writeFile(fn, "абвгд"); var t, e: string; let ok = tryReadText(fn, t, e, maxFileBytes = 5); removeFile(fn); (ok, t, len(e) > 0)) → (false, "", true)
  ##   (var t, e: string; (tryReadText("/нет/такого.txt", t, e), t, len(e) > 0)) → (false, "", true)
  try:
    if maxFileBytes > 0 and getFileSize(FN) > maxFileBytes:
      raise newException(TextError, "файл больше " & $maxFileBytes & " байт: «" & FN & "»")
    text = readText(FN, clean)
    if maxBytes > 0: text = truncateUtf8(text, maxBytes)
    err = ""
    result = true
  except CatchableError:
    text = ""
    err = getCurrentExceptionMsg()
    result = false

proc loadBook*(FN: string; info: var BookInfo; err: var string; maxBytes: int = 0;
               maxFileBytes: int64 = 0; clean: CleanPref = BestClean): bool =
  ## Сквозная подготовка одной книги для индексатора; не бросает исключений. Читает
  ## текст (readText + cleanText по clean), отбрасывает пустые и «нечитаемые» книги
  ## (кракозябры, OCR-мусор — проверка фрагмента из середины), собирает метаданные,
  ## язык (из метаданных либо detectLanguage), статистику и два отпечатка
  ## (contentHash — точный дубликат, simHash64 — почти-дубликат). true — info
  ## заполнен; false — err содержит причину, info.path и info.fileType всё равно
  ## заданы. Типичный цикл по 600 тысячам книг:
  ##   var info: BookInfo; var err: string
  ##   for f in walkBookFiles(root):
  ##     if loadBook(f, info, err, maxFileBytes = 500_000_000): index(info) else: log(f, err)
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_14.txt"; writeFile(fn, repeat("Мама мыла раму. ", 50)); var info: BookInfo; var e: string; let ok = loadBook(fn, info, e); removeFile(fn); (ok, info.lang, info.stats.words, info.fileType)) → (true, "ru", 150, "txt")
  ##   (let fn = getTempDir() / "tp_doc_15.txt"; writeFile(fn, "   \n"); var info: BookInfo; var e: string; let ok = loadBook(fn, info, e); removeFile(fn); (ok, info.fileType, len(e) > 0)) → (false, "txt", true)
  ##   (let fn = getTempDir() / "tp_doc_16.txt"; writeFile(fn, repeat("Ð¿Ñ€Ð¸Ð²ÐµÑ‚ Ð¼Ð¸Ñ€ ", 50)); var info: BookInfo; var e: string; let ok = loadBook(fn, info, e); removeFile(fn); ok) → false
  info = BookInfo(path: FN, fileType: getFileType(FN))
  if not tryReadText(FN, info.text, err, maxBytes, clean, maxFileBytes): return false
  if len(strip(info.text)) == 0:
    err = "в книге нет текста: «" & FN & "»"
    return false
  # Таблица может состоять почти из одних чисел: доля букв для неё не показатель.
  if info.fileType notin ["xls", "xlsx", "ods"] and
      not looksLikeText(sampleMiddle(info.text, 65536)):
    err = "не похоже на текст (кодировка или мусор): «" & FN & "»"
    return false
  info.meta = readBookMeta(FN)
  info.lang = (if len(info.meta.lang) > 0: info.meta.lang else: detectLanguage(info.text))
  info.stats = textStats(info.text)
  info.contentHash = contentHash(info.text)
  info.simHash = simHash64(info.text)
  err = ""
  result = true

iterator walkBookFiles*(root: string; exts: seq[string] = BookExts;
                        followSymlinks: bool = false): string =
  ## Лениво обходит каталог (хоть с миллионом файлов) и выдаёт пути файлов с
  ## расширениями из exts (по умолчанию BookExts). «.fb2.zip» считается «zip».
  ## Символические ссылки по умолчанию не разворачиваются (нет циклов).
  ##
  ## ПРИМЕРЫ
  ##   (let d = getTempDir() / "tp_doc_walk"; createDir(d / "sub"); writeFile(d / "a.fb2", "x"); writeFile(d / "sub" / "b.TXT", "x"); writeFile(d / "c.exe", "x"); let n = len(toSeq(walkBookFiles(d))); removeDir(d); n) → 2
  ##   (let d = getTempDir() / "tp_doc_walk2"; createDir(d); writeFile(d / "a.fb2", "x"); writeFile(d / "c.exe", "x"); let n = len(toSeq(walkBookFiles(d, @["exe"]))); removeDir(d); n) → 1
  let
    follow = (if followSymlinks: {pcDir, pcLinkToDir} else: {pcDir})
    yields = (if followSymlinks: {pcFile, pcLinkToFile} else: {pcFile})
  for path in walkDirRec(root, yieldFilter = yields, followFilter = follow):
    if getFileExtension(path) in exts: yield path

iterator fileBlocks*(FN: string; blockBytes: int = 1 shl 22): string =
  ## Читает огромный текстовый файл (UTF-8) блоками примерно blockBytes байт (не
  ## меньше 1024), разрезая по границе абзаца/предложения/слова и никогда — посреди
  ## символа UTF-8. Память: O(blockBytes), независимо от размера файла. Склейка блоков
  ## даёт исходный файл без потерь. Не-UTF-8 файл предварительно перекодируйте
  ## (convertToUtf8).
  ##
  ## ПРИМЕРЫ
  ##   (let fn = getTempDir() / "tp_doc_17.txt"; let text = repeat("слово ", 1000); writeFile(fn, text); let blocks = toSeq(fileBlocks(fn, 1025)); removeFile(fn); (join(blocks, "") == text, len(blocks) > 1, allIt(blocks, isValidUtf8(it)))) → (true, true, true)
  ##   (let fn = getTempDir() / "tp_doc_18.txt"; let text = repeat("я", 5000); writeFile(fn, text); let blocks = toSeq(fileBlocks(fn, 1025)); removeFile(fn); (join(blocks, "") == text, allIt(blocks, isValidUtf8(it)))) → (true, true)
  ##   (let fn = getTempDir() / "tp_doc_19.txt"; writeFile(fn, ""); let n = len(toSeq(fileBlocks(fn))); removeFile(fn); n) → 0
  let F = open(FN, fmRead)
  defer: close(F)
  var
    raw = newString(max(1024, blockBytes))
    carry = ""
  while true:
    let got = readBuffer(F, addr raw[0], len(raw))
    if got <= 0: break
    var chunk = carry & substr(raw, 0, got - 1)
    if got < len(raw):
      carry = ""
      yield chunk
      break
    var cut = findCut(chunk, len(chunk) * 3 div 4, len(chunk), 1)
    if cut <= 0: cut = completeUtf8Prefix(chunk, len(chunk))
    if cut <= 0: cut = len(chunk)
    carry = substr(chunk, cut)
    setLen(chunk, cut)
    yield chunk
  if len(carry) > 0: yield carry







