################################################################
##  uikit.nim — мелкие помощники для построения виджетов
##
##  Тонкая надстройка над gtk4.nim: сокращает самые повторяющиеся
##  операции (контейнеры, метки, кнопки, выпадающие списки, отступы,
##  CSS-классы, иконки). Ни от чего, кроме gtk4 и config, не зависит —
##  поэтому её безопасно импортировать откуда угодно.
################################################################

import std/[os, strutils, tables]
import libGTK4


# В обёртке libGTK4 нет загрузки изображения сразу нужного размера. Именно она
# нужна для SVG: файл растрируется в целевом размере и остаётся чётким.
proc gdk_pixbuf_new_from_file_at_size(filename: cstring, w, h: cint,
                                      err: ptr ptr GError): GdkPixbuf {.importc, cdecl.}

# В libGTK4 gtk_text_view_set_wrap_mode объявлена с типом PangoWrapMode, а в
# GTK параметр — GtkWrapMode (значения у перечислений разные: «по словам
# и символам» — 3 против 2). Поэтому здесь своё объявление с верным типом.
proc setTextWrap*(view: GtkTextView, mode: GtkWrapMode)
  {.importc: "gtk_text_view_set_wrap_mode", cdecl.}


# Папка icons лежит в корне проекта, рядом с main.nim: на уровень выше src/.
# Путь запоминается при компиляции — запасной вариант, если готовую
# программу запускают не из папки проекта.
const sourceIconsDir = parentDir(parentDir(currentSourcePath())) / "icons"


proc toBool*(b: gboolean): bool =
  ## gboolean (int32) из GTK -> bool Nim.
  b != 0


proc gbool*(b: bool): gboolean =
  ## bool Nim -> gboolean для GTK.
  if b: 1 else: 0


# ============================================================================
# Тема «Базовая GTK4»
# ============================================================================

var plainMode* = false   ## TRUE — выбрана тема без CSS; назначает gui.nim

const
  plainGaps: array[13, tuple[cls: string, x, y: int]] = [
    ## Без theme.css пропадают внутренние отступы и текст прилипает к краям.
    ## Здесь они заменены обычными полями виджетов (x — по бокам, y — сверху
    ## и снизу). Только для классов, которым код сам полей не задаёт.
    ("panel-inner", 12, 12), ("results-head", 10, 6), ("result-row", 10, 6),
    ("folder-row", 4, 2), ("viewer-head", 12, 8), ("page-caption", 12, 6),
    ("tiles", 12, 8), ("status-strip", 8, 4), ("status-seg", 8, 0),
    ("welcome-inner", 24, 24), ("about-box", 24, 18), ("tool-strip", 4, 3),
    ("suggest-btn", 10, 4)]

  symbolicIcons: array[15, tuple[own, stock: string]] = [
    ## Цветная иконка проекта -> штатная символьная иконка GTK.
    ("folderadd", "folder-new-symbolic"), ("refresh", "view-refresh-symbolic"),
    ("stop", "process-stop-symbolic"), ("open", "document-open-symbolic"),
    ("folder", "folder-symbolic"), ("copy", "edit-copy-symbolic"),
    ("prev", "go-previous-symbolic"), ("next", "go-next-symbolic"),
    ("search", "system-search-symbolic"), ("index", "drive-harddisk-symbolic"),
    ("settings", "preferences-system-symbolic"), ("reset", "edit-clear-symbolic"),
    ("save", "document-save-symbolic"), ("trash", "user-trash-symbolic"),
    ("rebuild", "emblem-synchronizing-symbolic")]


