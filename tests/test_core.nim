## Интеграционный тест ядра без GTK: индексация папки, поиск, фрагменты,
## подсветка, удаление пропавших файлов. Запуск: см. tests/run.sh
import std/[algorithm, os, strutils, times, tables]
import zippy/ziparchives
import docsWorker, engine, indexer, helpers, filters, highlight, settings

var failed = 0
proc check(name: string, cond: bool) =
  if cond:
    echo "  OK   ", name
  else:
    echo "  FAIL ", name
    inc(failed)

let
  root = getTempDir() / "dtd_test"
  lib  = root / "lib"
  db   = root / "db"
removeDir(root)
createDir(lib)
createDir(lib / "sub")
writeFile(lib / "a.txt", "Строительные нормы и правила. Безопасность труда на площадке обязательна.\n" & repeat("Лишний текст для объёма. ", 3000) & "Каменщик работает на высоте.")
writeFile(lib / "sub" / "b.txt", "Совсем другой документ про кошек и собак.")
writeFile(lib / "d.html", "<html><body><p>Руководство Рабочий Ремонт&nbsp;кровли</p></body></html>")
writeFile(lib / "c.md", "# Заметка\nКниги читают многие, а книга — друг человека.")
writeFile(lib / "empty.txt", "")
let fb2 = "<?xml version=\"1.0\" encoding=\"utf-8\"?><FictionBook><description><title-info><author><first-name>Лев</first-name><last-name>Толстой</last-name></author><book-title>Война и мир</book-title><lang>ru</lang></title-info></description><body><section><p>" & repeat("Князь Андрей молча смотрел на небо и думал о вечном. ", 30) & "</p></section></body></FictionBook>"
writeFile(lib / "war.fb2", fb2)
writeFile(lib / "copy of war.fb2", fb2)                       # точная копия
writeFile(lib / "english.txt", repeat("The quick brown fox jumps over the lazy dog near the river bank. ", 20))
block mkEpub:
  var z = ZipArchive()
  z.contents["OEBPS/ch1.xhtml"] = ArchiveEntry(contents: "<html><body><h1>Глава</h1><p>" & repeat("Мастер долго писал роман про Понтия Пилата. ", 20) & "</p></body></html>")
  z.contents["mimetype"] = ArchiveEntry(contents: "application/epub+zip")
  writeZipArchive(z, lib / "master.epub")

proc waitIdx() =
  while isIndexRunning():
    sleep(30)
  reapIndexThread()

proc logged(events: seq[LogEvent], kind: LogKind): seq[string] =
  ## Имена файлов из событий журнала данного вида (по алфавиту).
  for ev in events:
    if ev.kind == kind:
      add(result, extractFilename(ev.a))
  sort(result)

var sets = defaultSettings()
sets.dbPath = db
sets.dirs = @[lib]
sets.extensions = @["txt", "md", "html", "fb2", "epub", "docx"]
let opts = toIndexOptions(sets)

echo "== индексация =="
check("старт задачи", startIndexJob(IndexJob(kind: ikUpdate, dbPath: db, dirs: sets.dirs, opts: opts, removeMissing: true)))
waitIdx()
var snap = indexSnapshot()
check("8 файлов добавлено (7 книг + 1 повтор для журнала)", snap.added == 8)
check("пустой файл отсеян сканером, ошибок нет", snap.failed == 0)
check("фаза Done", snap.phase == ipDone)

echo "== повторный запуск ничего не меняет =="
check("старт", startIndexJob(IndexJob(kind: ikUpdate, dbPath: db, dirs: sets.dirs, opts: opts, removeMissing: true)))
waitIdx()
snap = indexSnapshot()
check("added = 0", snap.added == 0)
check("updated = 0", snap.updated == 0)
check("пропущено 8 неизменённых", snap.skipped == 8)

