################################################################
##  indexer.nim — фоновая индексация в отдельном потоке
##
##  Индексация большой библиотеки идёт часами, поэтому она работает в
##  своём потоке, а интерфейс только опрашивает её состояние по таймеру
##  (indexSnapshot) и забирает журнал событий (drainIndexLog).
##
##  Обмен между потоками — через глобальные переменные под одним замком
##  (idxLock) и атомарный флаг отмены. Структурированные события журнала
##  (LogEvent) переводятся в текст уже в интерфейсе, через i18n: поток
##  индексации ничего не знает о языке. Каждый добавленный, обновлённый и
##  удалённый документ попадает в журнал отдельным событием с путём.
##
##  Алгоритм обновления (ikUpdate):
##    1. обойти папки и собрать список файлов нужных расширений;
##    2. для каждого файла сравнить «подпись» (время изменения:размер) с
##       записанной в метаданных индекса — не изменился, значит пропустить;
##    3. иначе извлечь текст (filters.extractBook) и (пере)индексировать;
##    4. удалить из индекса файлы, которых больше нет на диске;
##    5. commit.
##  Файлы, из которых нельзя извлечь текст (например, PDF-сканы), тоже
##  помечаются подписью с «x:», чтобы не разбирать их заново при каждом
##  обновлении. Полная перестройка (ikRebuild) такие пометки сбрасывает.
################################################################

import std/[os, strutils, times, locks, atomics, sets, algorithm]
import docsWorker, filters, config, settings, highlight
import TextProcessing
from libXapian import XapianError, XapianDocId, deleteDocument, getDescription


type
  IndexKind* = enum
    ikUpdate     ## добавить новое, обновить изменённое, убрать пропавшее
    ikRebuild    ## очистить индекс и проиндексировать всё заново
    ikClear      ## только очистить индекс
    ikForget     ## убрать из индекса документы из указанных папок

  IndexPhase* = enum
    ipIdle, ipScanning, ipIndexing, ipCleaning, ipCommitting,
    ipDone, ipCancelled, ipFailed

  IndexJob* = object
    kind*:          IndexKind
    dbPath*:        string
    dirs*:          seq[string]
    opts*:          IndexOptions
    removeMissing*: bool
    dupMode*:       DupMode
    keepDirs*:      seq[string]   ## ikForget: эти папки остаются в индексе

  IndexSnapshot* = object
    ## Состояние задачи для интерфейса (копия, снятая под замком).
    phase*:      IndexPhase
    running*:    bool
    kind*:       IndexKind
    dirIndex*:   int
    dirCount*:   int
    done*:       int
    total*:      int
    added*:      int
    updated*:    int
    skipped*:    int
    removed*:    int
    failed*:     int
    duplicates*: int
    current*:    string
    elapsedSec*: float
    error*:      string
    runId*:      int       ## растёт при каждом запуске — интерфейс замечает новую задачу

  LogKind* = enum
    lkStart, lkScanDir, lkEmptyDir, lkMissingDir, lkFileFailed,
    lkAdded, lkUpdated, lkRemoved,     ## по одному событию на документ, a — путь
    lkSummary, lkCancelled, lkError, lkCleared, lkForgotten, lkDuplicate

  LogEvent* = object
    kind*: LogKind
    a*, b*: string
    n*: int


const foreignDirError* = "index-dir-foreign"   ## каталог индекса занят чужими файлами


var
  idxLock:        Lock
  idxSnap:        IndexSnapshot
  idxLog:         seq[LogEvent]
  idxStartedAt:   float
  idxCancel:      Atomic[bool]
  idxThread:      Thread[IndexJob]
  idxThreadLive:  bool

initLock(idxLock)


template withIdx(body: untyped) =
  ## Выполнить body под замком состояния индексации.
  {.cast(gcsafe).}:
    withLock idxLock:
      body


proc pushLog(ev: LogEvent) =
  withIdx:
    add(idxLog, ev)


proc logEvent(kind: LogKind, a: string = "", b: string = "", n: int = 0) =
  pushLog(LogEvent(kind: kind, a: a, b: b, n: n))


# ============================================================================
# Доступ из интерфейса
# ============================================================================

proc indexSnapshot*(): IndexSnapshot =
  ## Копия текущего состояния.
  withIdx:
    result = idxSnap
    if result.running:
      result.elapsedSec = epochTime() - idxStartedAt


proc drainIndexLog*(): seq[LogEvent] =
  ## Забрать накопившиеся события журнала (и очистить очередь).
  withIdx:
    result = idxLog
    idxLog = @[]


proc cancelIndexJob*() =
  ## Попросить задачу остановиться; она закончит текущий файл и сделает commit.
  store(idxCancel, true)


proc isIndexRunning*(): bool =
  withIdx:
    result = idxSnap.running


