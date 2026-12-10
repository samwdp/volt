/* WebKitGTK 4.1 bridge. Build with:
 *   cc -fPIC -shared $(pkg-config --cflags --libs webkit2gtk-4.1) -o libvolt_webview.so volt_webview_linux.c
 */
#include "volt_webview.h"

#include <stdlib.h>
#include <string.h>
#include <webkit2/webkit2.h>

/* GTK 3 (pulled in by WebKitGTK 4.1). Initialise once; GTK 3 has no gtk_is_initialized(). */
static void ensure_gtk(void) {
	static int initialized = 0;
	if (!initialized) {
		gtk_init(NULL, NULL);
		initialized = 1;
	}
}

typedef struct Page {
	int workspace;
	int buffer;
	int nav_serial;
	int visible;
	WebKitWebView *view;
	GtkWidget *window;
	char *url;
} Page;

struct Volt_Webview {
	char *failure;
	int ready;
	GPtrArray *pages;
	GArray *events;
	void *native_parent;
};

static char *dup_str(const char *s) {
	if (!s) return NULL;
	size_t n = strlen(s);
	char *o = (char *)malloc(n + 1);
	if (!o) return NULL;
	memcpy(o, s, n + 1);
	return o;
}

static void push_event(Volt_Webview *host, Volt_Webview_Event_Kind kind, int ws, int buf, const char *text) {
	Volt_Webview_Event ev = {kind, ws, buf, dup_str(text)};
	g_array_append_val(host->events, ev);
}

static Page *find_page(Volt_Webview *host, int ws, int buf) {
	for (guint i = 0; i < host->pages->len; i++) {
		Page *p = g_ptr_array_index(host->pages, i);
		if (p->workspace == ws && p->buffer == buf) return p;
	}
	return NULL;
}

static void on_load_changed(WebKitWebView *view, WebKitLoadEvent event, gpointer user_data) {
	Page *page = (Page *)user_data;
	Volt_Webview *host = (Volt_Webview *)g_object_get_data(G_OBJECT(view), "volt-host");
	if (!host) return;
	const gchar *uri = webkit_web_view_get_uri(view);
	if (event == WEBKIT_LOAD_STARTED) {
		push_event(host, VOLT_WV_LOADING_STARTED, page->workspace, page->buffer, uri);
	} else if (event == WEBKIT_LOAD_FINISHED) {
		push_event(host, VOLT_WV_LOADING_FINISHED, page->workspace, page->buffer, uri);
		push_event(host, VOLT_WV_LOCATION, page->workspace, page->buffer, uri);
		push_event(host, VOLT_WV_TITLE, page->workspace, page->buffer, webkit_web_view_get_title(view));
	}
}

Volt_Webview *volt_webview_create(void *native_parent, const char *user_data_dir) {
	(void)user_data_dir;
	ensure_gtk();
	Volt_Webview *host = calloc(1, sizeof(Volt_Webview));
	if (!host) return NULL;
	host->native_parent = native_parent;
	host->pages = g_ptr_array_new();
	host->events = g_array_new(FALSE, FALSE, sizeof(Volt_Webview_Event));
	host->ready = 1;
	return host;
}

void volt_webview_destroy(Volt_Webview *host) {
	if (!host) return;
	for (guint i = 0; i < host->pages->len; i++) {
		Page *p = g_ptr_array_index(host->pages, i);
		if (p->window) gtk_widget_destroy(GTK_WINDOW(p->window));
		free(p->url);
		free(p);
	}
	g_ptr_array_free(host->pages, TRUE);
	for (guint i = 0; i < host->events->len; i++) {
		Volt_Webview_Event *ev = &g_array_index(host->events, Volt_Webview_Event, i);
		free(ev->text);
	}
	g_array_free(host->events, TRUE);
	free(host->failure);
	free(host);
}

int volt_webview_ready(Volt_Webview *host) { return host && host->ready; }
const char *volt_webview_failure(Volt_Webview *host) { return host ? host->failure : "nil host"; }

void volt_webview_sync(
	Volt_Webview *host,
	int workspace,
	int buffer,
	const char *url,
	int nav_serial,
	int visible,
	Volt_Webview_Rect rect
) {
	if (!host || !host->ready) return;
	Page *page = find_page(host, workspace, buffer);
	if (!page) {
		page = calloc(1, sizeof(Page));
		page->workspace = workspace;
		page->buffer = buffer;
		page->window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
		page->view = WEBKIT_WEB_VIEW(webkit_web_view_new());
		g_object_set_data(G_OBJECT(page->view), "volt-host", host);
		g_signal_connect(page->view, "load-changed", G_CALLBACK(on_load_changed), page);
		gtk_container_add(GTK_CONTAINER(page->window), GTK_WIDGET(page->view));
		g_ptr_array_add(host->pages, page);
	}
	page->visible = visible;
	if (visible) {
		gtk_window_present(GTK_WINDOW(page->window));
		gtk_window_set_default_size(GTK_WINDOW(page->window), rect.w > 0 ? rect.w : 800, rect.h > 0 ? rect.h : 600);
	} else {
		gtk_widget_set_visible(page->window, FALSE);
	}
	if (url && (page->nav_serial != nav_serial || !page->url || strcmp(page->url, url) != 0)) {
		free(page->url);
		page->url = dup_str(url);
		page->nav_serial = nav_serial;
		webkit_web_view_load_uri(page->view, url);
	}
}

void volt_webview_back(Volt_Webview *host, int workspace, int buffer) {
	Page *page = find_page(host, workspace, buffer);
	if (page) webkit_web_view_go_back(page->view);
}
void volt_webview_forward(Volt_Webview *host, int workspace, int buffer) {
	Page *page = find_page(host, workspace, buffer);
	if (page) webkit_web_view_go_forward(page->view);
}
void volt_webview_reload(Volt_Webview *host, int workspace, int buffer) {
	Page *page = find_page(host, workspace, buffer);
	if (page) webkit_web_view_reload(page->view);
}
void volt_webview_focus(Volt_Webview *host, int workspace, int buffer) {
	Page *page = find_page(host, workspace, buffer);
	if (page) gtk_window_present(GTK_WINDOW(page->window));
}
void volt_webview_focus_parent(Volt_Webview *host) { (void)host; }

int volt_webview_poll(Volt_Webview *host, Volt_Webview_Event *out, int max) {
	if (!host || !out || max <= 0) return 0;
	while (g_main_context_pending(NULL)) {
		g_main_context_iteration(NULL, FALSE);
	}
	int n = (int)host->events->len;
	if (n > max) n = max;
	for (int i = 0; i < n; i++) {
		out[i] = g_array_index(host->events, Volt_Webview_Event, i);
	}
	if (n > 0) g_array_remove_range(host->events, 0, n);
	return n;
}

void volt_webview_free(void *p) { free(p); }