proc plainDecor(w: GtkWidget) =
  ## Привести один виджет в соответствие с plainMode. Повторные вызовы
  ## безвредны. Штатные классы GTK («frame», «osd») вешаются только в базовой
  ## теме и снимаются при возврате к цветной.
  for g in plainGaps:
    if toBool(gtk_widget_has_css_class(w, cstring(g.cls))):
      gtk_widget_set_margin_start(w, cint(if plainMode: g.x else: 0))
      gtk_widget_set_margin_end(w, cint(if plainMode: g.x else: 0))
      gtk_widget_set_margin_top(w, cint(if plainMode: g.y else: 0))
      gtk_widget_set_margin_bottom(w, cint(if plainMode: g.y else: 0))
  for (own, std) in [("glass", "frame"), ("toast", "osd")]:
    if toBool(gtk_widget_has_css_class(w, cstring(own))):
      if plainMode:
        gtk_widget_add_css_class(w, cstring(std))
      else:
        gtk_widget_remove_css_class(w, cstring(std))
  if toBool(gtk_widget_has_css_class(w, "toast")):
    let child = gtk_widget_get_first_child(w)
    if child != nil:
      let m = cint(if plainMode: 10 else: 0)
      gtk_widget_set_margin_start(child, m)
      gtk_widget_set_margin_end(child, m)
      gtk_widget_set_margin_top(child, m)
      gtk_widget_set_margin_bottom(child, m)


proc css*(w: GtkWidget, classes: string) =
  ## Добавить виджету сразу несколько CSS-классов, разделённых пробелом:
  ## css(box, "glass clip").
  for cls in splitWhitespace(classes):
    gtk_widget_add_css_class(w, cstring(cls))
  if plainMode:
    plainDecor(w)


proc vbox*(spacing = 0, classes = ""): GtkBox =
  ## Вертикальный контейнер. Класс "clip" обрезает содержимое по скруглённым
  ## углам (overflow = hidden).
  result = gtk_box_new(GTK_ORIENTATION_VERTICAL, cint(spacing))
  if len(classes) > 0:
    css(result, classes)
  if "clip" in classes:
    gtk_widget_set_overflow(result, 1)


proc hbox*(spacing = 0, classes = ""): GtkBox =
  ## Горизонтальный контейнер.
  result = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, cint(spacing))
  if len(classes) > 0:
    css(result, classes)


proc label*(text: string, classes = "", center = false): GtkLabel =
  ## Текстовая метка; по умолчанию выровнена по левому краю.
  result = gtk_label_new(cstring(text))
  gtk_label_set_xalign(result, if center: 0.5 else: 0.0)
  if len(classes) > 0:
    css(result, classes)


proc wrapLabel*(text: string, classes = ""): GtkLabel =
  ## Метка с переносом по словам (для пояснений в узких панелях).
  result = label(text, classes)
  gtk_label_set_wrap(result, TRUE)
  gtk_label_set_wrap_mode(result, PANGO_WRAP_WORD_CHAR)
  gtk_label_set_max_width_chars(result, 10)


proc margins*(w: GtkWidget, m: int) =
  ## Одинаковый отступ со всех четырёх сторон.
  gtk_widget_set_margin_top(w, cint(m))
  gtk_widget_set_margin_bottom(w, cint(m))
  gtk_widget_set_margin_start(w, cint(m))
  gtk_widget_set_margin_end(w, cint(m))


proc expand*(w: GtkWidget) =
  ## Занять всё доступное место по обеим осям.
  gtk_widget_set_hexpand(w, TRUE)
  gtk_widget_set_vexpand(w, TRUE)


proc listen*(w: GtkWidget, signal: string, cb: pointer, data: gpointer = nil) =
  ## Подключить обработчик сигнала. Обёртка над connect из libGTK4: id
  ## соединения приложению не нужен, поэтому он отбрасывается.
  discard connect(w, signal, cast[GCallback](cb), data)


proc clearList*(list: GtkListBox) =
  ## Удалить все строки GtkListBox.
  var row = gtk_list_box_get_row_at_index(list, 0)
  while row != nil:
    gtk_list_box_remove(list, row)
    row = gtk_list_box_get_row_at_index(list, 0)


# ============================================================================
# Иконки
# ============================================================================