proc reapIndexThread*() =
  ## Освободить поток после завершения задачи. Вызывать из интерфейса, когда
  ## indexSnapshot().running == false (безопасно вызывать сколько угодно раз).
  if idxThreadLive and not isIndexRunning():
    joinThread(idxThread)
    idxThreadLive = false


proc waitIndexJob*() =
  ## Дождаться окончания задачи (при выходе из программы).
  if idxThreadLive:
    joinThread(idxThread)
    idxThreadLive = false


# ============================================================================
# Изменение состояния из потока индексации
# ============================================================================

proc setPhase(p: IndexPhase) =
  withIdx:
    idxSnap.phase = p


# ============================================================================
# Работа потока
# ============================================================================

proc dirPrefix(dir: string): string =
  ## Путь папки с завершающим разделителем: так «/a/b» не совпадёт с «/a/bc».
  result = dir
  if len(result) > 0 and result[^1] notin {DirSep, AltSep}:
    add(result, DirSep)


proc isIndexDir*(path: string): bool =
  ## Можно ли отдать каталог под индекс: его нет, он пуст или в нём только
  ## файлы базы Xapian. Очистка и перестройка удаляют каталог ЦЕЛИКОМ, поэтому
  ## каталог с чужими файлами (например, домашний) трогать нельзя.
  if fileExists(path):
    return false
  for kind, name in walkDir(path, relative = true):
    if kind != pcFile:
      return false
    if not (startsWith(name, "iam") or endsWith(name, ".glass") or
            endsWith(name, ".honey") or name in ["flintlock", "v.tmp"]):
      return false
  result = true


proc duplicateStillValid(w: IndexWorker, mark, sig: string): bool =
  ## Пометка «d:подпись|хэш оригинала|путь оригинала» действует, пока сам файл
  ## и его оригинал не изменились и оригинал не пропал из индекса. Иначе копию
  ## надо разобрать заново — вдруг это теперь единственный экземпляр.
  let p = split(mark, '|', 2)
  result = len(p) == 3 and p[0] == "d:" & sig and fileExists(p[2]) and
           getMetadata(w, "ch:" & pathHash(p[2])) == p[1]


proc noteRemoved(path: string) =
  ## Документ убран из индекса: увеличить счётчик и назвать файл в журнале.
  withIdx:
    inc(idxSnap.removed)
  logEvent(lkRemoved, path)


