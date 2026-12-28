################################################################
##  gui.nim — сборка интерфейса
##
##  Слои окна (снизу вверх), как в образце Aurora:
##    1. фон «северное сияние»                         (aurora.nim)
##    2. раскладка (сверху вниз):
##         меню             — компактная полоса вплотную к верху
##         панель инструментов — выезжает сверху; справа — переключатель
##                          режимов «Поиск / Индекс / Настройки»
##         [левая панель | центр | правая панель]
##            левая  — выдвижная, содержимое зависит от режима
##            центр  — документ (по щелчку на результате), приветствие
##                     или журнал индексации
##            правая — выдвижная, список найденных файлов
##         статусбар        — полоса на всю ширину вплотную к низу
##    3. тост — всплывающее уведомление                 (toast.nim)
################################################################



import libGTK4, config, i18n, appstate, uikit, themes, aurora, toast, actions, controller, statusbar
import searchpanel, resultspanel, viewer, indexpanel, settingspanel, logview, history, querymenus





# ============================================================================
# Меню
# ============================================================================

proc submenu(bar: GMenu, title: string, build: proc(m: GMenu)) =
  ## Подменю верхней строки; «_» перед буквой — мнемоника (Alt + буква).
  let m = g_menu_new()
  build(m)
  g_menu_append_submenu(bar, cstring("_" & title), cast[GMenuModel](m))
  g_object_unref(m)


proc section(m: GMenu, build: proc(s: GMenu)) =
  ## Блок пунктов, отделённый от соседних линией.
  let s = g_menu_new()
  build(s)
  menuSection(m, s)
  g_object_unref(s)


proc themeMenu(m: GMenu) =
  ## Пункты-«радиокнопки»: одно действие app.theme, у каждого пункта свой target.
  for t in allThemes:
    let item = g_menu_item_new(cstring(tr(t.nameKey)), nil)
    g_menu_item_set_action_and_target_value(item, "app.theme",
                                            g_variant_new_string(cstring(t.id)))
    g_menu_append_item(m, item)
    g_object_unref(item)


proc buildMenuModel(): GMenu =
  ## Порядок: Файл — Вид — Индекс — Поиск — Язык — Справка.
  let bar = g_menu_new()
  submenu(bar, tr("menu.file"), proc(m: GMenu) =
    menuItem(m, tr("menu.file.addFolder"), "app.addFolder")
    menuItem(m, tr("menu.file.openFile"), "app.openFile")
    menuItem(m, tr("menu.file.openFolder"), "app.openFolder")
    menuItem(m, tr("menu.file.copyPath"), "app.copyPath")
    menuItem(m, tr("menu.file.export"), "app.export")
    section(m, proc(s: GMenu) =
      menuItem(s, tr("menu.file.quit"), "app.quit")))
  submenu(bar, tr("menu.view"), proc(m: GMenu) =
    section(m, proc(s: GMenu) =
      menuItem(s, tr("menu.view.left"), "app.toggleLeft")
      menuItem(s, tr("menu.view.right"), "app.toggleRight")
      menuItem(s, tr("menu.view.toolbar"), "app.toggleToolbar"))
    section(m, proc(s: GMenu) =
      menuItem(s, tr("mode.search"), "app.modeSearch")
      menuItem(s, tr("mode.index"), "app.modeIndex")
      menuItem(s, tr("mode.settings"), "app.modeSettings"))
    section(m, proc(s: GMenu) =
      let sub = g_menu_new()
      themeMenu(sub)
      g_menu_append_submenu(s, cstring(tr("menu.view.theme")), cast[GMenuModel](sub))
      g_object_unref(sub)))
  submenu(bar, tr("menu.index"), proc(m: GMenu) =
    menuItem(m, tr("menu.index.update"), "app.indexUpdate")
    menuItem(m, tr("menu.index.stop"), "app.indexStop")
    menuItem(m, tr("menu.index.rebuild"), "app.indexRebuild")
    menuItem(m, tr("menu.index.clear"), "app.indexClear"))
  submenu(bar, tr("menu.search"), proc(m: GMenu) =
    section(m, proc(s: GMenu) =
      menuItem(s, tr("menu.search.focus"), "app.focusQuery")
      menuItem(s, tr("menu.search.run"), "app.searchNow")
      menuItem(s, tr("menu.search.reset"), "app.resetForm"))
    section(m, proc(s: GMenu) =
      g_menu_append_submenu(s, cstring(tr("menu.search.history")), cast[GMenuModel](historyMenu))
      g_menu_append_submenu(s, cstring(tr("menu.search.saved")), cast[GMenuModel](savedMenu)))
    section(m, proc(s: GMenu) =
      menuItem(s, tr("menu.search.next"), "app.nextHit")
      menuItem(s, tr("menu.search.prev"), "app.prevHit")
      menuItem(s, tr("menu.search.nextRes"), "app.nextResult")
      menuItem(s, tr("menu.search.prevRes"), "app.prevResult"))
    section(m, proc(s: GMenu) =
      menuItem(s, tr("menu.search.toResults"), "app.focusResults")
      menuItem(s, tr("menu.search.toViewer"), "app.focusViewer")))
  submenu(bar, tr("menu.settings"), proc(m: GMenu) =
    # Оба пункта — один action «app.language» с разным target; пока target
    # совпадает с состоянием действия, GTK сам рисует пункт отмеченным.
    for (code, title) in [("ru", "Русский"), ("en", "English")]:
      let item = g_menu_item_new(cstring(title), nil)
      g_menu_item_set_action_and_target_value(item, "app.language",
                                              g_variant_new_string(cstring(code)))
      g_menu_append_item(m, item)
      g_object_unref(item))
  submenu(bar, tr("menu.help"), proc(m: GMenu) =
    menuItem(m, tr("menu.help.docs"), "app.docs")
    menuItem(m, tr("menu.help.about"), "app.about"))
  result = bar


