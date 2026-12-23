################################################################
##  aurora.nim — анимированный фон «северное сияние»
##
##  Фон рисуется через Cairo: пять мягких радиальных пятен
##  (фиолетовое, голубое, бирюзовое, розовое, индиго) плавно
##  плавают по окну по синусоидам с разными частотами и фазами.
##  Анимацию крутит tick-callback виджета — он вызывается на
##  каждый кадр по часам GdkFrameClock и просит перерисовку.
##  Цвет подложки и пятен, их яркость — из выбранной темы (themes.nim).
################################################################

import std/math
import libGTK4, config, uikit, themes


type
  Blob = tuple[fx, fy, px, py, r, g, b: float]
    ## fx, fy — частоты движения по x и y; px, py — начальные фазы
    ## (чтобы пятна не двигались синхронно); r, g, b — цвет пятна, 0..1.

const blobs: array[5, Blob] = [
  (0.23, 0.17, 0.0, 1.0, 0.45, 0.30, 1.00),   # фиолетовое
  (0.17, 0.29, 2.1, 0.3, 0.10, 0.75, 1.00),   # голубое
  (0.31, 0.21, 4.0, 2.2, 0.15, 0.95, 0.70),   # бирюзовое
  (0.19, 0.26, 5.3, 4.1, 1.00, 0.30, 0.65),   # розовое
  (0.27, 0.13, 3.2, 5.0, 0.35, 0.45, 1.00)]   # индиго


var
  animTime: int64        ## кадровое время часов GTK, микросекунды
  auroraArea: GtkWidget  ## текущий виджет фона (nil при auroraEnabled = false)
  tickId: guint          ## id покадрового обработчика; 0 — анимация стоит


proc drawAurora(area: GtkWidget, cr: cairo_t, w, h: cint, data: gpointer) {.cdecl.} =
  ## Функция рисования: вызывается GTK на каждую перерисовку.
  let
    t  = float(animTime) / 1_000_000.0 * auroraSpeed
    fw = float(w)
    fh = float(h)
  # Подложка и цвета пятен берутся из выбранной темы.
  let pal = activePalette
  cairo_set_source_rgb(cr, pal.aurBase.r, pal.aurBase.g, pal.aurBase.b)
  cairo_paint(cr)
  for i, b in blobs:
    let c = pal.aur[i]
    let
      x   = fw * (0.5 + 0.42 * sin(t * b.fx + b.px))
      y   = fh * (0.5 + 0.40 * cos(t * b.fy + b.py))
      r   = max(fw, fh) * (0.36 + 0.06 * sin(t * 0.5 + b.px))
      pat = cairo_pattern_create_radial(x, y, 0, x, y, r)
    # От центра пятна (alpha = auroraAlpha) к краю (прозрачно).
    cairo_pattern_add_color_stop_rgba(pat, 0.0, c.r, c.g, c.b, pal.aurAlpha)
    cairo_pattern_add_color_stop_rgba(pat, 1.0, c.r, c.g, c.b, 0.0)
    cairo_set_source(cr, pat)
    cairo_arc(cr, x, y, r, 0, 2 * PI)
    cairo_fill(cr)
    cairo_pattern_destroy(pat)


proc onAuroraTick(w: GtkWidget, clock: pointer, data: gpointer): gboolean {.cdecl.} =
  ## Вызывается на каждый кадр: запоминает время и просит перерисовку.
  animTime = gdk_frame_clock_get_frame_time(clock)
  gtk_widget_queue_draw(w)
  result = TRUE


proc syncAurora*() =
  ## Базовая тема: фон не рисуется и покадровый обработчик снимается (окно
  ## перестаёт перерисовываться каждый кадр). Цветная тема — всё обратно.
  ## Сам виджет остаётся видимым: по нему GtkOverlay считает свой размер.
  if auroraArea == nil:
    return
  if uikit.plainMode:
    if tickId != 0:
      gtk_widget_remove_tick_callback(auroraArea, tickId)
      tickId = 0
    gtk_widget_set_opacity(auroraArea, 0.0)
  else:
    if tickId == 0:
      tickId = gtk_widget_add_tick_callback(auroraArea, cast[pointer](onAuroraTick), nil, nil)
    gtk_widget_set_opacity(auroraArea, 1.0)


proc buildAuroraBackground*(): GtkWidget =
  ## Вернуть виджет-фон. При auroraEnabled = false — пустой контейнер
  ## (фон тогда берётся из CSS: window { background }).
  when auroraEnabled:
    let area = gtk_drawing_area_new()
    expand(area)
    gtk_drawing_area_set_draw_func(area, cast[pointer](drawAurora), nil, nil)
    auroraArea = area
    tickId = 0               # прежний виджет (до пересборки) уносит свой обработчик сам
    syncAurora()
    result = area
  else:
    let plain = vbox(0)
    expand(plain)
    result = plain
