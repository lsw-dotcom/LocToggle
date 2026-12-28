// LocToggle — 长按桌面图标，直接开关该 App 的定位权限
// 环境: iOS 15.x rootless (Dopamine), SpringBoard, arm64e
// 参考: 0xkuj/3DAppVersionSpoofer 的 SBIconView 长按菜单 hook（同一对钩子，验证过能注入）
// 交互: 长按图标 → 追加「开启定位 / 关闭定位 / 重置定位」三项
// 落地: 点击后写请求文件给 root daemon(locd)，daemon 调 CoreLocation 私有 API 改授权
//        daemon 写回 result，这里读回并弹提示。

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

#define LTO_DIR  @"/var/mobile/Library/LocToggle"
#define LTO_REQ  @"/var/mobile/Library/LocToggle/req"
#define LTO_RES  @"/var/mobile/Library/LocToggle/result"
#define LTO_LOG  @"/var/mobile/Library/LocToggle/debug.log"
#define LTO_PFX  @"com.shenghao.loctoggle."

// ---- 最小声明（不依赖 SpringBoard 私有头，全部运行时反射） ----
@interface SBIconView : UIView
@property (nonatomic, readonly) id icon;
@end

@interface SBSApplicationShortcutItem : NSObject
@property (nonatomic, copy) NSString *localizedTitle;
@property (nonatomic, copy) NSString *type;
@end

static void LtoLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:LTO_DIR withIntermediateDirectories:YES attributes:nil error:nil];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:LTO_LOG];
    if (!fh) { [fm createFileAtPath:LTO_LOG contents:nil attributes:nil]; fh = [NSFileHandle fileHandleForWritingAtPath:LTO_LOG]; }
    if (!fh) return;
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], s];
    @try { [fh seekToEndOfFile]; [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [fh closeFile]; }
    @catch (NSException *e) {}
}

static void LtoAlert(NSString *msg) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *key = nil;
        for (UIWindow *w in [UIApplication sharedApplication].windows) if (w.isKeyWindow) { key = w; break; }
        if (!key) key = [UIApplication sharedApplication].windows.firstObject;
        UIViewController *vc = key.rootViewController;
        while (vc.presentedViewController) vc = vc.presentedViewController;
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"定位权限" message:msg preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [vc presentViewController:al animated:YES completion:nil];
    });
}

// 写请求 -> 等 daemon 回 result -> 弹提示
static void LtoSend(NSString *bid, NSString *act) {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:LTO_DIR withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtPath:LTO_RES error:nil];

    NSString *line = [NSString stringWithFormat:@"%@ %@\n", bid, act];
    [line writeToFile:LTO_REQ atomically:YES encoding:NSUTF8StringEncoding error:nil];
    LtoLog(@"sent %@ %@", bid, act);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSString *res = [[NSString stringWithContentsOfFile:LTO_RES encoding:NSUTF8StringEncoding error:nil]
                         stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *verb = [act isEqualToString:@"allow"] ? @"开启" : [act isEqualToString:@"deny"] ? @"关闭" : @"重置";
        if ([res hasPrefix:@"ok"]) {
            LtoAlert([NSString stringWithFormat:@"%@ 定位已%@\n（彻底退出该 App 再打开生效）", bid, verb]);
        } else {
            LtoAlert([NSString stringWithFormat:@"失败：%@\n（daemon 未回话，看 /var/mobile/Library/LocToggle/daemon.log）",
                      res.length ? res : @"无返回"]);
        }
    });
}

static SBSApplicationShortcutItem *LtoItem(NSString *title, NSString *type) {
    Class c = NSClassFromString(@"SBSApplicationShortcutItem");
    if (!c) return nil;
    SBSApplicationShortcutItem *it = [[c alloc] init];
    it.localizedTitle = title;
    it.type = type;
    return it;
}

%hook SBIconView
- (void)setApplicationShortcutItems:(NSArray *)shortcutItems {
    NSMutableArray *edited = [NSMutableArray arrayWithArray:shortcutItems ?: @[]];
    // 排除文件夹和小组件图标
    Class folder = NSClassFromString(@"SBFolderIcon");
    Class widget = NSClassFromString(@"SBWidgetIcon");
    BOOL skip = (folder && [self.icon isKindOfClass:folder]) || (widget && [self.icon isKindOfClass:widget]);
    if (!skip) {
        SBSApplicationShortcutItem *a1 = LtoItem(@"开启定位", LTO_PFX @"allow");
        SBSApplicationShortcutItem *a2 = LtoItem(@"关闭定位", LTO_PFX @"deny");
        SBSApplicationShortcutItem *a3 = LtoItem(@"重置定位（下次再问）", LTO_PFX @"reset");
        if (a1) [edited addObject:a1];
        if (a2) [edited addObject:a2];
        if (a3) [edited addObject:a3];
    }
    %orig(edited);
}

+ (void)activateShortcut:(SBSApplicationShortcutItem *)item
  withBundleIdentifier:(NSString *)bundleID
          forIconView:(SBIconView *)iconView {
    if ([item.type hasPrefix:LTO_PFX]) {
        NSString *act = [item.type substringFromIndex:LTO_PFX.length];
        LtoLog(@"activate %@ -> %@", bundleID, act);
        if (bundleID.length) LtoSend(bundleID, act);
        else LtoAlert(@"取不到该 App 的 bundle id");
    } else {
        %orig;
    }
}
%end

%ctor {
    LtoLog(@"LocToggle injected, pid=%d", getpid());
}
