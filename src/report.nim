################################################################
##  report.nim — результаты поиска в CSV, HTML и простой текст (без GTK)
################################################################

import std/[os, strutils, uri, sequtils]
import docsWorker, engine, i18n


const exportLimit* = 10000     ## сколько результатов выгружается самое большее


proc collectAll*(sw: SearchWorker, req: SearchRequest, limit = exportLimit): SearchOutcome =
  ## Все результаты запроса, а не только показанная страница.
  var r = req
  r.first = 0
  r.limit = limit
  result = runSearch(sw, r)


proc plainSnippet(r: SearchResult): string =
  result = r.snippet
  if r.snippetIsHtml:
    result = multiReplace(result, ("<b>", ""), ("</b>", ""), ("&lt;", "<"),
                          ("&gt;", ">"), ("&quot;", "\""), ("&amp;", "&"))
  result = join(splitWhitespace(result), " ")


proc title(r: SearchResult): string =
  if len(r.title) > 0: r.title else: splitFile(r.path).name


proc headers(): seq[string] =
  @["№", tr("exp.title"), tr("exp.path"), tr("exp.type"), tr("exp.size"),
    tr("exp.date"), tr("exp.lang"), "%", tr("exp.snippet")]


proc fields(i: int, r: SearchResult): seq[string] =
  @[$(i + 1), title(r), r.path, strip(r.fileType, chars = {'.'}), $r.fileSize,
    fileDateText(r.modified), r.lang, $r.percent, plainSnippet(r)]


proc csvCell(s: string, sep: char): string =
  result = s
  # Значение, начинающееся с «=», «+», «-», «@», табличный редактор выполнил
  # бы как формулу, а оно может прийти из чужой книги.
  if len(result) > 0 and result[0] in {'=', '+', '-', '@', '\t', '\r'}:
    result = "'" & result
  if sep in result or '"' in result or '\n' in result or '\r' in result:
    result = "\"" & replace(result, "\"", "\"\"") & "\""


proc toCsv*(results: seq[SearchResult]): string =
  ## UTF-8 с BOM; разделитель для русского языка — «;» (так ждёт Excel).
  let sep = if currentLanguage() == langRu: ';' else: ','
  proc line(cells: seq[string]): string =
    join(mapIt(cells, csvCell(it, sep)), $sep) & "\r\n"
  result = "\xEF\xBB\xBF" & line(headers())
  for i, r in results:
    add(result, line(fields(i, r)))


proc html(s: string): string =
  multiReplace(s, ("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;"))


proc fileUri(path: string): string =
  when defined(windows):
    # C:\dir\f -> file:///C:/dir/f ; \\server\share -> file://server/share
    var
      p = replace(path, '\\', '/')
      parts = split(p, '/')
    let unc = startsWith(p, "//")
    for i in 0 ..< len(parts):
      if not (len(parts[i]) == 2 and parts[i][1] == ':'):
        parts[i] = encodeUrl(parts[i], usePlus = false)
    p = join(parts, "/")
    result = (if unc: "file:" else: "file:///") & p
  else:
    "file://" & join(mapIt(split(path, '/'), encodeUrl(it, usePlus = false)), "/")


proc toHtml*(results: seq[SearchResult], query: string): string =
  result = "<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"><title>" & html(query) &
    "</title>\n<style>body{font-family:sans-serif}table{border-collapse:collapse;width:100%}" &
    "td,th{border:1px solid #bbb;padding:4px 8px;text-align:left;vertical-align:top}</style></head>\n" &
    "<body><h1>" & html(query) & "</h1>\n<table>\n<tr>"
  for h in headers():
    add(result, "<th>" & html(h) & "</th>")
  add(result, "</tr>\n")
  for i, r in results:
    add(result, "<tr>")
    for k, cell in fields(i, r):
      if k == 2:
        add(result, "<td><a href=\"" & html(fileUri(r.path)) & "\">" & html(cell) & "</a></td>")
      else:
        add(result, "<td>" & html(cell) & "</td>")
    add(result, "</tr>\n")
  add(result, "</table></body></html>\n")


proc toText*(results: seq[SearchResult]): string =
  for r in results:
    add(result, r.path & "\n")


proc exportPath*(dir, name, ext: string): string =
  ## Свободное имя файла в папке dir: существующие файлы не затираются.
  var base = ""
  for c in name:
    add(base, if c in {'\0' .. '\31', '/'}: ' ' else: c)
  base = strip(base, chars = {' ', '.'})
  # Предел имени файла — 255 байт; символ UTF-8 не разрезается.
  if len(base) > 200:
    var n = 200
    while n > 0 and (ord(base[n]) and 0xC0) == 0x80:
      dec(n)
    setLen(base, n)
  if len(base) == 0:
    base = "dtd-results"
  result = joinPath(dir, base & "." & ext)
  var i = 2
  while fileExists(result) or dirExists(result):
    result = joinPath(dir, base & " (" & $i & ")." & ext)
    inc(i)


proc render*(format: string, results: seq[SearchResult], query: string): string =
  case format
  of "csv":  toCsv(results)
  of "html": toHtml(results, query)
  else:      toText(results)
