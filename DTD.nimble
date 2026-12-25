# Package
version       = "2.0.1"
author        = "Maria"
description   = "Deep Text Digger — индексация и полнотекстовый поиск по большим собраниям книг"
license       = "MIT"
# Точка входа — main.nim, а бинарник называется DTD.
namedBin["main"] = "DTD"
backend       = "cpp"

# Dependencies
# libXapian (вместе с docsWorker.nim), TextProcessing и libGTK4 в nimble не
# публикуются: они находятся через nim.cfg (--path).
requires "nim >= 2.0.0"
requires "zippy >= 0.10.0"
requires "htmlparser"
