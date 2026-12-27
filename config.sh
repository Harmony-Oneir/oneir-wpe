# Настройки сборки. Подключается скриптами (. ./config.sh), сам не запускается.
# Любое значение можно переопределить переменной окружения при запуске.

# Корень этого репозитория.
REPO=${REPO:-$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)}

# Пакет разработчика OpenHarmony (native): sysroot с musl и заголовками
# NDK — EGL, native_window, native_buffer и прочее. API 26, тот же уровень,
# что у SDK 7.0, на котором собираются HAP для oneir.
NDK=${NDK:-/mnt/ohos/OpenHarmony-6.1-Release/prebuilts/ohos-sdk/linux/26.0.0/native}

# Дерево OpenHarmony для oneir. Нужно позже — для площадки вывода и целей
# в BUILD.gn. Подключается в контейнер только для чтения.
TREE=${TREE:-/mnt/ohos/OpenHarmont7}

# Цель перекрёстной сборки.
TARGET=x86_64-linux-ohos

# Имя docker-образа.
IMAGE=${IMAGE:-oneir-wpe-build}

# Стенд: hdc и адрес устройства (для ./wpe.sh smoke и укладки).
# hdc собран в дереве oneir. Относительные пути в HDC и LIBS (как в
# окружении для дерева) считаются от TREE.
HDC=${HDC:-out/oneir/clang_x64/developtools/hdc/hdc}
# Библиотеки, без которых hdc из дерева не запускается (libusb_shared.so и др.).
# Действует, если LIBS не экспортирован в окружение.
LIBS=${LIBS:-out/oneir/clang_x64/arkcompiler/ets_frontend:out/oneir/clang_x64/arkcompiler/runtime_core:out/oneir/clang_x64/commonlibrary/ylong_runtime:out/oneir/clang_x64/communication/netmanager_base:out/oneir/clang_x64/distributeddatamgr/data_share:out/oneir/clang_x64/obj/third_party/rust/crates/clap/clap_derive/lib:out/oneir/clang_x64/obj/third_party/rust/crates/serde/serde_derive/lib:out/oneir/clang_x64/security/selinux:out/oneir/clang_x64/thirdparty/icu:out/oneir/clang_x64/thirdparty/libusb:out/oneir/clang_x64/thirdparty/libuv:out/oneir/clang_x64/thirdparty/pcre2:out/oneir/clang_x64/thirdparty/rust_cxx:out/oneir/clang_x64/thirdparty/selinux:out/oneir/clang_x64/thirdparty/zlib}
HDC_TARGET=${HDC_TARGET:-192.168.88.222:8710}
