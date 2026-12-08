// ---------------------------------------------------------------------------
//  continuity-camera.m —— Sky CC 无线连续互通相机解锁 dylib
//
//  「控制 → 无线连续互通相机」开关的注入载荷。原型是 2026-12-06 桌面调试用的
//  llw_magic_only.m，入库时整理：marker 文件统一改成 /tmp/skycc-continuity-*。
//
//  原理：系统判断「附近 iPhone 能否作为无线连续互通相机」靠 CMContinuityCaptureCore
//  私有框架里的 magic / usable / nearby 三个属性；黑苹果没有 Apple 无线芯片的
//  proximity 配对链路，会被判不合格。本库把三个检查强真：
//    · magic  → 武装后恒返 YES，同时直接写实例内存里的 _magic 布尔 ivar
//               （防绕过 getter 直接读 ivar 的判定代码）
//    · usable / nearby → 武装后恒返 YES
//
//  ◆ 2026-12-08 注入时机改造（skycc-continuity-注入时机改造-20261208.md）：
//    原版把装钩丢进 dispatch_async，与 Agent 建设备对象赛跑——实测失败样本里
//    钩子晚到 3ms，设备已把 magic=0 记死，PB 第一次枚举必空。改造：
//
//    改动 A —— 钩子安装同步化：constructor 里 dlopen 返回后（Core 的 +load 已
//    跑完，类已注册）直接装钩，不再赌后台队列；个别类仍 nil 时按 1/2/4ms 翻倍
//    退避重试，最多 10 次，每轮结果追加进 -classes 落点。类清单转储（重活）留
//    后台，method_setImplementation 必须同步完成。
//
//    改动 B —— magic getter 自门控：g_armed 原子标志未武装时，三个 getter 一律
//    透传系统原实现（现值，正常为 0）；武装时机挂在设备对象确实建立上 —— 钩
//    MagicStateMonitor 的 -initWithDevice:，调完原实现后置 armed（签名单 id 参，
//    wrapper 精确匹配，无寄存器丢参风险；TransportRapportDevice 的
//    initWithRapportDevice:capabilities:remote: 参数类型不明，不用）。
//    时间序变成：设备创建（magic 0，原生）→ armed → 首次 -magic 返回 1 →
//    monitor 报 magic:1 → PB 首次枚举即命中。
//
//  安全设计：__attribute__((constructor)) 先做进程名门卫 —— 只有
//  ContinuityCaptureAgent 里才安装 hook，被注入进其他 GUI 进程时全部直接
//  return，无副作用。
//
//  调试痕迹（排障用，重启即清；关闭注入时由 App 按清理流程统一删除，防止
//  上一轮残留骗判据——见 skycc-hook-清理流程-20261208.md）：
//    /tmp/skycc-continuity-marker         已在本目标进程加载
//    /tmp/skycc-continuity-classes        类转储 + 每轮安装重试的结果行
//    /tmp/skycc-continuity-{monitor,device,video,deskcam,composite}-hooked
//    /tmp/skycc-continuity-arm-hooked     武装钩（initWithDevice:）已安装
//    /tmp/skycc-continuity-armed          g_armed 已置位（设备对象建立后）
//    /tmp/skycc-continuity-getter-called  武装后被 hook 的 magic getter 真被调用过
// ---------------------------------------------------------------------------

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <unistd.h>
#import <fcntl.h>
#import <stdatomic.h>
#include <string.h>
#include <stdio.h>

// 门控总闸：NO = getter 透传系统原实现（原生语义，正常为 0）；
// YES = 强真。由 MagicStateMonitor 的 -initWithDevice: 调完原实现后置位。
static _Atomic BOOL g_armed = NO;

static void mark(const char *path, const char *text);
static void mark_append(const char *path, const char *text);

// ---------------------------------------------------------------------------
// 原实现登记表：门控期透传必须拿得到原 IMP（method_setImplementation 前存下）
// ---------------------------------------------------------------------------
#define ORIG_MAX 64
struct OrigEntry { const char *cls; const char *sel; IMP imp; };
static struct OrigEntry g_orig[ORIG_MAX];
static int g_orig_n = 0;

static void stash_orig(Class c, const char *sel) {
    Method m = class_getInstanceMethod(c, sel_registerName(sel));
    if (!m || g_orig_n >= ORIG_MAX) return;
    g_orig[g_orig_n].cls = class_getName(c);
    g_orig[g_orig_n].sel = sel;
    g_orig[g_orig_n].imp = method_getImplementation(m);
    g_orig_n++;
}

static IMP orig_for(Class c, SEL sel) {
    const char *cn = class_getName(c);
    const char *sn = sel_getName(sel);
    for (int i = 0; i < g_orig_n; i++)
        if (strcmp(g_orig[i].cls, cn) == 0 && strcmp(g_orig[i].sel, sn) == 0)
            return g_orig[i].imp;
    return NULL;
}

