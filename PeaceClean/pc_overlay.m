//
//  pc_overlay.m
//  PeaceClean
//
//  在 SpringBoard 进程里创建高优先级 UIWindow，显示 PeaceClean 设备清理弹窗。
//  底层调用 ARCCompat 的 RemoteCall（gARC，指向 SpringBoard）。
//

#import "pc_overlay.h"
#import "remote_objc.h"
#import <UIKit/UIKit.h>
#import <stdio.h>
#import <math.h>

typedef struct { double x, y, width, height; } PC_Rect;

static uint64_t gWin = 0;
static uint64_t gPanel = 0;
static uint64_t gTitle = 0;
static uint64_t gSubtitle = 0;
static uint64_t gRows[PC_OVERLAY_MAX_ROWS];
static int      gRowCount = 0;
static bool     gReady = false;
static double   gSW = 390.0, gSH = 844.0;

static uint64_t pc_remote_nsstr(const char *s)
{
    if (!s) s = "";
    static uint64_t cls = 0, al = 0, il = 0;
    if (!cls) { cls = r_class("NSString"); al = r_sel("alloc"); il = r_sel("initWithUTF8String:"); }
    if (!r_is_objc_ptr(cls) || !al || !il) return 0;
    uint64_t buf = r_alloc_str(s);
    if (!buf) return 0;
    uint64_t o = r_msg(cls, al, 0, 0, 0, 0);
    uint64_t r = (o && r_is_objc_ptr(o)) ? r_msg(o, il, buf, 0, 0, 0) : 0;
    r_free(buf);
    return r;
}

static void pc_set_rect(uint64_t obj, double x, double y, double w, double h)
{
    if (!r_is_objc_ptr(obj)) return;
    PC_Rect rt = { x, y, w, h };
    r_msg2_main_raw(obj, "setFrame:", &rt, sizeof(rt), NULL, 0, NULL, 0, NULL, 0);
}

static void pc_set_double(uint64_t obj, const char *sel, double v)
{
    if (!r_is_objc_ptr(obj)) return;
    r_msg2_main_raw(obj, sel, &v, sizeof(v), NULL, 0, NULL, 0, NULL, 0);
}

static uint64_t pc_color_rgba(uint64_t uiColor, double r, double g, double b, double a)
{
    if (!r_is_objc_ptr(uiColor)) return 0;
    return r_msg2_main_raw(uiColor, "colorWithRed:green:blue:alpha:",
                           &r, sizeof(r), &g, sizeof(g), &b, sizeof(b), &a, sizeof(a));
}

static uint64_t pc_label(uint64_t uiLabel, uint64_t uiFont, const char *text,
                         double size, double alpha, double fs, bool bold)
{
    if (!r_is_objc_ptr(uiLabel)) return 0;
    uint64_t lb = r_msg2_main(r_msg2_main(uiLabel, "alloc", 0, 0, 0, 0), "init", 0, 0, 0, 0);
    if (!r_is_objc_ptr(lb)) return 0;
    uint64_t ns = pc_remote_nsstr(text ? text : "");
    if (r_is_objc_ptr(ns)) { r_msg2_main(lb, "setText:", ns, 0, 0, 0); r_dlsym_call(R_TIMEOUT, "CFRelease", ns, 0, 0, 0, 0, 0, 0, 0); }
    r_msg2_main(lb, "setNumberOfLines:", 0, 0, 0, 0);
    if (bold) {
        double wt = 0.23; // UIFontWeightBold
        uint64_t f = r_msg2_main_raw(uiFont, "systemFontOfSize:weight:", &fs, sizeof(fs), &wt, sizeof(wt), NULL, 0, NULL, 0);
        if (r_is_objc_ptr(f)) r_msg2_main(lb, "setFont:", f, 0, 0, 0);
    } else {
        uint64_t f = r_msg2_main_raw(uiFont, "systemFontOfSize:", &fs, sizeof(fs), NULL, 0, NULL, 0, NULL, 0);
        if (r_is_objc_ptr(f)) r_msg2_main(lb, "setFont:", f, 0, 0, 0);
    }
    uint64_t uc = r_class("UIColor");
    uint64_t col = r_is_objc_ptr(uc) ? pc_color_rgba(uc, 1.0, 1.0, 1.0, alpha) : 0;
    if (r_is_objc_ptr(col)) r_msg2_main(lb, "setTextColor:", col, 0, 0, 0);
    uint64_t clear = r_is_objc_ptr(uc) ? r_msg2_main(uc, "clearColor", 0, 0, 0, 0) : 0;
    if (r_is_objc_ptr(clear)) r_msg2_main(lb, "setBackgroundColor:", clear, 0, 0, 0);
    (void)size;
    return lb;
}

