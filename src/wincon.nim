## wincon.nim — вывод режима командной строки в консоль Windows.
## DTD.exe собран как оконное приложение (--app:gui), поэтому своей консоли
## у него нет: подключаемся к консоли родителя (cmd, PowerShell).

proc AttachConsole(processId: uint32): int32 {.importc, stdcall, dynlib: "kernel32".}
proc SetConsoleOutputCP(codePage: uint32): int32 {.importc, stdcall, dynlib: "kernel32".}
proc GetStdHandle(kind: uint32): int {.importc, stdcall, dynlib: "kernel32".}


proc attachParentConsole*() =
  const
    attachParent = high(uint32)        ## ATTACH_PARENT_PROCESS
    stdOutput = high(uint32) - 10      ## STD_OUTPUT_HANDLE (-11)
  # Если вывод уже перенаправлен в файл или канал, его не трогаем.
  if GetStdHandle(stdOutput) notin [0, -1]:
    return
  if AttachConsole(attachParent) != 0:
    discard reopen(stdout, "CONOUT$", fmWrite)
    discard reopen(stderr, "CONOUT$", fmWrite)
    discard SetConsoleOutputCP(65001)