proc findIcon(name: string): string =
  ## Найти файл иконки icons/<name>.svg: сначала рядом с запущенной
  ## программой, затем в папке проекта, где её собирали. "" — не найден.
  for dir in [joinPath(getAppDir(), "icons"), sourceIconsDir]:
    let path = joinPath(dir, name & ".svg")
    if fileExists(path):
      return path
  result = ""


proc setIcon(img: GtkWidget, name: string, size: int) =
  ## Заполнить GtkImage: в базовой теме — штатная символьная иконка, иначе
  ## цветная из icons/<name>.svg размером size x size px. SVG растрируется в
  ## нужном размере, поэтому остаётся чёткой. Нет файла — виден значок
  ## «картинка не найдена». Логотип программы остаётся своим в любой теме.
  if plainMode:
    for (own, stock) in symbolicIcons:
      if own == name:
        gtk_image_set_from_icon_name(img, cstring(stock))
        gtk_image_set_pixel_size(img, 16)
        return
  let path = findIcon(name)
  if len(path) == 0:
    gtk_image_set_from_icon_name(img, "image-missing")
    return
  let pixbuf = gdk_pixbuf_new_from_file_at_size(cstring(path), cint(size), cint(size), nil)
  if pixbuf == nil:
    gtk_image_set_from_icon_name(img, "image-missing")
    return
  let texture = gdk_texture_new_for_pixbuf(pixbuf)
  gtk_image_set_from_paintable(img, cast[GdkPaintable](texture))
  gtk_image_set_pixel_size(img, cint(size))
  g_object_unref(texture)
  g_object_unref(pixbuf)


proc iconImage*(name: string, size = 24): GtkWidget =
  ## Иконка программы. Имя и размер запоминаются в самом виджете, чтобы смена
  ## темы могла перерисовать её на месте.
  result = gtk_image_new_from_icon_name("image-missing")
  g_object_set_data_full(result, "dtd-icon", g_strdup(cstring(name)), cast[pointer](g_free))
  g_object_set_data(result, "dtd-icon-size", cast[gpointer](size))
  setIcon(result, name, size)


proc refreshPlain*(root: GtkWidget) =
  ## Обойти дерево виджетов после смены темы или пересборки окна.
  if root == nil:
    return
  plainDecor(root)
  let name = g_object_get_data(root, "dtd-icon")
  if name != nil:
    setIcon(root, $cast[cstring](name), cast[int](g_object_get_data(root, "dtd-icon-size")))
  var child = gtk_widget_get_first_child(root)
  while child != nil:
    refreshPlain(child)
    child = gtk_widget_get_next_sibling(child)


# ============================================================================
# Коды клавиш (в обёртке libGTK4 их нет)
# ============================================================================

const
  keyReturn*   = 0xff0d'u32
  keyKpEnter*  = 0xff8d'u32
  keyEscape*   = 0xff1b'u32
  keyHome*     = 0xff50'u32
  keyLeft*     = 0xff51'u32
  keyUp*       = 0xff52'u32
  keyRight*    = 0xff53'u32
  keyDown*     = 0xff54'u32
  keyPageUp*   = 0xff55'u32
  keyPageDown* = 0xff56'u32
  keyEnd*      = 0xff57'u32
  keyMenu*     = 0xff67'u32
  keyF10*      = 0xffc7'u32
  shiftMask*   = 1'u32           ## GDK_SHIFT_MASK
  ctrlMask*    = 4'u32           ## GDK_CONTROL_MASK
  altMask*     = 8'u32           ## GDK_ALT_MASK
  phaseCapture* = 1              ## GTK_PHASE_CAPTURE