echo "== поиск =="
var (sw, err) = openSearcher(db, "russian")
check("индекс открылся", sw != nil)
var req = defaultRequest()
req.text = "книги"
var oc = runSearch(sw, req)
check("«книги» находит c.md (стемминг)", len(oc.results) == 1 and endsWith(oc.results[0].path, "c.md"))
req.text = "безопасность площадке"
oc = runSearch(sw, req)
check("два слова — a.txt", len(oc.results) == 1 and endsWith(oc.results[0].path, "a.txt"))
req.text = "каменщик"
oc = runSearch(sw, req)
check("слово в конце длинного текста находится", len(oc.results) == 1)
req.text = "\"нормы и правила\""
req.mode = smPhrase
oc = runSearch(sw, req)
check("фраза", len(oc.results) == 1)
req.mode = smBoolean
req.text = "кошек OR каменщик"
oc = runSearch(sw, req)
check("булев OR", len(oc.results) == 2)
req.text = "кошек AND ("
oc = runSearch(sw, req)
check("ошибка синтаксиса возвращается в error", len(oc.error) > 0)
req.mode = smExact
req.text = ""
req.exts = @["md"]
oc = runSearch(sw, req)
check("только фильтр по типу", len(oc.results) == 1 and endsWith(oc.results[0].path, "c.md"))
req.exts = @[]
req.pathPrefix = lib / "sub"
oc = runSearch(sw, req)
check("фильтр по папке", len(oc.results) == 1 and endsWith(oc.results[0].path, "b.txt"))
req.pathPrefix = ""
req.minBytes = 20000
oc = runSearch(sw, req)
check("фильтр по размеру (>20 КБ) — a.txt", len(oc.results) == 1 and endsWith(oc.results[0].path, "a.txt"))
check("размер в индексе — размер файла", oc.results[0].fileSize == getFileSize(lib / "a.txt"))
req.minBytes = 0
req.dateAfter = "2099"
oc = runSearch(sw, req)
check("дата «от 2099» — пусто", len(oc.results) == 0)
req.dateAfter = ""
req.dateBefore = "2099"
oc = runSearch(sw, req)
check("дата «до 2099» — все 8", len(oc.results) == 8)
check("дата в индексе — дата файла",
      oc.results[0].modified[0 .. 3] == format(now(), "yyyy"))

let rr = extractBook(lib / "d.html")
check("буква Р (байты D0 A0) не портится", "Руководство Рабочий Ремонт кровли" == strip(rr.text))
echo "== библиотека TextProcessing: форматы, язык, заголовок =="
let fr = extractBook(lib / "war.fb2")
check("fb2: заголовок «Автор — Название»", fr.title == "Толстой Лев — Война и мир" or fr.title == "Лев Толстой — Война и мир" or "Война и мир" in fr.title)
check("fb2: язык ru", fr.lang == "ru")
check("fb2: слова посчитаны", fr.words > 200)
# Регрессия: комментарии и CDATA в HTML раньше роняли разбор (AssertionDefect в items()).
createDir(root / "cmt")
writeFile(root / "cmt" / "comments.html", "<html><body><!-- заметка --><p>Первый <!-- ещё --> абзац</p><![CDATA[данные]]></body></html>")
let cr = extractBook(root / "cmt" / "comments.html")
check("HTML с комментариями читается", cr.ok and "абзац" in cr.text)
check("epub читается", "Понтия Пилата" in extractBook(lib / "master.epub").text)
check("английский текст распознан", extractBook(lib / "english.txt").lang == "en")
req = defaultRequest()
req.lang = "en"
oc = runSearch(sw, req)
check("фильтр по языку en", len(oc.results) == 1 and endsWith(oc.results[0].path, "english.txt"))
req.lang = "ru"
oc = runSearch(sw, req)
check("фильтр по языку ru — остальные", len(oc.results) >= 6)
req = defaultRequest()
req.text = "Мастер роман"
oc = runSearch(sw, req)
check("поиск по тексту epub", len(oc.results) == 1 and endsWith(oc.results[0].path, "master.epub"))
req.text = "Толстой"
oc = runSearch(sw, req)
check("поиск по автору (заголовок)", len(oc.results) >= 1)

echo "== подсветка и фрагменты (TextProcessing) =="
var mt = newMatcher(parseQueryWords("князь"), "russian")
let hl = findHits("Князья и Князь, княжна.", mt)
check("основа «князь»: Князья + Князь, без «княжна»", len(hl) == 2)
check("символьные смещения", len(hl) == 2 and hl[1].charPos == 9 and hl[1].charEnd == 14)
var mt2 = newMatcher(parseQueryWords("кош*"), "russian")
check("маска кош*", len(findHits("кошка и кошельки, но не собака", mt2)) == 2)
var mt3 = newMatcher(parseQueryWords("в"), "russian")
check("короткое слово не подсвечивает все слова на «в»", len(findHits("в ворота вошёл вор", mt3)) == 1)
var mt4 = newMatcher(parseQueryWords("a<b"), "russian")
check("разметка экранируется", "<script>" notin snippetMarkup("a<b> <script> a", mt4, 50))

