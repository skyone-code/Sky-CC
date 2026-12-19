/*
 * gpu-router.m — GPU 路由（白名单 app 的 Metal / VideoToolbox 送到独显）
 *
 * 注入到进程后，只对策略命中的 app 接管图形入口（RTX 2070S / NVMTL）：
 *   1. Metal：MTLCreateSystemDefaultDevice / MTLCopyAllDevices /
 *      MTLCopyAllDevicesWithObserver，默认设备与枚举结果都只留独显。
 *   2. VideoToolbox：解码/编码会话创建、decoder/encoder 列表枚举、硬件能力查询、
 *      补充解码器注册和专业工作流注册入口，在第一次用到时加载 libnvencvt.dylib
 *      并注册 NVDEC/NVENC（rating 1100）。必须在列表枚举前注册，否则 App 可能把
 *      Apple decoder/encoder ID 缓存进随后的 SessionSpecification。
 *
 * 为什么必须注入：默认 Metal 设备由 SkyLight/WindowServer 按「显示拥有者」决定
 * （MTLCreateSystemDefaultDevice → CGSCreateDefaultMetalDevice），内屏挂在 Intel 上，
 * 客户端没有 API 能改。VideoToolbox 不经过 Metal 默认设备，也需要在进程内把
 * NVIDIA 的 VT 解码器注册进去。interpose 是唯一在用户态可行的入口。
 *
 * 装载方式（由 SkyCC 写入，不在这里做）：
 *   launchctl setenv DYLD_INSERT_LIBRARIES <本 dylib 路径>
 * 之后启动的进程都会继承；但默认不接管，只有白名单命中的 app 才改变行为。
 *
 * 策略：
 *   {"mode":"whitelist","include":["com.example.app"]}
 *   - whitelist（默认）：只有 include 命中的 bundle id 接管；exclude 可作为临时否决。
 *   - all：全局接管（仍跳过系统关键进程），exclude 命中的进程除外。
 *   - off：完全关闭。
 *   - include/exclude 同时匹配当前 Helper Bundle ID 与最外层 .app Bundle ID，
 *     因此 Edge/Chromium/WebKit 等 GPU、媒体 Helper 会跟随外层 app 白名单。
 *   - OPTIMUS_LAUNCH=0：单次启动退回 Apple 默认；OPTIMUS_LAUNCH=1：单次强制开启。
 *
 * 无法路由的：OpenGL/CGL（本机没有 NVIDIA OpenGL renderer，只有 Intel 与软件）、
 * OpenCL（macOS 上没有 NVIDIA OpenCL）。这两条只能跟随系统。
 */

#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <CoreMedia/CoreMedia.h>

/* 私有 decoder 枚举接口；TBD 导出存在，签名与 VTCopyVideoEncoderList 同形。 */
extern OSStatus VTCopyVideoDecoderList(CFDictionaryRef options, CFArrayRef *decoderListOut);

#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <pthread.h>
#include <os/log.h>
#include <dlfcn.h>
#include <unistd.h>
#include <sys/stat.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <libproc.h>

/* LC_DYLD_EXPORTS_TRIE（旧 SDK 可能没定义） */
#ifndef LC_DYLD_EXPORTS_TRIE
#define LC_DYLD_EXPORTS_TRIE 0x80000033u
#endif

static os_log_t lg;
#define DBG(...) do { if (getenv("MC_GPU_ROUTER_DEBUG")) dprintf(2, "[gpu-router] " __VA_ARGS__); } while (0)

/* 策略在第一次调用时读一次就固定：app 跑起来之后改设置，下一次启动才生效。
   每次 dispatch 都去读盘会让「一次 launch 一次 syscall」变成热路径开销，
   而这个值在进程生命周期里不该变。 */
static int g_mode;                /* 1 = 接管独显；0 = 不干预 */
static pthread_once_t g_once = PTHREAD_ONCE_INIT;

/* ------------------------------------------------------------------ */
/* Mach-O 导出表解析：拿到被 interpose 的原函数地址                       */
/* ------------------------------------------------------------------ */

/*
 * dyld 的 __interpose 会连 dlsym 一起替换（dlsym 拿到的仍是 replacement），
 * 所以这里直接读被替换框架的 Mach-O 导出 trie 求原始地址。只读已映射内存，
 * 失败时返回 NULL，调用方回退到不接管，不影响进程。
 */
static uint64_t read_uleb(const uint8_t **p) {
    uint64_t r = 0;
    int s = 0;
    for (;;) {
        uint8_t b = *(*p)++;
        r |= (uint64_t)(b & 0x7f) << s;
        if (!(b & 0x80)) break;
        s += 7;
        if (s > 63) break;
    }
    return r;
}

