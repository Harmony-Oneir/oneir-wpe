/* Подкладка вместо linux/socket.h из пакета OpenHarmony.
 *
 * Заголовки ядра в пакете взяты из набора для Android: там linux/socket.h
 * объявляет struct sockaddr_storage, а musl уже объявил её в sys/socket.h.
 * Любой исходник, включающий оба заголовка (glib, libsoup, WebKit), не
 * собирается: «redefinition of 'sockaddr_storage'».
 *
 * Отдаём только то, чего в musl нет, а структуру берём из sys/socket.h.
 * Подключается раньше sysroot через -I toolchain/shim.
 */
#ifndef _UAPI_LINUX_SOCKET_H
#define _UAPI_LINUX_SOCKET_H

#define _K_SS_MAXSIZE 128
typedef unsigned short __kernel_sa_family_t;

#include <sys/socket.h>

#endif /* _UAPI_LINUX_SOCKET_H */
