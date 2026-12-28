################################################################
##  oldword.nim — Word для DOS, Word 1–2 для Windows, Word 4–5 для Mac
##
##  Эти форматы старше Word 6 и TextProcessing их не читает. Это не
##  OLE-контейнеры: после заголовка идёт один сплошной однобайтовый текст,
##  границы которого записаны в заголовке. «Быстро сохранённые» и
##  зашифрованные файлы не поддерживаются.
################################################################

import std/[strutils, encodings]
from textprocessing/charsets import decodeCodepage


proc le32(s: string, at: int): int =
  for i in countdown(3, 0):
    result = result shl 8 or ord(s[at + i])


proc be32(s: string, at: int): int =
  for i in 0 .. 3:
    result = result shl 8 or ord(s[at + i])


proc isCyrillic(raw: string): bool =
  ## Кодовая страница в этих файлах не записана. В русском тексте байтов со
  ## старшим битом больше, чем латинских букв; в западном — это редкие é, ü.
  var high, latin = 0
  for c in raw:
    if c >= '\x80':
      inc(high)
    elif c in Letters:
      inc(latin)
  result = high > latin


proc wordPlain*(raw: string): string =
  ## Убрать служебные символы Word; команды полей (между \x13 и \x14) не текст.
  var inCommand = false
  for c in raw:
    case c
    of '\x13': inCommand = true
    of '\x14', '\x15': inCommand = false
    else:
      if inCommand:
        continue
      case c
      of '\r', '\x0B', '\x0C': add(result, '\n')
      of '\x07', '\t':         add(result, '\t')
      of '\x1E':               add(result, '-')     # неразрывный дефис
      of '\0' .. '\x06', '\x08', '\x0E' .. '\x12', '\x16' .. '\x1D', '\x1F': discard
      else:                    add(result, c)


proc oldWordText*(data: string): string =
  ## Текст в UTF-8; "" — файл не этого формата или прочитать его нельзя.
  if len(data) < 128:
    return
  var
    first, last: int
    latinCp, cyrCp: int
    mac = false
  if data[0] in {'\x9B', '\xDB'} and data[1] == '\xA5' and len(data) >= 384:
    # Word 1.x и 2.0 для Windows
    let flags = ord(data[10]) or ord(data[11]) shl 8
    if (flags and 0x0104) != 0:          # шифрование или быстрое сохранение
      return
    first = le32(data, 0x18)
    last = first
    for at in countup(0x34, 0x44, 4):    # текст, сноски, колонтитулы и пр.
      inc(last, le32(data, at))
    (latinCp, cyrCp) = (1252, 1251)
  elif data.startsWith("\x31\xBE\x00\x00\x00\xAB"):
    # Word для DOS
    if (ord(data[0x75]) and 0x02) != 0:
      return
    first = 128
    last = le32(data, 0x0E)
    (latinCp, cyrCp) = (437, 866)
  elif data[0] == '\xFE' and data[1] == '\x37' and len(data) >= 256:
    # Word 4 и 5 для Macintosh
    if (ord(data[10]) and 0x20) != 0:
      return
    first = be32(data, 0x14)
    last = be32(data, 0x18)
    mac = true
  else:
    return
  if first < 128 or first >= len(data) or last <= first:
    return
  let raw = wordPlain(substr(data, first, min(last, len(data)) - 1))
  if len(strip(raw)) > 0:
    if mac:
      # decodeCodepage кодировок Macintosh не знает — берём iconv.
      try:
        result = convert(raw, "UTF-8", if isCyrillic(raw): "MAC-CYRILLIC" else: "MACINTOSH")
      except EncodingError:
        result = ""
    else:
      result = decodeCodepage(raw, if isCyrillic(raw): cyrCp else: latinCp)
