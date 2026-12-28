################################################################
##  appstate.nim — общее состояние приложения и «крючки» (hooks)
##
##  Панели (searchpanel, resultspanel, ...) только строят виджеты и
##  сообщают о действиях пользователя через hooks; саму логику
##  выполняет controller.nim, который эти hooks подключает. Так панели
##  не импортируют controller (иначе вышел бы цикл), а controller
##  не лезет в устройство виджетов.
################################################################

import libGTK4, docsWorker, settings, engine, highlight


type
  Mode* = enum
    ## Режим работы — выбирается на панели инструментов и определяет, что
    ## показано в левой выдвижной панели.
    mdSearch, mdIndex, mdSettings

  Hooks* = object
    search*, resetForm*, showMore*, addFolder*, indexUpdate*, indexRebuild*,
      indexClear*, indexStop*, applySettings*, applySuggestion*, hitPrev*,
      hitNext*, openFile*, openFolder*, copyPath*, nextResult*, prevResult*: proc()
    focusQuery*, focusResults*, focusViewer*: proc()
    saveSearch*, clearHistory*, exportResults*, openAtPage*: proc()
    historyRun*, savedRun*, savedDelete*: proc(idx: int)
    folderOpen*, folderCopy*: proc(idx: int)
    selectResult*: proc(idx: int)
    removeFolder*: proc(idx: int)
    modeChanged*: proc(m: Mode)

  AppState* = object
    app*:          GtkApplication
    window*:       GtkWindow
    settings*:     Settings
    searcher*:     SearchWorker      ## nil — индекса ещё нет
    request*:      SearchRequest     ## последний выполненный запрос
    results*:      seq[SearchResult]
    stats*:        SearchStats
    suggestion*:   string
    haveMore*:     bool
    snippets*:     seq[string]       ## разметка фрагментов (после уточнения — полных)
    formsOnly*:    seq[bool]         ## результат без точной фразы (режим «Точная фраза»)
    words*:        QueryWords        ## слова запроса для подсветки
    selected*:     int               ## индекс выбранного результата, -1 — нет
    docPath*:      string            ## что сейчас в просмотрщике
    docText*:      string            ## его показанный текст
    docHits*:      seq[Hit]
    docFormsOnly*: bool              ## docHits — не точная фраза, а другие формы
    hitCursor*:    int
    mode*:         Mode
    # Крупные части раскладки, нужные действиям меню и клавиш.
    mainBox*:        GtkBox
    menuBarWidget*:  GtkWidget
    toolRevealer*:   GtkRevealer
    leftRevealer*:   GtkRevealer
    rightRevealer*:  GtkRevealer
    centerStack*:    GtkStack
    leftStack*:      GtkStack
    leftToggle*:     GtkToggleButton
    rightToggle*:    GtkToggleButton
    modeButtons*:    array[3, GtkToggleButton]
    statusLabel*:    GtkLabel        ## сообщение или подсказка (левая часть строки состояния)
    hintLabel*:      GtkLabel        ## постоянная подсказка по клавишам (правая часть)


var
  state*: AppState
  hooks*: Hooks
  onApplyTheme*: proc(id: string) = nil   ## назначает gui.nim: применить тему
  statusText: string                      ## последнее сообщение
  hoverText:  string                      ## подсказка под курсором (важнее сообщения)


proc fire*(p: proc()) =
  ## Вызвать hook, если он назначен.
  if p != nil:
    p()


proc showStatusLine() =
  if state.statusLabel == nil:
    return
  let t = if len(hoverText) > 0: hoverText else: statusText
  gtk_label_set_text(state.statusLabel, cstring(t))


proc setStatus*(text: string) =
  ## Сообщение в левой части строки состояния. Пока курсор над элементом
  ## с подсказкой, показывается подсказка, а сообщение — после неё.
  statusText = text
  showStatusLine()


proc setHint*(text: string) =
  ## Подсказка под курсором; "" — вернуть обычное сообщение.
  hoverText = text
  showStatusLine()
