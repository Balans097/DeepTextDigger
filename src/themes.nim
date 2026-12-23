################################################################
##  themes.nim — цветовые темы оформления
##
##  Тема — это набор цветов (Palette). Из шаблона theme.css, где цвета
##  записаны как {{имя}} и {{имя@NN}} (NN — прозрачность в процентах),
##  renderCss собирает готовый CSS для GTK. Модуль не зависит от GTK:
##  цвета фона «северное сияние» и тегов подсветки в просмотрщике
##  читаются из activePalette.
##
##  Правило контраста: на светлых темах весь текст чёрный, на тёмной —
##  белый. Исключение — неактивные элементы: у них цвет лишь едва
##  заметно светлее (светлые темы) или темнее (тёмная).
################################################################

import std/[strutils, tables]


type
  Rgb* = tuple[r, g, b: float]

  Palette* = object
    id*, nameKey*: string
    dark*: bool
    plain*: bool                         ## чистый GTK4: без CSS, фона и цветных иконок
    bg*, surface*: string                ## фон окна; белое «стекло», поля ввода
    accent*, accent2*, accent3*: string  ## акцент: рамки, фокус, полоса-градиент
    warm1*, warm2*, warm3*: string       ## «тёплая» полоса
    tint*, selA*, selB*: string          ## наведение; выделение (градиент)
    menuHover*, popHover*, badge*, pctBg*, suggest*: string
    hitBg*, hitCur*: string              ## подсветка слов в тексте документа
    aurBase*: Rgb                        ## подложка фона «северное сияние»
    aur*: array[5, Rgb]                  ## пять пятен фона
    aurAlpha*: float


const
  fgLight* = "#000000"
  fgLightDim* = "#404040"                ## неактивный текст: едва светлее чёрного
  fgDark* = "#ffffff"
  fgDarkDim* = "#bfbfbf"                 ## неактивный текст: едва темнее белого

  defaultThemeId* = "svetlana"


let allThemes*: seq[Palette] = @[
  Palette(
    id: "svetlana", nameKey: "theme.svetlana", dark: false,
    bg: "#fff6d8", surface: "#fffdf2",
    accent: "#d19a00", accent2: "#f2c94c", accent3: "#ffe69a",
    warm1: "#ffb84d", warm2: "#ffa24d", warm3: "#ffd36b",
    tint: "#ffeeb5", selA: "#ffe39a", selB: "#fff2c6",
    menuHover: "#ffe8a3", popHover: "#fff0bd", badge: "#ffe08a",
    pctBg: "#ffd98a", suggest: "#ffe9a0",
    hitBg: "#ffe066", hitCur: "#ffa94d",
    aurBase: (1.0, 0.985, 0.92),
    aur: [(1.00, 0.82, 0.30), (1.00, 0.70, 0.35), (1.00, 0.90, 0.55),
          (1.00, 0.62, 0.45), (0.95, 0.80, 0.25)],
    aurAlpha: 0.26),
  Palette(
    id: "aurora", nameKey: "theme.aurora", dark: false,
    bg: "#fcfbff", surface: "#ffffff",
    accent: "#7c5cff", accent2: "#19b8f5", accent3: "#2bd9a5",
    warm1: "#ffb84d", warm2: "#ff8a5c", warm3: "#ff5c8a",
    tint: "#ece6ff", selA: "#d9ceff", selB: "#c4ebfd",
    menuHover: "#ccfbdc", popHover: "#dbffe7", badge: "#d9ceff",
    pctBg: "#ccfbdc", suggest: "#fff4c4",
    hitBg: "#ffe69c", hitCur: "#ffa24d",
    aurBase: (0.988, 0.984, 1.0),
    aur: [(0.45, 0.30, 1.00), (0.10, 0.75, 1.00), (0.15, 0.95, 0.70),
          (1.00, 0.30, 0.65), (0.35, 0.45, 1.00)],
    aurAlpha: 0.22),
  Palette(
    id: "mint", nameKey: "theme.mint", dark: false,
    bg: "#eefaf1", surface: "#fbfffc",
    accent: "#2f9e6b", accent2: "#5cc99a", accent3: "#a8e8c8",
    warm1: "#8fd694", warm2: "#5cc99a", warm3: "#b6e86a",
    tint: "#d9f4e4", selA: "#c2eed4", selB: "#e2f8ea",
    menuHover: "#cbf2da", popHover: "#dbf6e5", badge: "#bdebcd",
    pctBg: "#d3f3b5", suggest: "#f1f8c6",
    hitBg: "#ffe69c", hitCur: "#ffb55c",
    aurBase: (0.95, 0.99, 0.96),
    aur: [(0.30, 0.85, 0.55), (0.35, 0.80, 0.80), (0.55, 0.90, 0.40),
          (0.25, 0.70, 0.60), (0.60, 0.95, 0.70)],
    aurAlpha: 0.24),
  Palette(
    id: "sky", nameKey: "theme.sky", dark: false,
    bg: "#eef6ff", surface: "#fbfdff",
    accent: "#2b84d8", accent2: "#5bb8f5", accent3: "#a9defa",
    warm1: "#7fc4ff", warm2: "#5aa9f0", warm3: "#9ad0ff",
    tint: "#dbecfd", selA: "#c4e0fa", selB: "#e3f1fe",
    menuHover: "#cde5fb", popHover: "#dcedfc", badge: "#bddcf8",
    pctBg: "#cbeefa", suggest: "#fff4c4",
    hitBg: "#ffe69c", hitCur: "#ffa24d",
    aurBase: (0.95, 0.975, 1.0),
    aur: [(0.25, 0.60, 1.00), (0.20, 0.80, 1.00), (0.40, 0.85, 0.95),
          (0.45, 0.55, 0.95), (0.30, 0.70, 0.90)],
    aurAlpha: 0.24),
  Palette(
    id: "rose", nameKey: "theme.rose", dark: false,
    bg: "#fff0f4", surface: "#fffafc",
    accent: "#d4507f", accent2: "#f08ab0", accent3: "#f9c6d8",
    warm1: "#ff9ab5", warm2: "#ff7aa0", warm3: "#ffc2a8",
    tint: "#fddfe9", selA: "#fbcddc", selB: "#fee7ee",
    menuHover: "#fbd3e1", popHover: "#fde2eb", badge: "#f9c8da",
    pctBg: "#fdd9b8", suggest: "#fff4c4",
    hitBg: "#ffe69c", hitCur: "#ffa24d",
    aurBase: (1.0, 0.975, 0.985),
    aur: [(1.00, 0.55, 0.70), (1.00, 0.70, 0.60), (0.95, 0.60, 0.85),
          (1.00, 0.80, 0.70), (0.90, 0.50, 0.65)],
    aurAlpha: 0.24),
  Palette(
    id: "ivory", nameKey: "theme.ivory", dark: false,
    bg: "#f6f3ea", surface: "#fffefb",
    accent: "#8a7650", accent2: "#b9a47a", accent3: "#e0d3b4",
    warm1: "#d9b86a", warm2: "#c9a45a", warm3: "#e8cf8f",
    tint: "#ebe6d6", selA: "#ddd3b8", selB: "#eee8d5",
    menuHover: "#e5decb", popHover: "#eee8d6", badge: "#dfd5b6",
    pctBg: "#e3e8c6", suggest: "#fff4c4",
    hitBg: "#ffe69c", hitCur: "#ffa24d",
    aurBase: (0.975, 0.97, 0.94),
    aur: [(0.80, 0.70, 0.45), (0.70, 0.65, 0.50), (0.85, 0.78, 0.55),
          (0.75, 0.60, 0.45), (0.65, 0.70, 0.55)],
    aurAlpha: 0.20),
  Palette(
    id: "night", nameKey: "theme.night", dark: true,
    bg: "#12141c", surface: "#1c2030",
    accent: "#8ab4ff", accent2: "#5fd0ff", accent3: "#a78bfa",
    warm1: "#ffb454", warm2: "#ff8a5c", warm3: "#ff6f91",
    tint: "#2a3050", selA: "#34406e", selB: "#2b3a58",
    menuHover: "#2f3a63", popHover: "#2b3558", badge: "#3a4778",
    pctBg: "#2f5a4a", suggest: "#4a3d12",
    hitBg: "#7a5c00", hitCur: "#b34700",
    aurBase: (0.07, 0.08, 0.11),
    aur: [(0.30, 0.25, 0.80), (0.10, 0.45, 0.80), (0.10, 0.60, 0.60),
          (0.55, 0.20, 0.60), (0.20, 0.30, 0.75)],
    aurAlpha: 0.30),
  # «Базовая GTK4»: theme.css не загружается вовсе, виджеты выглядят так, как
  # их рисует сам GTK. Из палитры используются только цвета маркера найденных
  # слов (это теги текста, а не CSS; без них вхождения не было бы видно).
  Palette(
    id: "system", nameKey: "theme.system", dark: false, plain: true,
    hitBg: "#ffe066", hitCur: "#ffa94d")]