proc onKeys*(w: GtkWidget, handler: pointer, capture = false) =
  ## Подключить обработчик клавиш (key-pressed) к элементу. Обработчик:
  ## proc(ctl: pointer, keyval, keycode: cuint, state: cuint, data: gpointer): gboolean
  ## {.cdecl.}; результат TRUE — клавиша обработана. capture — перехватить
  ## клавишу до самого элемента (нужно, чтобы переопределить его стрелки).
  let k = gtk_event_controller_key_new()
  if capture:
    gtk_event_controller_set_propagation_phase(cast[GtkEventController](k), phaseCapture)
  discard connect(cast[GtkWidget](k), "key-pressed", cast[GCallback](handler), nil)
  gtk_widget_add_controller(w, cast[GtkEventController](k))


# ============================================================================
# Подсказки в строке состояния
# ============================================================================

var hintHook*: proc(text: string) = nil   ## назначает gui.nim -> setHint


proc onHintEnter(ctl: pointer, x, y: cdouble, data: gpointer) {.cdecl.} =
  let
    w = gtk_event_controller_get_widget(cast[GtkEventController](ctl))
    t = g_object_get_data(w, "dtd-hint")
  if t != nil and hintHook != nil:
    hintHook($cast[cstring](t))


proc onHintLeave(ctl: pointer, data: gpointer) {.cdecl.} =
  if hintHook != nil:
    hintHook("")


proc hintOn*(w: GtkWidget, text: string) =
  ## Показывать text в строке состояния, пока курсор над элементом.
  if len(text) == 0:
    return
  g_object_set_data_full(w, "dtd-hint", g_strdup(cstring(text)), cast[pointer](g_free))
  let m = gtk_event_controller_motion_new()
  discard connect(cast[GtkWidget](m), "enter", cast[GCallback](onHintEnter), nil)
  discard connect(cast[GtkWidget](m), "leave", cast[GCallback](onHintLeave), nil)
  gtk_widget_add_controller(w, cast[GtkEventController](m))


# ============================================================================
# Контекстное меню (правая кнопка мыши, клавиша «Menu», Shift+F10)
# ============================================================================

type
  BeforeMenu* = proc(x, y: float): bool {.nimcall.}
    ## Вызывается перед показом меню: например, выделить строку под курсором.
    ## FALSE — меню не показывать.

var menuBefore: Table[pointer, BeforeMenu]


proc onMenuOwnerDestroy(w: GtkWidget, data: gpointer) {.cdecl.} =
  let p = g_object_get_data(w, "dtd-ctx")
  if p != nil:
    # Контейнер мог уже сам открепить меню при своём уничтожении; наша ссылка
    # (attachContextMenu) гарантирует, что объект к этому моменту ещё жив.
    if gtk_widget_get_parent(cast[GtkWidget](p)) != nil:
      gtk_widget_unparent(cast[GtkWidget](p))
    g_object_set_data(w, "dtd-ctx", nil)
    g_object_unref(p)
  del(menuBefore, cast[pointer](w))


proc popupMenu*(owner: GtkWidget, x, y: int) =
  ## Показать контекстное меню элемента в точке (x, y) его координат.
  let p = g_object_get_data(owner, "dtd-ctx")
  if p == nil:
    return
  var r = GdkRectangle(x: cint(x), y: cint(y), width: 1, height: 1)
  gtk_popover_set_pointing_to(cast[GtkPopover](p), addr r)
  gtk_popover_popup(cast[GtkPopover](p))


proc onMenuClick(g: pointer, nPress: cint, x, y: cdouble, data: gpointer) {.cdecl.} =
  let
    w = gtk_event_controller_get_widget(cast[GtkEventController](g))
    before = getOrDefault(menuBefore, cast[pointer](w), nil)
  if before != nil and not before(float(x), float(y)):
    return
  popupMenu(w, int(x), int(y))


proc onMenuKey(ctl: pointer, keyval, keycode, state: cuint, data: gpointer): gboolean {.cdecl.} =
  if keyval == keyMenu or (keyval == keyF10 and (state and shiftMask) != 0):
    let
      w = gtk_event_controller_get_widget(cast[GtkEventController](ctl))
      before = getOrDefault(menuBefore, cast[pointer](w), nil)
      x = int(gtk_widget_get_width(w)) div 3
      y = int(gtk_widget_get_height(w)) div 3
    # С клавиатуры точки под курсором нет: before получает (-1, -1) и
    # должен оставить выбор как есть.
    if before == nil or before(-1.0, -1.0):
      popupMenu(w, x, y)
    return 1
  result = 0