proc buildMenuBarWidget(): GtkWidget =
  let model = buildMenuModel()
  result = gtk_popover_menu_bar_new_from_model(model)
  g_object_unref(model)
  css(result, "menu-strip")


# ============================================================================
# Панель инструментов
# ============================================================================

proc onLeftToggled(btn: GtkWidget, d: gpointer) {.cdecl.} =
  gtk_revealer_set_reveal_child(state.leftRevealer, gtk_toggle_button_get_active(btn))


proc onRightToggled(btn: GtkWidget, d: gpointer) {.cdecl.} =
  gtk_revealer_set_reveal_child(state.rightRevealer, gtk_toggle_button_get_active(btn))


proc onModeToggled(btn: GtkWidget, d: gpointer) {.cdecl.} =
  ## Сигнал приходит и от кнопки, которая в группе отжалась, — реагируем
  ## только на нажатую.
  if gtk_toggle_button_get_active(btn) == FALSE:
    return
  if hooks.modeChanged != nil:
    hooks.modeChanged(Mode(cast[int](d)))


proc toolButton(icon, tipKey, action: string): GtkButton =
  result = gtk_button_new()
  css(result, "tool-btn")
  gtk_button_set_child(result, iconImage(icon, toolIconSize))
  gtk_widget_set_tooltip_text(result, cstring(tr(tipKey)))
  hintOn(result, tr(tipKey))
  gtk_actionable_set_action_name(result, cstring(action))


proc buildModeSwitcher(): GtkWidget =
  const defs = [("search", "mode.search", "tip.modeSearch"),
                ("index", "mode.index", "tip.modeIndex"),
                ("settings", "mode.settings", "tip.modeSettings")]
  let group = hbox(2)
  for i in 0 ..< 3:
    let btn = gtk_toggle_button_new()
    css(btn, "tool-btn mode-btn")
    gtk_button_set_child(btn, buttonContent(iconImage(defs[i][0], toolIconSize), tr(defs[i][1])))
    gtk_widget_set_tooltip_text(btn, cstring(tr(defs[i][2])))
    hintOn(btn, tr(defs[i][2]))
    if i > 0:
      gtk_toggle_button_set_group(btn, state.modeButtons[0])
    state.modeButtons[i] = btn
    gtk_box_append(group, btn)
  gtk_toggle_button_set_active(state.modeButtons[ord(state.mode)], TRUE)
  for i in 0 ..< 3:
    listen(state.modeButtons[i], "toggled", cast[pointer](onModeToggled), cast[gpointer](i))
  result = group