bool pc_overlay_is_ready(void) { return gReady && r_is_objc_ptr(gWin); }

static void pc_overlay_destroy_views(void)
{
    if (r_is_objc_ptr(gPanel)) { r_msg2_main(gPanel, "removeFromSuperview", 0, 0, 0, 0); gPanel = 0; }
    gTitle = 0; gSubtitle = 0;
    for (int i = 0; i < PC_OVERLAY_MAX_ROWS; i++) gRows[i] = 0;
    gRowCount = 0;
}

void pc_overlay_hide(void)
{
    if (r_is_objc_ptr(gWin)) r_msg2_main(gWin, "setHidden:", 1, 0, 0, 0);
    if (gReady) pc_overlay_destroy_views();
}

void pc_overlay_shutdown(void)
{
    pc_overlay_hide();
    if (r_is_objc_ptr(gWin)) { r_msg2_main(gWin, "removeFromSuperview", 0, 0, 0, 0); gWin = 0; }
    pc_overlay_destroy_views();
    gReady = false;
}

bool pc_overlay_init(void)
{
    if (pc_overlay_is_ready()) return true;

    CGRect sb = [UIScreen mainScreen].bounds;
    gSW = sb.size.width; gSH = sb.size.height;

    uint64_t app = r_msg2_main(r_class("UIApplication"), "sharedApplication", 0, 0, 0, 0);
    if (!r_is_objc_ptr(app)) { printf("[PC] app nil\n"); return false; }
    uint64_t scs = r_msg2_main(app, "connectedScenes", 0, 0, 0, 0);
    uint64_t sn = r_msg2_main(scs, "anyObject", 0, 0, 0, 0);
    if (!r_is_objc_ptr(sn)) { printf("[PC] scene nil\n"); return false; }
    uint64_t win = r_msg2_main(r_msg2_main(r_class("UIWindow"), "alloc", 0, 0, 0, 0), "initWithWindowScene:", sn, 0, 0, 0);
    if (!r_is_objc_ptr(win)) { printf("[PC] win nil\n"); return false; }
    gWin = win;

    double wl = 999999.0;
    r_msg2_main_raw(win, "setWindowLevel:", &wl, sizeof(wl), NULL, 0, NULL, 0, NULL, 0);
    r_msg2_main(win, "setUserInteractionEnabled:", 1, 0, 0, 0);
    uint64_t uc = r_class("UIColor");
    uint64_t cl = r_is_objc_ptr(uc) ? r_msg2_main(uc, "clearColor", 0, 0, 0, 0) : 0;
    if (r_is_objc_ptr(cl)) r_msg2_main(win, "setBackgroundColor:", cl, 0, 0, 0);
    pc_set_rect(win, 0, 0, gSW, gSH);
    r_msg2_main(win, "setHidden:", 1, 0, 0, 0);
    r_msg2_main(win, "makeKeyAndVisible", 0, 0, 0, 0);

    gReady = true;
    printf("[PC] overlay window ready %.0fx%.0f\n", gSW, gSH);
    return true;
}