proc runIndexJob(job: IndexJob) =
  ## Тело задачи. Исключения здесь не ловятся — их превращает в ошибку
  ## indexThreadMain.
  if not isIndexDir(job.dbPath):
    raise newException(IOError, foreignDirError)
  createDir(parentDir(job.dbPath))
  let w = newIndexWorker(job.dbPath, job.opts)
  defer:
    try:
      close(w)
    except CatchableError:
      discard

  if job.kind == ikForget:
    # Вложенная папка может оставаться в списке, когда убирают родительскую:
    # её документы и пометки (keep) не трогаются.
    var
      gone: seq[string] = @[]     ## пути убранных документов (для журнала)
      keep: seq[string] = @[]
    for d in job.keepDirs:
      if len(d) > 0:
        add(keep, dirPrefix(d))
    proc isKept(p: string): bool =
      for pre in keep:
        if startsWith(p, pre):
          return true
    for d in job.dirs:
      if len(d) == 0:
        continue     # пустой путь дал бы пустой префикс — под него попадает весь индекс
      let pre = dirPrefix(d)
      # Вместе с документами нужно забыть и пометки «файл не менялся» (mf:), и
      # отпечатки (ch:, sh:): иначе при повторном добавлении папки все файлы
      # сочтутся неизменёнными и в индекс не вернутся. Пометки есть и у файлов,
      # которых в индексе нет (нечитаемые, пропущенные как дубликаты), поэтому
      # к путям из индекса добавляются файлы, найденные на диске.
      var paths: seq[string] = @[]
      for (_, p) in getIndexedPaths(w):
        if startsWith(p, pre):
          add(paths, p)
      if dirExists(d):
        for f in filterByExtension(scanFiles(d, true, job.opts), job.opts.extensions):
          add(paths, f)
      for p in paths:
        if isKept(p):
          continue
        let h = pathHash(p)
        setMetadata(w, "mf:" & h, "")
        setMetadata(w, "ch:" & h, "")
        setMetadata(w, "sh:" & h, "")
      for (id, p) in getIndexedPaths(w):
        if startsWith(p, pre) and not isKept(p):
          # Напрямую, а не deleteDocumentById: тот делает commit на каждый документ.
          try:
            deleteDocument(w.db, XapianDocId(id))
          except XapianError as xe:
            raise newException(IOError, $getDescription(xe))
          add(gone, p)
    commitIndex(w)
    # В журнал — только после commit: названное удалённым действительно удалено.
    for p in gone:
      noteRemoved(p)
    logEvent(lkForgotten, "", "", len(gone))
    return

  if job.kind in {ikRebuild, ikClear}:
    clearIndex(w)
    logEvent(lkCleared)
    if job.kind == ikClear:
      return

  # ---- 1. обход папок -----------------------------------------------------
  setPhase(ipScanning)
  var
    perDir:  seq[seq[string]] = @[]
    scanned: seq[string] = @[]       ## папки, по которым разрешено удаление
    total = 0
  for d in job.dirs:
    if load(idxCancel):
      break
    if not dirExists(d):
      logEvent(lkMissingDir, d)
      add(perDir, @[])
      continue
    var files = filterByExtension(scanFiles(d, true, job.opts), job.opts.extensions)
    sort(files)
    if len(files) == 0:
      logEvent(lkEmptyDir, d)
    else:
      add(scanned, dirPrefix(d))
    logEvent(lkScanDir, d, "", len(files))
    inc(total, len(files))
    add(perDir, files)
  withIdx:
    idxSnap.total = total
    idxSnap.dirCount = len(job.dirs)

  # ---- 2-3. индексация ----------------------------------------------------
  setPhase(ipIndexing)
  # Для поиска похожих книг в памяти держится индекс SimHash; отпечатки
  # прежних книг читаются из метаданных индекса.
  var
    nearIdx = newSimHashIndex(3)
    nearPaths: seq[string] = @[]
  if job.dupMode == dmNear:
    for (id, p) in getIndexedPaths(w):
      let hex = getMetadata(w, "sh:" & pathHash(p))
      if len(hex) == 16:
        addHash(nearIdx, len(nearPaths), fromHex[uint64](hex))
        add(nearPaths, p)
  var
    present = initHashSet[string]()
    sinceCommit = 0
    bytesSinceCommit = 0'i64
    failedLogged = 0
    cancelled = false
  # Отмена могла прийти ещё во время обхода папок: тогда задача считается
  # отменённой, даже если файлов в списке нет и цикл ниже не выполнится.
  cancelled = load(idxCancel)
  block filesLoop:
    for di in 0 ..< len(perDir):
      withIdx:
        idxSnap.dirIndex = di + 1
      for f in perDir[di]:
        if load(idxCancel):
          cancelled = true
          break filesLoop
        incl(present, f)
        withIdx:
          idxSnap.current = f
          inc(idxSnap.done)
        try:
          let
            info = getFileInfo(f)
            sig  = $toUnix(info.lastWriteTime) & ":" & $info.size
            key  = "mf:" & pathHash(f)
            prev = getMetadata(w, key)
          # Пометка «дубликат» не действует, если пропуск дубликатов выключили.
          if prev == sig or prev == "x:" & sig or
             (job.dupMode != dmOff and duplicateStillValid(w, prev, sig)):
            withIdx:
              inc(idxSnap.skipped)
            continue
          let ex = extractBook(f)
          if not ex.ok:
            # skip — читать в файле нечего; это не ошибка, но прежний текст
            # изменившегося файла из индекса всё равно надо убрать.
            withIdx:
              if ex.skip:
                inc(idxSnap.skipped)
              else:
                inc(idxSnap.failed)
            if not ex.skip and failedLogged < maxLoggedFailures:
              inc(failedLogged)
              logEvent(lkFileFailed, f, ex.error)
            # Постоянные неудачи запоминаем; «нет программы» — нет: пользователь
            # может установить её позже.
            if not ex.transient:
              # Прежний текст изменившегося файла больше не соответствует ему.
              if deleteDocument(w, f):
                noteRemoved(f)
              setMetadata(w, "ch:" & pathHash(f), "")
              setMetadata(w, "sh:" & pathHash(f), "")
              setMetadata(w, key, "x:" & sig)
            continue
          # ---- дубликаты ----
          let
            chHex = fingerprintHex(ex.contentHash)
            shHex = fingerprintHex(ex.simHash)
          var
            dupOf = ""
            dupExact = false
          let owner = getMetadata(w, "dup:" & chHex)
          if len(owner) > 0 and owner != f and fileExists(owner) and
             getMetadata(w, "ch:" & pathHash(owner)) == chHex:
            dupOf = owner
            dupExact = true
          elif job.dupMode == dmNear:
            for id in findNear(nearIdx, ex.simHash):
              if nearPaths[id] != f and fileExists(nearPaths[id]):
                dupOf = nearPaths[id]
                break
          if len(dupOf) > 0:
            let skipIt = job.dupMode == dmNear or (job.dupMode == dmExact and dupExact)
            logEvent(lkDuplicate, f, dupOf, ord(dupExact) + 2 * ord(skipIt))
            withIdx:
              inc(idxSnap.duplicates)
            if skipIt:
              if deleteDocument(w, f):
                noteRemoved(f)
              setMetadata(w, key, "d:" & sig & "|" &
                          getMetadata(w, "ch:" & pathHash(dupOf)) & "|" & dupOf)
              setMetadata(w, "ch:" & pathHash(f), "")
              setMetadata(w, "sh:" & pathHash(f), "")
              continue
          # "und" (язык не определён): пустой код docsWorker заменил бы на имя
          # стеммера ("russian"), и оно попало бы в фильтр и в список.
          indexDocument(w, f, stripMarks(ex.text), stripMarks(ex.title),
                        (if len(ex.lang) > 0: ex.lang else: "und"),
                        format(info.lastWriteTime, "yyyyMMddHHmmss"), info.size)
          setMetadata(w, key, sig)
          setMetadata(w, "ch:" & pathHash(f), chHex)
          setMetadata(w, "sh:" & pathHash(f), shHex)
          if len(owner) == 0 or not fileExists(owner) or owner == f:
            setMetadata(w, "dup:" & chHex, f)
          if job.dupMode == dmNear:
            addHash(nearIdx, len(nearPaths), ex.simHash)
            add(nearPaths, f)
          let isNew = len(prev) == 0 or startsWith(prev, "x:") or startsWith(prev, "d:")
          withIdx:
            if isNew:
              inc(idxSnap.added)
            else:
              inc(idxSnap.updated)
          logEvent((if isNew: lkAdded else: lkUpdated), f)
          inc(sinceCommit)
          inc(bytesSinceCommit, int64(len(ex.text)))
          if sinceCommit >= commitEveryFiles or bytesSinceCommit >= int64(commitEveryBytes):
            commitIndex(w)
            sinceCommit = 0
            bytesSinceCommit = 0
        except Exception as e:
          # Exception, а не CatchableError: сюда попадают и Defect'ы библиотек
          # разбора — файл помечается как неудачный, индексация продолжается.
          withIdx:
            inc(idxSnap.failed)
          if failedLogged < maxLoggedFailures:
            inc(failedLogged)
            logEvent(lkFileFailed, f, e.msg)

  # ---- 4. удаление пропавших файлов ---------------------------------------
  if job.removeMissing and not cancelled and len(scanned) > 0:
    setPhase(ipCleaning)
    let items = getIndexedPaths(w)
    try:
      for (id, path) in items:
        if path in present:
          continue
        var underScanned = false
        for pre in scanned:
          if startsWith(path, pre):
            underScanned = true
            break
        if not underScanned:
          continue
        deleteDocument(w.db, XapianDocId(id))
        setMetadata(w, "mf:" & pathHash(path), "")
        setMetadata(w, "ch:" & pathHash(path), "")
        setMetadata(w, "sh:" & pathHash(path), "")
        noteRemoved(path)
    except XapianError as xe:
      logEvent(lkError, $getDescription(xe))

  # ---- 5. завершение ------------------------------------------------------
  setPhase(ipCommitting)
  setMetadata(w, "dtd:updated", format(now(), "yyyy-MM-dd HH:mm"))
  commitIndex(w)
  if cancelled:
    logEvent(lkCancelled)
    setPhase(ipCancelled)