static int export_trie_find(const uint8_t *trie, size_t size, const char *want, uint64_t *out) {
    if (!trie || !size) return -1;
    const uint8_t *end = trie + size;
    const uint8_t *p = trie;
    const char *s = want;
    for (;;) {
        if (p >= end) return -1;
        uint64_t tsize = read_uleb(&p);
        const uint8_t *term = p;
        p += tsize;
        if (p > end) return -1;
        if (!*s && tsize) {
            uint64_t flags = read_uleb(&term);
            if (flags & 0x08) return -1;          /* re-export：不处理 */
            *out = read_uleb(&term);
            return 0;
        }
        if (p >= end) return -1;
        uint8_t nchild = *p++;
        if (!nchild) return -1;
        int matched = 0;
        const uint8_t *q = p;
        for (int i = 0; i < nchild; i++) {
            if (q >= end) return -1;
            const char *edge = (const char *)q;
            while (q < end && *q) q++;
            if (q >= end) return -1;
            q++;
            uint64_t off = read_uleb(&q);
            size_t len = strlen(edge);
            if (!strncmp(s, edge, len)) {
                s += len;
                p = trie + off;
                matched = 1;
                break;
            }
        }
        if (!matched || p < trie || p >= end) return -1;
    }
}

static void *resolve_export_symbol(const char *image_substr, const char *sym) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name || !strstr(name, image_substr)) continue;
        const struct mach_header_64 *h = (const struct mach_header_64 *)_dyld_get_image_header(i);
        if (!h || h->magic != MH_MAGIC_64) continue;
        const struct segment_command_64 *txt = NULL, *le = NULL;
        const struct linkedit_data_command *ex = NULL;
        uint32_t info_off = 0, info_size = 0;
        const struct load_command *lc = (const struct load_command *)(h + 1);
        for (uint32_t k = 0; k < h->ncmds; k++, lc = (const struct load_command *)((const char *)lc + lc->cmdsize)) {
            if (lc->cmd == LC_SEGMENT_64) {
                const struct segment_command_64 *sg = (const struct segment_command_64 *)lc;
                if (!strcmp(sg->segname, "__TEXT")) txt = sg;
                else if (!strcmp(sg->segname, "__LINKEDIT")) le = sg;
            } else if (lc->cmd == LC_DYLD_EXPORTS_TRIE) {
                ex = (const struct linkedit_data_command *)lc;
            } else if (lc->cmd == LC_DYLD_INFO_ONLY || lc->cmd == LC_DYLD_INFO) {
                const struct dyld_info_command *di = (const struct dyld_info_command *)lc;
                info_off = di->export_off;
                info_size = di->export_size;
            }
        }
        if (!txt || !le) continue;
        uint32_t off = 0, sz = 0;
        if (ex) { off = ex->dataoff; sz = ex->datasize; }
        else if (info_size) { off = info_off; sz = info_size; }
        else continue;
        /* 文件偏移 → 运行时地址：先到 __LINKEDIT 运行时基址，再加 linkedit 内偏移 */
        intptr_t linkedit_runtime = (intptr_t)h + ((intptr_t)le->vmaddr - (intptr_t)txt->vmaddr);
        const uint8_t *trie = (const uint8_t *)(linkedit_runtime + (intptr_t)off - (intptr_t)le->fileoff);
        uint64_t symoff = 0;
        if (export_trie_find(trie, sz, sym, &symoff) == 0)
            return (void *)((uintptr_t)h + symoff);
    }
    return NULL;
}

static pthread_mutex_t g_resolve_lock = PTHREAD_MUTEX_INITIALIZER;
static void *resolve_cached(void **slot, const char *image_substr, const char *sym) {
    void *p = __atomic_load_n(slot, __ATOMIC_ACQUIRE);
    if (p) return p;
    pthread_mutex_lock(&g_resolve_lock);
    if (!*slot) *slot = resolve_export_symbol(image_substr, sym);
    p = *slot;
    pthread_mutex_unlock(&g_resolve_lock);
    return p;
}

/* ------------------------------------------------------------------ */
/* 策略                                                                 */
/* ------------------------------------------------------------------ */

static NSString *policyPath(void) {
    NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,
                                                        NSUserDomainMask, YES);
    if (dirs.count == 0) return nil;
    return [[dirs[0] stringByAppendingPathComponent:@"SkyCC"]
            stringByAppendingPathComponent:@"gpu-policy.json"];
}