echo "== помощники =="
startHelpers()
req = defaultRequest()
req.text = "каменщик"
oc = runSearch(sw, req)
let words = parseQueryWords(req.text)
discard requestSnippets(SnippetTask(words: words, stemLang: "russian", maxChars: 200,
                          items: @[SnippetItem(idx: 0, path: oc.results[0].path)]))
var got: seq[SnippetOut] = @[]
for i in 0 ..< 100:
  got = takeSnippets()
  if len(got) > 0: break
  sleep(50)
check("фрагмент из хвоста длинного текста", len(got) == 1 and "<b>Каменщик</b>" in got[0].markup)
discard requestDoc(DocTask(path: oc.results[0].path, words: words, stemLang: "russian", maxBytes: 1 shl 20))
var docs: seq[DocOut] = @[]
for i in 0 ..< 100:
  docs = takeDoc()
  if len(docs) > 0: break
  sleep(50)
check("документ загружен", len(docs) == 1 and docs[0].ok)
check("1 вхождение", len(docs[0].hits) == 1)
discard requestDoc(DocTask(path: lib / "nope.txt", words: words, stemLang: "russian", maxBytes: 100))
docs = @[]
for i in 0 ..< 100:
  docs = takeDoc()
  if len(docs) > 0: break
  sleep(50)
check("отсутствующий файл — сообщение об ошибке", len(docs) == 1 and not docs[0].ok and len(docs[0].error) > 0)
stopHelpers()

echo "== дубликаты =="
let dupLog = drainIndexLog()
var dupEvents = 0
for ev in dupLog:
  if ev.kind == lkDuplicate:
    inc(dupEvents)
check("точная копия найдена и записана в журнал", dupEvents >= 1)
echo "== режим «пропускать точные копии» =="
block dupSkip:
  let db2 = root / "db2"
  check("старт", startIndexJob(IndexJob(kind: ikUpdate, dbPath: db2, dirs: sets.dirs, opts: opts,
                                        removeMissing: true, dupMode: dmExact)))
  waitIdx()
  let s2 = indexSnapshot()
  check("копия не проиндексирована: 7 из 8", s2.added == 7 and s2.duplicates >= 1)
echo "== удаление пропавших =="
discard drainIndexLog()
removeFile(lib / "sub" / "b.txt")
discard drainIndexLog()      # журнал предыдущих этапов нам больше не нужен
check("старт", startIndexJob(IndexJob(kind: ikUpdate, dbPath: db, dirs: sets.dirs, opts: opts, removeMissing: true)))
waitIdx()
snap = indexSnapshot()
check("removed = 1", snap.removed == 1)
check("удалённый файл назван в журнале", logged(drainIndexLog(), lkRemoved) == @["b.txt"])
check("isIndexed: удалённого нет, остальные есть",
      not isIndexed(sw, lib / "sub" / "b.txt") and isIndexed(sw, lib / "c.md"))
discard reopen(sw)
req = defaultRequest()
req.text = "кошек"
oc = runSearch(sw, req)
check("удалённый файл не находится", len(oc.results) == 0)

echo "== изменение файла =="
sleep(1100)
writeFile(lib / "c.md", "Теперь здесь про яблоки.")
check("старт", startIndexJob(IndexJob(kind: ikUpdate, dbPath: db, dirs: sets.dirs, opts: opts, removeMissing: true)))
waitIdx()
snap = indexSnapshot()
check("updated = 1", snap.updated == 1)
let updLog = drainIndexLog()
check("изменённый файл назван в журнале",
      logged(updLog, lkUpdated) == @["c.md"] and len(logged(updLog, lkAdded)) == 0)

echo "== забыть папку =="
check("старт", startIndexJob(IndexJob(kind: ikForget, dbPath: db, dirs: @[lib], opts: opts)))
waitIdx()
discard reopen(sw)
check("индекс пуст", getDocCount(sw) == 0)
check("все убранные с папкой файлы названы",
      len(logged(drainIndexLog(), lkRemoved)) == 7 and indexSnapshot().removed == 7)