proc attachContextMenu*(owner: GtkWidget, model: GMenu, before: BeforeMenu = nil) =
  ## Контекстное меню из GMenu на элементе. Действия — «app.*» приложения;
  ## горячие клавиши в пунктах подставляются GTK автоматически.
  ## owner НЕ должен быть GtkListBox: при уничтожении тот в цикле удаляет всех
  ## детей как строки, меню строкой не является — и программа зависает.
  let pop = gtk_popover_menu_new_from_model(cast[GMenuModel](model))
  gtk_widget_set_parent(cast[GtkWidget](pop), owner)
  discard g_object_ref(cast[gpointer](pop))
  gtk_popover_set_has_arrow(cast[GtkPopover](pop), 0)
  gtk_widget_set_halign(cast[GtkWidget](pop), GTK_ALIGN_START)
  g_object_set_data(owner, "dtd-ctx", cast[gpointer](pop))
  if before != nil:
    menuBefore[cast[pointer](owner)] = before
  listen(owner, "destroy", onMenuOwnerDestroy)
  let click = gtk_gesture_click_new()
  gtk_gesture_single_set_button(cast[GtkGestureSingle](click), 3)
  discard connect(cast[GtkWidget](click), "pressed", cast[GCallback](onMenuClick), nil)
  gtk_widget_add_controller(owner, cast[GtkEventController](click))
  onKeys(owner, cast[pointer](onMenuKey))


proc menuItem*(menu: GMenu, label, action: string) =
  ## Пункт меню, привязанный к действию (например, "app.openFile").
  g_menu_append(menu, cstring(label), cstring(action))


proc menuItemIdx*(menu: GMenu, label, action: string, idx: int) =
  ## Пункт меню с целочисленным параметром действия (номер строки списка).
  let it = g_menu_item_new(cstring(label), nil)
  g_menu_item_set_action_and_target_value(it, cstring(action), g_variant_new_int32(gint32(idx)))
  g_menu_append_item(menu, it)
  g_object_unref(it)


proc menuSection*(menu, section: GMenu) =
  ## Добавить блок пунктов, отделённый линией.
  g_menu_append_section(menu, nil, cast[GMenuModel](section))


# ============================================================================
# Кнопки
# ============================================================================

proc buttonContent*(icon: GtkWidget, text: string): GtkWidget =
  ## Содержимое кнопки: иконка и, если текст не пустой, подпись справа.
  let box = hbox(7)
  if icon != nil:
    gtk_box_append(box, icon)
  if len(text) > 0:
    let l = label(text)
    gtk_box_append(box, l)
  result = box


proc iconButton*(icon, text, tip: string, classes = "nav-btn", size = 20): GtkButton =
  ## Кнопка с цветной иконкой и подписью; подсказка — по наведению.
  result = gtk_button_new()
  css(result, classes)
  gtk_button_set_child(result, buttonContent(iconImage(icon, size), text))
  if len(tip) > 0:
    gtk_widget_set_tooltip_text(result, cstring(tip))
  hintOn(result, tip)


# ============================================================================
# Поля ввода и списки
# ============================================================================

proc entry*(placeholder = "", classes = ""): GtkEntry =
  result = gtk_entry_new()
  gtk_editable_set_width_chars(result, 4)   # узкое минимальное — поле растягивается по месту
  if len(placeholder) > 0:
    gtk_entry_set_placeholder_text(result, cstring(placeholder))
  if len(classes) > 0:
    css(result, classes)


proc entryText*(e: GtkWidget): string =
  ## Текст поля ввода (копия в строку Nim).
  let c = gtk_editable_get_text(e)
  result = if c == nil: "" else: $c