proc burger(tipKey: string): GtkToggleButton =
  result = gtk_toggle_button_new()
  css(result, "tool-btn")
  gtk_button_set_child(result, gtk_image_new_from_icon_name("open-menu-symbolic"))
  gtk_widget_set_tooltip_text(result, cstring(tr(tipKey)))
  hintOn(result, tr(tipKey))


proc buildToolbar(): GtkWidget =
  let
    bar = hbox(4, "tool-strip")
    lb  = burger("tip.left")
  gtk_toggle_button_set_active(lb, gtk_revealer_get_reveal_child(state.leftRevealer))
  listen(lb, "toggled", cast[pointer](onLeftToggled))
  state.leftToggle = lb
  gtk_box_append(bar, lb)
  gtk_box_append(bar, gtk_separator_new(GTK_ORIENTATION_VERTICAL))
  for (icon, tip, action) in [("folderadd", "tip.addFolder", "app.addFolder"),
                              ("refresh", "tip.update", "app.indexUpdate"),
                              ("stop", "tip.stop", "app.indexStop")]:
    gtk_box_append(bar, toolButton(icon, tip, action))
  gtk_box_append(bar, gtk_separator_new(GTK_ORIENTATION_VERTICAL))
  for (icon, tip, action) in [("open", "tip.openFile", "app.openFile"),
                              ("folder", "tip.openFolder", "app.openFolder"),
                              ("copy", "tip.copyPath", "app.copyPath")]:
    gtk_box_append(bar, toolButton(icon, tip, action))
  gtk_box_append(bar, gtk_separator_new(GTK_ORIENTATION_VERTICAL))
  for (icon, tip, action) in [("prev", "view.prevHit", "app.prevHit"),
                              ("next", "view.nextHit", "app.nextHit")]:
    gtk_box_append(bar, toolButton(icon, tip, action))
  let spacer = hbox(0)
  gtk_widget_set_hexpand(spacer, TRUE)
  gtk_box_append(bar, spacer)
  gtk_box_append(bar, buildModeSwitcher())
  let rb = burger("tip.right")
  gtk_toggle_button_set_active(rb, gtk_revealer_get_reveal_child(state.rightRevealer))
  listen(rb, "toggled", cast[pointer](onRightToggled))
  state.rightToggle = rb
  gtk_box_append(bar, rb)
  result = bar


# ============================================================================
# Статусбар и раскладка
# ============================================================================

proc revealer(transition: GtkRevealerTransitionType, ms: int, show: bool): GtkRevealer =
  result = gtk_revealer_new()
  gtk_revealer_set_transition_type(result, transition)
  gtk_revealer_set_transition_duration(result, guint(ms))
  gtk_revealer_set_reveal_child(result, gbool(show))


