################################################################
##  dialogs.nim — справка и «О программе»
################################################################

import libGTK4, uikit, i18n, appstate, config


proc onAboutKey(ctl: pointer, keyval, keycode, mods: cuint, data: gpointer): gboolean {.cdecl.} =
  ## Esc закрывает окно.
  if keyval == keyEscape:
    gtk_window_close(cast[GtkWindow](data))
    return 1
  result = 0


proc onAboutClose(b: GtkWidget, data: gpointer) {.cdecl.} =
  gtk_window_close(cast[GtkWindow](data))


proc centered(text: string, classes: string, wrap = true): GtkLabel =
  ## Подпись по центру; wrap = true — перенос по словам (до 46 знаков в строке).
  result = label(text, classes)
  gtk_label_set_justify(result, GTK_JUSTIFY_CENTER)
  gtk_label_set_xalign(result, 0.5)
  gtk_widget_set_halign(result, GTK_ALIGN_CENTER)
  if wrap:
    gtk_label_set_wrap(result, TRUE)
    gtk_label_set_wrap_mode(result, PANGO_WRAP_WORD_CHAR)
    gtk_label_set_max_width_chars(result, 46)


proc showAboutDialog*() =
  ## Окно «О программе»: логотип, название, версия, описание и посвящение.
  let
    win  = gtk_window_new()
    root = vbox(0)
    box  = vbox(10, "about-box")
    logo = iconImage("logo", 128)
    card = vbox(8, "about-card")
    btn  = gtk_button_new_with_label(cstring(tr("about.close")))
  gtk_window_set_title(win, cstring(tr("about.title")))
  gtk_window_set_transient_for(win, state.window)
  gtk_window_set_modal(win, TRUE)
  gtk_window_set_resizable(win, FALSE)
  gtk_window_set_default_size(win, 520, -1)
  css(win, "about-window")
  css(btn, "primary-btn")

  gtk_box_append(root, vbox(0, "accent-line accent-warm"))
  gtk_widget_set_halign(logo, GTK_ALIGN_CENTER)
  gtk_widget_set_margin_top(logo, 26)
  gtk_widget_set_margin_bottom(logo, 4)
  gtk_box_append(box, logo)
  gtk_box_append(box, centered(appName, "about-title", false))
  gtk_box_append(box, centered(tr("about.version") & " " & appVersion, "about-version"))
  gtk_box_append(box, centered(tr("about.tagline"), "about-text"))

  gtk_box_append(card, centered("✦  ✦  ✦", "about-orn", false))
  gtk_box_append(card, centered(tr("about.dedication"), "about-dedication"))
  gtk_box_append(card, centered("♥", "about-orn", false))
  gtk_widget_set_margin_top(card, 8)
  gtk_widget_set_margin_bottom(card, 4)
  gtk_box_append(box, card)

  gtk_box_append(box, centered(tr("about.comments"), "about-credits"))
  gtk_widget_set_halign(btn, GTK_ALIGN_CENTER)
  gtk_widget_set_margin_top(btn, 8)
  listen(btn, "clicked", cast[pointer](onAboutClose), cast[gpointer](win))
  gtk_box_append(box, btn)
  gtk_box_append(root, box)
  gtk_window_set_child(win, root)

  let k = gtk_event_controller_key_new()
  discard connect(cast[GtkWidget](k), "key-pressed", cast[GCallback](onAboutKey), cast[gpointer](win))
  gtk_widget_add_controller(win, cast[GtkEventController](k))
  gtk_window_set_default_widget(win, btn)
  gtk_window_present(win)


proc showHelpDialog*() =
  ## Краткая справка по синтаксису и клавишам — в окне-сообщении.
  let dlg = gtk_alert_dialog_new(cstring(tr("help.title")))
  gtk_alert_dialog_set_detail(dlg, cstring(tr("help.body")))
  var buttons = [cstring("OK"), nil]
  gtk_alert_dialog_set_buttons(dlg, addr(buttons[0]))
  gtk_alert_dialog_choose(dlg, state.window, nil, nil, nil)
