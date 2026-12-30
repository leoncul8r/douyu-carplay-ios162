//
//  CarPlayBridge.m
//  Minimal, self-contained CarPlay bridge for TrollStore-pseudo-signed builds.
//
//  This file intentionally replaces the original check with a YES-returning
//  implementation so that a CarPlay window is created for the third-party
//  video container. No tracing, telemetry or unrelated swizzles are included.
//

#import "CarPlayPrivateDeclarations.h"
#import <objc/runtime.h>

static void DYCForceBoolYES(Class cls, SEL selector) {
    IMP yesIMP = imp_implementationWithBlock(^BOOL(id self) {
        return YES;
    });
    Method existing = class_getInstanceMethod(cls, selector);
    if (existing) {
        method_setImplementation(existing, yesIMP);
    } else {
        class_addMethod(cls, selector, yesIMP, "B@:");
    }
}

@implementation CPTemplateApplicationScene (DouyuBridge)

+ (void)load {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        DYCForceBoolYES(self, NSSelectorFromString(@"_shouldCreateCarWindow"));
        DYCForceBoolYES(self, NSSelectorFromString(@"__supportsCarFullScreen"));
    });
}

@end

@implementation CPInterfaceController (DouyuBridge)

+ (void)load {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Method original = class_getInstanceMethod(self, @selector(clientPushedIllegalTemplateOfClass:));
        if (original) {
            IMP noopIMP = imp_implementationWithBlock(^void(id self, Class cls) {
                (void)cls;
            });
            method_setImplementation(original, noopIMP);
        }
    });
}

@end

@implementation CPWindow (DouyuBridge)

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    UIView *root = self.rootViewController.view;
    if (root && !root.isHidden && root.isUserInteractionEnabled) {
        UIView *rootHit = [root hitTest:point withEvent:event];
        if (rootHit) {
            return rootHit;
        }
    }
    return hit;
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (BOOL)canResignFirstResponder {
    return NO;
}

- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    [self becomeFirstResponder];
}

@end