proc buildMainLayout(keepLeft, keepRight: bool): GtkWidget =
  let box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0)
  state.mainBox = box
  # Ревилеры создаём до панелей: панель инструментов при сборке читает их состояние.
  state.toolRevealer = revealer(GTK_REVEALER_TRANSITION_TYPE_SLIDE_DOWN,
                                toolbarTransitionMs, state.settings.showToolbar)
  state.leftRevealer = revealer(GTK_REVEALER_TRANSITION_TYPE_SLIDE_RIGHT,
                                leftTransitionMs, keepLeft)
  state.rightRevealer = revealer(GTK_REVEALER_TRANSITION_TYPE_SLIDE_LEFT,
                                 rightTransitionMs, keepRight)

  # Левая панель: три страницы по режимам.
  let left = gtk_stack_new()
  gtk_stack_set_transition_type(left, GTK_STACK_TRANSITION_TYPE_CROSSFADE)
  gtk_stack_set_transition_duration(left, guint(pageTransitionMs))
  discard gtk_stack_add_named(left, buildSearchPanel(), "search")
  discard gtk_stack_add_named(left, buildIndexPanel(), "index")
  discard gtk_stack_add_named(left, buildSettingsPanel(), "settings")
  state.leftStack = left
  let leftWrap = vbox(0)
  margins(leftWrap, 0)
  gtk_widget_set_margin_start(leftWrap, cint(panelMargin))
  gtk_widget_set_margin_top(leftWrap, cint(panelMargin))
  gtk_widget_set_margin_bottom(leftWrap, cint(panelMargin))
  gtk_widget_set_vexpand(left, TRUE)
  gtk_box_append(leftWrap, left)
  gtk_widget_set_hexpand(leftWrap, FALSE)
  gtk_widget_set_hexpand(state.leftRevealer, FALSE)
  gtk_revealer_set_child(state.leftRevealer, leftWrap)

  # Центр: приветствие / документ / журнал.
  let
    (viewerPage, welcomePage) = buildViewer()
    center = gtk_stack_new()
  gtk_stack_set_transition_type(center, GTK_STACK_TRANSITION_TYPE_CROSSFADE)
  gtk_stack_set_transition_duration(center, guint(pageTransitionMs))
  discard gtk_stack_add_named(center, welcomePage, "welcome")
  discard gtk_stack_add_named(center, viewerPage, "viewer")
  discard gtk_stack_add_named(center, buildLogPage(), "log")
  expand(center)
  state.centerStack = center

  # Правая панель: результаты.
  let rightWrap = vbox(0)
  gtk_widget_set_margin_end(rightWrap, cint(panelMargin))
  gtk_widget_set_margin_top(rightWrap, cint(panelMargin))
  gtk_widget_set_margin_bottom(rightWrap, cint(panelMargin))
  let res = buildResultsPanel()
  gtk_widget_set_vexpand(res, TRUE)
  gtk_box_append(rightWrap, res)
  gtk_widget_set_hexpand(rightWrap, FALSE)
  gtk_widget_set_hexpand(state.rightRevealer, FALSE)
  gtk_revealer_set_child(state.rightRevealer, rightWrap)

  gtk_revealer_set_child(state.toolRevealer, buildToolbar())

  let middle = hbox(0)
  expand(middle)
  gtk_box_append(middle, state.leftRevealer)
  gtk_box_append(middle, center)
  gtk_box_append(middle, state.rightRevealer)

  state.menuBarWidget = buildMenuBarWidget()
  gtk_box_append(box, state.menuBarWidget)
  gtk_box_append(box, state.toolRevealer)
  gtk_box_append(box, middle)
  gtk_box_append(box, buildStatusBar())
  result = box


proc buildContent(keepLeft, keepRight: bool): GtkWidget =
  ## Все слои окна: фон, раскладка, тост.
  let overlay = gtk_overlay_new()
  gtk_overlay_set_child(overlay, buildAuroraBackground())
  gtk_overlay_add_overlay(overlay, buildMainLayout(keepLeft, keepRight))
  gtk_overlay_add_overlay(overlay, buildToast())
  result = overlay


proc rebuildUi() =
  ## Пересборка всего интерфейса на новом языке. Ввод в форме поиска,
  ## список результатов и открытый документ сохраняются.
  let
    form = captureQuery()
    keepLeft = gtk_revealer_get_reveal_child(state.leftRevealer) != FALSE
    keepRight = gtk_revealer_get_reveal_child(state.rightRevealer) != FALSE
  gtk_window_set_title(state.window, cstring(tr("app.title")))
  gtk_window_set_child(state.window, buildContent(keepLeft, keepRight))
  applyQuery(form)
  gtk_stack_set_visible_child_name(state.leftStack,
    cstring(case state.mode
            of mdSearch: "search"
            of mdIndex: "index"
            of mdSettings: "settings"))
  refreshAfterBuild()
  refreshPlain(gtk_window_get_child(state.window))
  setStatus(tr("status.ready"))


var themeProvider: GtkCssProvider


proc applyColorScheme(dark: bool) =
  ## Сообщить GTK, тёмная ли тема: от этого зависят полосы прокрутки,
  ## всплывающие подсказки и прочее, чего не касается наш CSS. В GTK 4.20
  ## «gtk-application-prefer-dark-theme» объявлен устаревшим — вместо него
  ## свойство gtk-interface-color-scheme (2 — тёмная, 3 — светлая).
  let settings = gtk_settings_get_default()
  if gtk_get_major_version() == 4 and gtk_get_minor_version() >= 20:
    g_object_set(settings, "gtk-interface-color-scheme", cint(if dark: 2 else: 3), nil)
  else:
    g_object_set(settings, "gtk-application-prefer-dark-theme", cint(ord(dark)), nil)