// ---------------------------------------------------------------------------
// 武装：设备对象确实建立后调用（幂等，marker 只在第一次置位时写）
// ---------------------------------------------------------------------------
static void arm_magic(void) {
    BOOL expected = NO;
    if (atomic_compare_exchange_strong(&g_armed, &expected, YES))
        mark("/tmp/skycc-continuity-armed", "armed\n");
}

// ---------------------------------------------------------------------------
// hook 实现
// ---------------------------------------------------------------------------

// 门控透传：未武装时调原实现；无原实现记录时按原生缺省（magic 0 / 关系检查 NO）
static BOOL gated_bool(id self, SEL _cmd, BOOL armed_value) {
    if (!atomic_load(&g_armed)) {
        IMP orig = orig_for(object_getClass(self), _cmd);
        return orig ? ((BOOL(*)(id, SEL))orig)(self, _cmd) : NO;
    }
    return armed_value;
}

static BOOL hook_yes(id self, SEL _cmd) {
    return gated_bool(self, _cmd, YES);
}

static BOOL hook_magic(id self, SEL _cmd) {
    if (!atomic_load(&g_armed)) {
        // 门控期：不动 ivar，透传系统现值——对齐「设备出现后再变 1」的语义
        IMP orig = orig_for(object_getClass(self), _cmd);
        return orig ? ((BOOL(*)(id, SEL))orig)(self, _cmd) : NO;
    }
    static Ivar magicIvar;
    if (!magicIvar) {
        Class c = NSClassFromString(@"CMContinuityCaptureMagicStateMonitor");
        if (c) magicIvar = class_getInstanceVariable(c, "_magic");
    }
    if (magicIvar)
        *(BOOL *)((char *)(__bridge void *)self + ivar_getOffset(magicIvar)) = YES;
    mark("/tmp/skycc-continuity-getter-called", "called\n");
    return YES;
}

// 武装钩：MagicStateMonitor -initWithDevice:（单 id 参，签名精确匹配）。
// 调完原实现（设备对象已建好）再武装——正好是文档要的「设备出现后再变 1」。
static id arm_initWithDevice(id self, SEL _cmd, id device) {
    IMP orig = orig_for(object_getClass(self), _cmd);
    id result = orig ? ((id(*)(id, SEL, id))orig)(self, _cmd, device) : self;
    arm_magic();
    return result;
}

// ---------------------------------------------------------------------------
// 安装
// ---------------------------------------------------------------------------
static void mark(const char *path, const char *text) {
    int fd = open(path, O_WRONLY|O_CREAT|O_TRUNC, 0644);
    if (fd >= 0) { write(fd, text, strlen(text)); close(fd); }
}

static void mark_append(const char *path, const char *text) {
    int fd = open(path, O_WRONLY|O_CREAT|O_APPEND, 0644);
    if (fd >= 0) { write(fd, text, strlen(text)); close(fd); }
}

static void install_selector_hook(Class c, const char *selector, IMP imp) {
    Method m = class_getInstanceMethod(c, sel_registerName(selector));
    if (m) method_setImplementation(m, imp);
}

static BOOL install_class_hook(NSString *name, const char *marker) {
    Class c = NSClassFromString(name);
    if (!c) return NO;
    BOOL did = NO;
    // 每个被 hook 的 getter 都先登记原实现（门控期透传要用），再换实现
    Method m = class_getInstanceMethod(c, sel_registerName("magic"));
    if (m) { stash_orig(c, "magic"); method_setImplementation(m, (IMP)hook_magic); did = YES; }
    if (class_getInstanceMethod(c, sel_registerName("usable"))) {
        stash_orig(c, "usable");
        install_selector_hook(c, "usable", (IMP)hook_yes);
        did = YES;
    }
    if (class_getInstanceMethod(c, sel_registerName("nearby"))) {
        stash_orig(c, "nearby");
        install_selector_hook(c, "nearby", (IMP)hook_yes);
        did = YES;
    }
    if (did) mark(marker, "hooked\n");
    return did;
}

static BOOL install_arm_hook(void) {
    Class c = NSClassFromString(@"CMContinuityCaptureMagicStateMonitor");
    if (!c) return NO;
    Method m = class_getInstanceMethod(c, sel_registerName("initWithDevice:"));
    if (!m) return NO;
    stash_orig(c, "initWithDevice:");
    method_setImplementation(m, (IMP)arm_initWithDevice);
    mark("/tmp/skycc-continuity-arm-hooked", "armed-hook\n");
    return YES;
}

struct HookStatus { BOOL monitor, device, video, deskcam, composite, arm; };

