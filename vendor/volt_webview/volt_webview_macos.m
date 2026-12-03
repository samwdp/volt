/* WKWebView bridge for macOS. Build with:
 *   clang -fobjc-arc -shared -framework WebKit -framework Cocoa -o libvolt_webview.dylib volt_webview_macos.m
 */
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#include "volt_webview.h"
#include <stdlib.h>
#include <string.h>

typedef struct EventBuf {
	Volt_Webview_Event *items;
	int len;
	int cap;
} EventBuf;

@interface VoltPage : NSObject <WKNavigationDelegate, WKUIDelegate>
@property(nonatomic) int workspace;
@property(nonatomic) int buffer;
@property(nonatomic) int navSerial;
@property(nonatomic, strong) WKWebView *view;
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, copy) NSString *url;
@property(nonatomic, assign) struct Volt_Webview *host;
@end

struct Volt_Webview {
	char *failure;
	int ready;
	NSMutableArray<VoltPage *> *pages;
	EventBuf events;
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
	if (host->events.len + 1 > host->events.cap) {
		int ncap = host->events.cap ? host->events.cap * 2 : 8;
		host->events.items = (Volt_Webview_Event *)realloc(host->events.items, sizeof(Volt_Webview_Event) * ncap);
		host->events.cap = ncap;
	}
	Volt_Webview_Event ev = {kind, ws, buf, dup_str(text)};
	host->events.items[host->events.len++] = ev;
}

@implementation VoltPage
- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation {
	push_event(self.host, VOLT_WV_LOADING_STARTED, self.workspace, self.buffer, webView.URL.absoluteString.UTF8String);
}
- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
	push_event(self.host, VOLT_WV_LOADING_FINISHED, self.workspace, self.buffer, webView.URL.absoluteString.UTF8String);
	push_event(self.host, VOLT_WV_LOCATION, self.workspace, self.buffer, webView.URL.absoluteString.UTF8String);
	push_event(self.host, VOLT_WV_TITLE, self.workspace, self.buffer, webView.title.UTF8String);
}
@end

Volt_Webview *volt_webview_create(void *native_parent, const char *user_data_dir) {
	(void)user_data_dir;
	Volt_Webview *host = calloc(1, sizeof(Volt_Webview));
	if (!host) return NULL;
	host->native_parent = native_parent;
	host->pages = [NSMutableArray new];
	host->ready = 1;
	return host;
}

void volt_webview_destroy(Volt_Webview *host) {
	if (!host) return;
	for (VoltPage *p in host->pages) {
		[p.window close];
	}
	[host->pages removeAllObjects];
	for (int i = 0; i < host->events.len; i++) free(host->events.items[i].text);
	free(host->events.items);
	free(host->failure);
	free(host);
}

int volt_webview_ready(Volt_Webview *host) { return host && host->ready; }
const char *volt_webview_failure(Volt_Webview *host) { return host ? host->failure : "nil host"; }

static VoltPage *find_page(Volt_Webview *host, int ws, int buf) {
	for (VoltPage *p in host->pages) {
		if (p.workspace == ws && p.buffer == buf) return p;
	}
	return nil;
}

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
	VoltPage *page = find_page(host, workspace, buffer);
	if (!page) {
		page = [VoltPage new];
		page.workspace = workspace;
		page.buffer = buffer;
		page.host = host;
		NSRect frame = NSMakeRect(rect.x, rect.y, rect.w > 0 ? rect.w : 800, rect.h > 0 ? rect.h : 600);
		page.window = [[NSWindow alloc] initWithContentRect:frame
												  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable)
													backing:NSBackingStoreBuffered
													  defer:NO];
		page.view = [[WKWebView alloc] initWithFrame:frame];
		page.view.navigationDelegate = page;
		page.view.UIDelegate = page;
		page.window.contentView = page.view;
		[host->pages addObject:page];
	}
	if (visible) {
		[page.window setFrame:NSMakeRect(rect.x, rect.y, rect.w, rect.h) display:YES];
		[page.window makeKeyAndOrderFront:nil];
	} else {
		[page.window orderOut:nil];
	}
	NSString *nsurl = url ? [NSString stringWithUTF8String:url] : nil;
	if (nsurl && (page.navSerial != nav_serial || ![page.url isEqualToString:nsurl])) {
		page.url = nsurl;
		page.navSerial = nav_serial;
		[page.view loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:nsurl]]];
	}
}

void volt_webview_back(Volt_Webview *host, int workspace, int buffer) {
	VoltPage *page = find_page(host, workspace, buffer);
	if (page) [page.view goBack];
}
void volt_webview_forward(Volt_Webview *host, int workspace, int buffer) {
	VoltPage *page = find_page(host, workspace, buffer);
	if (page) [page.view goForward];
}
void volt_webview_reload(Volt_Webview *host, int workspace, int buffer) {
	VoltPage *page = find_page(host, workspace, buffer);
	if (page) [page.view reload];
}
void volt_webview_focus(Volt_Webview *host, int workspace, int buffer) {
	VoltPage *page = find_page(host, workspace, buffer);
	if (page) [page.window makeKeyAndOrderFront:nil];
}
void volt_webview_focus_parent(Volt_Webview *host) { (void)host; }

int volt_webview_poll(Volt_Webview *host, Volt_Webview_Event *out, int max) {
	if (!host || !out || max <= 0) return 0;
	[[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0]];
	int n = host->events.len;
	if (n > max) n = max;
	for (int i = 0; i < n; i++) out[i] = host->events.items[i];
	if (n > 0) {
		memmove(host->events.items, host->events.items + n, sizeof(Volt_Webview_Event) * (host->events.len - n));
		host->events.len -= n;
	}
	return n;
}

void volt_webview_free(void *p) { free(p); }