proc resetColorScheme() =
  ## Базовая тема не навязывает светлую или тёмную схему: свойства GTK
  ## возвращаются к тому, что настроено в системе.
  let settings = gtk_settings_get_default()
  if gtk_get_major_version() == 4 and gtk_get_minor_version() >= 20:
    gtk_settings_reset_property(settings, "gtk-interface-color-scheme")
  else:
    gtk_settings_reset_property(settings, "gtk-application-prefer-dark-theme")


proc applyTheme(id: string) =
  ## Применить тему «на лету»: заново собрать CSS, обновить подсветку слов
  ## в документе; фон «северное сияние» перерисовывает syncAurora.
  let pal = findTheme(id)
  activePalette = pal
  state.settings.theme = pal.id
  # В базовой теме CSS пустой — остаётся только штатное оформление GTK.
  let cssText = if pal.plain: "" else: renderCss(appCSS, pal)
  when GTK_CHECK_VERSION(4, 12, 0):
    gtk_css_provider_load_from_string(themeProvider, cstring(cssText))
  else:
    gtk_css_provider_load_from_data(themeProvider, cstring(cssText), gssize(-1))
  if pal.plain:
    resetColorScheme()
  else:
    applyColorScheme(pal.dark)
  plainMode = pal.plain
  syncAurora()
  if state.window != nil:
    refreshPlain(gtk_window_get_child(state.window))
  applyViewerTheme(pal)


proc onCloseRequest(w: GtkWidget, d: gpointer): gboolean {.cdecl.} =
  # Размер окна, открытые панели и режим запоминаются до следующего запуска.
  state.settings.winWidth = int(gtk_widget_get_width(w))
  state.settings.winHeight = int(gtk_widget_get_height(w))
  state.settings.leftOpen = gtk_revealer_get_reveal_child(state.leftRevealer) != FALSE
  state.settings.rightOpen = gtk_revealer_get_reveal_child(state.rightRevealer) != FALSE
  state.settings.lastMode = ord(state.mode)
  shutdown()
  result = FALSE


proc onActivate(app: GtkApplication, d: gpointer) {.cdecl.} =
  ## Создание главного окна. GTK-приложение с одним идентификатором живёт в
  ## одном экземпляре: повторный запуск программы (например, из меню) не
  ## стартует новый процесс, а присылает сюда «activate» ещё раз. Окно уже
  ## есть — тогда его просто показывают, а не собирают второе поверх первого.
  if state.window != nil:
    gtk_window_present(state.window)
    return
  store = loadStore()
  refillQueryMenus()
  themeProvider = gtk_css_provider_new()
  gtk_style_context_add_provider_for_display(gdk_display_get_default(), themeProvider,
                                             GTK_STYLE_PROVIDER_PRIORITY_APPLICATION)
  activePalette = findTheme(state.settings.theme)
  plainMode = activePalette.plain      # до сборки виджетов: иконки и поля сразу верные
  if not activePalette.plain:
    applyColorScheme(activePalette.dark)
  onApplyTheme = applyTheme
  state.app = app
  registerActions(app)
  wireHooks()
  onRebuildUi = rebuildUi

  let win = gtk_application_window_new(app)
  state.window = win
  gtk_window_set_title(win, cstring(tr("app.title")))
  gtk_window_set_default_size(win, cint(state.settings.winWidth), cint(state.settings.winHeight))
  listen(win, "close-request", cast[pointer](onCloseRequest))
  state.mode = Mode(state.settings.lastMode)
  gtk_window_set_child(win, buildContent(state.settings.leftOpen, state.settings.rightOpen))
  startController()
  refreshAfterBuild()
  applyTheme(state.settings.theme)
  gtk_window_present(win)
  setStatus(tr("status.ready"))
  setMode(state.mode, false)


proc runApp*(): int =
  let app = gtk_application_new(cstring(appId), G_APPLICATION_DEFAULT_FLAGS)
  discard g_signal_connect_data(app, "activate", cast[GCallback](onActivate), nil, nil, 0)
  result = int(g_application_run(cast[GApplication](app), 0, nil))
  g_object_unref(app)



