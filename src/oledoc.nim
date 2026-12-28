################################################################
##  oledoc.nim — .doc, которые readDoc из TextProcessing не берёт с ходу
##
##  1. Word 6/95 восточных версий (0x8098, 0x8099, 0xA697, 0xA699): в них
##     два байта на символ, и readDoc их не читает.
##  2. Пустой документ-обёртка: весь текст во вложенных Word-документах
##     (ObjectPool/…/WordDocument).
##
##  Для вложенных документов разбор Word не повторяется: во временной копии
##  файла меняется «корень» каталога OLE, и копию читает readDoc.
################################################################

import std/[os, strutils, tempfiles]
import textprocessing/readers/doc
from textprocessing/charsets import utf16ToUtf8
import oldword


const
  asianIdents = [0x8098, 0x8099, 0xA697, 0xA699]
  endOfChain = 0xFFFFFFFA      ## значения от этого и выше — не номера секторов
  maxEmbedded = 20             ## вложенных документов самое большее


proc u(s: string, at, n: int): int =
  ## Число из n байт, младший первым; за концом строки — 0.
  if at >= 0 and at + n <= len(s):
    for i in countdown(n - 1, 0):
      result = result shl 8 or ord(s[at + i])


proc put(s: var string, at, v, n: int) =
  for i in 0 ..< n:
    s[at + i] = chr((v shr (8 * i)) and 255)


type Dir = object
  at: seq[int]        ## смещения записей каталога в файле
  size: int           ## размер сектора
  fat: seq[int]       ## номера секторов, где лежит FAT


proc readDir(data: string): Dir =
  if len(data) < 512 or not data.startsWith("\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1"):
    return
  result.size = 1 shl u(data, 0x1E, 2)
  if result.size notin [512, 4096]:
    return
  let
    ss = result.size
    limit = len(data) div ss
  # Где лежат секторы FAT: 109 номеров в заголовке, остальные — в цепочке DIFAT.
  var fat: seq[int] = @[]
  for i in 0 ..< 109:
    add(fat, u(data, 0x4C + 4 * i, 4))
  var next = u(data, 0x44, 4)
  var steps = 0
  while next < endOfChain and steps < limit:
    for i in 0 ..< ss div 4 - 1:
      add(fat, u(data, (next + 1) * ss + 4 * i, 4))
    next = u(data, (next + 1) * ss + ss - 4, 4)
    inc(steps)
  result.fat = fat
  var sector = u(data, 0x30, 4)
  steps = 0
  while sector < endOfChain and (sector + 2) * ss <= len(data) and steps < limit:
    for i in 0 ..< ss div 128:
      add(result.at, (sector + 1) * ss + 128 * i)
    let k = sector div (ss div 4)
    if k >= len(fat) or fat[k] >= endOfChain:
      break
    sector = u(data, (fat[k] + 1) * ss + 4 * (sector mod (ss div 4)), 4)
    inc(steps)


proc stream(data: string, d: Dir, entry: int): string =
  ## Поток из обычных секторов (не короче 4096 байт), по цепочке FAT.
  let
    ss = d.size
    total = min(u(data, entry + 0x78, 4), len(data))
  if total < 4096:
    return
  var sector = u(data, entry + 0x74, 4)
  while len(result) < total and sector < endOfChain and (sector + 2) * ss <= len(data):
    add(result, substr(data, (sector + 1) * ss, (sector + 2) * ss - 1))
    let k = sector div (ss div 4)
    if k >= len(d.fat) or d.fat[k] >= endOfChain:
      break
    sector = u(data, (d.fat[k] + 1) * ss + 4 * (sector mod (ss div 4)), 4)
  setLen(result, min(len(result), total))


proc asianText(s: string): string =
  ## Текст восточного Word 6/95: UTF-16LE, куски — по таблице (как в antiword).
  let flags = u(s, 0x0A, 2)
  if (flags and 0x0100) != 0:                 # зашифрован
    return
  var raw = ""
  proc piece(at, chars: int) =
    if at >= 0 and chars > 0 and at < len(s):
      add(raw, utf16ToUtf8(substr(s, at, at + 2 * min(chars, len(s)) - 1), false))
  if (flags and 0x0004) == 0:                 # обычное сохранение
    var chars = 0
    for at in countup(0x34, 0x44, 4):
      inc(chars, u(s, at, 4))
    piece(u(s, 0x18, 4), chars)
  else:                                       # «быстрое»: таблица кусков
    var at = u(s, 0x160, 4)
    let fin = min(at + u(s, 0x164, 4), len(s))
    while at < fin:
      let kind = ord(s[at])
      inc(at)
      if kind == 1:                           # свойства — пропустить
        inc(at, 2 + u(s, at, 2))
      elif kind == 2:
        let n = (u(s, at, 2) - 4) div 12
        inc(at, 4)
        for i in 0 ..< min(n, len(s) div 12):
          piece(u(s, at + (n + 1) * 4 + 8 * i + 2, 4),
                u(s, at + 4 * (i + 1), 4) - u(s, at + 4 * i, 4))
        break
      elif kind != 0:
        break
      else:
        inc(at)
  result = wordPlain(raw)


proc name(data: string, entry: int): string =
  for i in 0 ..< min(u(data, entry + 0x40, 2) div 2 - 1, 31):
    add(result, data[entry + 2 * i])


proc children(data: string, d: Dir, id: int): seq[int] =
  ## Дети хранилища id: обход дерева соседей без рекурсии и без зацикливания.
  var
    todo = @[u(data, d.at[id] + 0x4C, 4)]
    seen = newSeq[bool](len(d.at))
  while len(todo) > 0:
    let c = pop(todo)
    if c < 0 or c >= len(d.at) or seen[c]:
      continue
    seen[c] = true
    add(result, c)
    add(todo, u(data, d.at[c] + 0x44, 4))
    add(todo, u(data, d.at[c] + 0x48, 4))


proc readCopy(data: string): string =
  try:
    let (f, path) = createTempFile("dtd", ".doc")
    try:
      write(f, data)
      close(f)
      result = readDoc(path)
    finally:
      removeFile(path)
  except CatchableError:
    result = ""


proc oleDocText*(data: string): string =
  ## Текст в UTF-8; "" — ни один из двух случаев не подошёл.
  let d = readDir(data)
  if len(d.at) == 0:
    return
  # Сначала сам документ (восточный Word).
  for c in children(data, d, 0):
    if cmpIgnoreCase(name(data, d.at[c]), "WordDocument") == 0:
      let main = stream(data, d, d.at[c])
      if u(main, 0, 2) in asianIdents:
        result = asianText(main)
  if len(strip(result)) > 0:
    return
  # Затем вложенные: хранилище становится «корнем» копии.
  var found = 0
  for id in 1 ..< len(d.at):
    if u(data, d.at[id] + 0x42, 1) != 1:       # не хранилище
      continue
    for c in children(data, d, id):
      if cmpIgnoreCase(name(data, d.at[c]), "WordDocument") == 0 and found < maxEmbedded:
        inc(found)
        var copy = data
        put(copy, d.at[0] + 0x4C, u(data, d.at[id] + 0x4C, 4), 4)
        let t = strip(readCopy(copy))
        if len(t) > 0 and t notin result:
          add(result, t & "\n\n")
