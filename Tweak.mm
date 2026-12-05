//
//  Tweak.mm
//  NotesAlignFont — 备忘录正文两端对齐 + 本地自定义字体。
//  纯 Objective-C 运行时方法替换，不依赖 CydiaSubstrate / ElleKit，
//  编译为独立 dylib，供 TrollStore 注入器载入备忘录进程。
//
//  交互方式：备忘录启动后弹出提示框，点「点击生效」按钮启用；
//  未启用前不改动任何文本。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>

#pragma mark - 开关状态

static volatile BOOL gEnabled = NO;

#pragma mark - 进程守卫

static BOOL NAFInNotes(void) {
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
    return [bid isEqualToString:@"com.apple.Notes"] || [bid hasSuffix:@".Notes"];
}

#pragma mark - 字体目录发现

static NSArray<NSURL *> *NAFFontFolders(void) {
    NSMutableArray<NSURL *> *folders = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];

    NSURL *group = [fm containerURLForSecurityApplicationGroupIdentifier:@"group.com.apple.notes"];
    if (group) {
        [folders addObject:[group URLByAppendingPathComponent:@"AlignFont" isDirectory:YES]];
    }

    NSURL *docs = [[NSURL fileURLWithPath:NSHomeDirectory()] URLByAppendingPathComponent:@"Documents/AlignFont" isDirectory:YES];
    [folders addObject:docs];

    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *raw = _dyld_get_image_name(i);
        if (!raw) continue;
        NSString *path = [NSString stringWithUTF8String:raw];
        if (!path.length) continue;
        if ([path.lastPathComponent hasPrefix:@"NotesAlignFont"]) {
            NSURL *sidecar = [[NSURL fileURLWithPath:[path stringByDeletingLastPathComponent]]
                               URLByAppendingPathComponent:@"AlignFont" isDirectory:YES];
            [folders addObject:sidecar];
        }
    }

    for (NSURL *folder in folders) {
        [fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    }
    return folders;
}

// 注册目录内全部字体，返回最终选用字体的 PostScript 名。
static NSString *NAFPickedPostScriptName(void) {
    static NSString *picked = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableSet<NSString *> *psNames = [NSMutableSet set];
        NSArray<NSString *> *exts = @[ @"ttf", @"otf", @"ttc" ];
        NSFileManager *fm = [NSFileManager defaultManager];

        for (NSURL *folder in NAFFontFolders()) {
            NSArray *files = [fm contentsOfDirectoryAtURL:folder
                               includingPropertiesForKeys:nil
                                                  options:NSDirectoryEnumerationSkipsHiddenFiles
                                                    error:nil] ?: @[];
            for (NSURL *url in files) {
                if (![exts containsObject:url.pathExtension.lowercaseString]) continue;

                CFErrorRef err = NULL;
                CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, &err);
                if (err) CFRelease(err);

                CFArrayRef descs = CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)url);
                if (!descs) continue;
                for (id d in (__bridge NSArray *)descs) {
                    CFTypeRef raw = CTFontDescriptorCopyAttribute((__bridge CTFontDescriptorRef)d, kCTFontNameAttribute);
                    CFStringRef ps = (CFStringRef)raw;
                    if (ps) {
                        [psNames addObject:(__bridge_transfer NSString *)ps];
                    }
                }
                CFRelease(descs);
            }
        }

        NSString *prefName = nil;
        for (NSURL *folder in NAFFontFolders()) {
            NSURL *pref = [folder URLByAppendingPathComponent:@"fontname.txt"];
            NSString *name = [NSString stringWithContentsOfURL:pref encoding:NSUTF8StringEncoding error:nil];
            name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (name.length) { prefName = name; break; }
        }

        if (prefName.length && [psNames containsObject:prefName]) {
            picked = prefName;
        } else if (psNames.count) {
            picked = [psNames anyObject];
        }
        NSLog(@"[NotesAlignFont] registered fonts: %@, picked: %@", psNames, picked ?: @"none");
    });
    return picked;
}

#pragma mark - 富文本改写