void pc_overlay_show(const char *title, const char *subtitle,
                     const char *const *rows, int rowCount)
{
    if (!pc_overlay_is_ready()) return;
    if (rowCount < 0) rowCount = 0;
    if (rowCount > PC_OVERLAY_MAX_ROWS) rowCount = PC_OVERLAY_MAX_ROWS;

    uint64_t uv = r_class("UIView"), ul = r_class("UILabel"), uf = r_class("UIFont"), uc = r_class("UIColor");
    if (!r_is_objc_ptr(uv) || !r_is_objc_ptr(ul)) return;

    // 重新构建弹窗内容
    if (r_is_objc_ptr(gPanel)) { r_msg2_main(gPanel, "removeFromSuperview", 0, 0, 0, 0); gPanel = 0; }
    for (int i = 0; i < gRowCount; i++) { gRows[i] = 0; }
    gRowCount = 0; gTitle = 0; gSubtitle = 0;

    double pw = 300.0;
    double rowH = 34.0;
    double ph = 64.0 + rowH * (double)rowCount + 14.0;
    double px = (gSW - pw) / 2.0;
    double py = (gSH - ph) / 2.0;

    uint64_t panel = r_msg2_main(r_msg2_main(uv, "alloc", 0, 0, 0, 0), "init", 0, 0, 0, 0);
    if (!r_is_objc_ptr(panel)) return;
    gPanel = panel;
    pc_set_rect(panel, px, py, pw, ph);

    uint64_t bg = r_is_objc_ptr(uc) ? pc_color_rgba(uc, 0.08, 0.09, 0.11, 0.94) : 0;
    if (r_is_objc_ptr(bg)) r_msg2_main(panel, "setBackgroundColor:", bg, 0, 0, 0);

    uint64_t layer = r_msg2_main(panel, "layer", 0, 0, 0, 0);
    if (r_is_objc_ptr(layer)) {
        pc_set_double(layer, "setCornerRadius:", 16.0);
        r_msg2_main(layer, "setMasksToBounds:", 1, 0, 0, 0);
        pc_set_double(layer, "setBorderWidth:", 1.0);
        uint64_t bc = r_is_objc_ptr(uc) ? pc_color_rgba(uc, 0.20, 0.65, 1.0, 0.80) : 0;
        if (r_is_objc_ptr(bc)) {
            uint64_t cg = r_msg2_main(bc, "CGColor", 0, 0, 0, 0);
            if (r_is_objc_ptr(cg)) r_msg2_main(layer, "setBorderColor:", cg, 0, 0, 0);
        }
    }

    gTitle = pc_label(ul, uf, title ? title : "PeaceClean", 0, 1.0, 18.0, true);
    if (r_is_objc_ptr(gTitle)) {
        pc_set_rect(gTitle, 16, 14, pw - 32, 26);
        r_msg2_main(gTitle, "setTextAlignment:", 1, 0, 0, 0);
        r_msg2_main(panel, "addSubview:", gTitle, 0, 0, 0);
    }
    gSubtitle = pc_label(ul, uf, subtitle ? subtitle : "", 0, 0.68, 11.0, false);
    if (r_is_objc_ptr(gSubtitle)) {
        pc_set_rect(gSubtitle, 16, 42, pw - 32, 16);
        r_msg2_main(gSubtitle, "setTextAlignment:", 1, 0, 0, 0);
        r_msg2_main(panel, "addSubview:", gSubtitle, 0, 0, 0);
    }

    for (int i = 0; i < rowCount; i++) {
        const char *t = rows ? rows[i] : NULL;
        if (!t) continue;
        uint64_t lb = pc_label(ul, uf, t, 0, 0.95, 15.0, false);
        if (!r_is_objc_ptr(lb)) continue;
        pc_set_rect(lb, 22, 64.0 + rowH * (double)i, pw - 44.0, rowH - 6.0);
        r_msg2_main(lb, "setTextAlignment:", 0, 0, 0, 0);
        r_msg2_main(panel, "addSubview:", lb, 0, 0, 0);
        gRows[gRowCount++] = lb;
    }

    r_msg2_main(gWin, "addSubview:", panel, 0, 0, 0);
    r_msg2_main(gWin, "setHidden:", 0, 0, 0, 0);
    r_msg2_main(gWin, "makeKeyAndVisible", 0, 0, 0, 0);
    printf("[PC] popup shown (%d rows)\n", rowCount);
}