proc setEntryText*(e: GtkWidget, text: string) =
  gtk_editable_set_text(e, cstring(text))


proc cstringArray(items: seq[string]): seq[cstring] =
  ## Массив cstring с завершающим nil — так C-функции GTK понимают конец списка.
  ## Исходные строки должны жить, пока массив используется.
  result = @[]
  for s in items:
    add(result, cstring(s))
  add(result, nil)


proc dropdown*(items: seq[string], selected = 0): GtkDropDown =
  ## Выпадающий список из строк.
  var arr = cstringArray(items)
  result = gtk_drop_down_new_from_strings(addr(arr[0]))
  gtk_drop_down_set_selected(result, guint(selected))


proc setDropdownItems*(dd: GtkDropDown, items: seq[string], selected = 0) =
  ## Заменить содержимое выпадающего списка.
  var arr = cstringArray(items)
  let model = gtk_string_list_new(addr(arr[0]))
  gtk_drop_down_set_model(dd, model)
  g_object_unref(model)       # список держит свою ссылку на модель
  gtk_drop_down_set_selected(dd, guint(selected))


proc selectedIndex*(dd: GtkDropDown): int =
  ## Номер выбранного пункта. Если ничего не выбрано, GTK возвращает
  ## GTK_INVALID_LIST_POSITION (4294967295): им нельзя индексировать массивы,
  ## поэтому в таком случае возвращается 0 — первый пункт.
  let sel = gtk_drop_down_get_selected(dd)
  if sel == high(uint32):
    result = 0
  else:
    result = int(sel)


proc spin*(lo, hi, step: float, value: float): GtkSpinButton =
  result = gtk_spin_button_new_with_range(lo, hi, step)
  gtk_spin_button_set_value(result, value)


proc checkbox*(text: string, active = false): GtkCheckButton =
  ## Флажок с подписью, которая переносится на новую строку, если не помещается
  ## (иначе длинные подписи распирали бы узкие панели).
  result = gtk_check_button_new()
  let l = wrapLabel(text)
  gtk_check_button_set_child(result, l)
  gtk_check_button_set_active(result, gbool(active))


proc lineCheckbox*(text: string, tip = "", active = false): GtkCheckButton =
  ## Флажок с подписью в одну строку: не помещающийся хвост заменяется
  ## многоточием, полный текст — в подсказке.
  result = gtk_check_button_new()
  let l = label(text, "type-label")
  gtk_label_set_ellipsize(l, PANGO_ELLIPSIZE_END)
  gtk_label_set_xalign(l, 0.0)
  gtk_check_button_set_child(result, l)
  gtk_check_button_set_active(result, gbool(active))
  if len(tip) > 0:
    gtk_widget_set_tooltip_text(result, cstring(tip))
    hintOn(result, tip)


proc formRow*(caption: string, w: GtkWidget): GtkBox =
  ## Подпись над элементом формы.
  result = vbox(3, "form-row")
  gtk_box_append(result, wrapLabel(caption, "form-caption"))
  gtk_box_append(result, w)


proc sectionTitle*(text: string): GtkLabel =
  ## Заголовок группы полей в панели.
  result = label(text, "section-title")


proc scrolled*(child: GtkWidget, minWidth = 0): GtkWidget =
  ## Прокручиваемая область по вертикали. minWidth > 0 задаёт ширину области,
  ## независимо от «естественной» ширины содержимого (иначе длинные подписи
  ## распирали бы выдвижные панели); если содержимое всё же не помещается,
  ## появится горизонтальная прокрутка.
  result = gtk_scrolled_window_new()
  gtk_scrolled_window_set_policy(result, GTK_POLICY_AUTOMATIC, GTK_POLICY_AUTOMATIC)
  if minWidth > 0:
    gtk_scrolled_window_set_min_content_width(result, cint(minWidth))
  gtk_scrolled_window_set_child(result, child)
  gtk_widget_set_vexpand(result, TRUE)