static UIFont *NAFReplaceFont(UIFont *original, NSString *psName) {
    if (!original || psName.length == 0) return original;
    UIFont *base = [UIFont fontWithName:psName size:original.pointSize];
    if (!base) return original;

    UIFontDescriptorSymbolicTraits traits = original.fontDescriptor.symbolicTraits;
    UIFontDescriptor *merged = [base.fontDescriptor fontDescriptorWithSymbolicTraits:traits];
    if (merged) {
        UIFont *f = [UIFont fontWithDescriptor:merged size:original.pointSize];
        if (f) return f;
    }
    return base;
}

static NSAttributedString *NAFRewriteAttributedString(NSAttributedString *input) {
    if (!gEnabled || !input || input.length == 0) return input;

    NSString *psName = NAFPickedPostScriptName();
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] initWithAttributedString:input];

    NSMutableArray *records = [NSMutableArray array];
    [input enumerateAttributesInRange:NSMakeRange(0, input.length)
                              options:0
                           usingBlock:^(NSDictionary<NSAttributedStringKey,id> *attrs, NSRange range, BOOL *stop) {
        [records addObject:@{@"range": [NSValue valueWithRange:range], @"attrs": attrs ?: @{}}];
    }];

    for (NSDictionary *rec in records) {
        NSRange range = [rec[@"range"] rangeValue];
        NSDictionary *attrs = rec[@"attrs"];
        NSMutableDictionary *next = [attrs mutableCopy];

        UIFont *origFont = attrs[NSFontAttributeName];
        if (origFont) {
            UIFont *f = NAFReplaceFont(origFont, psName);
            if (f) next[NSFontAttributeName] = f;
        }

        NSMutableParagraphStyle *para;
        if ([attrs[NSParagraphStyleAttributeName] isKindOfClass:[NSParagraphStyle class]]) {
            para = [attrs[NSParagraphStyleAttributeName] mutableCopy];
        } else {
            para = [[NSMutableParagraphStyle alloc] init];
        }
        para.alignment = NSTextAlignmentJustified;
        next[NSParagraphStyleAttributeName] = para;

        [out setAttributes:next range:range];
    }
    return out;
}

static NSDictionary *NAFTypingAttributes(NSDictionary *attrs) {
    if (!gEnabled) return attrs;
    @try {
        NSMutableDictionary *next = [attrs mutableCopy] ?: [NSMutableDictionary dictionary];

        UIFont *origFont = next[NSFontAttributeName];
        if (origFont) {
            UIFont *f = NAFReplaceFont(origFont, NAFPickedPostScriptName());
            if (f) next[NSFontAttributeName] = f;
        }

        NSMutableParagraphStyle *para;
        if ([next[NSParagraphStyleAttributeName] isKindOfClass:[NSParagraphStyle class]]) {
            para = [next[NSParagraphStyleAttributeName] mutableCopy];
        } else {
            para = [[NSMutableParagraphStyle alloc] init];
        }
        para.alignment = NSTextAlignmentJustified;
        next[NSParagraphStyleAttributeName] = para;
        return next;
    } @catch (__unused NSException *exc) {
        return attrs;
    }
}

#pragma mark - 运行时方法替换

static void NAFSwizzleSetter(Class cls) {
    SEL sel = @selector(setAttributedText:);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    if (objc_getAssociatedObject(cls, sel)) return;
    objc_setAssociatedObject(cls, sel, (__bridge id)(void *)1, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    IMP orig = method_getImplementation(m);
    IMP block = imp_implementationWithBlock(^(id view, NSAttributedString *text) {
        NSAttributedString *fixed = text;
        @try {
            fixed = NAFRewriteAttributedString(text);
        } @catch (__unused NSException *exc) {
            fixed = text;
        }
        void (*call)(id, SEL, id) = (void (*)(id, SEL, id))orig;
        call(view, sel, fixed);
    });
    method_setImplementation(m, block);
}

static void NAFSwizzleTyping(Class cls) {
    SEL sel = @selector(typingAttributes);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    if (objc_getAssociatedObject(cls, sel)) return;
    objc_setAssociatedObject(cls, sel, (__bridge id)(void *)1, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    IMP orig = method_getImplementation(m);
    IMP block = imp_implementationWithBlock(^(id view) {
        NSDictionary *attrs = ((NSDictionary *(*)(id, SEL))orig)(view, sel);
        @try {
            return NAFTypingAttributes(attrs);
        } @catch (__unused NSException *exc) {
            return attrs;
        }
    });
    method_setImplementation(m, block);
}

static BOOL NAFClassImplementsSelector(Class cls, SEL sel) {
    unsigned int count = 0;
    Method *list = class_copyMethodList(cls, &count);
    BOOL found = NO;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(list[i]) == sel) { found = YES; break; }
    }
    free(list);
    return found;
}