static BOOL isProtectedProcess(NSString *bundleID, NSString *bundlePath) {
    const char *pn = getprogname();
    static const char *const deny[] = {
        "WindowServer", "loginwindow", "launchd", "Dock", "SystemUIServer",
        "ControlCenter", "NotificationCenter", "WindowManager", "WallpaperAgent",
        "Spotlight", "mds", "mds_stores", "fseventsd", "distnoted", "coreaudiod",
        "securityd", "SecurityAgent", "trustd", "tccd", "lsd", "runningboardd",
        "UserEventAgent", "CoreServicesUIAgent", "AirPlayUIAgent",
        "TextInputMenuAgent", "SkyCCHelper", "SkyCC", "mcutil",
        NULL
    };
    if (pn) {
        for (int i = 0; deny[i]; i++)
            if (!strcmp(pn, deny[i])) return YES;
    }
    if ([bundleID isEqualToString:@"com.skycc.console"]) return YES;

    /* 明确放行的 Apple 图形/媒体进程：WebKit GPU/网页进程、FaceTime 媒体 daemon。
       系统 VTDecoderXPCService / VTEncoderXPCService 会清空 DYLD_INSERT_LIBRARIES，
       且不按发起 app 归属，不接管、继续按系统后台进程保护。 */
    if ([bundleID hasPrefix:@"com.apple.WebKit.GPU"] ||
        [bundleID hasPrefix:@"com.apple.WebKit.WebContent"] ||
        [bundleID isEqualToString:@"com.apple.avconferenced"])
        return NO;

    /* Apple 自己的后台 daemon / agent 不接管，避免把系统服务拖进 NVMTL；
       Apple 的 GUI 应用（QuickTime、TV、Music、Safari 等）在 Application 目录下的放行。 */
    if ([bundleID hasPrefix:@"com.apple."]) {
        if (!bundlePath) return YES;
        if ([bundlePath hasPrefix:@"/System/Applications/"] ||
            [bundlePath hasPrefix:@"/Applications/"] ||
            [bundlePath hasPrefix:@"/Users/"]) {
            /* 用户目录下的 /Users/.../Applications 才放行；其它带 com.apple 前缀的 helper 仍保护 */
            if ([bundlePath hasPrefix:@"/Users/"]) {
                NSString *home = NSHomeDirectory();
                if (![bundlePath hasPrefix:[home stringByAppendingPathComponent:@"Applications/"]])
                    return YES;
            }
            return NO;
        }
        return YES;
    }
    return NO;
}

static BOOL bundle_id_in_array(NSArray *ids, NSString *bundleID) {
    if (![ids isKindOfClass:[NSArray class]] || bundleID.length == 0) return NO;
    for (id v in ids) {
        if ([v isKindOfClass:[NSString class]] && [v isEqualToString:bundleID])
            return YES;
    }
    return NO;
}

/*
 * Edge/Chromium 等实际发起 Metal/VT 调用的进程常常是：
 *   Outer.app/Contents/Frameworks/.../Helpers/GPU Helper.app
 * 或 Outer.app/Contents/Helpers/ 下的 Helper.app。
 * 从路径根部找第一个 .app，得到最外层应用，而不是嵌套 Helper 自己。
 */
static NSString *outer_app_path_for_path(NSString *path) {
    if (![path isKindOfClass:[NSString class]] || path.length == 0) return nil;
    path = [path stringByResolvingSymlinksInPath];

    NSMutableArray<NSString *> *stack = [NSMutableArray array];
    for (NSString *component in path.pathComponents) {
        [stack addObject:component];
        if ([component hasSuffix:@".app"])
            return [NSString pathWithComponents:stack];
    }
    return nil;
}