var activePalette*: Palette = allThemes[0]


proc findTheme*(id: string): Palette =
  ## Палитра по идентификатору; неизвестный id — тема по умолчанию.
  for t in allThemes:
    if t.id == id:
      return t
  result = allThemes[0]


proc textColor*(p: Palette): string =
  if p.dark: fgDark else: fgLight


proc dimColor*(p: Palette): string =
  if p.dark: fgDarkDim else: fgLightDim


proc rgbaOf(hex: string, percent: int): string =
  ## "#rrggbb" + прозрачность в процентах -> "rgba(r, g, b, a)".
  let
    r = parseHexInt(hex[1 .. 2])
    g = parseHexInt(hex[3 .. 4])
    b = parseHexInt(hex[5 .. 6])
  result = "rgba(" & $r & ", " & $g & ", " & $b & ", " & formatFloat(float(percent) / 100.0, ffDecimal, 2) & ")"


proc colorTable(p: Palette): Table[string, string] =
  result = {
    "bg": p.bg, "surface": p.surface, "fg": textColor(p), "fgDim": dimColor(p),
    "accent": p.accent, "accent2": p.accent2, "accent3": p.accent3,
    "warm1": p.warm1, "warm2": p.warm2, "warm3": p.warm3,
    "tint": p.tint, "selA": p.selA, "selB": p.selB,
    "menuHover": p.menuHover, "popHover": p.popHover, "badge": p.badge,
    "pctBg": p.pctBg, "suggest": p.suggest}.toTable


proc renderCss*(tpl: string, p: Palette): string =
  ## Подставляет цвета палитры в шаблон: {{имя}} и {{имя@NN}}.
  let table = colorTable(p)
  result = newStringOfCap(len(tpl) + 2048)
  var i = 0
  while i < len(tpl):
    if i + 1 < len(tpl) and tpl[i] == '{' and tpl[i + 1] == '{':
      let e = find(tpl, "}}", i + 2)
      if e < 0:
        break
      let
        spec = substr(tpl, i + 2, e - 1)
        at = find(spec, '@')
        name = if at >= 0: substr(spec, 0, at - 1) else: spec
        hex = getOrDefault(table, name, "#ff00ff")
      if at >= 0:
        add(result, rgbaOf(hex, parseInt(substr(spec, at + 1))))
      else:
        add(result, hex)
      i = e + 2
    else:
      add(result, tpl[i])
      inc(i)
