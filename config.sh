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
HDC_TARGET=${HDC_TARGET:-192.168.88.222:8710}