// 逆向侦察：把全部 ContinuityCapture 类的父类 / ivar 偏移 / 方法列表导出来
// （重活，只在后台跑一次；安装本身不同步等它）
static void dump_classes(void) {
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return;
    Class *classes = (Class *)malloc(sizeof(Class) * count);
    count = objc_getClassList(classes, count);
    NSMutableString *out = [NSMutableString string];
    for (int i = 0; i < count; i++) {
        const char *name = class_getName(classes[i]);
        if (!name || !strstr(name, "ContinuityCapture")) continue;
        [out appendFormat:@"CLASS %s super=%s\n", name,
            class_getSuperclass(classes[i]) ? class_getName(class_getSuperclass(classes[i])) : "(nil)"];
        unsigned icount = 0;
        Ivar *ivars = class_copyIvarList(classes[i], &icount);
        for (unsigned j = 0; j < icount; j++)
            [out appendFormat:@"  ivar %s offset=%td type=%s\n", ivar_getName(ivars[j]),
                ivar_getOffset(ivars[j]), ivar_getTypeEncoding(ivars[j])];
        free(ivars);
        unsigned mcount = 0;
        Method *methods = class_copyMethodList(classes[i], &mcount);
        for (unsigned j = 0; j < mcount; j++) {
            const char *mname = sel_getName(method_getName(methods[j]));
            const char *mtype = method_getTypeEncoding(methods[j]);
            [out appendFormat:@"  - %s %s\n", mname, mtype];
        }
        free(methods);
    }
    free(classes);
    [out writeToFile:@"/tmp/skycc-continuity-classes" atomically:YES
             encoding:NSUTF8StringEncoding error:nil];
}

static struct HookStatus install_magic_hook(void) {
    struct HookStatus st = {NO, NO, NO, NO, NO, NO};
    st.monitor = install_class_hook(@"CMContinuityCaptureMagicStateMonitor",
                                    "/tmp/skycc-continuity-monitor-hooked");
    st.device  = install_class_hook(@"CMContinuityCaptureTransportRapportDevice",
                                    "/tmp/skycc-continuity-device-hooked");
    st.video     = install_class_hook(@"CMContinuityCaptureVideoDevice",
                                      "/tmp/skycc-continuity-video-hooked");
    st.deskcam   = install_class_hook(@"CMContinuityCaptureDeskcamVideoDevice",
                                      "/tmp/skycc-continuity-deskcam-hooked");
    st.composite = install_class_hook(@"CMContinuityCaptureCompositeDevice",
                                      "/tmp/skycc-continuity-composite-hooked");
    st.arm = install_arm_hook();
    if (st.monitor || st.device)
        mark("/tmp/skycc-continuity-hooked", "hooked\n");
    return st;
}

__attribute__((constructor)) static void init(void) {
    @autoreleasepool {
        // 进程名门卫：只有连续互通相机协商进程才动手
        const char *process = getprogname();
        if (process == NULL || strcmp(process, "ContinuityCaptureAgent") != 0)
            return;
        mark("/tmp/skycc-continuity-marker", "loaded\n");
        // dlopen 同步返回后 Core 的 +load 已跑完，类应全部就位——直接同步装钩
        void *h = dlopen("/System/Library/PrivateFrameworks/CMContinuityCaptureCore.framework/Versions/A/CMContinuityCaptureCore", RTLD_NOW);
        (void)h;

        // 改动 A：同步安装 + 有限重试（1ms 起步翻倍，最多 10 轮，总时长 ≤ ~1s）。
        // 每轮结果追加进 -classes 落点——「注入成功但没挂钩子」的假阳性在这里留痕。
        struct HookStatus best = {NO, NO, NO, NO, NO, NO};
        int delay_us = 1000;
        for (int attempt = 1; attempt <= 10; attempt++) {
            struct HookStatus st = install_magic_hook();
            if (st.monitor) best.monitor = YES;
            if (st.device) best.device = YES;
            if (st.video) best.video = YES;
            if (st.deskcam) best.deskcam = YES;
            if (st.composite) best.composite = YES;
            if (st.arm) best.arm = YES;
            char line[256];
            snprintf(line, sizeof(line),
                     "install attempt %d: monitor=%d device=%d video=%d "
                     "deskcam=%d composite=%d arm=%d\n",
                     attempt, st.monitor, st.device, st.video,
                     st.deskcam, st.composite, st.arm);
            mark_append("/tmp/skycc-continuity-classes", line);
            // 五类全中 + 武装钩在位：齐活，不再等
            if (best.monitor && best.device && best.video &&
                best.deskcam && best.composite && best.arm)
                break;
            usleep((useconds_t)delay_us);
            delay_us *= 2;
        }
        if (best.monitor && best.arm) {
            char line[128];
            snprintf(line, sizeof(line),
                     "install complete: monitor+arm ready, getter gated until "
                     "device created\n");
            mark_append("/tmp/skycc-continuity-classes", line);
        }
        // 类清单转储是重活，丢后台（不阻塞 constructor）；每轮安装结果已在上面落点
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            dump_classes();
        });
    }
}
