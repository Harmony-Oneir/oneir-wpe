/* wpe-smoke — первая проверка движка на стенде, без окна.
 *
 * Создаёт WebView на безэкранной площадке WPE, загружает страницу, через
 * JavaScript читает её заголовок и длину текста и печатает. Проверяет сразу
 * всё: запуск процессов движка (WPEWebProcess, WPENetworkProcess), их связь
 * с основным, сеть, разбор и выполнение страницы, EGL в процессе страниц.
 *
 *   wpe-smoke [адрес]          по умолчанию https://example.com/
 *
 * Код выхода 0 — страница загрузилась и JavaScript ответил.
 */
#include <locale.h>
#include <stdio.h>
#include <wpe/webkit.h>
#include <wpe/headless/wpe-headless.h>

static GMainLoop *loop;
static int result = 1;

static void js_done(GObject *object, GAsyncResult *res, gpointer data)
{
    GError *error = NULL;
    JSCValue *value = webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(object), res, &error);
    if (value) {
        char *text = jsc_value_to_string(value);
        printf("wpe-smoke: страница ответила: %s\n", text);
        g_free(text);
        g_object_unref(value);
        result = 0;
    } else {
        printf("wpe-smoke: JavaScript не ответил: %s\n", error->message);
        g_error_free(error);
    }
    g_main_loop_quit(loop);
}

static void load_changed(WebKitWebView *view, WebKitLoadEvent event, gpointer data)
{
    static const char *names[] = { "начата", "перенаправлена", "получен ответ", "закончена" };
    printf("wpe-smoke: загрузка %s: %s\n", names[event], webkit_web_view_get_uri(view));
    if (event == WEBKIT_LOAD_FINISHED)
        webkit_web_view_evaluate_javascript(view,
            "document.title + ' | текста ' + document.body.innerText.length + ' знаков | ' + navigator.userAgent",
            -1, NULL, NULL, NULL, js_done, NULL);
}

static gboolean load_failed(WebKitWebView *view, WebKitLoadEvent event, char *uri, GError *error, gpointer data)
{
    printf("wpe-smoke: загрузка не удалась: %s — %s\n", uri, error->message);
    g_main_loop_quit(loop);
    return TRUE;
}

static void web_process_terminated(WebKitWebView *view, WebKitWebProcessTerminationReason reason, gpointer data)
{
    printf("wpe-smoke: процесс страниц завершился (причина %d: %s)\n", reason,
           reason == WEBKIT_WEB_PROCESS_CRASHED ? "упал" :
           reason == WEBKIT_WEB_PROCESS_EXCEEDED_MEMORY_LIMIT ? "память" : "прочее");
    g_main_loop_quit(loop);
}

static gboolean timed_out(gpointer data)
{
    printf("wpe-smoke: время вышло (60 с)\n");
    g_main_loop_quit(loop);
    return G_SOURCE_REMOVE;
}

int main(int argc, char **argv)
{
    setlocale(LC_ALL, "");
    const char *url = argc > 1 ? argv[1] : "https://example.com/";
    printf("wpe-smoke: WPE WebKit %u.%u.%u, адрес %s\n",
           webkit_get_major_version(), webkit_get_minor_version(), webkit_get_micro_version(), url);

    GError *error = NULL;
    WPEDisplay *display = wpe_display_headless_new();
    if (!wpe_display_connect(display, &error)) {
        printf("wpe-smoke: безэкранная площадка не подключилась: %s\n", error->message);
        return 1;
    }

    WebKitWebView *view = WEBKIT_WEB_VIEW(g_object_new(WEBKIT_TYPE_WEB_VIEW, "display", display, NULL));
    g_signal_connect(view, "load-changed", G_CALLBACK(load_changed), NULL);
    g_signal_connect(view, "load-failed", G_CALLBACK(load_failed), NULL);
    g_signal_connect(view, "web-process-terminated", G_CALLBACK(web_process_terminated), NULL);

    loop = g_main_loop_new(NULL, FALSE);
    g_timeout_add_seconds(60, timed_out, NULL);
    webkit_web_view_load_uri(view, url);
    g_main_loop_run(loop);

    printf("wpe-smoke: %s\n", result == 0 ? "ГОТОВО" : "НЕ ВЫШЛО");
    return result;
}
