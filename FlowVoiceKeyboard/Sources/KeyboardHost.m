#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// UIKit can tell a keyboard which app it is in, but leaves that off unless +[_UIKeyboardArbiterClient enabled]
// says yes. It decides once, early in the process, so this runs as the keyboard is loaded.
// It must never fail: a missing class or method means the keyboard works without knowing the app.
// Adapted from Dictus (MIT, Copyright (c) 2026 PIVI Solutions).
__attribute__((constructor))
static void FlowVoiceKeyboardKnowsItsApp(void) {
    Class type = NSClassFromString(@"_UIKeyboardArbiterClient");
    if (type == Nil) return;
    Method method = class_getClassMethod(type, NSSelectorFromString(@"enabled"));
    if (method == NULL) return;
    method_setImplementation(method, imp_implementationWithBlock(^BOOL(id owner) { return YES; }));
}
