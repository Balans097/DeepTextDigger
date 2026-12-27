################################################################
##  aurora.nim — фон «северное сияние»
##
##  Пять мягких радиальных пятен (цвета — из выбранной темы) рисуются
##  Cairo ОДИН раз при смене темы в небольшую картинку, а та становится
##  текстурой GtkPicture и растягивается на всё окно. Растяжение делает
##  GTK (на видеокарте), поэтому фон ничего не стоит ни в простое, ни при
##  прокрутке, ни при изменении размера окна.
##
##  Раньше фон перерисовывался на каждом кадре: GTK заново собирала всё
##  окно со стеклянными панелями и тенями 60 раз в секунду, и цветные темы
##  заметно тормозили по сравнению с «Базовой GTK4». Пятна мягкие, без
##  мелких деталей, поэтому маленькой картинки для них достаточно.
################################################################

import std/math
import libGTK4, uikit, themes, config


type
  Blob = tuple[fx, fy, px, py: float]
    ## fx, fy — частоты, px, py — начальные фазы: задают место пятна в окне.

const
  blobs: array[5, Blob] = [
    (0.23, 0.17, 0.0, 1.0),
    (0.17, 0.29, 2.1, 0.3),
    (0.31, 0.21, 4.0, 2.2),
    (0.19, 0.26, 5.3, 4.1),
    (0.27, 0.13, 3.2, 5.0)]
  texWidth  = 384          ## размер картинки фона, px
  texHeight = 216
  cairoArgb32 = cint(0)    ## CAIRO_FORMAT_ARGB32
  gdkBgraPre  = cint(0)    ## GDK_MEMORY_DEFAULT (байты cairo ARGB32 на little-endian)


# В обёртке libGTK4 нет g_bytes_new (есть только unref), поэтому объявление здесь.
proc g_bytes_new(data: pointer, size: gsize): GBytes {.importc, cdecl.}


var auroraPicture: GtkWidget   ## текущий виджет фона (nil при auroraEnabled = false)


proc drawAurora(cr: cairo_t, w, h: float) =
  ## Нарисовать подложку и пятна активной темы.
  let pal = activePalette
  cairo_set_source_rgb(cr, pal.aurBase.r, pal.aurBase.g, pal.aurBase.b)
  cairo_paint(cr)
  for i, b in blobs:
    let
      c   = pal.aur[i]
      x   = w * (0.5 + 0.42 * sin(b.px))
      y   = h * (0.5 + 0.40 * cos(b.py))
      r   = max(w, h) * (0.36 + 0.06 * sin(b.px))
      pat = cairo_pattern_create_radial(x, y, 0, x, y, r)
    # От центра пятна (alpha = aurAlpha) к краю (прозрачно).
    cairo_pattern_add_color_stop_rgba(pat, 0.0, c.r, c.g, c.b, pal.aurAlpha)
    cairo_pattern_add_color_stop_rgba(pat, 1.0, c.r, c.g, c.b, 0.0)
    cairo_set_source(cr, pat)
    cairo_arc(cr, x, y, r, 0, 2 * PI)
    cairo_fill(cr)
    cairo_pattern_destroy(pat)


proc renderTexture(): GdkTexture =
  ## Фон активной темы в виде текстуры. Вызывающий освобождает её g_object_unref.
  let
    surface = cairo_image_surface_create(cairoArgb32, texWidth, texHeight)
    cr      = cairo_create(surface)
  drawAurora(cr, float(texWidth), float(texHeight))
  cairo_destroy(cr)
  cairo_surface_flush(surface)
  let
    stride = cairo_image_surface_get_stride(surface)
    bytes  = g_bytes_new(cairo_image_surface_get_data(surface), gsize(stride * texHeight))
  result = gdk_memory_texture_new(texWidth, texHeight, gdkBgraPre, bytes, gsize(stride))
  g_bytes_unref(bytes)           # g_bytes_new сделал копию; текстура держит свою ссылку
  cairo_surface_destroy(surface)


proc syncAurora*() =
  ## Привести фон в соответствие с темой. Базовая тема: фон прозрачен.
  ## Сам виджет остаётся видимым: по нему GtkOverlay считает свой размер.
  if auroraPicture == nil:
    return
  if uikit.plainMode:
    gtk_widget_set_opacity(auroraPicture, 0.0)
  else:
    let texture = renderTexture()
    gtk_picture_set_paintable(auroraPicture, cast[pointer](texture))
    g_object_unref(texture)
    gtk_widget_set_opacity(auroraPicture, 1.0)


proc buildAuroraBackground*(): GtkWidget =
  ## Вернуть виджет-фон. При auroraEnabled = false — пустой контейнер
  ## (фон тогда берётся из CSS: window { background }).
  when auroraEnabled:
    let picture = gtk_picture_new()
    gtk_picture_set_can_shrink(picture, TRUE)
    gtk_picture_set_content_fit(picture, cint(0))   # GTK_CONTENT_FIT_FILL (GTK >= 4.8)
    expand(picture)
    auroraPicture = picture
    syncAurora()
    result = picture
  else:
    let plain = vbox(0)
    expand(plain)
    result = plain
