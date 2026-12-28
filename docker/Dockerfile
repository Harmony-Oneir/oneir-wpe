# Образ для перекрёстной сборки WPE WebKit под OpenHarmony (x86_64, musl).
#
# Внутри нет ничего от OpenHarmony: пакет разработчика, дерево oneir и этот
# репозиторий подключаются при запуске (см. wpe.sh). Образ содержит только
# средства, работающие на машине сборки.

FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive

# --- Системы сборки -----------------------------------------------------------
# cmake и ninja — для WebKit, libjpeg-turbo и libc++.
# make и autotools — для libffi, pcre2, openssl, libxml2, libtasn1 и других,
# что живут на обычном configure.
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential make cmake ninja-build pkg-config \
      autoconf automake libtool m4 \
 && rm -rf /var/lib/apt/lists/*

# --- Перекрёстный компилятор --------------------------------------------------
# clang 18 из Ubuntu, а не clang 15 из пакета OpenHarmony: WebKit 2.54 требует
# C++23 (std::expected, std::ranges), которого нет в 15-й версии и её libc++.
# Цель x86_64-linux-ohos clang знает с 17-й версии, собирать его не нужно.
# Стандартную библиотеку C++ 18 собираем сами (этап 3).
RUN apt-get update && apt-get install -y --no-install-recommends \
      clang-18 lld-18 llvm-18 \
 && rm -rf /var/lib/apt/lists/*

# --- Meson --------------------------------------------------------------------
# Из pip: в Ubuntu версия старее, чем ожидают glib и libsoup.
# Версия закреплена: в 1.13.1 при перекрёстной сборке meson отдаёт сборщику
# связей пустой -Wl,-rpath, — clang отбрасывает пустое значение, и -rpath
# съедает следующий довод (--start-group). harfbuzz на этом не собирается.
# 1.12.1 — та же, на которой шла прежняя сборка.
RUN apt-get update && apt-get install -y --no-install-recommends \
      python3 python3-pip python3-setuptools \
 && rm -rf /var/lib/apt/lists/* \
 && pip3 install --break-system-packages --no-cache-dir meson==1.12.1

# --- Порождение исходников ----------------------------------------------------
# WebKit пишет часть своего кода сам: привязки к JavaScript (ruby, perl),
# таблицы имён (gperf), грамматики (bison, flex), чистка заголовков (unifdef).
# nasm — для ассемблерных частей libjpeg-turbo.
# xmllint (libxml2-utils) — glib-compile-resources зовёт его для ресурсов с
# preprocess="xml-stripblanks" (элементы управления медиа в WebKit).
RUN apt-get update && apt-get install -y --no-install-recommends \
      ruby perl gperf bison flex unifdef nasm libxml2-utils \
 && rm -rf /var/lib/apt/lists/*

# --- glib ДЛЯ МАШИНЫ СБОРКИ ---------------------------------------------------
# Не та glib, что пойдёт на устройство. Нужны её утилиты —
# glib-compile-resources, glib-mkenums, glib-genmarshal: они запускаются во
# время сборки libsoup и WebKit и должны работать здесь.
RUN apt-get update && apt-get install -y --no-install-recommends \
      libglib2.0-dev libglib2.0-dev-bin gettext \
 && rm -rf /var/lib/apt/lists/*

# --- Вспомогательное ----------------------------------------------------------
RUN apt-get update && apt-get install -y --no-install-recommends \
      curl ca-certificates xz-utils bzip2 unzip git patch file less vim-tiny \
 && rm -rf /var/lib/apt/lists/*

# Короткие имена для средств LLVM 18 (clang, ld.lld, llvm-ar...), чтобы
# скрипты не зависели от суффикса -18.
ENV PATH=/usr/lib/llvm-18/bin:$PATH
