################################################################
##  selftool.nim — встроенные pdftotext, djvutxt и unrtf (Windows)
##
##  В сборке с -d:dtdStatic эти три конвертера статически скомпонованы
##  с DTD.exe (см. win/build-windows.sh, win/tools.cpp). Вместо внешней
##  программы DTD запускает сам себя:
##
##      DTD.exe --dtd-tool <имя> <аргументы...> <файл результата>
##
##  Отдельный процесс выбран намеренно:
##    * unrtf завершает работу через exit() и держит глобальное состояние;
##    * повреждённый PDF/DjVu не уронит интерфейс и индексатор;
##    * сохраняется таймаут: зависший разбор просто убивается.
##
##  Без -d:dtdStatic (обычная сборка под Linux) модуль пуст.
################################################################

when defined(dtdStatic):
  import std/[os, osproc, strutils, tempfiles]

  const
    toolFlag = "--dtd-tool"
    nulDevice = when defined(windows): "NUL" else: "/dev/null"
    ## Каталог outputs/ из исходников unrtf; задаётся сценарием сборки.
    unrtfDir {.strdefine.} = ""
    unrtfTextConf = staticRead(unrtfDir & "/text.conf")
    unrtfCharmap = staticRead(unrtfDir & "/SYMBOL.charmap")

  # Реализация — в win/tools.cpp.
  proc dtd_run_tool(name: cstring, argc: cint, argv: cstringArray): cint {.importc, cdecl.}


  proc prepareUnrtf(): string =
    ## unrtf читает правила вывода из файлов: кладём встроенные копии
    ## в отдельный временный каталог этого процесса.
    result = createTempDir("dtd_unrtf_", "")
    writeFile(result / "text.conf", unrtfTextConf)
    writeFile(result / "SYMBOL.charmap", unrtfCharmap)


  proc dispatchSelfTool*() =
    ## Вызывается первой строкой main(). Если процесс запущен как
    ## конвертер — выполняет его и завершает программу.
    if paramCount() < 2 or paramStr(1) != toolFlag:
      return
    let name = paramStr(2)
    var
      args = commandLineParams()[2 .. ^1]
      confDir = ""
      code = 1
    # Предупреждения библиотек никому не нужны, а переполненный канал
    # остановил бы процесс.
    discard reopen(stderr, nulDevice, fmWrite)
    if name == "unrtf":
      # unrtf пишет только в stdout; последний аргумент — файл результата.
      if len(args) == 0 or not reopen(stdout, pop(args), fmWrite):
        quit(2)
      confDir = prepareUnrtf()
      args = @["-P", confDir] & args
    let argv = allocCStringArray(@[name] & args)
    code = int(dtd_run_tool(cstring(name), cint(len(args) + 1), argv))
    flushFile(stdout)
    if len(confDir) > 0:
      try: removeDir(confDir)
      except OSError: discard
    quit(code)


  proc runSelfTool*(name: string, args: openArray[string], timeoutSec: int): string =
    ## Запускает встроенный конвертер и возвращает его вывод.
    ## Пустая строка — ошибка или таймаут.
    var
      outFile = ""
      p: Process
    try:
      outFile = genTempPath("dtd_", ".txt")
      p = startProcess(getAppFilename(),
                       args = @[toolFlag, name] & @args & @[outFile], options = {})
      let code = waitForExit(p, timeoutSec * 1000)
      if running(p):
        kill(p)
        discard waitForExit(p)
      elif code == 0:
        result = replace(readFile(outFile), "\r\n", "\n")
    except CatchableError:
      result = ""
    finally:
      if p != nil:
        close(p)
      if len(outFile) > 0:
        discard tryRemoveFile(outFile)