echo "== повторное добавление забытой папки =="
# Файлы на диске не менялись, но «забыть папку» обязана сбросить и пометки
# «файл не изменился»: иначе обновление пропустит всё и индекс останется пустым.
check("старт", startIndexJob(IndexJob(kind: ikUpdate, dbPath: db, dirs: sets.dirs, opts: opts, removeMissing: true)))
waitIdx()
snap = indexSnapshot()
check("файлы вернулись в индекс: 7", snap.added == 7 and snap.skipped == 0)
check("все добавленные файлы названы", len(logged(drainIndexLog(), lkAdded)) == 7)
discard reopen(sw)
check("в индексе 7 документов", getDocCount(sw) == 7)

echo "== пересборка =="
check("старт", startIndexJob(IndexJob(kind: ikRebuild, dbPath: db, dirs: sets.dirs, opts: opts, removeMissing: true)))
waitIdx()
snap = indexSnapshot()
check("добавлено 7", snap.added == 7)

let log = drainIndexLog()
check("журнал не пуст", len(log) > 3)
removeDir(root)
echo "== точная фраза =="
let
  pq = parseQueryWords("Алгоритм сортировки", exactPhrase = true)
  sample = "Алгоритм сортировки. Алгоритмы сортировки; АЛГОРИТМ\nСОРТИРОВКИ. Алгоритм и сортировка."
var pm = newMatcher(pq, "russian")
let exact = findHits(sample, pm)
check("считаются только точные вхождения фразы", len(exact) == 2 and not pm.formsOnly)
check("вхождение охватывает всю фразу", len(exact) == 2 and exact[0].charEnd - exact[0].charPos == 19)
check("нет точной фразы — другие формы с пометкой",
      len(findHits("алгоритмы сортировки", pm)) == 1 and pm.formsOnly)
check("слова порознь не подсвечиваются", len(findHits("сортировки алгоритм", pm)) == 0)
check("фрагмент выделяет фразу целиком",
      "<b>алгоритм сортировки</b>" in snippetMarkup("алгоритм где-то. " & repeat("х ", 500) &
                                                    "алгоритм сортировки", pm, 100))

echo "== слова рядом =="
var nm = newMatcher(parseQueryWords("Алгоритм сортировки", nearWords = true), "russian")
check("одиночные слова не считаются",
      len(findHits("алгоритм работы. Ещё алгоритмы.", nm)) == 0)
let near = findHits("Алгоритм быстрой сортировки; сортировку этим алгоритмом", nm)
check("две группы в любом порядке слов", len(near) == 2)
check("красятся только слова запроса", len(near) == 2 and len(near[0].parts) == 2)
check("дальше окна — не рядом",
      len(findHits("сортировка а б в г д е ж з и алгоритм", nm)) == 0)

# регресс: на длинном тексте подбор групп зависал
check("длинный текст разбирается до конца",
      len(findHits(repeat("алгоритм а б в г д е ж з и к сортировки алгоритм х ", 2000), nm)) == 2000)

echo "== каталог индекса =="
let foreign = root / "foreign"
createDir(foreign)
writeFile(foreign / "важное.txt", "не удалять")
check("чужой каталог не принимается", not isIndexDir(foreign))
check("свой индекс и отсутствующий каталог принимаются", isIndexDir(db) and isIndexDir(root / "none"))
check("старт перестройки", startIndexJob(IndexJob(kind: ikRebuild, dbPath: foreign, dirs: sets.dirs, opts: opts)))
waitIdx()
check("перестройка отклонена, файлы целы",
      indexSnapshot().phase == ipFailed and fileExists(foreign / "важное.txt"))

echo "== копия после удаления оригинала =="
let
  dupLib = root / "duplib"
  dupDb = root / "dupdb"
  body = "Уникальный текст про дирижабли и аэростаты. "
createDir(dupLib)
writeFile(dupLib / "a.txt", repeat(body, 20))
writeFile(dupLib / "b.txt", repeat(body, 20))

proc dupRun() =
  discard startIndexJob(IndexJob(kind: ikUpdate, dbPath: dupDb, dirs: @[dupLib],
                                 opts: opts, removeMissing: true, dupMode: dmExact))
  waitIdx()

dupRun()
check("копия пропущена", indexSnapshot().added == 1)
dupRun()
check("повторный запуск копию не разбирает", indexSnapshot().skipped == 2)
removeFile(dupLib / "a.txt")
dupRun()
check("оригинал удалён — копия проиндексирована", indexSnapshot().added == 1)

echo "\nИтого: ", (if failed == 0: "все проверки пройдены" else: $failed & " ошибок")
quit(if failed == 0: 0 else: 1)