static NSString *outer_app_identifier(NSString *bundlePath) {
    NSString *outerPath = outer_app_path_for_path(bundlePath);
    if (!outerPath) {
        char exePath[PROC_PIDPATHINFO_MAXSIZE];
        bzero(exePath, sizeof(exePath));
        if (proc_pidpath(getpid(), exePath, (uint32_t)sizeof(exePath)) > 0)
            outerPath = outer_app_path_for_path([NSString stringWithUTF8String:exePath]);
    }
    if (!outerPath) return nil;

    NSString *infoPath = [[outerPath stringByAppendingPathComponent:@"Contents"]
                          stringByAppendingPathComponent:@"Info.plist"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
    if (![info isKindOfClass:[NSDictionary class]]) return nil;

    NSString *bundleID = info[@"CFBundleIdentifier"];
    return [bundleID isKindOfClass:[NSString class]] && bundleID.length > 0 ? bundleID : nil;
}

static NSData *policyDataFromEnvironmentOrFile(void) {
    /* 沙箱 app 读不到 ~/Library/Application Support/SkyCC/gpu-policy.json；
       SkyCC 同时把同一份 JSON 写进 launchd 环境变量，随 DYLD 注入一起继承。 */
    const char *env = getenv("SKYCC_GPU_ROUTER_POLICY");
    if (env && *env) {
        NSString *s = [NSString stringWithUTF8String:env];
        if (s) return [s dataUsingEncoding:NSUTF8StringEncoding];
    }
    NSString *p = policyPath();
    return p ? [NSData dataWithContentsOfFile:p] : nil;
}

static BOOL any_candidate_in_array(NSArray *policyIDs, NSArray<NSString *> *candidates) {
    if (![policyIDs isKindOfClass:[NSArray class]]) return NO;
    for (NSString *candidate in candidates) {
        if (bundle_id_in_array(policyIDs, candidate)) return YES;
    }
    return NO;
}

static void loadPolicy(void) {
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    NSString *bundlePath = [[NSBundle mainBundle] bundlePath];
    NSString *outerID = outer_app_identifier(bundlePath);

    NSMutableArray<NSString *> *matchIDs = [NSMutableArray array];
    if (bundleID.length) [matchIDs addObject:bundleID];
    if (outerID.length && ![outerID isEqualToString:bundleID]) [matchIDs addObject:outerID];

    /* 环境变量是最高优先级的开关：OPTIMUS_LAUNCH=0 让单次启动退回 Apple 默认，
       用于排查「是不是注入导致的」这类问题；=1 用于无 bundle id 的命令行探针。 */
    const char *launch = getenv("OPTIMUS_LAUNCH");
    if (launch && strcmp(launch, "0") == 0) { g_mode = 0; return; }
    if (launch && strcmp(launch, "1") == 0) { g_mode = 1; return; }

    /* 结构性保护：系统关键进程、Apple 后台 daemon 与 SkyCC 自身永不接管。
       白名单/all 都不能越过这一层；Apple GUI app 与 VT/WebKit 媒体进程在
       isProtectedProcess 内明确放行，仍可被用户名单命中。 */
    if (isProtectedProcess(bundleID, bundlePath)) { g_mode = 0; return; }

    /* 2026-12-19（用户拍板）：恢复白名单为默认语义。
       文件缺失 / 格式错误 / 旧全局字段都不接管，行为等同未注入。 */
    g_mode = 0;
    NSData *d = policyDataFromEnvironmentOrFile();
    if (!d) return;
    NSDictionary *j = [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL];
    if (![j isKindOfClass:[NSDictionary class]]) return;

    NSString *m = j[@"mode"];
    NSArray *exclude = j[@"exclude"];
    if (any_candidate_in_array(exclude, matchIDs)) {
        g_mode = 0;
        return;
    }

    if ([m isKindOfClass:[NSString class]] && [m isEqualToString:@"off"]) {
        g_mode = 0;
        return;
    }

    if ([m isKindOfClass:[NSString class]] && [m isEqualToString:@"all"]) {
        g_mode = 1;
        return;
    }

    /* whitelist（含历史缺省值）：当前 Helper 或最外层 app 任一命中即可。 */
    NSArray *include = j[@"include"];
    if (any_candidate_in_array(include, matchIDs)) g_mode = 1;

    if (g_mode) {
        os_log(lg, "gpu-router: policy hit bundle=%{public}@ outer=%{public}@",
               bundleID ?: @"(none)", outerID ?: @"(none)");
    } else {
        DBG("policy miss bundle=%s outer=%s\n",
            bundleID.UTF8String ?: "(none)", outerID.UTF8String ?: "(none)");
    }
}

static inline int routing_enabled(void) {
    pthread_once(&g_once, loadPolicy);
    return g_mode;
}

/* ------------------------------------------------------------------ */
/* Metal                                                                */
/* ------------------------------------------------------------------ */

/* 设备列表缓存：进程的 Metal 设备来自 IOAccelDevice 注册，一旦注册齐全就不再变化。
   MTLCopyAllDevices 持 Metal 全局锁（dispatch barrier sync），且枚举快照会拷贝设备数组——
   如果任何进程的 NVMTLDevice 还在初始化中，枚举会撞上半成品对象直接 SIGSEGV
   （实测 QQLive 2026-11-23 两次崩溃都是这个栈），同时全局锁会让 WindowServer
   合成停顿，表现为整屏冻结 <1s。所以：每次调用都枚举是错误的，缓存起来。
   空结果不缓存——驱动可能还没注册完，下一次调用再试。 */
static NSArray<id<MTLDevice>> *g_devices;
static pthread_mutex_t g_dev_lock = PTHREAD_MUTEX_INITIALIZER;

typedef CFTypeRef (*CopyAllCFn)(void);
typedef CFTypeRef (*CopyAllWithObserverCFn)(id<NSObject> __strong *, MTLDeviceNotificationHandler);
typedef CFTypeRef (*DefaultDeviceCFn)(void);

static void *copy_all_orig(void) {
    static void *p;
    return resolve_cached(&p, "/System/Library/Frameworks/Metal.framework/Versions/",
                          "_MTLCopyAllDevices");
}

static void *copy_all_with_observer_orig(void) {
    static void *p;
    return resolve_cached(&p, "/System/Library/Frameworks/Metal.framework/Versions/",
                          "_MTLCopyAllDevicesWithObserver");
}

static void *default_device_orig(void) {
    static void *p;
    return resolve_cached(&p, "/System/Library/Frameworks/Metal.framework/Versions/",
                          "_MTLCreateSystemDefaultDevice");
}

/* 调用原版 MTLCopyAllDevices（绕过 interpose），返回 +1 的 NSArray。 */
static NSArray<id<MTLDevice>> *copyAllDevicesOriginal(void) {
    CopyAllCFn fn = (CopyAllCFn)copy_all_orig();
    if (!fn) return nil;
    CFTypeRef cf = fn();
    return cf ? (__bridge_transfer NSArray<id<MTLDevice>> *)cf : nil;
}

static NSArray<id<MTLDevice>> *deviceList(void) {
    pthread_mutex_lock(&g_dev_lock);
    NSArray *cached = g_devices;
    pthread_mutex_unlock(&g_dev_lock);
    if (cached.count > 0) return cached;

    NSArray *fresh = copyAllDevicesOriginal();
    if (fresh.count > 0) {
        pthread_mutex_lock(&g_dev_lock);
        if (g_devices.count == 0) g_devices = fresh;
        NSArray *chosen = g_devices.count > 0 ? g_devices : fresh;
        pthread_mutex_unlock(&g_dev_lock);
        return chosen;
    }
    return fresh;                                     /* 空：下次调用再试 */
}

static id<MTLDevice> pickNvidiaIn(NSArray<id<MTLDevice>> *all) {
    for (id<MTLDevice> d in all) {
        if (d.isLowPower) continue;                   /* 核显 */
        return d;                                     /* 首个非低功耗设备（独显） */
    }
    return nil;                                       /* nil = 没有独显 */
}

static id<MTLDevice> pickNvidia(void) {
    return pickNvidiaIn(deviceList());
}

/* 过滤成「只剩独显」；没有独显则保持原数组（或空）。 */
static NSArray<id<MTLDevice>> *filterToNvidia(NSArray<id<MTLDevice>> *all) {
    id<MTLDevice> nv = pickNvidiaIn(all);
    if (!nv) return all;
    return [[NSArray alloc] initWithObjects:nv, nil];
}

static id<MTLDevice> __attribute__((ns_returns_retained))
routed_MTLCreateSystemDefaultDevice(void) {
    if (!routing_enabled()) {
        DefaultDeviceCFn fn = (DefaultDeviceCFn)default_device_orig();
        if (fn) {
            id d = (__bridge_transfer id)fn();
            return d;
        }
        /* 保底：原函数解析失败时退回低功耗（内屏 GPU） */
        for (id<MTLDevice> d in deviceList())
            if (d.isLowPower) return d;
        return deviceList().firstObject;
    }

    id<MTLDevice> nv = pickNvidia();
    if (!nv) {
        os_log(lg, "gpu-router: no discrete device, keeping Apple's default");
        DefaultDeviceCFn fn = (DefaultDeviceCFn)default_device_orig();
        if (fn) return (__bridge_transfer id)fn();
        return nil;
    }
    static int said;
    if (!said++)
        os_log(lg, "gpu-router: %{public}@ (registryID %llu) serves as default device",
               nv.name, (unsigned long long)nv.registryID);
    return nv;
}

static NSArray<id<MTLDevice>> * __attribute__((ns_returns_retained))
routed_MTLCopyAllDevices(void) {
    NSArray *all = copyAllDevicesOriginal();
    if (!all) return [[NSArray alloc] init];
    if (!routing_enabled()) return all;
    return filterToNvidia(all);
}

static NSArray<id<MTLDevice>> * __attribute__((ns_returns_retained))
routed_MTLCopyAllDevicesWithObserver(id<NSObject> __strong *observer,
                                     MTLDeviceNotificationHandler handler) {
    CopyAllWithObserverCFn fn = (CopyAllWithObserverCFn)copy_all_with_observer_orig();
    if (!fn) return [[NSArray alloc] init];
    BOOL route = routing_enabled();
    MTLDeviceNotificationHandler pass = handler;
    if (route && handler) {
        pass = ^(id<MTLDevice> device, MTLDeviceNotificationName name) {
            if (routing_enabled() && device.isLowPower) return;   /* 核显事件不转给调用方 */
            handler(device, name);
        };
    }
    NSArray *all = (__bridge_transfer NSArray *)fn(observer, pass);
    if (!all) return [[NSArray alloc] init];
    if (!route) return all;
    return filterToNvidia(all);
}

/* ------------------------------------------------------------------ */
/* VideoToolbox（NVDEC / NVENC）                                         */
/* ------------------------------------------------------------------ */

#define NVENCVT_DYLIB "/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/libnvencvt.dylib"

static pthread_once_t g_vt_once = PTHREAD_ONCE_INIT;
static int g_vt_registered;        /* 1 = 目前进程已成功注册/已由驱动插件加载 */
static void *g_vt_handle;
static __thread int g_vt_registering;

static BOOL root_owned_path(const char *path) {
    struct stat st;
    if (lstat(path, &st) != 0) return NO;
    if (st.st_uid != 0 || (st.st_mode & 022)) return NO;
    if (!S_ISREG(st.st_mode)) return NO;
    char dir[PATH_MAX];
    strncpy(dir, path, sizeof(dir) - 1);
    dir[sizeof(dir) - 1] = 0;
    char *slash = strrchr(dir, '/');
    if (!slash) return NO;
    *slash = 0;
    if (lstat(dir, &st) != 0) return NO;
    if (st.st_uid != 0 || (st.st_mode & 022)) return NO;
    if (!S_ISDIR(st.st_mode)) return NO;
    return YES;
}

static void register_video_codecs_once(void) {
    DBG("vt register enter\n");
    /* 注册过程内部会回调 VTRegisterSupplementalVideoDecoderIfAvailable /
       VTIsHardwareDecodeSupported，必须防止同一线程递归进入 pthread_once。 */
    g_vt_registering = 1;
    if (!routing_enabled()) { g_vt_registering = 0; return; }

    /* 驱动 Metal 插件（NVMTLDevice）可能已经在进程内加载并注册过 libnvencvt；
       此时直接跳过，避免重复注册。 */
    DBG("vt before NOLOAD\n");
    void *already = dlopen(NVENCVT_DYLIB, RTLD_LAZY | RTLD_NOLOAD);
    DBG("vt after NOLOAD %p\n", already);
    if (already) {
        g_vt_handle = already;
        g_vt_registered = 1;
        g_vt_registering = 0;
        return;
    }

    if (!root_owned_path(NVENCVT_DYLIB)) {
        os_log(lg, "gpu-router: libnvencvt missing or ownership/perms unsafe, VT stays on system decoder");
        g_vt_registering = 0;
        return;
    }

    /* 先确保 VideoToolbox 全局可见，NVEncVT_Register 内部会 dlsym VT 注册入口。 */
    dlopen("/System/Library/Frameworks/VideoToolbox.framework/VideoToolbox",
           RTLD_LAZY | RTLD_GLOBAL);
    DBG("vt before dlopen\n");
    void *h = dlopen(NVENCVT_DYLIB, RTLD_NOW | RTLD_LOCAL);
    DBG("vt after dlopen %p\n", h);
    if (!h) {
        os_log(lg, "gpu-router: dlopen libnvencvt failed: %{public}s", dlerror() ?: "?");
        g_vt_registering = 0;
        return;
    }
    typedef int32_t (*RegFn)(int);
    RegFn reg = (RegFn)dlsym(h, "NVEncVT_Register");
    if (!reg) {
        os_log(lg, "gpu-router: NVEncVT_Register not found");
        dlclose(h);
        g_vt_registering = 0;
        return;
    }
    long rating = 1100;
    const char *rs = getenv("GPU_ROUTER_VT_RATING");
    if (rs && *rs) {
        long v = strtol(rs, NULL, 10);
        if (v >= 0 && v <= 10000) rating = v;
    }
    DBG("vt before call reg=%p\n", reg);
    int rr = reg((int)rating);
    DBG("vt after call rr=%d\n", rr);
    if (rr == 0) {
        g_vt_handle = h;
        g_vt_registered = 1;
        os_log(lg, "gpu-router: registered NVIDIA VideoToolbox codecs (rating %ld)", rating);
    } else {
        os_log(lg, "gpu-router: NVEncVT_Register failed, VT stays on system decoder");
        dlclose(h);
    }
    g_vt_registering = 0;
}

static inline void ensure_video_codecs(void) {
    if (g_vt_registering) return;   /* 同线程重入：注册过程中 VT 回调直接放行 */
    pthread_once(&g_vt_once, register_video_codecs_once);
}

typedef OSStatus (*VTDecompCreateFn)(CFAllocatorRef, CMVideoFormatDescriptionRef, CFDictionaryRef,
                                     CFDictionaryRef, const VTDecompressionOutputCallbackRecord *,
                                     VTDecompressionSessionRef *);
typedef OSStatus (*VTCompCreateFn)(CFAllocatorRef, int32_t, int32_t, CMVideoCodecType, CFDictionaryRef,
                                   CFDictionaryRef, CFAllocatorRef, VTCompressionOutputCallback, void *,
                                   VTCompressionSessionRef *);
typedef Boolean (*VTIsHWDecodeSupportedFn)(CMVideoCodecType);
typedef void (*VTRegisterSupplementalFn)(CMVideoCodecType);
typedef OSStatus (*VTCodecListFn)(CFDictionaryRef, CFArrayRef *);
typedef void (*VTRegisterWorkflowFn)(void);

static void *vt_decomp_orig(void) {
    static void *p;
    return resolve_cached(&p, "/System/Library/Frameworks/VideoToolbox.framework/Versions/",
                          "_VTDecompressionSessionCreate");
}
static void *vt_comp_orig(void) {
    static void *p;
    return resolve_cached(&p, "/System/Library/Frameworks/VideoToolbox.framework/Versions/",
                          "_VTCompressionSessionCreate");
}
static void *vt_issupported_orig(void) {
    static void *p;
    return resolve_cached(&p, "/System/Library/Frameworks/VideoToolbox.framework/Versions/",
                          "_VTIsHardwareDecodeSupported");
}
static void *vt_supplemental_orig(void) {
    static void *p;
    return resolve_cached(&p, "/System/Library/Frameworks/VideoToolbox.framework/Versions/",
                          "_VTRegisterSupplementalVideoDecoderIfAvailable");
}
static void *vt_encoder_list_orig(void) {
    static void *p;
    return resolve_cached(&p, "/System/Library/Frameworks/VideoToolbox.framework/Versions/",
                          "_VTCopyVideoEncoderList");
}
static void *vt_decoder_list_orig(void) {
    static void *p;
    return resolve_cached(&p, "/System/Library/Frameworks/VideoToolbox.framework/Versions/",
                          "_VTCopyVideoDecoderList");
}
static void *vt_pro_dec_orig(void) {
    static void *p;
    return resolve_cached(&p, "/System/Library/Frameworks/VideoToolbox.framework/Versions/",
                          "_VTRegisterProfessionalVideoWorkflowVideoDecoders");
}
static void *vt_pro_enc_orig(void) {
    static void *p;
    return resolve_cached(&p, "/System/Library/Frameworks/VideoToolbox.framework/Versions/",
                          "_VTRegisterProfessionalVideoWorkflowVideoEncoders");
}

static CFStringRef vt_data_key(const char *symbol) {
    void *p = dlsym(RTLD_DEFAULT, symbol);
    return p ? *(CFStringRef *)p : NULL;
}

static void trace_vt_property(VTDecompressionSessionRef session,
                              const char *symbol, const char *label) {
    CFStringRef key = vt_data_key(symbol);
    if (!key || !session) return;

    CFTypeRef value = NULL;
    OSStatus st = VTSessionCopyProperty(session, key, kCFAllocatorDefault, &value);
    if (st != 0 || !value) {
        os_log(lg, "gpu-router: vt dec %{public}s unavailable status=%d", label, (int)st);
        return;
    }

    if (CFGetTypeID(value) == CFBooleanGetTypeID()) {
        os_log(lg, "gpu-router: vt dec %{public}s=%d", label,
               CFBooleanGetValue((CFBooleanRef)value) ? 1 : 0);
    } else {
        CFStringRef desc = CFCopyDescription(value);
        os_log(lg, "gpu-router: vt dec %{public}s=%{public}@", label,
               desc ? (__bridge NSString *)desc : @"?");
        if (desc) CFRelease(desc);
    }
    CFRelease(value);
}

static OSStatus routed_vt_dec_create(
    CFAllocatorRef allocator, CMVideoFormatDescriptionRef fmt, CFDictionaryRef spec,
    CFDictionaryRef attrs, const VTDecompressionOutputCallbackRecord *cb,
    VTDecompressionSessionRef *out) {
    ensure_video_codecs();
    VTDecompCreateFn fn = (VTDecompCreateFn)vt_decomp_orig();
    if (!fn) return -12900; /* kVTInternalError */
    BOOL trace = routing_enabled() && getenv("GPU_ROUTER_VT_TRACE");
    CMVideoCodecType codec = fmt ? CMVideoFormatDescriptionGetCodecType(fmt) : 0;
    OSStatus st = fn(allocator, fmt, spec, attrs, cb, out);
    if (trace) {
        os_log(lg, "gpu-router: vt dec create codec=%u status=%d",
               (unsigned int)codec, (int)st);
    }
    if (trace && st == 0 && out && *out) {
        trace_vt_property(*out,
            "kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder", "hardware");
        trace_vt_property(*out,
            "kVTDecompressionPropertyKey_UsingSandboxedVideoDecoder", "sandboxed");
        trace_vt_property(*out,
            "kVTDecompressionPropertyKey_VTExtensionDecoderID", "extension-id");
    }
    return st;
}

static OSStatus routed_vt_enc_create(
    CFAllocatorRef allocator, int32_t width, int32_t height, CMVideoCodecType codec,
    CFDictionaryRef encoderSpec, CFDictionaryRef sourceAttrs, CFAllocatorRef compressedAllocator,
    VTCompressionOutputCallback cb, void *refcon, VTCompressionSessionRef *out) {
    ensure_video_codecs();
    VTCompCreateFn fn = (VTCompCreateFn)vt_comp_orig();
    if (!fn) return -12900;
    return fn(allocator, width, height, codec, encoderSpec, sourceAttrs, compressedAllocator,
              cb, refcon, out);
}

static Boolean routed_vt_hw_decode_supported(CMVideoCodecType codec) {
    ensure_video_codecs();
    VTIsHWDecodeSupportedFn fn = (VTIsHWDecodeSupportedFn)vt_issupported_orig();
    return fn ? fn(codec) : false;
}

static void routed_vt_register_supplemental(CMVideoCodecType codec) {
    ensure_video_codecs();
    VTRegisterSupplementalFn fn = (VTRegisterSupplementalFn)vt_supplemental_orig();
    if (fn) fn(codec);
}

static OSStatus routed_vt_copy_encoder_list(CFDictionaryRef options, CFArrayRef *listOut) {
    ensure_video_codecs();
    VTCodecListFn fn = (VTCodecListFn)vt_encoder_list_orig();
    return fn ? fn(options, listOut) : -12900;
}

static OSStatus routed_vt_copy_decoder_list(CFDictionaryRef options, CFArrayRef *listOut) {
    ensure_video_codecs();
    VTCodecListFn fn = (VTCodecListFn)vt_decoder_list_orig();
    return fn ? fn(options, listOut) : -12900;
}

static void routed_vt_register_pro_decoders(void) {
    ensure_video_codecs();
    VTRegisterWorkflowFn fn = (VTRegisterWorkflowFn)vt_pro_dec_orig();
    if (fn) fn();
}

static void routed_vt_register_pro_encoders(void) {
    ensure_video_codecs();
    VTRegisterWorkflowFn fn = (VTRegisterWorkflowFn)vt_pro_enc_orig();
    if (fn) fn();
}

/* ------------------------------------------------------------------ */
/* interpose                                                            */
/* ------------------------------------------------------------------ */

struct interposer { const void *replacement; const void *replacee; } __attribute__((aligned(16)));

__attribute__((used))
static const struct interposer interposers[] __attribute__((section("__DATA,__interpose"))) = {
    { (const void *)routed_MTLCreateSystemDefaultDevice, (const void *)MTLCreateSystemDefaultDevice },
    { (const void *)routed_MTLCopyAllDevices, (const void *)MTLCopyAllDevices },
    { (const void *)routed_MTLCopyAllDevicesWithObserver, (const void *)MTLCopyAllDevicesWithObserver },
    { (const void *)routed_vt_dec_create, (const void *)VTDecompressionSessionCreate },
    { (const void *)routed_vt_enc_create, (const void *)VTCompressionSessionCreate },
    { (const void *)routed_vt_hw_decode_supported, (const void *)VTIsHardwareDecodeSupported },
    { (const void *)routed_vt_register_supplemental, (const void *)VTRegisterSupplementalVideoDecoderIfAvailable },
    { (const void *)routed_vt_copy_encoder_list, (const void *)VTCopyVideoEncoderList },
    { (const void *)routed_vt_copy_decoder_list, (const void *)VTCopyVideoDecoderList },
    { (const void *)routed_vt_register_pro_decoders, (const void *)VTRegisterProfessionalVideoWorkflowVideoDecoders },
    { (const void *)routed_vt_register_pro_encoders, (const void *)VTRegisterProfessionalVideoWorkflowVideoEncoders },
};

__attribute__((constructor))
static void init(void) {
    lg = os_log_create("com.skycc.gpu-router", "route");
    if (getenv("MC_GPU_ROUTER_DEBUG"))
        os_log(lg, "gpu-router: injected into %{public}s (%{public}@)",
               getprogname() ?: "?", [[NSBundle mainBundle] bundleIdentifier] ?: @"no-bundle");
}