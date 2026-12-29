//
//  CarPlayPrivateDeclarations.h
//  Declarations used only by the Objective-C bridge layer.
//

#ifndef CarPlayPrivateDeclarations_h
#define CarPlayPrivateDeclarations_h

@import CarPlay;
#import <UIKit/UIKit.h>

@interface CPTemplateApplicationScene (DouyuBridge)
- (BOOL)_shouldCreateCarWindow;
- (BOOL)__supportsCarFullScreen;
@end

@interface CPInterfaceController (DouyuBridge)
- (void)clientPushedIllegalTemplateOfClass:(Class)cls;
@end

#endif /* CarPlayPrivateDeclarations_h */
