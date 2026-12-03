/* Minimal embedded browser bridge for Volt (Linux WebKitGTK / macOS WKWebView). */
#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct Volt_Webview Volt_Webview;

typedef struct Volt_Webview_Rect {
	int32_t x, y, w, h;
} Volt_Webview_Rect;

typedef enum Volt_Webview_Event_Kind {
	VOLT_WV_LOCATION = 1,
	VOLT_WV_TITLE = 2,
	VOLT_WV_LOADING_STARTED = 3,
	VOLT_WV_LOADING_FINISHED = 4,
	VOLT_WV_FOCUS_GAINED = 5,
	VOLT_WV_FOCUS_LOST = 6,
	VOLT_WV_ESCAPE = 7,
	VOLT_WV_NEW_WINDOW = 8,
} Volt_Webview_Event_Kind;

typedef struct Volt_Webview_Event {
	Volt_Webview_Event_Kind kind;
	int workspace;
	int buffer;
	char *text; /* malloc'd UTF-8; caller frees with volt_webview_free */
} Volt_Webview_Event;

Volt_Webview *volt_webview_create(void *native_parent, const char *user_data_dir);
void volt_webview_destroy(Volt_Webview *host);
int volt_webview_ready(Volt_Webview *host);
const char *volt_webview_failure(Volt_Webview *host);

void volt_webview_sync(
	Volt_Webview *host,
	int workspace,
	int buffer,
	const char *url,
	int nav_serial,
	int visible,
	Volt_Webview_Rect rect
);

void volt_webview_back(Volt_Webview *host, int workspace, int buffer);
void volt_webview_forward(Volt_Webview *host, int workspace, int buffer);
void volt_webview_reload(Volt_Webview *host, int workspace, int buffer);
void volt_webview_focus(Volt_Webview *host, int workspace, int buffer);
void volt_webview_focus_parent(Volt_Webview *host);

int volt_webview_poll(Volt_Webview *host, Volt_Webview_Event *out, int max);
void volt_webview_free(void *p);

#ifdef __cplusplus
}
#endif
