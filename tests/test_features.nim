################################################################
##  Проверки истории, сохранённых поисков, экспорта и поиска страницы.
##  Необязательный параметр — каталог с образцами: a.xlsx b.pptx c.ods d.odp
##  e.xls f.ppt paged.pdf paged.djvu.
################################################################

import std/[os, strutils]
import ../src/[history, report, pageview, settings, engine, filters, highlight, i18n, oldword]
import docsWorker

var failed = 0


proc check(cond: bool, name: string) =
  echo (if cond: "  OK   " else: "  FAIL "), name
  if not cond:
    inc(failed)


let dir = getTempDir() / "dtd_features"
removeDir(dir)
createDir(dir)

echo "история и сохранённые поиски"
var st = QueryStore()
for i in 1 .. 40:
  addHistory(st, SavedQuery(text: "запрос " & $i))
addHistory(st, SavedQuery(text: "запрос 20"))
check(len(st.history) == maxHistory and st.history[0].text == "запрос 20", "предел и повтор наверх")
let q = SavedQuery(name: "мой", text: "маяк", mode: smPhrase, groups: @["type.office"],
                   otherExts: ".TeX", folder: "/b", sizeMin: "1,5")
putSaved(st, q)
putSaved(st, q)
check(len(st.saved) == 1, "то же имя заменяется")
check(saveStore(st, dir / "s.json") and loadStore(dir / "s.json") == st, "запись и чтение")
writeFile(dir / "bad.json", "{oops")
check(len(loadStore(dir / "bad.json").saved) == 0 and fileExists(dir / "bad.json.bad"),
      "повреждённый файл сохранён рядом")
let r = toRequest(q, defaultSettings())
check("xlsx" in r.exts and "tex" in r.exts and r.pathPrefix == "/b/" and r.minBytes == 1572864,
      "запрос из сохранённого поиска")

echo "экспорт"
setLanguage(langRu)
let res = SearchResult(path: "/x y/#1.txt", title: "=СУММ(1)", snippet: "a;\"b\" <i>")
check("'=СУММ(1)" in toCsv(@[res]), "формула в CSV обезврежена")
check("\"a;\"\"b\"\" <i>\"" in toCsv(@[res]), "кавычки и разделитель")
let h = toHtml(@[res], "<q>")
check("&lt;i&gt;" in h and "file:///x%20y/%231.txt" in h and "<q>" notin h, "экранирование HTML")

let free = exportPath(dir, "а/б", "csv")
writeFile(free, "")
check(extractFilename(free) == "а б.csv" and
      extractFilename(exportPath(dir, "а/б", "csv")) == "а б (2).csv", "имя файла без затирания")

echo "старые форматы Word"
proc word2(text: string): string =
  result = newString(384)
  result[0] = '\xDB'
  result[1] = '\xA5'
  for (at, v) in [(0x18, 384), (0x34, len(text))]:
    result[at] = chr(v and 255)
    result[at + 1] = chr(v shr 8)
  add(result, text)

check(oldWordText(word2("\xC6\xE8\xF0\xE0\xF4\r")) == "Жираф\n", "Word 2, cp1251")
check(oldWordText(word2("caf\xE9 \x13 PAGE \x147\x15\r")) == "café 7\n", "cp1252 и поле")
var locked = word2("secret")
locked[11] = '\x01'
check(oldWordText(locked) == "" and oldWordText(word2("abc")[0 ..< 100]) == "" and
      oldWordText(word2("abc")[0 ..< 384]) == "", "зашифрованный и обрезанный отвергаются")

echo "команда просмотрщика"
check(viewerCommand("", "/f.pdf", 3, "маяк", "evince") ==
      @["evince", "--page-index=3", "--find=маяк", "/f.pdf"], "evince")
check("--find=маяк" notin viewerCommand("", "/f.pdf", 3, "маяк", "papers"), "papers без --find")
check(viewerCommand("v -p {page} {file}", "/a b.pdf", 2, "") == @["v", "-p", "2", "/a b.pdf"],
      "своя команда, путь с пробелом")

if paramCount() > 0:
  let s = paramStr(1)
  echo "форматы"
  for (f, w) in [("a.xlsx", "эксельжираф"), ("b.pptx", "слайдбегемот"), ("c.ods", "кальцтапир"),
                 ("d.odp", "импрессвыдра"), ("e.xls", "эксельжираф"), ("f.ppt", "слайдбегемот")]:
    let ex = extractBook(s / f)
    check(ex.ok and w in ex.text, f)
  echo "страницы"
  proc pageOf(file, word: string, ordinal: int): int =
    let t = PageTask(path: s / file, stemLang: "russian", words: parseQueryWords("маяк beacon", false),
                     before: "Путник видит " & word & " и ищет ", after: "возле " & word & " вечером",
                     ordinal: ordinal)
    findPage(readPages(t.path), t)
  check(pageOf("paged.pdf", "лес", 2) == 3, "PDF: по соседним словам")
  check(pageOf("paged.pdf", "озеро", 0) == 5, "PDF: контекст важнее номера вхождения")
  let d = PageTask(path: s / "paged.djvu", stemLang: "english", words: parseQueryWords("beacon", false),
                   before: "traveller sees bravo and seeks a ", after: "beacon near bravo", ordinal: 1)
  check(findPage(readPages(d.path), d) == 2, "DjVu")

removeDir(dir)
quit(if failed == 0: 0 else: 1)
