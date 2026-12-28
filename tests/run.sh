#!/bin/sh
# Тест ядра (индексация, поиск, фрагменты, подсветка) — без GTK.
# Пути к библиотекам берутся из nim.cfg проекта и вашего глобального nim.cfg.
cd "$(dirname "$0")/.." || exit 1
nim cpp -d:release -o:/tmp/dtd_feat_bin tests/test_features.nim && /tmp/dtd_feat_bin || exit 1
nim cpp -d:release -o:/tmp/dtd_test_bin tests/test_core.nim && /tmp/dtd_test_bin