proc indexThreadMain(job: IndexJob) {.thread.} =
  {.cast(gcsafe).}:
    try:
      runIndexJob(job)
      withIdx:
        if idxSnap.phase notin {ipCancelled}:
          idxSnap.phase = ipDone
    except Exception as e:
      # Exception, а не CatchableError: Defect'ы библиотек не должны оставлять
      # задачу «вечно работающей» — интерфейс увидит ipFailed и сообщение.
      logEvent(lkError, e.msg)
      withIdx:
        idxSnap.phase = ipFailed
        idxSnap.error = e.msg
    finally:
      withIdx:
        idxSnap.running = false
        idxSnap.current = ""
        let s = idxSnap
        add(idxLog, LogEvent(kind: lkSummary, n: s.added,
                             a: $s.updated & "|" & $s.skipped & "|" & $s.removed & "|" & $s.failed & "|" & $s.duplicates,
                             b: formatFloat(epochTime() - idxStartedAt, ffDecimal, 1)))


proc startIndexJob*(job: IndexJob): bool =
  ## Запустить задачу. false — если предыдущая ещё работает.
  reapIndexThread()
  if isIndexRunning():
    return false
  store(idxCancel, false)
  withIdx:
    let run = idxSnap.runId + 1
    idxSnap = IndexSnapshot(phase: ipScanning, running: true, kind: job.kind,
                            runId: run, dirCount: len(job.dirs))
    idxStartedAt = epochTime()
  logEvent(lkStart, "", "", ord(job.kind))
  createThread(idxThread, indexThreadMain, job)
  idxThreadLive = true
  result = true
