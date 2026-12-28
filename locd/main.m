// locd — root daemon：监听请求文件，调 CoreLocation 私有 API 改定位授权
// 用法（由 Tweak 写入 /var/mobile/Library/LocToggle/req）：<bundleid> <allow|deny|reset>
// 回写 result：ok / err xxx
// 私有 API（运行时反射，多签名 fallback）：
//   +[CLLocationManager setAuthorizationStatusByType:forBundleIdentifier:]  (type: 0未定/2拒/4使用时)
//   +[CLLocationManager setAuthorizationStatus:forBundleIdentifier:]        (旧版 BOOL)
// 需要的 entitlement 见 ent.plist（com.apple.locationd.authorizeapplications）

#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <spawn.h>
#include <sys/wait.h>

#define DIR  @"/var/mobile/Library/LocToggle"
#define REQ  @"/var/mobile/Library/LocToggle/req"
#define RES  @"/var/mobile/Library/LocToggle/result"
#define LOG  @"/var/mobile/Library/LocToggle/daemon.log"

static void dlog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:DIR withIntermediateDirectories:YES attributes:nil error:nil];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:LOG];
    if (!fh) { [fm createFileAtPath:LOG contents:nil attributes:nil]; fh = [NSFileHandle fileHandleForWritingAtPath:LOG]; }
    if (!fh) return;
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], s];
    @try { [fh seekToEndOfFile]; [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [fh closeFile]; }
    @catch (NSException *e) {}
}

// iOS SDK 把 system() 标成 unavailable，改用 posix_spawn 执行 killall
static void killLocationd(void) {
    char *argv[] = { (char *)"/var/jb/usr/bin/killall", (char *)"-9", (char *)"locationd", NULL };
    pid_t pid = 0;
    int rc = posix_spawn(&pid, argv[0], NULL, NULL, argv, NULL);
    if (rc == 0 && pid > 0) {
        int st = 0;
        waitpid(pid, &st, 0);
    }
}

// 依次尝试多个私有 API 签名，返回 nil=成功，否则返回错误描述
static NSString *trySetAuth(NSString *bid, long type) {
    Class CLM = objc_getClass("CLLocationManager");
    if (!CLM) return @"no CLLocationManager class";

    // 候选 1: setAuthorizationStatusByType:forBundleIdentifier:
    SEL s1 = sel_registerName("setAuthorizationStatusByType:forBundleIdentifier:");
    if ([CLM respondsToSelector:s1]) {
        @try {
            ((void(*)(id, SEL, long, id))objc_msgSend)(CLM, s1, type, bid);
            return nil;
        } @catch (NSException *e) { dlog(@"byType threw: %@", e); }
    }

    // 候选 2: setAuthorizationStatus:forBundleIdentifier: (旧版 BOOL)
    SEL s2 = sel_registerName("setAuthorizationStatus:forBundleIdentifier:");
    if ([CLM respondsToSelector:s2]) {
        @try {
            BOOL on = (type == 4); // 只支持开/关；reset 传 NO 近似拒绝
            ((void(*)(id, SEL, BOOL, id))objc_msgSend)(CLM, s2, on, bid);
            return nil;
        } @catch (NSException *e) { dlog(@"setStatus threw: %@", e); }
    }

    return @"no matching private API";
}

// 兜底：改 locationd 的 clients.plist 里该 bundle 的 Authorization 后重启 locationd
static NSString *tryClientsPlist(NSString *bid, long type) {
    NSString *p = @"/private/var/root/Library/Caches/locationd/clients.plist";
    NSData *data = [NSData dataWithContentsOfFile:p];
    if (!data) return @"clients.plist 读不到";
    id root = [NSPropertyListSerialization propertyListWithData:data
                                                        options:NSPropertyListMutableContainers
                                                         format:NULL
                                                          error:NULL];
    if (!root) return @"clients.plist 解析失败";

    // clients.plist 结构不定：用迭代栈遍历（不用递归 block，避免 -Warc-retain-cycles）
    BOOL hit = NO;
    NSMutableArray *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count) {
        id node = [stack lastObject];
        [stack removeLastObject];
        if ([node isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *dict = node;
            for (NSString *k in [dict allKeys]) {
                id v = dict[k];
                if ([k isEqualToString:@"Authorization"] && [v respondsToSelector:@selector(intValue)]) {
                    dict[k] = @(type);
                    hit = YES;
                } else if ([v isKindOfClass:[NSDictionary class]] || [v isKindOfClass:[NSArray class]]) {
                    [stack addObject:v];
                }
            }
        } else if ([node isKindOfClass:[NSArray class]]) {
            for (id v in (NSArray *)node) {
                if ([v isKindOfClass:[NSDictionary class]] || [v isKindOfClass:[NSArray class]]) {
                    [stack addObject:v];
                }
            }
        }
    }

    if (!hit) return @"clients.plist 里没找到 Authorization";
    [root writeToFile:p atomically:YES];
    killLocationd();
    return nil;
}

static void handle(NSString *bid, NSString *act) {
    long type = 4; // allow
    if ([act isEqualToString:@"deny"]) type = 2;
    else if ([act isEqualToString:@"reset"]) type = 0;

    NSString *err = trySetAuth(bid, type);
    if (err) {
        dlog(@"private API failed(%@), fallback clients.plist", err);
        err = tryClientsPlist(bid, type);
    }
    if (err) {
        [err writeToFile:RES atomically:YES encoding:NSUTF8StringEncoding error:nil];
        dlog(@"FAIL %@ %@: %@", bid, act, err);
    } else {
        [@"ok" writeToFile:RES atomically:YES encoding:NSUTF8StringEncoding error:nil];
        dlog(@"OK %@ %@ (type=%d)", bid, act, type);
    }
}

int main(int argc, char **argv) {
    (void)argc; (void)argv;
    dlog(@"locd start pid=%d", getpid());
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:DIR withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtPath:REQ error:nil];
    [fm removeItemAtPath:RES error:nil];

    // 常驻轮询（1 秒一次），不弹窗、不打扰
    while (1) {
        NSString *line = [[NSString stringWithContentsOfFile:REQ encoding:NSUTF8StringEncoding error:nil]
                          stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (line.length) {
            [fm removeItemAtPath:REQ error:nil];
            NSArray *parts = [line componentsSeparatedByString:@" "];
            if (parts.count >= 2) {
                NSString *bid = parts[0];
                NSString *act = [parts[1] lowercaseString];
                if (![act isEqualToString:@"allow"] && ![act isEqualToString:@"deny"] && ![act isEqualToString:@"reset"]) {
                    act = @"allow";
                }
                handle(bid, act);
            }
        }
        usleep(1000 * 1000);
    }
    return 0;
}
