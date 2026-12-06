// ---------------------------------------------------------------------------
//  continuity-camera.m —— Sky CC 无线连续互通相机解锁 dylib
//
//  「控制 → 无线连续互通相机」开关的注入载荷。原型是 2026-12-06 桌面调试用的
//  llw_magic_only.m，入库时整理：marker 文件统一改成 /tmp/skycc-continuity-*。
//
//  原理：系统判断「附近 iPhone 能否作为无线连续互通相机」靠 CMContinuityCaptureCore
//  私有框架里的 magic / usable / nearby 三个属性；黑苹果没有 Apple 无线芯片的
//  proximity 配对链路，会被判不合格。本库把三个检查全部强真：
//    · magic  → 恒返 YES，同时直接写实例内存里的 _magic 布尔 ivar
//               （防绕过 getter 直接读 ivar 的判定代码）
//    · usable / nearby → 恒返 YES
//
//  安全设计：__attribute__((constructor)) 先做进程名门卫 —— 只有
//  ContinuityCaptureAgent 里才安装 hook，被 DYLD_INSERT_LIBRARIES 插进其他
//  GUI 进程时全部直接 return，无副作用。这与显卡路由共用注入通道（全局
//  DYLD_INSERT_LIBRARIES）的前提。
//
//  调试痕迹（排障用，重启即清）：
//    /tmp/skycc-continuity-marker         已在本目标进程加载
//    /tmp/skycc-continuity-classes        全部 ContinuityCapture 类的 ivar/方法转储
//    /tmp/skycc-continuity-{monitor,device,video,deskcam,composite}-hooked
//    /tmp/skycc-continuity-getter-called  被 hook 的 magic getter 真被调用过
// ---------------------------------------------------------------------------

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <unistd.h>
#import <fcntl.h>
#include <string.h>

static void mark(const char *path, const char *text);

static BOOL hook_yes(id self, SEL _cmd) {
    return YES;
}

static BOOL hook_magic(id self, SEL _cmd) {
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

static void mark(const char *path, const char *text) {
    int fd = open(path, O_WRONLY|O_CREAT|O_TRUNC, 0644);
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
    Method m = class_getInstanceMethod(c, sel_registerName("magic"));
    if (m) { method_setImplementation(m, (IMP)hook_magic); did = YES; }
    if (class_getInstanceMethod(c, sel_registerName("usable"))) {
        install_selector_hook(c, "usable", (IMP)hook_yes);
        did = YES;
    }
    if (class_getInstanceMethod(c, sel_registerName("nearby"))) {
        install_selector_hook(c, "nearby", (IMP)hook_yes);
        did = YES;
    }
    if (did) mark(marker, "hooked\n");
    return did;
}

// 逆向侦察：把全部 ContinuityCapture 类的父类 / ivar 偏移 / 方法列表导出来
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

static BOOL install_magic_hook(void) {
    dump_classes();
    BOOL monitor = install_class_hook(@"CMContinuityCaptureMagicStateMonitor",
                                      "/tmp/skycc-continuity-monitor-hooked");
    BOOL device  = install_class_hook(@"CMContinuityCaptureTransportRapportDevice",
                                      "/tmp/skycc-continuity-device-hooked");
    install_class_hook(@"CMContinuityCaptureVideoDevice",        "/tmp/skycc-continuity-video-hooked");
    install_class_hook(@"CMContinuityCaptureDeskcamVideoDevice", "/tmp/skycc-continuity-deskcam-hooked");
    install_class_hook(@"CMContinuityCaptureCompositeDevice",    "/tmp/skycc-continuity-composite-hooked");
    if (monitor || device) {
        mark("/tmp/skycc-continuity-hooked", "hooked\n");
        return YES;
    }
    return NO;
}

__attribute__((constructor)) static void init(void) {
    @autoreleasepool {
        // 进程名门卫：只有连续互通相机协商进程才动手
        const char *process = getprogname();
        if (process == NULL || strcmp(process, "ContinuityCaptureAgent") != 0)
            return;
        mark("/tmp/skycc-continuity-marker", "loaded\n");
        // 类可能还没注册：强制加载私有框架，再在后台队列轮询安装（最长 30 秒）
        void *h = dlopen("/System/Library/PrivateFrameworks/CMContinuityCaptureCore.framework/Versions/A/CMContinuityCaptureCore", RTLD_NOW);
        (void)h;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            for (int i = 0; i < 120; i++) {
                if (install_magic_hook())
                    return;
                usleep(250000);
            }
        });
    }
}