static BOOL NAFIsSubclassOf(Class cls, Class superclass) {
    for (Class c = cls; c; c = class_getSuperclass(c)) {
        if (c == superclass) return YES;
    }
    return NO;
}

static void NAFSweepTextViews(void) {
    NAFSwizzleSetter([UITextView class]);
    NAFSwizzleTyping([UITextView class]);

    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return;
    Class *list = (Class *)malloc(sizeof(Class) * (size_t)count);
    objc_getClassList(list, count);

    for (int i = 0; i < count; i++) {
        Class c = list[i];
        if (c == [UITextView class]) continue;
        if (!NAFIsSubclassOf(c, [UITextView class])) continue;
        if (NAFClassImplementsSelector(c, @selector(setAttributedText:))) NAFSwizzleSetter(c);
        if (NAFClassImplementsSelector(c, @selector(typingAttributes))) NAFSwizzleTyping(c);
    }
    free(list);
}

#pragma mark - 弹窗与界面操作

static UIWindow *NAFKeyWindow(void) {
    UIWindow *window = nil;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            if (scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow) { window = w; break; }
            }
            if (window) break;
        }
    }
    if (!window) window = [UIApplication sharedApplication].keyWindow;
    return window;
}

static void NAFPresentAlert(NSString *title, NSString *message, NSArray<UIAlertAction *> *actions) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = NAFKeyWindow();
        UIViewController *top = window.rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;
        if (!top) return;

        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                     message:message
                                                              preferredStyle:UIAlertControllerStyleAlert];
        for (UIAlertAction *action in actions) [alert addAction:action];
        [top presentViewController:alert animated:YES completion:nil];
    });
}

static void NAFCollectTextViews(UIView *view, NSMutableArray<UITextView *> *out) {
    if (!view) return;
    if ([view isKindOfClass:[UITextView class]]) [out addObject:(UITextView *)view];
    for (UIView *sub in view.subviews) NAFCollectTextViews(sub, out);
}

static void NAFApplyToVisibleTextViews(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = NAFKeyWindow();
        if (!window.rootViewController.view) return;
        NSMutableArray<UITextView *> *textViews = [NSMutableArray array];
        NAFCollectTextViews(window.rootViewController.view, textViews);
        for (UITextView *tv in textViews) {
            tv.attributedText = NAFRewriteAttributedString(tv.attributedText);
        }
    });
}

static void NAFShowEntryAlert(void) {
    UIAlertAction *apply = [UIAlertAction actionWithTitle:@"点击生效"
                                                    style:UIAlertActionStyleDefault
                                                  handler:^(__unused UIAlertAction *action) {
        gEnabled = YES;
        NAFApplyToVisibleTextViews();
        NAFPresentAlert(@"NotesAlignFont",
                        @"已生效：正文两端对齐；若 AlignFont 目录内有字体文件，正文字体也会一并替换。",
                        @[[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]]);
    }];
    UIAlertAction *cancel = [UIAlertAction actionWithTitle:@"暂不启用"
                                                    style:UIAlertActionStyleCancel
                                                  handler:nil];
    NAFPresentAlert(@"NotesAlignFont",
                    @"注入成功。点击下方按钮，启用备忘录正文对齐与自定义字体。",
                    @[apply, cancel]);
}

#pragma mark - 入口

__attribute__((constructor))
static void NAFEntry(void) {
    if (!NAFInNotes()) return;

    NAFSweepTextViews();

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NAFSweepTextViews();
        NAFShowEntryAlert();
    });

    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                      object:nil
                                                       queue:nil
                                                  usingBlock:^(__unused NSNotification *note) {
        NAFSweepTextViews();
    }];
}
